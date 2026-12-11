import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/models.dart';
import 'repository.dart';
import 'seed.dart';

/// Keeps the whole club on the phone. Used in demo mode and as the cache
/// for the Supabase repository.
///
/// Saves change the copy in memory and return at once. Writing to the
/// phone's storage happens right after, and a burst of saves (a ball, the
/// match card, the squad ...) is written once.
class LocalRepository extends Repository {
  final String key;
  Snapshot? _snap;
  LocalRepository({this.key = 'db.v1'});

  /// The club as it is in memory now (null before [load]).
  Snapshot? get current => _snap;

  /// The saved copy, or null when this phone has none yet (no demo data).
  Future<Snapshot?> loadIfExists() async {
    if (_snap != null) return _snap;
    final p = await SharedPreferences.getInstance();
    final raw = p.getString(key);
    if (raw == null) return null;
    try {
      return _snap = Snapshot.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  static Future<bool> exists(String key) async =>
      (await SharedPreferences.getInstance()).containsKey(key);

  @override
  String get label => 'On this phone';
  @override
  bool get isRemote => false;

  @override
  Future<Snapshot> load() async {
    final p = await SharedPreferences.getInstance();
    final raw = p.getString(key);
    if (raw != null) {
      try {
        _snap = Snapshot.fromJson(jsonDecode(raw) as Map<String, dynamic>);
        return _snap!;
      } catch (_) {
        // corrupted store: fall through to seed
      }
    }
    _snap = demoSnapshot();
    await _persist();
    return _snap!;
  }

  Future<void> replace(Snapshot s) async {
    _snap = s;
    await _persist();
  }

  Future<void> reset() async {
    _snap = null;
    await flush();
    final p = await SharedPreferences.getInstance();
    await p.remove(key);
  }

  bool _dirty = false;
  Future<void>? _writing;

  /// Marks the copy as changed and writes it soon. Saves made while a write
  /// is running are written together by the next one.
  Future<void> _persist() {
    _dirty = true;
    return _writing ??= _drain();
  }

  Future<void> _drain() async {
    try {
      // Let the rest of this burst of saves land first.
      await Future<void>.microtask(() {});
      while (_dirty && _snap != null) {
        _dirty = false;
        final p = await SharedPreferences.getInstance();
        await p.setString(key, jsonEncode(_snap!.toJson()));
      }
    } finally {
      _writing = null;
    }
  }

  /// Waits until every save so far is on the phone's storage.
  Future<void> flush() => _writing ?? Future<void>.value();

  void _upsert<T>(List<T> list, T item, String Function(T) id) {
    final i = list.indexWhere((x) => id(x) == id(item));
    if (i >= 0) {
      list[i] = item;
    } else {
      list.add(item);
    }
  }

  @override
  Future<void> saveClub(Club c) async {
    _snap!.club = c;
    _persist();
  }

  /// Demo mode: the trial runs on this phone only.
  @override
  Future<Club?> startTrial(int days) async {
    final c = _snap!.club;
    if (c.trialUsed || c.isPro) return c;
    c
      ..trialStartedAt = DateTime.now()
      ..trialEndsAt = DateTime.now().add(Duration(days: days));
    _persist();
    return c;
  }

  @override
  Future<void> saveMember(Member m) async {
    _upsert(_snap!.members, m, (x) => x.id);
    _persist();
  }

  @override
  Future<void> saveEntry(MoneyEntry e) async {
    _upsert(_snap!.entries, e, (x) => x.id);
    _persist();
  }

  @override
  Future<void> saveGoal(FundGoal g) async {
    _upsert(_snap!.goals, g, (x) => x.id);
    _persist();
  }

  @override
  Future<void> saveMatch(MatchRecord m) async {
    _upsert(_snap!.matches, m, (x) => x.id);
    _persist();
  }

  @override
  Future<void> deleteMatch(String id) async {
    _snap!.matches.removeWhere((m) => m.id == id);
    _persist();
  }

  @override
  Future<void> saveTournament(Tournament t) async {
    _upsert(_snap!.tournaments, t, (x) => x.id);
    _persist();
  }

  @override
  Future<void> saveTeam(Team t) async {
    _upsert(_snap!.teams, t, (x) => x.id);
    _persist();
  }

  @override
  Future<void> savePlayers(List<ClubPlayer> players) async {
    for (final pl in players) {
      _upsert(_snap!.players, pl, (x) => x.id);
    }
    _persist();
  }

  @override
  Future<void> deleteRow(DeleteKind kind, String id) async {
    final s = _snap!;
    switch (kind) {
      case DeleteKind.member:
        s.members.removeWhere((x) => x.id == id);
      case DeleteKind.goal:
        s.goals.removeWhere((x) => x.id == id);
      case DeleteKind.tournament:
        s.tournaments.removeWhere((x) => x.id == id);
      case DeleteKind.team:
        s.teams.removeWhere((x) => x.id == id);
      case DeleteKind.player:
        s.players.removeWhere((x) => x.id == id);
    }
    _persist();
  }
}
