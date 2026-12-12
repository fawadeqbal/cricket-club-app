import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show Uint8List, debugPrint, kIsWeb;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide Snapshot;
import 'package:uuid/uuid.dart';

import '../config/env.dart';
import '../models/models.dart';
import 'local_repository.dart';
import 'repository.dart';

/// Offline first: the club lives on the phone, and the server gets every
/// change in the background.
///
/// * [load] opens the phone's copy at once when there is one. Only a club
///   this phone has never opened needs the internet.
/// * Every save changes the phone's copy, goes into an outbox kept on the
///   phone, and returns. The outbox is sent in order, one write at a time,
///   and retried with growing pauses until the server has it.
/// * Every row has an id made on the phone and is sent with upsert, so a
///   write sent twice (a retry, a double tap) still makes one row.
/// * [refresh] fetches the server's copy and keeps this phone's changes that
///   the server doesn't have yet.
class SupabaseRepository extends Repository {
  final String clubId;
  final LocalRepository cache;
  final SupabaseClient db;
  static const _ns = '6f1d4f7c-3d0e-4f2a-9a52-2a7b0c1c9e11';

  /// Writes waiting for the server: {type, id, v (changes since queued), n (refusals)}.
  final List<Map<String, dynamic>> _outbox = [];

  /// Called when the outbox changes (queued, sent, or stuck).
  void Function()? onChange;

  bool _stalled = false;
  Future<bool>? _sending;
  Timer? _retry;
  int _retryStep = 0;
  static const _retryAfter = [2, 5, 15, 30, 60, 120];

  /// The balls the server already has, per match: for each innings, a hash
  /// of each ball as sent. A ball whose hash differs (undone and scored
  /// again) or that is past the end goes again.
  final Map<String, List<List<int>>> _sentBalls = {};

  /// Matches whose balls came from the server with gaps in their numbers
  /// (an older app lost balls scored while it was sending). See [_merge].
  final Set<String> _gaps = {};

  static List<List<int>> _ballHashes(MatchRecord m) => [
        for (final evs in m.innings) [for (final e in evs) jsonEncode(e.toJson()).hashCode],
      ];

  /// Rows changed on this phone since the running [refresh] started.
  final Set<String> _touched = {};

  SupabaseRepository(this.clubId, {SupabaseClient? client})
      : cache = LocalRepository(key: cacheKey(clubId)),
        db = client ?? Supabase.instance.client;

  static String cacheKey(String clubId) => 'cache.$clubId';

  /// Whether this phone has a copy of the club, so it can open offline.
  static Future<bool> hasCopy(String clubId) => LocalRepository.exists(cacheKey(clubId));

  @override
  String get label => 'Supabase';
  @override
  bool get isRemote => true;
  @override
  int get pending => _outbox.length;
  @override
  bool get behind => _stalled && _outbox.isNotEmpty;

  String get _outboxKey => 'outbox.$clubId';

  Future<void> _loadOutbox() async {
    final p = await SharedPreferences.getInstance();
    final raw = p.getString(_outboxKey);
    _outbox.clear();
    if (raw == null) return;
    try {
      for (final e in jsonDecode(raw) as List) {
        final m = Map<String, dynamic>.from(e as Map);
        _outbox.add({'type': m['type'], 'id': m['id'], 'v': m['v'] ?? 0, 'n': m['n'] ?? 0});
      }
    } catch (e) {
      debugPrint('outbox unreadable: $e');
    }
  }

  Future<void> _saveOutbox() async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_outboxKey, jsonEncode(_outbox));
  }

  // ------------------------------------------------------------------ load

  @override
  Future<Snapshot> load() async {
    await _loadOutbox();
    final saved = await cache.loadIfExists();
    if (saved != null) {
      _send();
      return saved;
    }
    // First time on this phone: the club has to come from the server.
    final snap = await _fetch().timeout(const Duration(seconds: 25));
    await cache.replace(snap);
    return snap;
  }

  /// The server's copy with this phone's unsent changes on top. Null when
  /// the server can't be reached.
  Future<Snapshot?> refresh() async {
    _touched.clear();
    await sync();
    try {
      final fresh = await _fetch().timeout(const Duration(seconds: 25));
      final heal = <String>[];
      final merged = _merge(fresh, heal: heal);
      await cache.replace(merged);
      // This phone has balls the server lost: send the match again, whole.
      for (final id in heal) {
        _queue('match', id);
      }
      return merged;
    } catch (e) {
      debugPrint('refresh: $e');
      return null;
    }
  }

  Snapshot _merge(Snapshot fresh, {List<String>? heal}) {
    final local = cache.current;
    if (local == null) return fresh;
    int balls(MatchRecord m) => m.innings.fold(0, (a, i) => a + i.length);
    // The server's copy has gaps and this phone's copy has more balls: this
    // phone scored it, and its copy is the whole one.
    for (final id in _gaps) {
      final mine = local.matches.where((m) => m.id == id).firstOrNull;
      final theirs = fresh.matches.where((m) => m.id == id).firstOrNull;
      if (mine == null || theirs == null || balls(mine) <= balls(theirs)) continue;
      heal?.add(id);
    }
    final keep = {
      for (final o in _outbox) '${o['type']}/${o['id']}',
      ..._touched,
      for (final id in heal ?? const <String>[]) 'match/$id',
    };
    if (keep.isEmpty) return fresh;
    bool k(String type, String id) => keep.contains('$type/$id');
    void over<T>(List<T> into, List<T> from, String type, String Function(T) id) {
      for (final x in from) {
        if (!k(type, id(x))) continue;
        final i = into.indexWhere((y) => id(y) == id(x));
        if (i >= 0) {
          into[i] = x;
        } else {
          into.add(x);
        }
      }
    }

    if (k('club', local.club.id)) fresh.club = local.club;
    over(fresh.members, local.members, 'member', (x) => x.id);
    over(fresh.entries, local.entries, 'entry', (x) => x.id);
    over(fresh.goals, local.goals, 'goal', (x) => x.id);
    over(fresh.matches, local.matches, 'match', (x) => x.id);
    over(fresh.tournaments, local.tournaments, 'tournament', (x) => x.id);
    over(fresh.teams, local.teams, 'team', (x) => x.id);
    over(fresh.players, local.players, 'player', (x) => x.id);
    fresh.matches.removeWhere((m) => k('match_delete', m.id));
    fresh.members.removeWhere((x) => k('member_delete', x.id));
    fresh.goals.removeWhere((x) => k('goal_delete', x.id));
    fresh.tournaments.removeWhere((x) => k('tournament_delete', x.id));
    fresh.teams.removeWhere((x) => k('team_delete', x.id));
    fresh.players.removeWhere((x) => k('player_delete', x.id));
    return fresh;
  }

  Future<Snapshot> _fetch() async {
    // All at once: one round trip of waiting instead of eight.
    final (club, members, tx, goals, matches, tours, teams, players) = await (
      db.from('clubs').select().eq('id', clubId).single(),
      db.from('club_members').select().eq('club_id', clubId).order('name'),
      db.from('transactions').select().eq('club_id', clubId).order('date', ascending: false),
      db.from('fund_goals').select().eq('club_id', clubId),
      db
          .from('matches')
          .select('*, ball_events(innings_no, seq, payload), availability(member_id, answer)')
          .eq('club_id', clubId)
          .order('starts_at', ascending: false),
      db.from('tournaments').select('*, tournament_teams(*), fixtures(*)').eq('club_id', clubId),
      db.from('teams').select().eq('club_id', clubId).order('created_at'),
      db.from('players').select().eq('club_id', clubId).order('created_at'),
    ).wait;

    final snap = Snapshot(
      teams: teams.map(Team.fromJson).toList(),
      players: players.map(ClubPlayer.fromJson).toList(),
      club: Club.fromJson(club),
      members: members.map(Member.fromJson).toList(),
      entries: tx.map(MoneyEntry.fromJson).toList(),
      goals: goals.map(FundGoal.fromJson).toList(),
      matches: matches.map((row) {
        final balls = List<Map<String, dynamic>>.from(row['ball_events'] as List? ?? [])
          ..sort((a, b) {
            final c = (a['innings_no'] as int).compareTo(b['innings_no'] as int);
            return c != 0 ? c : (a['seq'] as int).compareTo(b['seq'] as int);
          });
        final innings = <List<dynamic>>[];
        var gaps = false;
        for (final b in balls) {
          final n = b['innings_no'] as int;
          while (innings.length <= n) {
            innings.add([]);
          }
          if (b['seq'] != innings[n].length) gaps = true;
          innings[n].add(b['payload']);
        }
        if (gaps) _gaps.add(row['id'] as String);
        final avail = {
          for (final a in List<Map<String, dynamic>>.from(row['availability'] as List? ?? []))
            a['member_id'] as String: a['answer'] as String
        };
        return MatchRecord.fromJson({...row, 'innings': innings, 'availability': avail});
      }).toList(),
      tournaments: tours.map((row) {
        return Tournament.fromJson({
          ...row,
          'teams': row['tournament_teams'],
          'fixtures': (row['fixtures'] as List? ?? [])
              .map((f) => {
                    ...Map<String, dynamic>.from(f as Map),
                    'team_a': f['team_a'] ?? '',
                    'team_b': f['team_b'] ?? '',
                  })
              .toList(),
        });
      }).toList(),
    );
    // The server now has every ball it sent us. A match with gaps is sent
    // whole the next time it is saved, numbered again from 0.
    for (final m in snap.matches) {
      if (_gaps.contains(m.id)) {
        _sentBalls.remove(m.id);
      } else {
        _sentBalls[m.id] = _ballHashes(m);
      }
    }
    return snap;
  }

  // ----------------------------------------------------------------- outbox

  /// Puts a write in the outbox and starts sending. Returns at once.
  void _queue(String type, String id) {
    _touched.add('$type/$id');
    if (type.endsWith('_delete')) {
      final saved = type.substring(0, type.length - '_delete'.length);
      _outbox.removeWhere((o) => o['type'] == saved && o['id'] == id);
    }
    final o = _outbox.where((o) => o['type'] == type && o['id'] == id).firstOrNull;
    if (o != null) {
      // Already waiting (or being sent): send the newest version after.
      o['v'] = (o['v'] as int) + 1;
    } else {
      _outbox.add({'type': type, 'id': id, 'v': 0, 'n': 0});
    }
    _saveOutbox();
    onChange?.call();
    _send();
  }

  Future<bool> _send() {
    _retry?.cancel();
    return _sending ??= _drain();
  }

  Future<bool> _drain() async {
    try {
      // Let the rest of this burst of saves join the outbox first.
      await Future<void>.microtask(() {});
      while (true) {
        while (_outbox.isNotEmpty) {
          final snap = cache.current;
          if (snap == null) return false;
          final o = _outbox.first;
          // Players go in one request: the run of player writes at the front.
          final batch = o['type'] == 'player'
              ? _outbox.takeWhile((x) => x['type'] == 'player').toList()
              : [o];
          final versions = [for (final b in batch) b['v']];
          try {
            await _push(snap, batch).timeout(const Duration(seconds: 30));
            for (var i = 0; i < batch.length; i++) {
              // Changed again while sending: leave it for the next round.
              if (batch[i]['v'] == versions[i]) _outbox.remove(batch[i]);
            }
          } on StateError {
            // No longer on this phone (deleted): nothing to send.
            _outbox.removeWhere(batch.contains);
          } on PostgrestException catch (e) {
            if (_isRefusal(e)) {
              // The server says no to this row. Try a few more times (its
              // team may still be on the way), then drop it so it can't hold
              // up everything queued after it.
              o['n'] = (o['n'] as int) + 1;
              debugPrint('server refused ${o['type']} ${o['id']}: ${e.message}');
              if ((o['n'] as int) >= 6) {
                _outbox.removeWhere(batch.contains);
                continue;
              }
            }
            return _failed();
          } catch (e) {
            debugPrint('sync paused: $e');
            return _failed();
          }
        }
        _stalled = false;
        _retryStep = 0;
        await _saveOutbox();
        // Something new arrived while saving: go round again.
        if (_outbox.isEmpty) break;
      }
      onChange?.call();
      return true;
    } finally {
      _sending = null;
    }
  }

  /// A refusal by the database (rule, constraint, bad value), as opposed to
  /// an expired sign-in or a server that is down.
  bool _isRefusal(PostgrestException e) {
    final code = e.code ?? '';
    if (code.startsWith('PGRST3')) return false; // sign-in (JWT) problems
    final http = int.tryParse(code);
    if (http != null) return http < 500 && http != 401 && http != 408 && http != 429;
    if (code.startsWith('08') || code.startsWith('53') || code.startsWith('57')) return false;
    return code.isNotEmpty;
  }

  bool _failed() {
    _stalled = true;
    _saveOutbox();
    onChange?.call();
    final wait = _retryAfter[_retryStep.clamp(0, _retryAfter.length - 1)];
    _retryStep++;
    _retry?.cancel();
    _retry = Timer(Duration(seconds: wait), _send);
    return false;
  }

  Future<void> _push(Snapshot snap, List<Map<String, dynamic>> batch) async {
    final o = batch.first;
    final id = o['id'] as String;
    T one<T>(List<T> l, String Function(T) key) => l.firstWhere((x) => key(x) == id);
    switch (o['type']) {
      case 'club':
        await _pushClub(snap.club);
      case 'member':
        await _pushMember(one(snap.members, (x) => x.id));
      case 'entry':
        await _pushEntry(one(snap.entries, (x) => x.id));
      case 'goal':
        await _pushGoal(one(snap.goals, (x) => x.id));
      case 'match':
        final m = snap.matches.where((x) => x.id == id).firstOrNull;
        if (m != null) await _pushMatch(m);
      case 'match_delete':
        await db.from('matches').delete().eq('id', id);
        _sentBalls.remove(id);
      case final String t when t.endsWith('_delete'):
        final kind = DeleteKind.values.byName(t.substring(0, t.length - '_delete'.length));
        await db.from(kind.table).delete().eq('id', id);
      case 'tournament':
        await _pushTournament(one(snap.tournaments, (x) => x.id));
      case 'team':
        await _pushTeam(one(snap.teams, (x) => x.id));
      case 'player':
        final ids = {for (final b in batch) b['id']};
        final players = snap.players.where((p) => ids.contains(p.id)).toList();
        if (players.isNotEmpty) await _pushPlayers(players);
    }
  }

  // ------------------------------------------------- live stream destinations
  // Stream keys: readable only by the club's owner, admins and scorers (RLS).
  // Not part of the outbox: LiveSettings keeps its own pending flags.

  @override
  Future<List<Map<String, dynamic>>?> loadLiveDestinations() async {
    const base = 'id, name, kind, stream_key, fb_page_id, audience, fb_account_id, fb_account_name';
    Future<List<Map<String, dynamic>>> read(String cols) async {
      final rows = await db.from('live_destinations').select(cols).eq('club_id', clubId).order('created_at');
      return [for (final r in rows) Map<String, dynamic>.from(r)];
    }

    try {
      return await read('$base, followers, live_check, cap');
    } on PostgrestException catch (e) {
      // A database from before the go-live checks.
      if (e.code != '42703') rethrow;
      return await read(base);
    }
  }

  @override
  Future<Map<String, dynamic>?> fbCheckLive(String destinationId, {bool force = false}) async {
    final r = await db.rpc('fb_check_live', params: {'p_destination': destinationId, 'p_force': force});
    return r is Map ? Map<String, dynamic>.from(r) : null;
  }

  @override
  Future<void> fbCheckLives() async {
    try {
      await db.rpc('fb_check_lives', params: {'p_club': clubId});
    } on PostgrestException catch (e) {
      if (e.code != 'PGRST202') rethrow; // not on this database yet
    }
  }

  @override
  Future<String?> fbConnectStart() async =>
      await db.rpc('fb_connect_start', params: {'p_club_id': clubId, 'p_kind': 'all'}) as String?;

  @override
  String fbConnectUrl(String state) => '${Env.supabaseUrl}/functions/v1/fb-oauth?state=$state.x';

  @override
  String fbConnectElsewhereUrl(String state) => '${Env.supabaseUrl}/functions/v1/fb-oauth?state=$state.r';

  @override
  Future<Map<String, dynamic>?> fbConnectResult(String state) async {
    final r = await db.rpc('fb_connect_result', params: {'p_state': state});
    return r == null ? null : Map<String, dynamic>.from(r as Map);
  }

  @override
  Future<Map<String, dynamic>?> fbConnectOptions(String choice) async {
    final r = await db.rpc('fb_connect_options', params: {'p_choice': choice});
    return r == null ? null : Map<String, dynamic>.from(r as Map);
  }

  @override
  Future<Map<String, dynamic>?> fbConnectChoose(String choice, List<String> ids) async {
    final r = await db.rpc('fb_connect_choose', params: {'p_choice': choice, 'p_ids': ids});
    return r == null ? null : Map<String, dynamic>.from(r as Map);
  }

  @override
  Future<String?> fbStreamUrl(String destinationId, String title, String description) async {
    try {
      return await db.rpc('fb_stream_url', params: {
        'p_destination_id': destinationId,
        'p_title': title,
        'p_description': description,
      }) as String?;
    } on PostgrestException catch (e) {
      throw ServerMessage(e.message);
    }
  }

  @override
  Future<Map<String, dynamic>?> fbPhoneLive(String destinationId, String matchId, String title, String description) async {
    try {
      final r = await db.rpc('fb_phone_live', params: {
        'p_destination': destinationId,
        'p_match': matchId,
        'p_title': title,
        'p_description': description,
      });
      return r == null ? null : Map<String, dynamic>.from(r as Map);
    } on PostgrestException catch (e) {
      // A database from before phone lives were kept: a new video each time.
      if (e.code == 'PGRST202') return super.fbPhoneLive(destinationId, matchId, title, description);
      throw ServerMessage(e.message);
    }
  }

  @override
  Future<Map<String, dynamic>?> fbPhoneSeen(String liveId, {Map<String, dynamic>? overlay, bool away = false}) async {
    try {
      // p_away, true or false, also tells the server this app hands the
      // live to the relay when it goes quiet.
      final r = await db.rpc('fb_phone_seen', params: {'p_live': liveId, 'p_overlay': ?overlay, 'p_away': away});
      return r is Map ? Map<String, dynamic>.from(r) : null;
    } on PostgrestException catch (e) {
      if (e.code != 'PGRST202') rethrow;
    }
    // A server from before the score screen: it only takes the live.
    try {
      await db.rpc('fb_phone_seen', params: {'p_live': liveId});
    } on PostgrestException catch (e) {
      if (e.code != 'PGRST202') rethrow;
    }
    return null;
  }

  @override
  Future<Map<String, dynamic>?> fbPhoneMode(String liveId, String mode, {Map<String, dynamic>? overlay}) async {
    try {
      final r = await db.rpc('fb_phone_mode', params: {
        'p_live': liveId,
        'p_mode': mode,
        'p_overlay': ?overlay,
      });
      return r is Map ? Map<String, dynamic>.from(r) : null;
    } on PostgrestException catch (e) {
      if (e.code == 'PGRST202') return null;
      throw ServerMessage(e.message);
    }
  }

  @override
  Future<void> fbPhoneEnd(String liveId) async {
    try {
      await db.rpc('fb_phone_end', params: {'p_live': liveId});
    } on PostgrestException catch (e) {
      if (e.code != 'PGRST202') rethrow;
    }
  }

  @override
  Future<void> saveLiveDestination(Map<String, dynamic> row) =>
      db.from('live_destinations').upsert({...row, 'club_id': clubId});

  @override
  Future<void> deleteLiveDestination(String id) => db.from('live_destinations').delete().eq('id', id);

  static const _cameraCols =
      'id, token, match_id, destination_id, title, state, camera, camera_seen_at, relay, live_since, '
      'stop_requested, ended_at, created_at, overlay_seq, show_strip, show_popups, auto, end_at, fans, '
      'on_air_at, background, studio, note, director, director_name, director_seen_at, secure, approval, join_until, '
      'extra_destinations, lives, post, drone_show, drone_until, drone_cut_at, '
      'poll:overlay->poll, dest:live_destinations(kind, name)';

  @override
  bool get supportsCameraLinks => true;

  @override
  Future<Map<String, dynamic>?> createCameraLink(Map<String, dynamic> row) async =>
      await db.from('live_cameras').insert({...row, 'club_id': clubId}).select(_cameraCols).single();

  @override
  Future<List<Map<String, dynamic>>> cameraLinksForMatch(String matchId) async {
    final rows = await db
        .from('live_cameras')
        .select('id, destination_id, extra_destinations, lives, title, created_at, ended_at, live_since, on_air_at, '
            'fans, dest:live_destinations(kind, name)')
        .eq('club_id', clubId)
        .eq('match_id', matchId)
        .order('created_at');
    return [for (final r in rows) Map<String, dynamic>.from(r)];
  }

  @override
  Future<void> cameraRetry(String id) => db.rpc('camera_retry', params: {'p_camera': id});

  @override
  Future<Map<String, dynamic>?> droneAddress(String id) async {
    final r = await db.rpc('drone_address', params: {'p_camera': id});
    return r is Map ? Map<String, dynamic>.from(r) : null;
  }

  @override
  Future<Map<String, dynamic>?> loadCameraLink(String matchId) async => await db
      .from('live_cameras')
      .select(_cameraCols)
      .eq('club_id', clubId)
      .eq('match_id', matchId)
      .eq('stop_requested', false)
      .neq('state', 'ended')
      .gte('created_at', DateTime.now().toUtc().subtract(const Duration(days: 1)).toIso8601String())
      .order('created_at', ascending: false)
      .limit(1)
      .maybeSingle();

  @override
  Future<Map<String, dynamic>?> cameraLinkStatus(String id) async =>
      await db.from('live_cameras').select(_cameraCols).eq('id', id).maybeSingle();

  @override
  Future<void> updateCameraLink(String id, Map<String, dynamic> fields) =>
      db.from('live_cameras').update(fields).eq('id', id);

  @override
  Future<Map<String, dynamic>?> cameraDirect(String id, String device,
      {Map<String, dynamic>? overlay, int? seq, bool take = false}) async {
    final r = await db.rpc('camera_direct', params: {
      'p_id': id,
      'p_device': device,
      'p_overlay': overlay,
      'p_seq': seq,
      'p_take': take,
    });
    return r is Map ? Map<String, dynamic>.from(r) : null;
  }

  @override
  Future<List<Map<String, dynamic>>> cameraDevices(String linkId) async => List<Map<String, dynamic>>.from(await db
      .from('camera_devices')
      .select('id, name, code, via, status, decided_name, created_at, last_seen_at')
      .eq('link_id', linkId)
      .order('created_at', ascending: false)
      .limit(20));

  @override
  Future<Map<String, dynamic>?> cameraPairCode(String linkId) async {
    final r = await db.rpc('camera_pair_code', params: {'p_id': linkId});
    return r is Map ? Map<String, dynamic>.from(r) : null;
  }

  @override
  Future<Map<String, dynamic>?> cameraDecide(String deviceId, bool allow) async {
    final r = await db.rpc('camera_decide', params: {'p_device': deviceId, 'p_allow': allow});
    return r is Map ? Map<String, dynamic>.from(r) : null;
  }

  @override
  Future<void> cameraRemove(String deviceId) => db.rpc('camera_remove', params: {'p_device': deviceId});

  @override
  Future<Map<String, dynamic>?> fanAct(String linkId, String action, {String? comment, String? message}) async {
    final r = await db.rpc('fan_act', params: {
      'p_camera': linkId,
      'p_action': action,
      'p_comment': comment,
      'p_message': message,
    });
    return r is Map ? Map<String, dynamic>.from(r) : null;
  }

  @override
  Future<String?> fanLiveUrl(String linkId) async {
    final r = await db.rpc('fan_live_url', params: {'p_camera': linkId});
    return r is String && r.startsWith('https://') ? r : null;
  }

  @override
  Future<bool> cameraStudio() async => await db.rpc('camera_studio') == true;

  static const _clubLiveCols = 'destination_id, auto_start, show_strip, show_popups, end_after_result, '
      'camera_token, camera, camera_seen_at, extra_destinations, website_only';

  @override
  Future<Map<String, dynamic>?> loadClubLive() async =>
      await db.from('club_live').select(_clubLiveCols).eq('club_id', clubId).maybeSingle();

  // ------------------------------------------------------------ plans

  @override
  Future<Map<String, PlanLimits>?> loadPlans() async {
    final rows = await db.from('plans').select();
    return {for (final r in rows) '${r['id']}': PlanLimits.fromJson(r)};
  }

  @override
  Future<PayInfo?> loadPayInfo() async {
    final r = await db.from('app_settings').select('pay_methods, pay_note, pay_whatsapp').eq('id', 1).maybeSingle();
    return r == null ? null : PayInfo.fromJson(r);
  }

  @override
  Future<List<PaymentRequest>> loadPayments() async {
    Future<List<Map<String, dynamic>>> load(String cols) => db
        .from('payment_requests')
        .select(cols)
        .eq('club_id', clubId)
        .order('created_at', ascending: false)
        .limit(20);
    const base = 'id, period, status, amount_pkr, method, payer_name, reject_reason, created_at, pro_until';
    List<Map<String, dynamic>> rows;
    try {
      rows = await load('$base, list_price_pkr, discount_pkr, code');
    } on PostgrestException {
      // A database without promo codes yet (the app can ship first).
      rows = await load(base);
    }
    return rows.map(PaymentRequest.fromJson).toList();
  }

  @override
  Future<Club?> reloadClub() async {
    final row = await db.from('clubs').select().eq('id', clubId).single();
    final fresh = Club.fromJson(row);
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
  Future<Club?> startTrial(int days) async {
    await db.rpc('start_trial', params: {'p_club': clubId});
    return reloadClub();
  }

  @override
  Future<String?> uploadLogo(String path, List<int> bytes) async {
    final full = '$clubId/$path';
    final png = bytes.length > 4 && bytes[0] == 0x89 && bytes[1] == 0x50;
    await db.storage.from('logos').uploadBinary(
          full,
          Uint8List.fromList(bytes),
          fileOptions: FileOptions(upsert: true, contentType: png ? 'image/png' : 'image/jpeg'),
        );
    return db.storage.from('logos').getPublicUrl(full);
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
    final path = '$clubId/${const Uuid().v4()}.${ext.isEmpty ? 'jpg' : ext}';
    await db.storage.from('payment-receipts').uploadBinary(
          path,
          Uint8List.fromList(receipt),
          fileOptions: FileOptions(contentType: ext == 'png' ? 'image/png' : 'image/jpeg'),
        );
    await db.rpc('submit_payment', params: {
      'p_club': clubId,
      'p_period': period,
      'p_method': method,
      'p_payer_name': payerName,
      'p_payer_number': payerNumber,
      'p_receipt_path': path,
      if (code.trim().isNotEmpty) 'p_code': code.trim(),
    });
  }

  @override
  Future<ProQuote> quotePro(String period, String code, PlanLimits pro) async {
    final Object? r;
    try {
      r = await db.rpc('quote_pro', params: {'p_club': clubId, 'p_period': period, 'p_code': code.trim()});
    } on PostgrestException catch (e) {
      // A database without promo codes yet: the plan price, no codes.
      if (e.code != 'PGRST202') rethrow;
      if (code.trim().isNotEmpty) throw const CodeError('Codes are not available yet.');
      return ProQuote(period: period, list: period == 'year' ? pro.priceYear : pro.priceMonth);
    }
    final j = Map<String, dynamic>.from(r as Map);
    // A code that can't be used comes back as a message (the server counts
    // wrong codes, so it doesn't raise).
    if (j['error'] != null) throw CodeError('${j['error']}');
    return ProQuote.fromJson(j);
  }

  @override
  Future<Club?> redeemPromoDays(String code) async {
    await db.rpc('redeem_promo_days', params: {'p_club': clubId, 'p_code': code.trim()});
    return reloadClub();
  }

  @override
  Future<List<BillingEvent>> loadBillingHistory() async {
    final rows = await db.rpc('club_billing_history', params: {'p_club': clubId}) as List;
    return [for (final r in rows) BillingEvent.fromJson(Map<String, dynamic>.from(r as Map))];
  }

  @override
  Future<SignupCode> setClubReferrer(String code) async {
    final r = Map<String, dynamic>.from(
        await db.rpc('set_club_referrer', params: {'p_club': clubId, 'p_code': code.trim()}) as Map);
    if (r['error'] != null) throw CodeError('${r['error']}');
    return SignupCode.fromJson(r);
  }

  @override
  Future<ReferralInfo?> loadReferrals() async {
    final r = await db.rpc('club_referrals', params: {'p_club': clubId});
    return r == null ? null : ReferralInfo.fromJson(Map<String, dynamic>.from(r as Map));
  }

  @override
  Future<Map<String, dynamic>?> saveClubLive(Map<String, dynamic> fields) async => await db
      .from('club_live')
      .upsert({...fields, 'club_id': clubId})
      .select(_clubLiveCols)
      .single();

  @override
  Future<void> saveClub(Club c) async {
    await cache.saveClub(c);
    _queue('club', c.id);
  }

  Future<void> _pushClub(Club c) async {
    try {
      await db.from('clubs').update({'name': c.name, 'city': c.city, ...c.feesJson()}).eq('id', c.id);
    } on PostgrestException catch (e) {
      // A server without the fee columns yet (member_fees migration).
      if (e.code != 'PGRST204') rethrow;
      await db.from('clubs').update({'name': c.name, 'city': c.city}).eq('id', c.id);
    }
  }

  @override
  Future<void> saveMember(Member m) async {
    await cache.saveMember(m);
    _queue('member', m.id);
  }

  Future<void> _pushMember(Member m) async {
    final row = {...m.toJson(), 'club_id': clubId};
    try {
      await db.from('club_members').upsert(row);
    } on PostgrestException catch (e) {
      // A server without the fee columns yet (member_fees migration): save
      // the rest of the member rather than nothing.
      if (e.code != 'PGRST204') rethrow;
      await db.from('club_members').upsert(row..removeWhere((k, _) => Member.feeColumns.contains(k)));
    }
  }

  @override
  Future<void> saveEntry(MoneyEntry e) async {
    await cache.saveEntry(e);
    _queue('entry', e.id);
  }

  Future<void> _pushEntry(MoneyEntry e) =>
      db.from('transactions').upsert({...e.toJson(), 'club_id': clubId});

  @override
  Future<void> saveGoal(FundGoal g) async {
    await cache.saveGoal(g);
    _queue('goal', g.id);
  }

  Future<void> _pushGoal(FundGoal g) =>
      db.from('fund_goals').upsert({...g.toJson(), 'club_id': clubId});

  /// Columns from the custom tournaments migration (a typed-in result,
  /// match details, a tournament built as it goes, named rounds, matches
  /// with no date). A server that doesn't have them yet still gets the
  /// rest of the row rather than nothing.
  static const laterColumns = {'manual_score', 'details', 'open', 'round', 'no_date', 'fan_notes'};

  Future<void> _upsert(String table, Object rows) async {
    try {
      await db.from(table).upsert(rows);
    } on PostgrestException catch (e) {
      if (e.code != 'PGRST204') rethrow;
      Map<String, dynamic> strip(Object? r) => Map<String, dynamic>.from(r as Map)..removeWhere((k, _) => laterColumns.contains(k));
      await db.from(table).upsert(rows is List ? [for (final r in rows) strip(r)] : strip(rows));
    }
  }

  @override
  Future<void> saveMatch(MatchRecord m) async {
    await cache.saveMatch(m);
    _queue('match', m.id);
  }

  String _ballId(String matchId, int inn, int seq) =>
      const Uuid().v5(_ns, '$matchId/$inn/$seq');

  /// Sends the match row and the balls the server doesn't have yet, or has
  /// a different version of. Ball ids come from the match, the innings and
  /// the ball number, so sending a ball twice keeps one row.
  ///
  /// The scorer keeps scoring while this runs, so everything sent is read
  /// before the first wait: balls added meanwhile go with the next send.
  Future<void> _pushMatch(MatchRecord m) async {
    final sent = _sentBalls[m.id];
    final now = _ballHashes(m);
    final row = m.toJson()
      ..remove('innings')
      ..remove('availability')
      ..['club_id'] = clubId;
    final rows = <Map<String, dynamic>>[];
    final trims = <Future<void>>[];
    for (var n = 0; n < m.innings.length; n++) {
      final evs = m.innings[n];
      final had = sent == null || n >= sent.length ? null : sent[n];
      // Undo: drop any balls past the end of the log.
      if (had == null || evs.length < had.length) {
        trims.add(db
            .from('ball_events')
            .delete()
            .eq('match_id', m.id)
            .eq('innings_no', n)
            .gte('seq', evs.length));
      }
      for (var s = 0; s < evs.length; s++) {
        if (had != null && s < had.length && had[s] == now[n][s]) continue;
        rows.add({
          'id': _ballId(m.id, n, s),
          'match_id': m.id,
          'innings_no': n,
          'seq': s,
          'payload': evs[s].toJson(),
        });
      }
    }
    if (sent == null || sent.length > m.innings.length) {
      trims.add(db.from('ball_events').delete().eq('match_id', m.id).gte('innings_no', m.innings.length));
    }
    final avail = m.availability.isEmpty
        ? null
        : db.from('availability').upsert([
            for (final e in m.availability.entries)
              {'match_id': m.id, 'member_id': e.key, 'answer': e.value}
          ]);
    if (sent == null) {
      // The server may not have this match yet: the row first, then balls.
      await _upsert('matches', row);
      await Future.wait(trims);
      await Future.wait([
        if (rows.isNotEmpty) db.from('ball_events').upsert(rows),
        ?avail,
      ]);
    } else {
      await Future.wait([
        _upsert('matches', row),
        ...trims,
        ?avail,
      ]);
      if (rows.isNotEmpty) await db.from('ball_events').upsert(rows);
    }
    _sentBalls[m.id] = now;
    _gaps.remove(m.id);
  }

  @override
  Future<void> deleteMatch(String id) async {
    await cache.deleteMatch(id);
    _queue('match_delete', id);
  }

  @override
  Future<void> deleteRow(DeleteKind kind, String id) async {
    await cache.deleteRow(kind, id);
    _queue('${kind.name}_delete', id);
  }

  @override
  Future<void> saveTournament(Tournament t) async {
    await cache.saveTournament(t);
    _queue('tournament', t.id);
  }

  Future<void> _pushTournament(Tournament t) async {
    final row = t.toJson()
      ..remove('teams')
      ..remove('fixtures')
      ..['club_id'] = clubId;
    await _upsert('tournaments', row);
    // Matches the organiser deleted from the schedule go from the server too.
    final keep = [for (final f in t.fixtures) f.id];
    final gone = db.from('fixtures').delete().eq('tournament_id', t.id);
    await (keep.isEmpty ? gone : gone.not('id', 'in', '(${keep.join(',')})'));
    // Teams first: fixtures point at them.
    if (t.teams.isNotEmpty) {
      await db.from('tournament_teams').upsert([for (final tm in t.teams) {...tm.toJson(), 'tournament_id': t.id}]);
    }
    if (t.fixtures.isNotEmpty) {
      await _upsert('fixtures', [
        for (final f in t.fixtures)
          {
            ...f.toJson(),
            'tournament_id': t.id,
            'team_a': f.teamA.isEmpty ? null : f.teamA,
            'team_b': f.teamB.isEmpty ? null : f.teamB,
          }
      ]);
    }
    // Teams the organiser took out (only ever ones with no matches).
    final teamIds = [for (final tm in t.teams) tm.id];
    final out = db.from('tournament_teams').delete().eq('tournament_id', t.id);
    await (teamIds.isEmpty ? out : out.not('id', 'in', '(${teamIds.join(',')})'));
  }

  @override
  Future<void> saveTeam(Team t) async {
    await cache.saveTeam(t);
    _queue('team', t.id);
  }

  Future<void> _pushTeam(Team t) => db.from('teams').upsert({...t.toJson(), 'club_id': clubId});

  @override
  Future<void> savePlayers(List<ClubPlayer> players) async {
    if (players.isEmpty) return;
    await cache.savePlayers(players);
    for (final pl in players) {
      _queue('player', pl.id);
    }
  }

  Future<void> _pushPlayers(List<ClubPlayer> players) => db.from('players').upsert([
        for (final pl in players) {...pl.toJson(), 'club_id': clubId, 'team_id': pl.teamId.isEmpty ? null : pl.teamId}
      ]);

  /// Sends the outbox now. True when the server has everything.
  @override
  Future<bool> sync() async {
    if (_outbox.isEmpty) return true;
    return _send();
  }

  /// Stops retrying (the club was closed or the person signed out).
  @override
  void close() {
    _retry?.cancel();
    onChange = null;
  }
}

/// Sign-in and club membership calls.
class SupabaseAuth {
  static SupabaseClient get _db => Supabase.instance.client;

  static User? get user => _db.auth.currentUser;

  /// Emails a sign-in code. On the web the email's link (if the template
  /// still has one) returns to this page, which then signs in by itself.
  static Future<void> sendCode(String email) async {
    if (isReviewer(email)) return;
    await _db.auth.signInWithOtp(
      email: email.trim(),
      shouldCreateUser: true,
      emailRedirectTo: kIsWeb ? '${Uri.base.origin}${Uri.base.path}' : null,
    );
  }

  static Future<void> verify(String email, String code) async {
    if (isReviewer(email)) {
      await _db.auth.signInWithPassword(email: email.trim(), password: code.trim());
      return;
    }
    await _db.auth.verifyOTP(email: email.trim(), token: code.trim(), type: OtpType.email);
  }

  /// Google Play's reviewers can't read emailed codes, so this one demo
  /// account skips the email: its six-digit password goes in the code boxes.
  /// The account is made by hand in Supabase (Authentication > Add user) and
  /// only belongs to a demo club. Build with REVIEW_EMAIL= to turn it off.
  static const reviewEmail =
      String.fromEnvironment('REVIEW_EMAIL', defaultValue: 'play-review@cricket.fawadiqbal.dev');

  static bool isReviewer(String email) =>
      reviewEmail.isNotEmpty && email.trim().toLowerCase() == reviewEmail.toLowerCase();

  static Future<void> signOut() => _db.auth.signOut();

  /// Deletes the signed-in account on the server, and every club where this
  /// person is the only owner (see the delete_account migration).
  static Future<void> deleteAccount() => _db.rpc('delete_my_account');

  /// Clubs the signed-in person belongs to: (clubId, clubName, role).
  static Future<List<(String, String, String)>> myClubs() async {
    final rows = await _db
        .from('club_members')
        .select('club_id, role, clubs(name)')
        .eq('profile_id', user!.id)
        .eq('status', 'active');
    return [
      for (final r in rows)
        (r['club_id'] as String, (r['clubs'] as Map?)?['name'] as String? ?? '', r['role'] as String)
    ];
  }

  static Future<String> createClub(String name, String city, String ownerName) async {
    final id = await _db.rpc('create_club',
        params: {'p_name': name, 'p_city': city, 'p_owner_name': ownerName});
    return id as String;
  }

  /// What a code typed while making a club is (see [SignupCode]). Throws
  /// [CodeError] with a message to show when it is no code at all.
  static Future<SignupCode> checkSignupCode(String code) async {
    final r = Map<String, dynamic>.from(await _db.rpc('check_signup_code', params: {'p_code': code.trim()}) as Map);
    if (r['error'] != null) throw CodeError('${r['error']}');
    return SignupCode.fromJson(r);
  }

  static Future<String> joinClub(String code, String name, String phone) async {
    final id = await _db.rpc('join_club',
        params: {'p_code': code, 'p_name': name, 'p_phone': phone});
    return id as String;
  }

  static Future<String?> inviteCode(String clubId) async {
    final r = await _db.from('clubs').select('invite_code').eq('id', clubId).maybeSingle();
    return r?['invite_code'] as String?;
  }
}
