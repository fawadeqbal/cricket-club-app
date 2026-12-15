import 'dart:async';

import 'package:uuid/uuid.dart';

import '../config/env.dart';
import '../models/models.dart';
import 'api/api_auth.dart' show codeCall;
import 'api/api_client.dart';
import 'repository.dart';
import 'synced_repository.dart';

/// The club on our own API (backend/, NestJS). Works like
/// [SupabaseRepository]: the phone's copy and the outbox are in
/// [SyncedRepository]; this class only speaks HTTP.
///
/// The API speaks camelCase and the app's models speak the Supabase column
/// names, so rows are renamed at the top level here ([Keys]). JSON columns
/// (squads, overlays, ball payloads ...) are passed through untouched.
class ApiRepository extends SyncedRepository {
  final ApiClient api;
  static const _ns = '6f1d4f7c-3d0e-4f2a-9a52-2a7b0c1c9e11';

  ApiRepository(super.clubId, {ApiClient? client}) : api = client ?? ApiClient.instance;

  static Future<bool> hasCopy(String clubId) => SyncedRepository.hasCopy(clubId);

  @override
  String get label => 'Server';

  String get _club => '/clubs/$clubId';

  static Map<String, dynamic> _map(Object? r) => Map<String, dynamic>.from(r as Map);
  static Map<String, dynamic>? _mapOrNull(Object? r) => r is Map ? Map<String, dynamic>.from(r) : null;

  // ------------------------------------------------------------------ read

  @override
  Future<Snapshot> fetchRemote() async {
    // All at once: one round trip of waiting instead of eight.
    final (club, members, tx, goals, matches, tours, teams, players) = await (
      api.get(_club),
      api.getAll('$_club/members'),
      api.getAll('$_club/transactions'),
      api.getAll('$_club/fund-goals'),
      api.getAll('$_club/matches', query: {'withBalls': true, 'withAvailability': true}),
      api.getAll('$_club/tournaments'),
      api.getAll('$_club/teams'),
      api.getAll('$_club/players'),
    ).wait;

    return Snapshot(
      club: Club.fromJson(Keys.snake(club)),
      members: [for (final r in members) Member.fromJson(Keys.snake(r))],
      entries: [for (final r in tx) MoneyEntry.fromJson(Keys.snake(r))],
      goals: [for (final r in goals) FundGoal.fromJson(Keys.snake(r))],
      teams: [for (final r in teams) Team.fromJson(Keys.snake(r))],
      players: [for (final r in players) ClubPlayer.fromJson(Keys.snake(r))],
      matches: [
        for (final row in matches)
          MatchRecord.fromJson({
            ...Keys.snake(row),
            'innings': inningsFromBalls('${row['id']}', [
              for (final b in (row['balls'] as List? ?? const []).cast<Map>())
                ((b['inningsNo'] as num).toInt(), (b['seq'] as num).toInt(), b['payload']),
            ]),
            'availability': {
              for (final a in (row['availability'] as List? ?? const []).cast<Map>())
                '${a['memberId']}': '${a['answer']}',
            },
          }),
      ],
      tournaments: [
        for (final row in tours)
          Tournament.fromJson({
            ...Keys.snake(row),
            'teams': [for (final t in (row['teams'] as List? ?? const [])) Keys.snake(t)],
            'fixtures': [
              for (final f in (row['fixtures'] as List? ?? const []))
                {...Keys.snake(f), 'team_a': (f as Map)['teamA'] ?? '', 'team_b': f['teamB'] ?? ''},
            ],
          }),
      ],
    );
  }

  // ----------------------------------------------------------------- write

  @override
  bool isRefusal(Object e) => e is ApiException && e.isRefusal;

  /// A delete of a row the server doesn't have (any more) is done.
  Future<void> _gone(String path) async {
    try {
      await api.delete(path);
    } on ApiException catch (e) {
      if (!e.notFound) rethrow;
    }
  }

  @override
  Future<void> pushBatch(Snapshot snap, List<Map<String, dynamic>> batch) async {
    final o = batch.first;
    final id = o['id'] as String;
    T one<T>(List<T> l, String Function(T) key) => l.firstWhere((x) => key(x) == id);
    switch (o['type']) {
      case 'club':
        final c = snap.club;
        await api.patch(_club, {'name': c.name, 'city': c.city, ...Keys.camel(c.feesJson())});
      case 'member':
        final m = one(snap.members, (x) => x.id);
        await api.put('$_club/members/${m.id}', Keys.camel(m.toJson()));
      case 'entry':
        final e = one(snap.entries, (x) => x.id);
        await api.put('$_club/transactions/${e.id}', Keys.camel(e.toJson()));
      case 'goal':
        final g = one(snap.goals, (x) => x.id);
        await api.put('$_club/fund-goals/${g.id}', Keys.camel(g.toJson()));
      case 'match':
        final m = snap.matches.where((x) => x.id == id).firstOrNull;
        if (m != null) await _pushMatch(m);
      case 'match_delete':
        await _gone('/matches/$id');
        sentBalls.remove(id);
      case 'member_delete':
        await _gone('/members/$id');
      case 'goal_delete':
        await _gone('/fund-goals/$id');
      case 'tournament_delete':
        await _gone('/tournaments/$id');
      case 'team_delete':
        await _gone('/teams/$id');
      case 'player_delete':
        await _gone('/players/$id');
      case 'tournament':
        await _pushTournament(one(snap.tournaments, (x) => x.id));
      case 'team':
        final t = one(snap.teams, (x) => x.id);
        await api.put('$_club/teams/${t.id}', Keys.camel(t.toJson(), drop: {'id'}));
      case 'player':
        final ids = {for (final b in batch) b['id']};
        final players = snap.players.where((p) => ids.contains(p.id)).toList();
        if (players.isEmpty) return;
        await api.put('$_club/players', {
          'players': [
            for (final pl in players) {...Keys.camel(pl.toJson()), 'teamId': pl.teamId.isEmpty ? null : pl.teamId}
          ],
        });
    }
  }

  String _ballId(String matchId, int inn, int seq) => const Uuid().v5(_ns, '$matchId/$inn/$seq');

  /// Sends the match row and the balls the server doesn't have yet, or has
  /// a different version of (same rules as on Supabase: ball ids come from
  /// the match, the innings and the ball number, so a ball sent twice stays
  /// one row). Everything sent is read before the first wait: balls scored
  /// meanwhile go with the next send.
  Future<void> _pushMatch(MatchRecord m) async {
    final sent = sentBalls[m.id];
    final now = SyncedRepository.ballHashes(m);
    final row = Keys.camel(m.toJson(), drop: {'id', 'innings', 'availability'});
    final balls = <Map<String, dynamic>>[];
    final trims = <Map<String, Object?>>[];
    for (var n = 0; n < m.innings.length; n++) {
      final evs = m.innings[n];
      final had = sent == null || n >= sent.length ? null : sent[n];
      // Undo: drop any balls past the end of the log.
      if (had == null || evs.length < had.length) trims.add({'inningsNo': n, 'fromSeq': evs.length});
      for (var s = 0; s < evs.length; s++) {
        if (had != null && s < had.length && had[s] == now[n][s]) continue;
        balls.add({'id': _ballId(m.id, n, s), 'inningsNo': n, 'seq': s, 'payload': evs[s].toJson()});
      }
    }
    if (sent == null || sent.length > m.innings.length) trims.add({'fromInnings': m.innings.length});
    final answers = [
      for (final e in m.availability.entries) {'memberId': e.key, 'answer': e.value}
    ];
    // The match first (the server may not have it yet), then its balls.
    await api.put('$_club/matches/${m.id}', row);
    await Future.wait([
      for (final t in trims) api.delete('/matches/${m.id}/balls', query: t),
      if (answers.isNotEmpty) api.put('/matches/${m.id}/availability', {'answers': answers}),
    ]);
    // The API takes up to 500 balls at a time.
    for (var i = 0; i < balls.length; i += 500) {
      await api.put('/matches/${m.id}/balls', {'balls': balls.sublist(i, (i + 500).clamp(0, balls.length))});
    }
    ballsSent(m);
    sentBalls[m.id] = now;
  }

  /// The whole tournament in one request: its teams and fixtures lists
  /// replace the server's (teams and fixtures left out are deleted).
  Future<void> _pushTournament(Tournament t) async {
    final row = Keys.camel(t.toJson(), drop: {'id', 'teams', 'fixtures', if (t.schedule == null) 'schedule'});
    final body = {
      ...row,
      'teams': [for (final tm in t.teams) Keys.camel(tm.toJson())],
      'fixtures': [
        for (final f in t.fixtures)
          {
            ...Keys.camel(f.toJson()),
            'teamA': f.teamA.isEmpty ? null : f.teamA,
            'teamB': f.teamB.isEmpty ? null : f.teamB,
          }
      ],
    };
    try {
      await api.put('$_club/tournaments/${t.id}', body);
    } on ApiException catch (e) {
      // A server from before match days refuses the field: save the rest.
      if (e.status != 400 || !body.containsKey('schedule') || !'$e ${e.details}'.contains('schedule')) rethrow;
      await api.put('$_club/tournaments/${t.id}', body..remove('schedule'));
    }
  }

  // ------------------------------------------------------------ the club

  @override
  Future<Club?> reloadClub() async {
    final fresh = Club.fromJson(Keys.snake(await api.get(_club)));
    final snap = cache.current;
    if (snap == null) return fresh;
    // Only the plan comes from here: this phone's unsent edits (name, fees)
    // stay as they are.
    final c = snap.club
      ..plan = fresh.plan
      ..planExpiresAt = fresh.planExpiresAt
      ..trialEndsAt = fresh.trialEndsAt
      ..trialStartedAt = fresh.trialStartedAt;
    await cache.saveClub(c);
    return c;
  }

  @override
  Future<String?> uploadLogo(String path, List<int> bytes) async {
    final png = bytes.length > 4 && bytes[0] == 0x89 && bytes[1] == 0x50;
    final r = await api.upload('PUT', '$_club/logo/$path', bytes,
        filename: path.split('/').last, contentType: png ? 'image/png' : 'image/jpeg');
    return (r as Map)['url'] as String?;
  }

  // ------------------------------------------------------------ plans

  @override
  Future<Map<String, PlanLimits>?> loadPlans() async {
    final rows = await api.get('/plans') as List;
    return {for (final r in rows) '${(r as Map)['id']}': PlanLimits.fromJson(Keys.snake(r))};
  }

  @override
  Future<PayInfo?> loadPayInfo() async => PayInfo.fromJson(Keys.snake(await api.get('/settings')));

  @override
  Future<List<PaymentRequest>> loadPayments() async {
    final page = await api.get('$_club/billing/payments', query: {'limit': 20});
    final rows = page is Map ? page['items'] as List? ?? const [] : page as List;
    return [for (final r in rows) PaymentRequest.fromJson(Keys.snake(r))];
  }

  @override
  Future<Club?> startTrial(int days) async {
    await api.post('$_club/billing/trial');
    return reloadClub();
  }

  @override
  Future<void> submitPayment({
    required String period,
    required String method,
    required String payerName,
    required String payerNumber,
    required List<int> receipt,
    required String receiptExt,
    String code = '',
  }) async {
    final ext = receiptExt.toLowerCase().replaceAll('.', '');
    final name = 'receipt.${ext.isEmpty ? 'jpg' : ext}';
    final up = await api.upload('POST', '$_club/billing/receipts', receipt,
        filename: name, contentType: ext == 'png' ? 'image/png' : 'image/jpeg');
    await api.post('$_club/billing/payments', {
      'period': period,
      'method': method,
      'payerName': payerName,
      'payerNumber': payerNumber,
      'receiptPath': (up as Map)['path'],
      if (code.trim().isNotEmpty) 'code': code.trim(),
    });
  }

  @override
  Future<ProQuote> quotePro(String period, String code, PlanLimits pro) async {
    final j = await codeCall(() => api.post('$_club/billing/quote', {'period': period, 'code': code.trim()}));
    return ProQuote.fromJson({
      ...j,
      'list': j['list_pkr'] ?? j['list'],
      'discount': j['discount_pkr'] ?? j['discount'],
      'amount': j['amount_pkr'] ?? j['amount'],
    });
  }

  @override
  Future<Club?> redeemPromoDays(String code) async {
    await codeCall(() => api.post('$_club/billing/promo', {'code': code.trim()}));
    return reloadClub();
  }

  @override
  Future<List<BillingEvent>> loadBillingHistory() async =>
      [for (final r in await api.get('$_club/billing/history') as List) BillingEvent.fromJson(Keys.snake(r))];

  @override
  Future<SignupCode> setClubReferrer(String code) async =>
      SignupCode.fromJson(await codeCall(() => api.post('$_club/billing/referrer', {'code': code.trim()})));

  @override
  Future<ReferralInfo?> loadReferrals() async {
    final r = await api.getOrNull('$_club/billing/referrals');
    return r == null ? null : ReferralInfo.fromJson(Map<String, dynamic>.from(Keys.snakeDeep(r) as Map));
  }

  // ------------------------------------------------- live stream destinations

  @override
  Future<List<Map<String, dynamic>>?> loadLiveDestinations() async =>
      [for (final r in await api.get('$_club/destinations') as List) Keys.snake(r)];

  @override
  Future<void> saveLiveDestination(Map<String, dynamic> row) =>
      api.put('$_club/destinations/${row['id']}', Keys.camel(row, drop: {'id', 'club_id'}));

  @override
  Future<void> deleteLiveDestination(String id) => _gone('/destinations/$id');

  @override
  Future<Map<String, dynamic>?> fbCheckLive(String destinationId, {bool force = false}) async =>
      _mapOrNull(Keys.snakeDeep(await api.post('/facebook/destinations/$destinationId/check', {'force': force})));

  @override
  Future<void> fbCheckLives() => api.post('$_club/facebook/check-lives');

  /// Login links from the last [fbConnectStart], by state.
  final Map<String, Map<String, dynamic>> _fbLinks = {};

  @override
  Future<String?> fbConnectStart() async {
    final r = _map(await api.post('$_club/facebook/connect', {'kind': 'all'}));
    final state = r['state'] as String?;
    if (state != null) _fbLinks[state] = r;
    return state;
  }

  String _fbOauth(String state) =>
      Uri.parse('${Env.apiBase}/v1/facebook/oauth').replace(queryParameters: {'state': state}).toString();

  @override
  String fbConnectUrl(String state) => _fbLinks[state]?['url'] as String? ?? _fbOauth('$state.x');

  @override
  String fbConnectElsewhereUrl(String state) => _fbLinks[state]?['elsewhereUrl'] as String? ?? _fbOauth('$state.r');

  @override
  Future<Map<String, dynamic>?> fbConnectResult(String state) async =>
      _mapOrNull(Keys.snakeDeep(await api.get('$_club/facebook/connect/states/$state')));

  @override
  Future<Map<String, dynamic>?> fbConnectOptions(String choice) async =>
      _mapOrNull(Keys.snakeDeep(await api.get('$_club/facebook/connect/choices/$choice')));

  @override
  Future<Map<String, dynamic>?> fbConnectChoose(String choice, List<String> ids) async =>
      _mapOrNull(Keys.snakeDeep(await api.post('$_club/facebook/connect/choices/$choice', {'ids': ids})));

  @override
  Future<List<Map<String, dynamic>>> liveAccounts(String clubId) async => [
        for (final r in await api.get('/clubs/$clubId/facebook/accounts') as List) Keys.snake(r),
      ];

  @override
  Future<Map<String, dynamic>?> loadClubLive() async {
    final r = _map(await api.get('$_club/club-live'));
    final row = r['clubLive'];
    return row == null ? null : Keys.snake(row);
  }

  @override
  Future<Map<String, dynamic>?> saveClubLive(Map<String, dynamic> fields) async =>
      Keys.snake(await api.put('$_club/club-live', Keys.camel(fields, drop: {'club_id'})));

  // ------------------------------------------------------------ camera links

  @override
  bool get supportsCameraLinks => true;

  /// A camera link from the API, in the app's names: `dest` (the main
  /// destination's kind and name) and the JSON columns stay as they are.
  static Map<String, dynamic> _camera(Object? r) => Keys.snake(r);

  @override
  Future<Map<String, dynamic>?> createCameraLink(Map<String, dynamic> row) async =>
      _camera(await api.post('$_club/cameras', Keys.camel(row, drop: {'club_id'})));

  @override
  Future<List<Map<String, dynamic>>> cameraLinksForMatch(String matchId) async => [
        for (final r in await api.get('$_club/cameras', query: {'matchId': matchId}) as List) _camera(r),
      ];

  @override
  Future<Map<String, dynamic>?> loadCameraLink(String matchId) async {
    final r = await api.get('$_club/cameras/active', query: {'matchId': matchId});
    final row = r is Map ? r['camera'] : null;
    return row == null ? null : _camera(row);
  }

  @override
  Future<Map<String, dynamic>?> cameraLinkStatus(String id) async {
    final r = await api.getOrNull('/cameras/$id');
    return r == null ? null : _camera(r);
  }

  @override
  Future<void> updateCameraLink(String id, Map<String, dynamic> fields) =>
      api.patch('/cameras/$id', Keys.camel(fields));

  @override
  Future<Map<String, dynamic>?> cameraDirect(String id, String device,
          {Map<String, dynamic>? overlay, int? seq, bool take = false}) async =>
      _mapOrNull(Keys.snake(await api.post('/cameras/$id/direct', {
        'device': device,
        'overlay': ?overlay,
        'seq': ?seq,
        'take': take,
      })));

  @override
  Future<void> cameraRetry(String id) => api.post('/cameras/$id/retry');

  @override
  Future<Map<String, dynamic>?> cameraSelf(String id, String key, String device) async =>
      _mapOrNull(Keys.snake(await api.post('/cameras/$id/self', {'key': key, 'device': device})));

  @override
  Future<Map<String, dynamic>?> cameraReport(String token, String state, String key,
          {Map<String, dynamic>? camera}) async =>
      _mapOrNull(Keys.snake(await api.post('/public/cameras/report', {
        'token': token,
        'state': state,
        'key': key,
        'camera': ?camera,
      }, false)));

  @override
  Future<Map<String, dynamic>?> droneAddress(String id) async {
    final r = _map(await api.get('/cameras/$id/drone-address'));
    return _mapOrNull(r['address']);
  }

  @override
  Future<List<Map<String, dynamic>>> cameraDevices(String linkId) async => [
        for (final r in await api.get('/cameras/$linkId/devices') as List) Keys.snake(r),
      ];

  @override
  Future<Map<String, dynamic>?> cameraPairCode(String linkId) async =>
      _mapOrNull(Keys.snake(await api.post('/cameras/$linkId/pair-code')));

  @override
  Future<Map<String, dynamic>?> cameraDecide(String deviceId, bool allow) async =>
      _mapOrNull(Keys.snake(await api.post('/camera-devices/$deviceId/decide', {'allow': allow})));

  @override
  Future<void> cameraRemove(String deviceId) => api.post('/camera-devices/$deviceId/remove');

  @override
  Future<Map<String, dynamic>?> fanAct(String linkId, String action, {String? comment, String? message}) async =>
      _mapOrNull(Keys.snake(await api.post('/cameras/$linkId/facebook/fan-actions', {
        'action': action,
        'comment': ?comment,
        'message': ?message,
      })));

  @override
  Future<String?> fanLiveUrl(String linkId) async {
    final r = await api.getOrNull('/cameras/$linkId/facebook/live-url');
    final url = r is Map ? r['url'] : null;
    return url is String && url.startsWith('https://') ? url : null;
  }

  @override
  Future<bool> cameraStudio() async {
    final r = await api.get('/public/cameras/studio', auth: false);
    return r == true || (r is Map && (r['studio'] == true || r['on'] == true));
  }

  @override
  Future<bool> cameraWebsite() async {
    final r = await api.get('/public/cameras/studio', auth: false);
    return r is! Map || r['website'] != false;
  }
}
