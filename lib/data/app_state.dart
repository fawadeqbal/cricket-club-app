import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide Snapshot;

import '../config/env.dart';
import '../models/models.dart';
import 'local_repository.dart';
import 'repository.dart';
import 'supabase_repository.dart';

enum Stage { loading, welcome, signIn, chooseClub, ready, error }

class DueRow {
  final Member member;
  final int unpaidMonths;
  final int owed;
  DueRow(this.member, this.unpaidMonths, this.owed);
  bool get overdue => unpaidMonths > 1;
}

class AppState extends ChangeNotifier {
  Stage stage = Stage.loading;
  String lang = 'en';
  String? error;
  Repository? repo;
  Snapshot? _snap;
  bool supabaseReady = false;
  bool offline = false;

  Snapshot get data => _snap!;
  Club get club => data.club;
  bool get isPro => club.isPro;
  bool get isUrdu => lang == 'ur';
  bool get connected => repo?.isRemote ?? false;

  // ------------------------------------------------------------ bootstrap

  Future<void> init() async {
    final p = await SharedPreferences.getInstance();
    lang = p.getString('lang') ?? 'en';
    await Env.load();
    try {
      if (Env.hasSupabase) {
        await Supabase.initialize(url: Env.supabaseUrl, publishableKey: Env.supabaseAnonKey);
        supabaseReady = true;
        if (SupabaseAuth.user == null) {
          stage = Stage.signIn;
        } else {
          await _pickClub(p.getString('club_id'));
        }
      } else if (p.getBool('demo') == true) {
        await _open(LocalRepository());
      } else {
        stage = Stage.welcome;
      }
    } catch (e) {
      error = '$e';
      stage = Stage.error;
    }
    notifyListeners();
  }

  Future<void> _open(Repository r) async {
    repo = r;
    _snap = await r.load();
    offline = r.pending > 0;
    stage = Stage.ready;
    notifyListeners();
  }

  Future<void> startDemo() async {
    final p = await SharedPreferences.getInstance();
    await p.setBool('demo', true);
    await _open(LocalRepository());
  }

  Future<void> resetDemo() async {
    final r = LocalRepository();
    await r.reset();
    await _open(r);
  }

  List<(String, String, String)> myClubs = [];

  Future<void> _pickClub(String? preferred) async {
    try {
      myClubs = await SupabaseAuth.myClubs();
    } catch (_) {
      // Offline at start: open the cached club if we know it.
      if (preferred != null) {
        await _open(SupabaseRepository(preferred));
        return;
      }
      rethrow;
    }
    final ids = myClubs.map((c) => c.$1).toList();
    if (preferred != null && ids.contains(preferred)) {
      await openClub(preferred);
    } else if (ids.length == 1) {
      await openClub(ids.first);
    } else {
      stage = Stage.chooseClub;
      notifyListeners();
    }
  }

  Future<void> openClub(String id) async {
    final p = await SharedPreferences.getInstance();
    await p.setString('club_id', id);
    await _open(SupabaseRepository(id));
  }

  Future<void> afterSignIn() async {
    final p = await SharedPreferences.getInstance();
    await _pickClub(p.getString('club_id'));
    notifyListeners();
  }

  Future<void> createClub(String name, String city, String owner) async {
    final id = await SupabaseAuth.createClub(name, city, owner);
    await openClub(id);
  }

  Future<void> joinClub(String code, String name, String phone) async {
    final id = await SupabaseAuth.joinClub(code, name, phone);
    await openClub(id);
  }

  Future<void> switchClub() async {
    if (!connected) return;
    myClubs = await SupabaseAuth.myClubs();
    stage = Stage.chooseClub;
    notifyListeners();
  }

  Future<void> signOut() async {
    final p = await SharedPreferences.getInstance();
    await p.remove('club_id');
    await p.remove('demo');
    if (supabaseReady) {
      await SupabaseAuth.signOut();
      stage = Stage.signIn;
    } else {
      stage = Stage.welcome;
    }
    repo = null;
    _snap = null;
    notifyListeners();
  }

  /// Saves Supabase settings; the app must restart to use them.
  Future<void> saveBackend(String url, String key) async {
    await Env.save(url, key);
  }

  Future<void> clearBackend() async {
    await Env.clear();
  }

  Future<void> setLang(String l) async {
    lang = l;
    final p = await SharedPreferences.getInstance();
    await p.setString('lang', l);
    notifyListeners();
  }

  Future<void> syncNow() async {
    if (repo == null) return;
    final ok = await repo!.sync();
    offline = !ok;
    if (ok && connected) _snap = await repo!.load();
    notifyListeners();
  }

  Future<void> _after(Future<void> f) async {
    await f;
    offline = (repo?.pending ?? 0) > 0;
    notifyListeners();
  }

  // ---------------------------------------------------------------- writes

  Future<void> saveEntry(MoneyEntry e) {
    _upsert(data.entries, e, (x) => x.id);
    notifyListeners();
    return _after(repo!.saveEntry(e));
  }

  Future<void> voidEntry(MoneyEntry e, String reason) {
    e.voided = true;
    e.voidReason = reason;
    return saveEntry(e);
  }

  Future<void> saveMember(Member m) {
    _upsert(data.members, m, (x) => x.id);
    notifyListeners();
    return _after(repo!.saveMember(m));
  }

  Future<void> saveGoal(FundGoal g) {
    _upsert(data.goals, g, (x) => x.id);
    notifyListeners();
    return _after(repo!.saveGoal(g));
  }

  Future<void> saveMatch(MatchRecord m) {
    _upsert(data.matches, m, (x) => x.id);
    notifyListeners();
    return _after(repo!.saveMatch(m));
  }

  Future<void> deleteMatch(MatchRecord m) {
    data.matches.removeWhere((x) => x.id == m.id);
    notifyListeners();
    return _after(repo!.deleteMatch(m.id));
  }

  Future<void> saveTournament(Tournament t) {
    _upsert(data.tournaments, t, (x) => x.id);
    notifyListeners();
    return _after(repo!.saveTournament(t));
  }

  /// Local trial switch. In production the plan comes from Google Play
  /// Billing through the verify-purchase edge function.
  Future<void> startTrial() {
    club.trialEndsAt = DateTime.now().add(const Duration(days: 14));
    notifyListeners();
    return _after(repo!.saveClub(club));
  }

  void _upsert<T>(List<T> list, T item, String Function(T) id) {
    final i = list.indexWhere((x) => id(x) == id(item));
    if (i >= 0) {
      list[i] = item;
    } else {
      list.add(item);
    }
  }

  // --------------------------------------------------------------- queries

  Iterable<MoneyEntry> get liveEntries => data.entries.where((e) => !e.voided);

  int get balance => liveEntries.fold<int>(0, (s, e) => s + e.signed);

  int totalIn(DateTime from, DateTime to) => liveEntries
      .where((e) => e.isIn && !e.date.isBefore(from) && e.date.isBefore(to))
      .fold<int>(0, (s, e) => s + e.amount);

  int totalOut(DateTime from, DateTime to) => liveEntries
      .where((e) => !e.isIn && !e.date.isBefore(from) && e.date.isBefore(to))
      .fold<int>(0, (s, e) => s + e.amount);

  int balanceBefore(DateTime d) =>
      liveEntries.where((e) => e.date.isBefore(d)).fold<int>(0, (s, e) => s + e.signed);

  List<MoneyEntry> get entriesNewestFirst =>
      List.of(data.entries)..sort((a, b) => b.date.compareTo(a.date));

  bool paidFor(Member m, DateTime month) => liveEntries.any((e) =>
      e.isIn &&
      e.memberId == m.id &&
      e.category == 'Monthly fee' &&
      e.date.year == month.year &&
      e.date.month == month.month);

  /// Dues for [month]: each active member with a fee who has not paid this
  /// month, with how many of the last two months are unpaid.
  List<DueRow> duesFor(DateTime month) {
    final prev = DateTime(month.year, month.month - 1, 1);
    final out = <DueRow>[];
    for (final m in data.members.where((m) => m.active && m.monthlyFee > 0)) {
      if (m.joinedOn.isAfter(DateTime(month.year, month.month + 1, 0))) continue;
      if (paidFor(m, month)) continue;
      var n = 1;
      if (!m.joinedOn.isAfter(DateTime(prev.year, prev.month + 1, 0)) && !paidFor(m, prev)) n++;
      out.add(DueRow(m, n, n * m.monthlyFee));
    }
    out.sort((a, b) => b.owed.compareTo(a.owed));
    return out;
  }

  int expectedFees(DateTime month) => data.members
      .where((m) => m.active && m.monthlyFee > 0)
      .fold<int>(0, (s, m) => s + m.monthlyFee);

  int collectedFees(DateTime month) => liveEntries
      .where((e) =>
          e.isIn &&
          e.category == 'Monthly fee' &&
          e.date.year == month.year &&
          e.date.month == month.month)
      .fold<int>(0, (s, e) => s + e.amount);

  int goalRaised(FundGoal g) =>
      liveEntries.where((e) => e.fundGoalId == g.id).fold<int>(0, (s, e) => s + e.amount);

  int goalSupporters(FundGoal g) =>
      liveEntries.where((e) => e.fundGoalId == g.id).map((e) => e.partyName).toSet().length;

  Member? member(String? id) {
    if (id == null) return null;
    for (final m in data.members) {
      if (m.id == id) return m;
    }
    return null;
  }

  int scoredThisMonth() {
    final now = DateTime.now();
    return data.matches
        .where((m) =>
            m.scoredByUs &&
            m.innings.isNotEmpty &&
            m.startsAt.year == now.year &&
            m.startsAt.month == now.month)
        .length;
  }
}
