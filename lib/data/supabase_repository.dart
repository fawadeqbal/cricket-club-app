import 'package:flutter/foundation.dart' show kIsWeb;
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide Snapshot;
import 'package:uuid/uuid.dart';

import '../config/env.dart';
import '../models/models.dart';
import 'local_repository.dart';
import 'repository.dart';

/// Writes through to Supabase and keeps a local copy so the app keeps
/// working offline. Failed writes go to an outbox and are retried by [sync].
class SupabaseRepository extends Repository {
  final String clubId;
  final LocalRepository cache;
  final SupabaseClient db;
  final List<Map<String, String>> _outbox = [];
  static const _ns = '6f1d4f7c-3d0e-4f2a-9a52-2a7b0c1c9e11';

  SupabaseRepository(this.clubId)
      : cache = LocalRepository(key: 'cache.$clubId'),
        db = Supabase.instance.client;

  @override
  String get label => 'Supabase';
  @override
  bool get isRemote => true;
  @override
  int get pending => _outbox.length;

  String get _outboxKey => 'outbox.$clubId';

  Future<void> _loadOutbox() async {
    final p = await SharedPreferences.getInstance();
    final raw = p.getString(_outboxKey);
    _outbox
      ..clear()
      ..addAll(raw == null
          ? []
          : (jsonDecode(raw) as List).map((e) => Map<String, String>.from(e as Map)));
  }

  Future<void> _saveOutbox() async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_outboxKey, jsonEncode(_outbox));
  }

  Future<void> _queue(String type, String id) async {
    if (!_outbox.any((o) => o['type'] == type && o['id'] == id)) {
      _outbox.add({'type': type, 'id': id});
      await _saveOutbox();
    }
  }

  // ------------------------------------------------------------------ load

  @override
  Future<Snapshot> load() async {
    await _loadOutbox();
    try {
      await sync();
      final snap = await _fetch();
      await cache.replace(snap);
      return snap;
    } catch (_) {
      // Offline: use the copy on the phone.
      return cache.load();
    }
  }

  Future<Snapshot> _fetch() async {
    final club = await db.from('clubs').select().eq('id', clubId).single();
    final members = await db.from('club_members').select().eq('club_id', clubId).order('name');
    final tx = await db
        .from('transactions')
        .select()
        .eq('club_id', clubId)
        .order('date', ascending: false);
    final goals = await db.from('fund_goals').select().eq('club_id', clubId);
    final matches = await db
        .from('matches')
        .select('*, ball_events(innings_no, seq, payload), availability(member_id, answer)')
        .eq('club_id', clubId)
        .order('starts_at', ascending: false);
    final tours = await db
        .from('tournaments')
        .select('*, tournament_teams(*), fixtures(*)')
        .eq('club_id', clubId);
    final teams = await db.from('teams').select().eq('club_id', clubId).order('created_at');
    final players = await db.from('players').select().eq('club_id', clubId).order('created_at');

    return Snapshot(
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
        for (final b in balls) {
          final n = b['innings_no'] as int;
          while (innings.length <= n) {
            innings.add([]);
          }
          innings[n].add(b['payload']);
        }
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
  }

  // ----------------------------------------------------------------- writes

  Future<void> _write(String type, String id, Future<void> Function() op) async {
    try {
      await op();
    } catch (_) {
      await _queue(type, id);
    }
  }

  // ------------------------------------------------- live stream destinations
  // Stream keys: readable only by the club's owner, admins and scorers (RLS).
  // Not part of the outbox: LiveSettings keeps its own pending flags.

  @override
  Future<List<Map<String, dynamic>>?> loadLiveDestinations() async {
    final rows = await db
        .from('live_destinations')
        .select('id, name, kind, stream_key, fb_page_id, audience')
        .eq('club_id', clubId)
        .order('created_at');
    return [for (final r in rows) Map<String, dynamic>.from(r)];
  }

  @override
  Future<String?> fbConnectStart({bool profile = false}) async => await db.rpc('fb_connect_start',
      params: {'p_club_id': clubId, if (profile) 'p_kind': 'profile'}) as String?;

  @override
  String fbConnectUrl(String state, {bool profile = false}) =>
      '${Env.supabaseUrl}/functions/v1/fb-oauth?state=$state${profile ? '&for=profile' : ''}';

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
  Future<void> saveLiveDestination(Map<String, dynamic> row) =>
      db.from('live_destinations').upsert({...row, 'club_id': clubId});

  @override
  Future<void> deleteLiveDestination(String id) => db.from('live_destinations').delete().eq('id', id);

  static const _cameraCols =
      'id, token, match_id, destination_id, title, state, camera, camera_seen_at, relay, live_since, '
      'stop_requested, ended_at, created_at, overlay_seq, show_strip, show_popups, auto, end_at, fans, '
      'poll:overlay->poll';

  @override
  bool get supportsCameraLinks => true;

  @override
  Future<Map<String, dynamic>?> createCameraLink(Map<String, dynamic> row) async =>
      await db.from('live_cameras').insert({...row, 'club_id': clubId}).select(_cameraCols).single();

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

  static const _clubLiveCols = 'destination_id, auto_start, show_strip, show_popups, end_after_result, '
      'camera_token, camera, camera_seen_at';

  @override
  Future<Map<String, dynamic>?> loadClubLive() async =>
      await db.from('club_live').select(_clubLiveCols).eq('club_id', clubId).maybeSingle();

  @override
  Future<Map<String, dynamic>?> saveClubLive(Map<String, dynamic> fields) async => await db
      .from('club_live')
      .upsert({...fields, 'club_id': clubId})
      .select(_clubLiveCols)
      .single();

  @override
  Future<void> saveClub(Club c) async {
    await cache.saveClub(c);
    await _write('club', c.id, () => _pushClub(c));
  }

  Future<void> _pushClub(Club c) =>
      db.from('clubs').update({'name': c.name, 'city': c.city}).eq('id', c.id);

  @override
  Future<void> saveMember(Member m) async {
    await cache.saveMember(m);
    await _write('member', m.id, () => _pushMember(m));
  }

  Future<void> _pushMember(Member m) =>
      db.from('club_members').upsert({...m.toJson(), 'club_id': clubId});

  @override
  Future<void> saveEntry(MoneyEntry e) async {
    await cache.saveEntry(e);
    await _write('entry', e.id, () => _pushEntry(e));
  }

  Future<void> _pushEntry(MoneyEntry e) =>
      db.from('transactions').upsert({...e.toJson(), 'club_id': clubId});

  @override
  Future<void> saveGoal(FundGoal g) async {
    await cache.saveGoal(g);
    await _write('goal', g.id, () => _pushGoal(g));
  }

  Future<void> _pushGoal(FundGoal g) =>
      db.from('fund_goals').upsert({...g.toJson(), 'club_id': clubId});

  @override
  Future<void> saveMatch(MatchRecord m) async {
    await cache.saveMatch(m);
    await _write('match', m.id, () => _pushMatch(m, tailOnly: true));
  }

  String _ballId(String matchId, int inn, int seq) =>
      const Uuid().v5(_ns, '$matchId/$inn/$seq');

  Future<void> _pushMatch(MatchRecord m, {bool tailOnly = false}) async {
    final row = m.toJson()
      ..remove('innings')
      ..remove('availability')
      ..['club_id'] = clubId;
    await db.from('matches').upsert(row);
    for (var n = 0; n < m.innings.length; n++) {
      final evs = m.innings[n];
      // Undo: drop any balls past the end of the log.
      await db
          .from('ball_events')
          .delete()
          .eq('match_id', m.id)
          .eq('innings_no', n)
          .gte('seq', evs.length);
      final from = tailOnly ? (evs.length - 3).clamp(0, evs.length) : 0;
      final rows = [
        for (var s = from; s < evs.length; s++)
          {
            'id': _ballId(m.id, n, s),
            'match_id': m.id,
            'innings_no': n,
            'seq': s,
            'payload': evs[s].toJson(),
          }
      ];
      if (rows.isNotEmpty) await db.from('ball_events').upsert(rows);
    }
    if (m.availability.isNotEmpty) {
      await db.from('availability').upsert([
        for (final e in m.availability.entries)
          {'match_id': m.id, 'member_id': e.key, 'answer': e.value}
      ]);
    }
  }

  @override
  Future<void> deleteMatch(String id) async {
    await cache.deleteMatch(id);
    await _write('match_delete', id, () => db.from('matches').delete().eq('id', id));
  }

  @override
  Future<void> saveTournament(Tournament t) async {
    await cache.saveTournament(t);
    await _write('tournament', t.id, () => _pushTournament(t));
  }

  Future<void> _pushTournament(Tournament t) async {
    final row = t.toJson()
      ..remove('teams')
      ..remove('fixtures')
      ..['club_id'] = clubId;
    await db.from('tournaments').upsert(row);
    if (t.teams.isNotEmpty) {
      await db.from('tournament_teams').upsert(
          [for (final tm in t.teams) {...tm.toJson(), 'tournament_id': t.id}]);
    }
    if (t.fixtures.isNotEmpty) {
      await db.from('fixtures').upsert([
        for (final f in t.fixtures)
          {
            ...f.toJson(),
            'tournament_id': t.id,
            'team_a': f.teamA.isEmpty ? null : f.teamA,
            'team_b': f.teamB.isEmpty ? null : f.teamB,
          }
      ]);
    }
  }

  @override
  Future<void> saveTeam(Team t) async {
    await cache.saveTeam(t);
    await _write('team', t.id, () => _pushTeam(t));
  }

  Future<void> _pushTeam(Team t) => db.from('teams').upsert({...t.toJson(), 'club_id': clubId});

  @override
  Future<void> savePlayers(List<ClubPlayer> players) async {
    if (players.isEmpty) return;
    await cache.savePlayers(players);
    try {
      await _pushPlayers(players);
    } catch (_) {
      for (final pl in players) {
        await _queue('player', pl.id);
      }
    }
  }

  Future<void> _pushPlayers(List<ClubPlayer> players) => db.from('players').upsert([
        for (final pl in players) {...pl.toJson(), 'club_id': clubId, 'team_id': pl.teamId.isEmpty ? null : pl.teamId}
      ]);

  @override
  Future<bool> sync() async {
    if (_outbox.isEmpty) return true;
    final snap = await cache.load();
    for (final o in List.of(_outbox)) {
      final id = o['id']!;
      try {
        switch (o['type']) {
          case 'club':
            await _pushClub(snap.club);
          case 'member':
            await _pushMember(snap.members.firstWhere((x) => x.id == id));
          case 'entry':
            await _pushEntry(snap.entries.firstWhere((x) => x.id == id));
          case 'goal':
            await _pushGoal(snap.goals.firstWhere((x) => x.id == id));
          case 'match':
            final m = snap.matches.where((x) => x.id == id);
            if (m.isNotEmpty) await _pushMatch(m.first);
          case 'match_delete':
            await db.from('matches').delete().eq('id', id);
          case 'tournament':
            await _pushTournament(snap.tournaments.firstWhere((x) => x.id == id));
          case 'team':
            await _pushTeam(snap.teams.firstWhere((x) => x.id == id));
          case 'player':
            await _pushPlayers([snap.players.firstWhere((x) => x.id == id)]);
        }
        _outbox.remove(o);
      } on StateError {
        _outbox.remove(o); // item no longer exists locally
      } catch (_) {
        await _saveOutbox();
        return false;
      }
    }
    await _saveOutbox();
    return true;
  }
}

/// Sign-in and club membership calls.
class SupabaseAuth {
  static SupabaseClient get _db => Supabase.instance.client;

  static User? get user => _db.auth.currentUser;

  /// Emails a sign-in code. On the web the email's link (if the template
  /// still has one) returns to this page, which then signs in by itself.
  static Future<void> sendCode(String email) => _db.auth.signInWithOtp(
        email: email.trim(),
        shouldCreateUser: true,
        emailRedirectTo: kIsWeb ? '${Uri.base.origin}${Uri.base.path}' : null,
      );

  static Future<void> verify(String email, String code) =>
      _db.auth.verifyOTP(email: email.trim(), token: code.trim(), type: OtpType.email);

  static Future<void> signOut() => _db.auth.signOut();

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
