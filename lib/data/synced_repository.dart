import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint, protected;
import 'package:shared_preferences/shared_preferences.dart';

import '../models/models.dart';
import 'local_repository.dart';
import 'repository.dart';

/// Offline first: the club lives on the phone, and the server gets every
/// change in the background. Shared by both servers the app can talk to
/// ([SupabaseRepository] and [ApiRepository]); each one only says how to
/// read the club ([fetchRemote]) and how to send one write ([pushBatch]).
///
/// * [load] opens the phone's copy at once when there is one. Only a club
///   this phone has never opened needs the internet.
/// * Every save changes the phone's copy, goes into an outbox kept on the
///   phone, and returns. The outbox is sent in order, one write at a time,
///   and retried with growing pauses until the server has it.
/// * Every row has an id made on the phone and is sent as an upsert, so a
///   write sent twice (a retry, a double tap) still makes one row.
/// * [refresh] fetches the server's copy and keeps this phone's changes that
///   the server doesn't have yet.
abstract class SyncedRepository extends Repository {
  final String clubId;
  final LocalRepository cache;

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
  @protected
  final Map<String, List<List<int>>> sentBalls = {};

  /// Matches whose balls came from the server with gaps in their numbers
  /// (an older app lost balls scored while it was sending). See [_merge].
  @protected
  final Set<String> gaps = {};

  @protected
  static List<List<int>> ballHashes(MatchRecord m) => [
        for (final evs in m.innings) [for (final e in evs) jsonEncode(e.toJson()).hashCode],
      ];

  /// Rows changed on this phone since the running [refresh] started.
  final Set<String> _touched = {};

  SyncedRepository(this.clubId) : cache = LocalRepository(key: cacheKey(clubId));

  static String cacheKey(String clubId) => 'cache.$clubId';

  /// Whether this phone has a copy of the club, so it can open offline.
  static Future<bool> hasCopy(String clubId) => LocalRepository.exists(cacheKey(clubId));

  @override
  bool get isRemote => true;
  @override
  int get pending => _outbox.length;
  @override
  bool get behind => _stalled && _outbox.isNotEmpty;

  // ------------------------------------------------- what each server does

  /// The club as the server has it now. Throws when it can't be reached.
  @protected
  Future<Snapshot> fetchRemote();

  /// Sends one write from the outbox ([batch] is one entry, or a run of
  /// player writes). Throws [StateError] when the row is no longer on the
  /// phone, and anything else when the server didn't take it.
  @protected
  Future<void> pushBatch(Snapshot snap, List<Map<String, dynamic>> batch);

  /// True when [e] is the server saying no to this row (a rule, a
  /// constraint, a bad value), as opposed to no internet, an expired
  /// sign-in or a server that is down.
  @protected
  bool isRefusal(Object e);

  /// The innings of a match from its ball rows (innings number, ball number,
  /// payload), in any order. Notes a match whose numbers have gaps.
  @protected
  List<List<dynamic>> inningsFromBalls(String matchId, List<(int, int, dynamic)> balls) {
    final sorted = [...balls]..sort((a, b) {
        final c = a.$1.compareTo(b.$1);
        return c != 0 ? c : a.$2.compareTo(b.$2);
      });
    final innings = <List<dynamic>>[];
    var holes = false;
    for (final (n, seq, payload) in sorted) {
      while (innings.length <= n) {
        innings.add([]);
      }
      if (seq != innings[n].length) holes = true;
      innings[n].add(payload);
    }
    if (holes) gaps.add(matchId);
    return innings;
  }

  /// The server has every ball it sent us, and the match no longer has gaps.
  @protected
  void ballsSent(MatchRecord m) {
    sentBalls[m.id] = ballHashes(m);
    gaps.remove(m.id);
  }

  // ----------------------------------------------------------------- outbox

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
        queue('match', id);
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
    for (final id in gaps) {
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
    final snap = await fetchRemote();
    // The server now has every ball it sent us. A match with gaps is sent
    // whole the next time it is saved, numbered again from 0.
    for (final m in snap.matches) {
      if (gaps.contains(m.id)) {
        sentBalls.remove(m.id);
      } else {
        sentBalls[m.id] = ballHashes(m);
      }
    }
    return snap;
  }

  /// Puts a write in the outbox and starts sending. Returns at once.
  @protected
  void queue(String type, String id) {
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
            await pushBatch(snap, batch).timeout(const Duration(seconds: 30));
            for (var i = 0; i < batch.length; i++) {
              // Changed again while sending: leave it for the next round.
              if (batch[i]['v'] == versions[i]) _outbox.remove(batch[i]);
            }
          } on StateError {
            // No longer on this phone (deleted): nothing to send.
            _outbox.removeWhere(batch.contains);
          } catch (e) {
            if (isRefusal(e)) {
              // The server says no to this row. Try a few more times (its
              // team may still be on the way), then drop it so it can't hold
              // up everything queued after it.
              o['n'] = (o['n'] as int) + 1;
              debugPrint('server refused ${o['type']} ${o['id']}: $e');
              if ((o['n'] as int) >= 6) {
                _outbox.removeWhere(batch.contains);
                continue;
              }
            } else {
              debugPrint('sync paused: $e');
            }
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

  // ----------------------------------------------------------------- saves

  @override
  Future<void> saveClub(Club c) async {
    await cache.saveClub(c);
    queue('club', c.id);
  }

  @override
  Future<void> saveMember(Member m) async {
    await cache.saveMember(m);
    queue('member', m.id);
  }

  @override
  Future<void> saveEntry(MoneyEntry e) async {
    await cache.saveEntry(e);
    queue('entry', e.id);
  }

  @override
  Future<void> saveGoal(FundGoal g) async {
    await cache.saveGoal(g);
    queue('goal', g.id);
  }

  @override
  Future<void> saveMatch(MatchRecord m) async {
    await cache.saveMatch(m);
    queue('match', m.id);
  }

  @override
  Future<void> deleteMatch(String id) async {
    await cache.deleteMatch(id);
    queue('match_delete', id);
  }

  @override
  Future<void> deleteRow(DeleteKind kind, String id) async {
    await cache.deleteRow(kind, id);
    queue('${kind.name}_delete', id);
  }

  @override
  Future<void> saveTournament(Tournament t) async {
    await cache.saveTournament(t);
    queue('tournament', t.id);
  }

  @override
  Future<void> saveTeam(Team t) async {
    await cache.saveTeam(t);
    queue('team', t.id);
  }

  @override
  Future<void> savePlayers(List<ClubPlayer> players) async {
    if (players.isEmpty) return;
    await cache.savePlayers(players);
    for (final pl in players) {
      queue('player', pl.id);
    }
  }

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
