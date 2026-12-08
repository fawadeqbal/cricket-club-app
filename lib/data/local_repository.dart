import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/models.dart';
import 'repository.dart';
import 'seed.dart';

/// Keeps the whole club on the phone. Used in demo mode and as the cache
/// for the Supabase repository.
class LocalRepository extends Repository {
  final String key;
  Snapshot? _snap;
  LocalRepository({this.key = 'db.v1'});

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
    final p = await SharedPreferences.getInstance();
    await p.remove(key);
    _snap = null;
  }

  Future<void> _persist() async {
    final p = await SharedPreferences.getInstance();
    await p.setString(key, jsonEncode(_snap!.toJson()));
  }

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
    await _persist();
  }

  @override
  Future<void> saveMember(Member m) async {
    _upsert(_snap!.members, m, (x) => x.id);
    await _persist();
  }

  @override
  Future<void> saveEntry(MoneyEntry e) async {
    _upsert(_snap!.entries, e, (x) => x.id);
    await _persist();
  }

  @override
  Future<void> saveGoal(FundGoal g) async {
    _upsert(_snap!.goals, g, (x) => x.id);
    await _persist();
  }

  @override
  Future<void> saveMatch(MatchRecord m) async {
    _upsert(_snap!.matches, m, (x) => x.id);
    await _persist();
  }

  @override
  Future<void> deleteMatch(String id) async {
    _snap!.matches.removeWhere((m) => m.id == id);
    await _persist();
  }

  @override
  Future<void> saveTournament(Tournament t) async {
    _upsert(_snap!.tournaments, t, (x) => x.id);
    await _persist();
  }

  @override
  Future<void> saveTeam(Team t) async {
    _upsert(_snap!.teams, t, (x) => x.id);
    await _persist();
  }

  @override
  Future<void> savePlayers(List<ClubPlayer> players) async {
    for (final pl in players) {
      _upsert(_snap!.players, pl, (x) => x.id);
    }
    await _persist();
  }
}
