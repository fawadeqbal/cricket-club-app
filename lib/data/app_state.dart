import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide Snapshot;

import '../services/deep_links.dart';
import '../services/notifications.dart';
import '../services/support.dart';
import '../services/push.dart';
import '../config/env.dart';
import '../l10n/strings.dart' show translate;
import '../live/sponsors.dart';
import '../models/models.dart';
import '../public/public_card.dart';
import '../services/pictures.dart';
import '../stats/stats.dart';
import '../tournament/bracket.dart';
import 'account_security.dart';
import 'fees.dart';
import 'seed.dart' show newId;
import 'local_repository.dart';
import 'repository.dart';
import 'api/api_auth.dart';
import 'api/api_client.dart';
import 'backend.dart';
import 'supabase_repository.dart' show SupabaseRepository;
import 'synced_repository.dart';

enum Stage { loading, welcome, signIn, chooseClub, ready, error }

/// A member who owes something now, and what.
class DueRow {
  final Member member;
  final FeeStatus status;
  DueRow(this.member, this.status);
  int get owed => status.owed;
  int get unpaidMonths => status.monthsOwed;
  bool get overdue => status.overdue;
}

class AppState extends ChangeNotifier {
  Stage stage = Stage.loading;
  String lang = 'en';
  String? error;
  Repository? repo;
  Snapshot? _snap;
  bool supabaseReady = false;

  /// Changes are waiting on this phone because the server can't be reached.
  /// They are sent by themselves when it can.
  bool get offline => repo?.behind ?? false;

  AppLifecycleListener? _life;

  /// Devices and sign-ins ("Security & devices"). Null without a server.
  SecurityApi? security;

  /// Other devices that signed in for the first time and that nobody has
  /// answered "Was this you?" for.
  List<DeviceSession> signInAlerts = const [];

  /// Ask "Was this you?" when a new device signs in (a setting on this phone).
  bool signInAlertsOn = true;

  /// This device was signed out from another device (or by support): the
  /// sign-in screen says so.
  bool signedOutElsewhere = false;
  Timer? _beat;
  DateTime? _lastRefresh;
  bool _refreshing = false;

  Snapshot get data => _snap!;
  Club get club => data.club;
  /// Pro features work: paid Pro, the trial, the grace days after paid Pro
  /// ended, or a renewal the admin is still checking (as the server's
  /// club_plan() decides).
  bool get isPro => club.isPro || graceUntil != null || keptForReview;
  bool get isUrdu => lang == 'ur';
  bool get connected => repo?.isRemote ?? false;

  // ------------------------------------------------------------ bootstrap

  Future<void> init() async {
    stage = Stage.loading;
    _life ??= AppLifecycleListener(
      onResume: () {
        // Back in the app: send anything waiting and pick up others' changes.
        repo?.sync();
        checkIn();
        unawaited(checkServerSwitch());
        final last = _lastRefresh;
        if (last == null || DateTime.now().difference(last) > const Duration(seconds: 30)) {
          _refreshInBackground();
        }
      },
      onPause: () {
        final r = repo;
        if (r is LocalRepository) r.flush();
        if (r is SyncedRepository) r.cache.flush();
      },
    );
    final p = await SharedPreferences.getInstance();
    lang = p.getString('lang') ?? 'en';
    unawaited(Push.instance.start(lang));
    DeepLinks.instance.pending.removeListener(_inviteBeforeClub);
    DeepLinks.instance.pending.addListener(_inviteBeforeClub);
    _inviteBeforeClub(); // a link that opened the app
    signInAlertsOn = p.getBool('signin_alerts') ?? true;
    savedPromo = p.getString(_kSavedPromo) ?? '';
    planReminders = p.getBool(_kPlanReminders) ?? true;
    await Env.load();
    try {
      if (Env.hasServer) {
        await Auth.start();
        // Supabase: the server in use, or the sign-in to trade for one on
        // the API the first time this phone starts on the API.
        if (Env.hasSupabase && (Env.useSupabase || !Auth.signedIn)) {
          await Supabase.initialize(url: Env.supabaseUrl, publishableKey: Env.supabaseAnonKey);
        }
        if (Env.useSupabase) {
          unawaited(checkServerSwitch());
        } else {
          if (!Auth.signedIn && Env.hasSupabase) await _exchangeSignIn(Env.apiUrl);
          unawaited(_readServerSwitch());
        }
        supabaseReady = true;
        security ??= Backend.security();
        if (Auth.signedIn) _startBeat();
        if (!Auth.signedIn) {
          if (p.getBool('demo') == true) {
            await _open(LocalRepository());
          } else {
            stage = Stage.welcome;
          }
        } else {
          await _pickClub(p.getString('club_id'));
        }
      } else if (p.getBool('demo') == true) {
        await _open(LocalRepository());
      } else {
        stage = Stage.welcome;
      }
    } catch (e) {
      error = _isNetwork(e) ? translate(lang, 'no_internet') : '$e';
      stage = Stage.error;
    }
    notifyListeners();
  }

  /// Reads the one switch that moves every phone to the other server
  /// (app_settings.backend and api_url on Supabase, the same in the API's
  /// /settings). It applies the next time the app starts. Servers without
  /// the switch yet answer without it, and nothing changes.
  Future<void> _readServerSwitch() async {
    try {
      final Map<String, dynamic>? row;
      if (Env.useApi) {
        row = Keys.snake(await ApiClient.instance.get('/settings', auth: false));
      } else {
        row = await Supabase.instance.client.from('app_settings').select('backend, api_url').eq('id', 1).maybeSingle();
      }
      if (row == null) return;
      await Env.saveRemote('${row['backend'] ?? ''}', '${row['api_url'] ?? ''}');
    } catch (e) {
      debugPrint('server switch: $e');
    }
  }

  bool _switching = false;

  /// Reads the server switch and, when it now says the API, moves this
  /// phone there straight away: the Supabase sign-in is traded for one on
  /// the API (same person, no code to type), the club opens from the API,
  /// and writes still waiting in the outbox go there. Called at start, on
  /// resume, and when Supabase refuses a write because it moved.
  Future<void> checkServerSwitch() async {
    if (_switching || Env.useApi || !Env.useSupabase) return;
    await _readServerSwitch();
    final url = await Env.remoteApiUrl();
    if (url == null) return;
    _switching = true;
    try {
      final wasOpen = repo != null;
      final r = repo;
      // Unsent writes stay in the outbox on the phone; the API gets them.
      if (r is SyncedRepository) await r.cache.flush();
      r?.close();
      repo = null;
      await _exchangeSignIn(url);
      unawaited(NotificationCenter.instance.detach());
      SupportCenter.instance.detach();
      if (!Auth.signedIn) {
        _beat?.cancel();
        _snap = null;
        stage = Stage.welcome;
        notifyListeners();
        return;
      }
      _startBeat();
      unawaited(Push.instance.register());
      if (wasOpen) {
        final p = await SharedPreferences.getInstance();
        await _pickClub(p.getString('club_id'));
      }
      notifyListeners();
    } catch (e) {
      debugPrint('server switch: $e');
    } finally {
      _switching = false;
    }
  }

  /// Uses the API at [url] from now on and signs in there with this
  /// phone's Supabase sign-in, when it has one and the API takes it.
  Future<void> _exchangeSignIn(String url) async {
    String? token;
    try {
      final client = Supabase.instance.client;
      if (client.auth.currentUser != null) {
        // Supabase tokens last an hour: send a fresh one.
        token = (await client.auth.refreshSession()).session?.accessToken;
      }
    } catch (e) {
      debugPrint('supabase refresh: $e');
    }
    Env.moveToApi(url);
    security = Backend.security();
    await Auth.start();
    if (token != null && !Auth.signedIn) {
      try {
        await ApiAuth.exchangeSupabase(token);
      } catch (e) {
        debugPrint('sign-in exchange: $e');
      }
    }
  }

  static bool _isNetwork(Object e) {
    final t = '$e'.toLowerCase();
    return e is TimeoutException ||
        t.contains('socketexception') ||
        t.contains('clientexception') ||
        t.contains('failed host lookup') ||
        t.contains('connection');
  }

  Future<void> _open(Repository r) async {
    repo?.close();
    repo = r;
    if (r is SyncedRepository) r.onChange = notifyListeners;
    if (r is SupabaseRepository) r.onMoved = () => unawaited(checkServerSwitch());
    _snap = await r.load();
    // Pictures and sponsors for this club: logos go to the server when it
    // takes them (and any picked before it could), photos stay here.
    Pictures.instance.uploader = (path, bytes) => r.uploadLogo(path, bytes);
    Sponsors.instance.book = () => liveEntries;
    await Future.wait([Pictures.instance.load(), Sponsors.instance.load()]);
    if (r is SyncedRepository) unawaited(Pictures.instance.uploadMissing());
    await _loadCachedPlans();
    await _ensureOwnTeam();
    _cardStatus.clear();
    for (final m in data.matches) {
      _cardStatus[m.id] = m.status;
    }
    stage = Stage.ready;
    notifyListeners();
    unawaited(NotificationCenter.instance.attach(this));
    unawaited(SupportCenter.instance.attach(this));
    // The first time on this phone the app asks to allow alerts.
    if (r is SyncedRepository) unawaited(Push.instance.askFirstTime());
    if (r is SyncedRepository) {
      _backfillCards();
      _refreshInBackground();
      refreshBilling();
    }
  }

  /// Fetches the server's copy without making anyone wait. This phone's
  /// unsent changes stay on top.
  Future<void> _refreshInBackground() async {
    final r = repo;
    if (r is! SyncedRepository || _refreshing) return;
    _refreshing = true;
    try {
      final fresh = await r.refresh();
      if (fresh == null || repo != r) return;
      _lastRefresh = DateTime.now();
      _snap = fresh;
      for (final m in data.matches) {
        _cardStatus.putIfAbsent(m.id, () => m.status);
      }
      notifyListeners();
      refreshBilling();
    } finally {
      _refreshing = false;
    }
  }

  /// Matches and tournaments saved before public pages existed get their
  /// public card the first time this version opens the club.
  Future<void> _backfillCards() async {
    try {
      final ms = data.matches.where((m) => m.isPublic && m.publicCard == null).toList()
        ..sort((a, b) => b.startsAt.compareTo(a.startsAt));
      for (final m in ms.take(60)) {
        _refreshMatchCard(m);
        if (m.publicCard != null) await repo!.saveMatch(m);
      }
      // Older tournaments: add the missing knockout rounds and fill in
      // teams that have already qualified.
      for (final t in data.tournaments.where((t) => t.organiser)) {
        if (upgradeBracket(t, newId: newId) | resolveBracket(t)) await saveTournament(t);
      }
      for (final t in data.tournaments.where((t) => t.isPublic && t.publicCard == null)) {
        _refreshTournamentCard(t);
        if (t.publicCard != null) await repo!.saveTournament(t);
      }
    } catch (e) {
      debugPrint('public card backfill: $e');
    }
  }

  /// Welcome → email sign-in, and back.
  void goSignIn() {
    stage = Stage.signIn;
    notifyListeners();
  }

  void goWelcome() {
    stage = Stage.welcome;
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

  static const _kMyClubs = 'my_clubs';

  /// The person's clubs: from the server, or the list saved on this phone
  /// when there is no internet.
  Future<List<(String, String, String)>> _loadMyClubs() async {
    final p = await SharedPreferences.getInstance();
    try {
      final list = await Auth.myClubs().timeout(const Duration(seconds: 15));
      await p.setString(_kMyClubs, jsonEncode([for (final c in list) [c.$1, c.$2, c.$3]]));
      return list;
    } catch (e) {
      final raw = p.getString(_kMyClubs);
      if (raw == null) rethrow;
      return [
        for (final c in jsonDecode(raw) as List) ((c as List)[0] as String, c[1] as String, c[2] as String)
      ];
    }
  }

  /// The club list saved on this phone at the last sign-in (for the role).
  Future<List<(String, String, String)>> _savedClubs() async {
    final raw = (await SharedPreferences.getInstance()).getString(_kMyClubs);
    if (raw == null) return [];
    try {
      return [
        for (final c in jsonDecode(raw) as List) ((c as List)[0] as String, c[1] as String, c[2] as String)
      ];
    } catch (_) {
      return [];
    }
  }

  Future<void> _pickClub(String? preferred) async {
    // Signed in before, and this phone has the club: open it straight away,
    // internet or not. The club list is checked in the background.
    if (preferred != null && await Backend.hasCopy(preferred)) {
      myClubs = await _savedClubs();
      await _open(Backend.repository(preferred));
      _checkStillMember(preferred);
      return;
    }
    myClubs = await _loadMyClubs();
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

  /// Removed from the club since last time: go to the club list.
  Future<void> _checkStillMember(String id) async {
    try {
      final p = await SharedPreferences.getInstance();
      final list = await Auth.myClubs().timeout(const Duration(seconds: 20));
      await p.setString(_kMyClubs, jsonEncode([for (final c in list) [c.$1, c.$2, c.$3]]));
      myClubs = list;
      if (!list.any((c) => c.$1 == id) && repo is SyncedRepository && stage == Stage.ready) {
        repo?.close();
        repo = null;
        _snap = null;
        await p.remove('club_id');
        stage = Stage.chooseClub;
        notifyListeners();
      }
    } catch (_) {
      // Offline: keep going with the phone's copy.
    }
  }

  Future<void> openClub(String id) async {
    final p = await SharedPreferences.getInstance();
    await p.setString('club_id', id);
    await _open(Backend.repository(id));
  }

  Future<void> afterSignIn() async {
    signedOutElsewhere = false;
    _startBeat();
    final p = await SharedPreferences.getInstance();
    await _pickClub(p.getString('club_id'));
    notifyListeners();
  }

  /// Makes a club and opens it. [inviteCode]: the code of the club that
  /// invited it, already checked. Saving it can still fail (the code was
  /// used up a second ago, no internet): the club is made anyway and the
  /// reason is returned, to show. The code can be added later in
  /// Subscription.
  Future<String?> createClub(String name, String city, String owner, {String inviteCode = ''}) async {
    final id = await Auth.createClub(name, city, owner);
    await openClub(id);
    if (inviteCode.trim().isEmpty) return null;
    try {
      await repo!.setClubReferrer(inviteCode);
      unawaited(refreshBilling());
      return null;
    } catch (e) {
      return '$e';
    }
  }

  /// What a code typed while making a club is.
  Future<SignupCode> checkSignupCode(String code) => signupCodeCheck(code);

  /// Stands in for the server in tests.
  @visibleForTesting
  static Future<SignupCode> Function(String) signupCodeCheck = Auth.checkSignupCode;

  /// Saves who invited the open club (from Subscription, before the first
  /// payment).
  Future<SignupCode> addInviteCode(String code) async {
    final r = await repo!.setClubReferrer(code);
    await refreshBilling();
    return r;
  }

  // ------------------------------------------------- saved promo code

  static const _kSavedPromo = 'promo.saved';
  static const _kPlanReminders = 'plan.reminders';

  /// An invite link (/invite/?c=CODE) opened while no club is open: the
  /// code goes to Create a new club. With a club open the shell handles it.
  void _inviteBeforeClub() {
    final t = DeepLinks.instance.pending.value;
    if (t is! InviteTarget || stage == Stage.ready) return;
    DeepLinks.instance.pending.value = null;
    setPendingInviteCode(t.code);
  }

  /// An invite code that came with a link (/invite/?c=CODE): Create a new
  /// club starts with it filled in.
  String pendingInviteCode = '';

  void setPendingInviteCode(String code) {
    pendingInviteCode = code.trim().toUpperCase();
    notifyListeners();
  }

  /// A promo code typed while making the club, kept on this phone and
  /// filled in at checkout.
  String savedPromo = '';

  Future<void> savePromo(String code) async {
    savedPromo = code.trim().toUpperCase();
    final p = await SharedPreferences.getInstance();
    if (savedPromo.isEmpty) {
      await p.remove(_kSavedPromo);
    } else {
      await p.setString(_kSavedPromo, savedPromo);
    }
    notifyListeners();
  }

  /// Show "trial ends", "Pro ends" and "pay now" banners (a setting on this
  /// phone, under Manage plan).
  bool planReminders = true;

  Future<void> setPlanReminders(bool on) async {
    planReminders = on;
    final p = await SharedPreferences.getInstance();
    await p.setBool(_kPlanReminders, on);
    notifyListeners();
  }

  Future<void> joinClub(String code, String name, String phone) async {
    final id = await Auth.joinClub(code, name, phone);
    await openClub(id);
  }

  Future<void> switchClub() async {
    if (!connected) return;
    myClubs = await _loadMyClubs();
    stage = Stage.chooseClub;
    notifyListeners();
  }

  Future<void> signOut() async {
    final p = await SharedPreferences.getInstance();
    await p.remove('club_id');
    await p.remove('demo');
    await p.remove(_kMyClubs);
    _beat?.cancel();
    _beat = null;
    signInAlerts = const [];
    unawaited(NotificationCenter.instance.detach());
    SupportCenter.instance.detach();
    if (supabaseReady && Auth.signedIn) {
      if (!signedOutElsewhere) await Push.instance.unregister();
      if (!signedOutElsewhere) {
        try {
          await security?.noteSignOut().timeout(const Duration(seconds: 5));
        } catch (_) {}
      }
      try {
        await Auth.signOut();
      } catch (_) {
        // Ended elsewhere: the server has no session to end. This phone
        // forgets it anyway.
      }
    }
    stage = Stage.welcome;
    repo?.close();
    repo = null;
    _snap = null;
    notifyListeners();
  }

  // ------------------------------------------------------------ devices

  /// Checks in now, then every minute while the app is open.
  void _startBeat() {
    _beat?.cancel();
    _beat = Timer.periodic(const Duration(minutes: 1), (_) => checkIn());
    checkIn();
  }

  /// Tells the server this device is in use. If the session was ended from
  /// another device, signs out here; else picks up "Was this you?" alerts.
  Future<void> checkIn() async {
    final api = security;
    if (api == null || !supabaseReady) return;
    if (!Auth.signedIn) {
      // The server refused to refresh the sign-in: it was ended elsewhere.
      if (connected) {
        signedOutElsewhere = true;
        await signOut();
      }
      return;
    }
    try {
      final r = await api.touch();
      if (r.ended) {
        signedOutElsewhere = true;
        await signOut();
        return;
      }
      signInAlerts = r.alerts;
      notifyListeners();
    } catch (_) {
      // Offline, or an older server without devices: try again later.
    }
  }

  /// "Yes, it was me" / "No, sign it out".
  Future<void> answerAlert(DeviceSession d, {required bool itWasMe}) async {
    final api = security;
    if (api == null) return;
    if (itWasMe) {
      await api.confirm(d.id);
    } else {
      await api.endSession(d.id, notMe: true);
    }
    signInAlerts = [for (final a in signInAlerts) if (a.id != d.id) a];
    notifyListeners();
  }

  void dropAlert(String id) {
    if (!signInAlerts.any((a) => a.id == id)) return;
    signInAlerts = [for (final a in signInAlerts) if (a.id != id) a];
    notifyListeners();
  }

  Future<void> setSignInAlerts(bool on) async {
    signInAlertsOn = on;
    notifyListeners();
    final p = await SharedPreferences.getInstance();
    await p.setBool('signin_alerts', on);
  }

  /// Deletes the account on the server, then clears this phone like sign out.
  Future<void> deleteAccount() async {
    if (supabaseReady && Auth.signedIn) await Auth.deleteAccount();
    await signOut();
  }

  /// Saves Supabase settings; the app must restart to use them.
  Future<void> saveBackend(String url, String key) async {
    await Env.save(url, key);
  }

  Future<void> clearBackend() async {
    await Env.clear();
  }

  /// Uses the new API on this phone (or goes back to Supabase). The app
  /// must restart; the person signs in again on the other server.
  Future<void> saveApiBackend(String url, {required bool use}) => Env.saveApi(url, use: use);

  Future<void> setLang(String l) async {
    lang = l;
    final p = await SharedPreferences.getInstance();
    await p.setString('lang', l);
    unawaited(Push.instance.makeChannels(l));
    notifyListeners();
  }

  Future<void> syncNow() async {
    if (repo == null) return;
    await repo!.sync();
    await _refreshInBackground();
    notifyListeners();
  }

  /// Saves return as soon as the phone has the change; the server gets it
  /// in the background.
  Future<void> _after(Future<void> f) async {
    await f;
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

  Future<void> saveMember(Member m) async {
    _upsert(data.members, m, (x) => x.id);
    notifyListeners();
    await _after(repo!.saveMember(m));
    // Every active member is in the club's own squad.
    final own = ownTeam;
    final pl = data.players.where((p) => p.memberId == m.id).firstOrNull;
    if (pl == null && m.active && own != null) {
      await savePlayers([ClubPlayer(id: newId(), teamId: own.id, name: m.name, memberId: m.id)]);
    } else if (pl != null && pl.name != m.name) {
      pl.name = m.name;
      await savePlayers([pl]);
    }
  }

  /// The owner changes what [m] pays: see [applyPlan].
  Future<void> changeFeePlan(Member m, FeePlan plan) {
    applyPlan(m, plan, feeStatusOf(m));
    return saveMember(m);
  }

  /// The owner drops a fee change that hasn't started yet.
  Future<void> cancelFeeChange(Member m) {
    cancelUpcoming(m, feeStatusOf(m));
    return saveMember(m);
  }

  /// The owner sets [m]'s admission fee, or waives it. A waived admission
  /// starts the regular fee today.
  Future<void> setAdmission(Member m, int amount, bool waived) {
    final before = feeStatusOf(m);
    m.admissionFee = amount;
    if (waived && !m.admissionWaived && before.feesBegin == null) {
      m.plans.first.from = DateTime.now();
    }
    m.admissionWaived = waived;
    return saveMember(m);
  }

  /// Saves the club's fees. With [moveMembers], members who paid the old
  /// club amount move to the new one when their current month or week ends.
  Future<void> saveClubFees({
    required int admission,
    required FeePeriod newMemberPeriod,
    required int monthly,
    required int weekly,
    bool moveMembers = false,
  }) async {
    final oldMonthly = club.monthlyFee, oldWeekly = club.weeklyFee;
    if (moveMembers) {
      for (final m in membersOnClubFee(FeePeriod.monthly, oldMonthly, monthly)) {
        final st = feeStatusOf(m);
        await changeFeePlan(m, FeePlan(FeePeriod.monthly, monthly,
            from: defaultChangeStart(st, FeePeriod.monthly), setOn: DateTime.now()));
      }
      for (final m in membersOnClubFee(FeePeriod.weekly, oldWeekly, weekly)) {
        final st = feeStatusOf(m);
        await changeFeePlan(m, FeePlan(FeePeriod.weekly, weekly,
            from: defaultChangeStart(st, FeePeriod.weekly), setOn: DateTime.now()));
      }
    }
    club
      ..admissionFee = admission
      ..newMemberPeriod = newMemberPeriod
      ..monthlyFee = monthly
      ..weeklyFee = weekly;
    notifyListeners();
    return _after(repo!.saveClub(club));
  }

  /// Active members whose newest plan is [period] at the club amount [old],
  /// when that amount changes to [now].
  List<Member> membersOnClubFee(FeePeriod period, int old, int now) {
    if (old == now || old <= 0) return [];
    return data.members
        .where((m) => m.active && m.latestPlan.period == period && m.latestPlan.amount == old)
        .toList();
  }

  /// Active members on [period] with an amount of their own.
  int membersWithOwnFee(FeePeriod period, int clubAmount) => data.members
      .where((m) => m.active && m.latestPlan.period == period && m.latestPlan.amount != clubAmount)
      .length;

  Future<void> saveGoal(FundGoal g) {
    _upsert(data.goals, g, (x) => x.id);
    notifyListeners();
    return _after(repo!.saveGoal(g));
  }

  /// I'm playing / Can't make it from a match reminder: the signed-in
  /// person's own answer, on their member row in this club.
  Future<bool> answerAvailability(String matchId, String answer) async {
    final m = data.matches.where((x) => x.id == matchId).firstOrNull;
    if (m == null || !{'yes', 'no', 'maybe'}.contains(answer)) return false;
    try {
      final memberId = await _myMemberId();
      if (memberId == null) return false;
      m.availability[memberId] = answer;
      await saveMatch(m);
      return true;
    } catch (e) {
      debugPrint('availability answer: $e');
      return false;
    }
  }

  Future<String?> _myMemberId() async {
    if (repo is! SyncedRepository) return null;
    return Auth.myMemberId(club.id);
  }

  Future<void> saveMatch(MatchRecord m) async {
    _upsert(data.matches, m, (x) => x.id);
    _refreshMatchCard(m);
    notifyListeners();
    await _after(repo!.saveMatch(m));
    // A public tournament page lists its matches as live or done, so it is
    // rebuilt when one of them starts or finishes.
    final before = _cardStatus[m.id];
    _cardStatus[m.id] = m.status;
    final t = tournament(m.tournamentId);
    if (t != null && t.isPublic && before != m.status) await saveTournament(t);
  }

  final Map<String, MatchStatus> _cardStatus = {};

  Tournament? tournament(String? id) =>
      id == null ? null : data.tournaments.where((t) => t.id == id).firstOrNull;

  /// Rebuilds the ready-made public scorecard that the web page shows.
  void _refreshMatchCard(MatchRecord m) {
    if (!m.isPublic) {
      m.publicCard = null;
      return;
    }
    try {
      final t = tournament(m.tournamentId);
      List<String> names(String? teamId) =>
          teamId == null ? const [] : [for (final p in squadOf(teamId)) p.name];
      m.publicCard = buildMatchCard(m,
          clubName: club.name,
          teamA: team(m.teamAId),
          teamB: team(m.teamBId),
          tournament: t,
          history: data.matches,
          squadNames: m.status == MatchStatus.upcoming ? {'A': names(m.teamAId), 'B': names(m.teamBId)} : const {});
    } catch (e) {
      // The match still saves; the web page keeps its last good card.
      debugPrint('public card for ${m.id} failed: $e');
    }
  }

  void _refreshTournamentCard(Tournament t) {
    if (!t.isPublic) {
      t.publicCard = null;
      return;
    }
    try {
      t.publicCard = buildTournamentCard(t,
          clubName: club.name,
          matches: data.matches,
          stats: playerStats(data.matches, scope: StatsScope.tournament(t.id), resolve: resolve),
          playerName: playerName,
          teamOf: teamNameOf);
    } catch (e) {
      debugPrint('public card for tournament ${t.id} failed: $e');
    }
  }

  /// Takes a match off every list while its Undo shows; nothing is
  /// deleted until [deleteMatch]. Returns what puts it back.
  VoidCallback hideMatch(String id) => _hide(data.matches, id, (x) => x.id);

  Future<void> deleteMatch(MatchRecord m) {
    data.matches.removeWhere((x) => x.id == m.id);
    notifyListeners();
    return _after(repo!.deleteMatch(m.id));
  }

  // ---------------------------------------------------------------- deletes

  /// Who may delete a [kind] of row (the server's rules say the same).
  bool canDelete(DeleteKind kind) {
    final r = myRole;
    return switch (kind) {
      DeleteKind.member => r == 'owner',
      DeleteKind.goal => isPro && const ['owner', 'admin', 'treasurer'].contains(r),
      DeleteKind.tournament || DeleteKind.team || DeleteKind.player => r == 'owner' || r == 'admin',
    };
  }

  /// Matches are deleted by the owner and admins.
  bool get canDeleteMatches => myRole == 'owner' || myRole == 'admin';

  /// Takes a row off every list on the phone at once, while its Undo shows.
  /// Returns what puts it back. Nothing is saved until [commitDelete].
  VoidCallback hideRow(DeleteKind kind, String id) => switch (kind) {
        DeleteKind.member => _hide(data.members, id, (x) => x.id),
        DeleteKind.goal => _hide(data.goals, id, (x) => x.id),
        DeleteKind.tournament => _hide(data.tournaments, id, (x) => x.id),
        DeleteKind.team => _hide(data.teams, id, (x) => x.id),
        DeleteKind.player => _hide(data.players, id, (x) => x.id),
      };

  VoidCallback _hide<T>(List<T> list, String id, String Function(T) key) {
    final i = list.indexWhere((x) => key(x) == id);
    if (i < 0) return () {};
    final row = list.removeAt(i);
    notifyListeners();
    return () {
      if (list.any((x) => key(x) == id)) return;
      list.insert(i.clamp(0, list.length), row);
      notifyListeners();
    };
  }

  /// Deletes a row for good: from the phone, then from the server. Rows
  /// that pointed at it keep their history (a deleted team's players stay
  /// in old scorecards, a deleted member's payments stay in the ledger).
  Future<void> commitDelete(DeleteKind kind, String id) {
    switch (kind) {
      case DeleteKind.member:
        data.members.removeWhere((x) => x.id == id);
        for (final p in data.players.where((p) => p.memberId == id)) {
          p.memberId = null;
        }
      case DeleteKind.team:
        data.teams.removeWhere((x) => x.id == id);
        for (final p in data.players.where((p) => p.teamId == id)) {
          p.teamId = '';
        }
      case DeleteKind.tournament:
        data.tournaments.removeWhere((x) => x.id == id);
        for (final m in data.matches.where((m) => m.tournamentId == id)) {
          m
            ..tournamentId = null
            ..fixtureId = null;
        }
      case DeleteKind.goal:
        data.goals.removeWhere((x) => x.id == id);
        for (final e in data.entries.where((e) => e.fundGoalId == id)) {
          e.fundGoalId = null;
        }
      case DeleteKind.player:
        data.players.removeWhere((x) => x.id == id);
    }
    notifyListeners();
    return _after(repo!.deleteRow(kind, id));
  }

  Future<void> saveTournament(Tournament t) {
    // Winners move forward: fill knockout teams from the latest results.
    upgradeBracket(t, newId: newId);
    resolveBracket(t);
    _upsert(data.tournaments, t, (x) => x.id);
    _refreshTournamentCard(t);
    final added = _clubTeamsFor(t);
    final synced = _syncFixtureMatches(t);
    notifyListeners();
    return _after(Future.wait([
      for (final x in added) repo!.saveTeam(x),
      repo!.saveTournament(t),
      for (final m in synced) repo!.saveMatch(m),
    ]));
  }

  /// Every tournament team is also one of the club's teams, so it can be
  /// picked for any later match and its squad and stats build up over time.
  /// Adds the teams the club doesn't have yet (matched by name) and returns them.
  List<Team> _clubTeamsFor(Tournament t) {
    final have = {for (final x in data.teams) x.name.trim().toLowerCase()};
    final out = <Team>[];
    for (final tm in t.teams) {
      final name = tm.name.trim();
      if (name.isEmpty || !have.add(name.toLowerCase())) continue;
      final x = Team(id: newId(), name: name, color: teamColors[data.teams.length % teamColors.length]);
      data.teams.add(x);
      out.add(x);
    }
    return out;
  }

  /// A tournament team was renamed (usually a typo fix). The club team made
  /// for the old name follows, as long as it has no players or matches yet
  /// and the new name isn't taken; otherwise the old team is left alone.
  Future<void> renameUnusedTeam(String from, String to) async {
    final old = teams.where((x) => !x.isOwn && x.name.trim().toLowerCase() == from.trim().toLowerCase()).firstOrNull;
    if (old == null || to.trim().isEmpty) return;
    if (teams.any((x) => x.id != old.id && x.name.trim().toLowerCase() == to.trim().toLowerCase())) return;
    if (data.players.any((p) => p.teamId == old.id)) return;
    if (data.matches.any((m) => m.teamAId == old.id || m.teamBId == old.id)) return;
    old
      ..name = to.trim()
      ..shortName = shortNameOf(to.trim());
    await saveTeam(old);
  }

  /// Scheduled matches made for a tournament fixture follow it: its date,
  /// ground and teams (including a team that an earlier result decides).
  /// Returns the matches that changed.
  List<MatchRecord> _syncFixtureMatches(Tournament t) {
    final out = <MatchRecord>[];
    for (final m in data.matches) {
      if (m.tournamentId != t.id || m.fixtureId == null || m.status != MatchStatus.upcoming) continue;
      final f = t.fixtures.where((x) => x.id == m.fixtureId).firstOrNull;
      if (f == null) continue;
      var changed = false;
      for (final side in ['A', 'B']) {
        final id = side == 'A' ? f.teamA : f.teamB;
        final name = id.isEmpty ? '' : t.teamName(id);
        if (m.team(side) == name) continue;
        final club = name.isEmpty ? null : teams.where((x) => x.name.toLowerCase() == name.toLowerCase()).firstOrNull;
        // A different team: the old side's players and roles go too.
        if (side == 'A') {
          m
            ..teamA = name
            ..teamAId = club?.id
            ..squadA = []
            ..captainA = null
            ..keeperA = null;
        } else {
          m
            ..teamB = name
            ..teamBId = club?.id
            ..squadB = []
            ..captainB = null
            ..keeperB = null;
        }
        changed = true;
      }
      if (m.startsAt != f.startsAt) {
        m.startsAt = f.startsAt;
        changed = true;
      }
      if (m.ground != f.ground) {
        m.ground = f.ground;
        changed = true;
      }
      if ((m.details['no_date'] == '1') != f.noDate) {
        if (f.noDate) {
          m.details['no_date'] = '1';
        } else {
          m.details.remove('no_date');
        }
        changed = true;
      }
      if (changed) {
        _refreshMatchCard(m);
        out.add(m);
      }
    }
    return out;
  }

  // ------------------------------------------------------ teams and players

  List<Team> get teams => data.teams;
  Team? get ownTeam => data.teams.where((t) => t.isOwn).firstOrNull;
  Team? team(String? id) => id == null ? null : data.teams.where((t) => t.id == id).firstOrNull;

  /// The club's own side, with a player for each active member. Created the
  /// first time a club opens with this version.
  Future<void> _ensureOwnTeam() async {
    var own = ownTeam;
    if (own == null) {
      final name = club.name.replaceAll(RegExp(r'\s*(cricket\s*)?club\s*$', caseSensitive: false), '').trim();
      own = Team(id: newId(), name: name.isEmpty ? club.name : name, isOwn: true);
      data.teams.add(own);
      await repo!.saveTeam(own);
    }
    final linked = data.players.map((p) => p.memberId).whereType<String>().toSet();
    final add = [
      for (final m in data.members.where((m) => m.active && !linked.contains(m.id)))
        ClubPlayer(id: newId(), teamId: own.id, name: m.name, memberId: m.id)
    ];
    if (add.isNotEmpty) {
      data.players.addAll(add);
      await repo!.savePlayers(add);
    }
  }

  Future<void> saveTeam(Team t) {
    _upsert(data.teams, t, (x) => x.id);
    notifyListeners();
    return _after(repo!.saveTeam(t));
  }

  Future<void> savePlayers(List<ClubPlayer> players) {
    for (final p in players) {
      _upsert(data.players, p, (x) => x.id);
    }
    notifyListeners();
    return _after(repo!.savePlayers(players));
  }

  ClubPlayer? clubPlayer(String? id) => id == null ? null : data.players.where((p) => p.id == id).firstOrNull;

  /// Active players in a team squad, sorted by name (merged players hidden).
  List<ClubPlayer> squadOf(String teamId, {bool includeInactive = false}) => data.players
      .where((p) => p.teamId == teamId && !p.isMerged && (includeInactive || p.active))
      .toList()
    ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

  /// Follows merges: a merged player's id maps to the player it joined.
  String resolve(String id) {
    var cur = id;
    for (var i = 0; i < 5; i++) {
      final p = clubPlayer(cur);
      if (p?.mergedInto == null) return cur;
      cur = p!.mergedInto!;
    }
    return cur;
  }

  /// Display name for any player id: saved players first, then match squads.
  String playerName(String id) {
    final p = clubPlayer(resolve(id));
    if (p != null) return p.name;
    for (final m in data.matches) {
      final x = m.player(id);
      if (x != null) return x.name;
    }
    return id;
  }

  /// Team a player belongs to (saved squad first, then the side they played for).
  String teamNameOf(String id) {
    final p = clubPlayer(resolve(id));
    final t = team(p?.teamId);
    if (t != null) return t.name;
    for (final m in data.matches) {
      final side = m.sideOf(id);
      if (side != null) return m.team(side);
    }
    return '';
  }

  /// Saves a new player to a squad and returns it.
  Future<ClubPlayer> addPlayer(String teamId, String name,
      {PlayerRole role = PlayerRole.none, String? matchId}) async {
    final p = ClubPlayer(id: newId(), teamId: teamId, name: name.trim(), role: role, addedInMatch: matchId);
    await savePlayers([p]);
    return p;
  }

  /// Adds a player to a match side. With [saveToSquad] (the default) a new
  /// player is also saved to that team's squad. Pass [existing] to use a
  /// squad player instead of creating one.
  Future<Player> addMatchPlayer(MatchRecord m, String side, String name,
      {ClubPlayer? existing, bool saveToSquad = true, bool sub = false}) async {
    var cp = existing;
    final teamId = m.teamId(side);
    if (cp == null && saveToSquad && teamId != null) {
      cp = await addPlayer(teamId, name, matchId: m.id);
    }
    final p = Player(cp?.id ?? newId(), cp?.name ?? name.trim(), memberId: cp?.memberId, sub: sub);
    m.squad(side).add(p);
    return p;
  }

  /// Players in [teamId] whose names look like [name].
  List<ClubPlayer> similarIn(String teamId, String name) =>
      squadOf(teamId).where((p) => namesLookSame(p.name, name)).toList();

  /// Pairs in a squad that may be the same person.
  List<(ClubPlayer, ClubPlayer)> duplicatesIn(String teamId) {
    final l = squadOf(teamId);
    final out = <(ClubPlayer, ClubPlayer)>[];
    for (var i = 0; i < l.length; i++) {
      for (var j = i + 1; j < l.length; j++) {
        if (namesLookSame(l[i].name, l[j].name)) out.add((l[i], l[j]));
      }
    }
    return out;
  }

  /// Merges [drop] into [keep]. Stats add up; scorecards show the kept name.
  /// Undo with [unmerge] within 30 days.
  Future<void> mergePlayers(ClubPlayer keep, ClubPlayer drop) async {
    drop
      ..mergedInto = keep.id
      ..mergedAt = DateTime.now();
    if (keep.memberId == null && drop.memberId != null) keep.memberId = drop.memberId;
    await savePlayers([keep, drop]);
    await _renameInMatches(drop.id, keep.name);
  }

  Future<void> unmerge(ClubPlayer drop) async {
    drop
      ..mergedInto = null
      ..mergedAt = null;
    await savePlayers([drop]);
    await _renameInMatches(drop.id, drop.name);
  }

  /// Renames a player in their squad and in every match they played.
  Future<void> renamePlayer(ClubPlayer p, String name) async {
    p.name = name.trim();
    await savePlayers([p]);
    await _renameInMatches(p.id, p.name);
    for (final d in data.players.where((x) => x.mergedInto == p.id)) {
      await _renameInMatches(d.id, p.name);
    }
  }

  Future<void> _renameInMatches(String id, String name) async {
    for (final m in data.matches) {
      final x = m.player(id);
      if (x != null && x.name != name) {
        x.name = name;
        await saveMatch(m);
      }
    }
  }

  /// Stats for every player, merges applied. Worked out once per change,
  /// not on every rebuild of every screen that shows them.
  Map<String, PlayerStats> stats([StatsScope scope = const StatsScope.all()]) => _statsMemo.putIfAbsent(
      '${scope.kind}/${scope.tournamentId}/${scope.year}',
      () => playerStats(data.matches, scope: scope, resolve: resolve));

  final Map<String, Map<String, PlayerStats>> _statsMemo = {};

  @override
  void notifyListeners() {
    _statsMemo.clear();
    super.notifyListeners();
  }

  /// Last time a team played, if ever.
  DateTime? lastPlayed(String teamId) {
    DateTime? d;
    for (final m in data.matches) {
      if (m.teamAId == teamId || m.teamBId == teamId) {
        if (d == null || m.startsAt.isAfter(d)) d = m.startsAt;
      }
    }
    return d;
  }

  // ------------------------------------------------------------ plans

  /// The plans as the admin set them (prices, limits, which features are
  /// Pro). Kept on the phone so the app works offline; the server checks
  /// the same rules.
  Map<String, PlanLimits> plans = {'free': PlanLimits.free, 'pro': PlanLimits.pro};
  PayInfo payInfo = const PayInfo();
  List<PaymentRequest> payments = const [];

  /// What the club may use right now: Pro (paid or trial) or Free.
  PlanLimits get plan => (isPro ? plans['pro'] : plans['free']) ?? (isPro ? PlanLimits.pro : PlanLimits.free);
  PlanLimits get proPlan => plans['pro'] ?? PlanLimits.pro;

  /// A Pro feature by its plan column (live_stream, exports, fund_goals,
  /// auto_reminders, player_stats, brackets).
  bool can(String feature) => plan.has(feature);

  PaymentRequest? get pendingPayment => payments.where((p) => p.pending).firstOrNull;

  /// Paid Pro ended but still works until this day (the grace period), or
  /// null.
  DateTime? get graceUntil {
    final c = club;
    final end = c.planExpiresAt;
    if (c.plan != Plan.pro || end == null || c.inTrial) return null;
    final now = DateTime.now();
    if (end.isAfter(now)) return null;
    final g = end.add(Duration(days: proPlan.graceDays));
    return g.isAfter(now) ? g : null;
  }

  /// Paid Pro ended, but a renewal is waiting for the admin: Pro stays on
  /// (for up to 14 days after it ended).
  bool get keptForReview {
    final c = club;
    final end = c.planExpiresAt;
    if (c.plan != Plan.pro || end == null || pendingPayment == null) return false;
    final now = DateTime.now();
    return end.isBefore(now) && end.isAfter(now.subtract(const Duration(days: 14)));
  }

  /// What the plan needs from the club now, for the Home banner and the
  /// plan card. Null when nothing is due.
  PlanAlert? get planAlert {
    final c = club;
    final now = DateTime.now();
    int daysTo(DateTime d) => d.difference(now).inHours <= 0 ? 0 : (d.difference(now).inHours / 24).ceil();
    if (pendingPayment != null) return null;
    if (c.paidPro && c.planExpiresAt != null && daysTo(c.planExpiresAt!) <= 7) {
      return PlanAlert(PlanAlertKind.proEnding, c.planExpiresAt!, daysTo(c.planExpiresAt!));
    }
    final g = graceUntil;
    if (g != null) return PlanAlert(PlanAlertKind.grace, g, daysTo(g));
    if (c.inTrial && daysTo(c.trialEndsAt!) <= 2) {
      return PlanAlert(PlanAlertKind.trialEnding, c.trialEndsAt!, daysTo(c.trialEndsAt!));
    }
    if (!isPro && c.plan == Plan.pro && c.planExpiresAt != null &&
        c.planExpiresAt!.isAfter(now.subtract(const Duration(days: 14)))) {
      return PlanAlert(PlanAlertKind.ended, c.planExpiresAt!, 0);
    }
    return null;
  }

  /// Trial, free days, rewards and admin changes (payments are in
  /// [payments]); loaded with [refreshBilling].
  List<BillingEvent> billingHistory = const [];
  ReferralInfo? referrals;

  Future<void> _loadCachedPlans() async {
    final p = await SharedPreferences.getInstance();
    final raw = p.getString('plans.v1');
    if (raw == null) return;
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      plans = {
        for (final e in (j['plans'] as Map<String, dynamic>).entries)
          e.key: PlanLimits.fromJson(Map<String, dynamic>.from(e.value as Map))
      };
      payInfo = PayInfo.fromJson(Map<String, dynamic>.from(j['pay'] as Map? ?? const {}));
    } catch (e) {
      debugPrint('cached plans unreadable: $e');
    }
  }

  /// Picks up the plan catalogue, payment accounts, the club's plan and its
  /// payments from the server. Quiet when offline.
  Future<void> refreshBilling() async {
    final r = repo;
    if (r == null) return;
    try {
      final (pl, pay, pays, c) = await (r.loadPlans(), r.loadPayInfo(), r.loadPayments(), r.reloadClub()).wait;
      if (repo != r) return;
      if (pl != null && pl.containsKey('free') && pl.containsKey('pro')) plans = pl;
      if (pay != null) payInfo = pay;
      payments = pays;
      try {
        final (h, ref) = await (r.loadBillingHistory(), r.loadReferrals()).wait;
        billingHistory = h;
        referrals = ref ?? referrals;
      } catch (e) {
        // Older servers have no history yet; the payments still show.
        debugPrint('billing history: $e');
      }
      if (c != null && _snap != null) _snap!.club = c;
      final p = await SharedPreferences.getInstance();
      await p.setString(
          'plans.v1',
          jsonEncode({
            'plans': {for (final e in plans.entries) e.key: e.value.toJson()},
            'pay': payInfo.toJson(),
          }));
      notifyListeners();
    } catch (e) {
      debugPrint('plans refresh failed: $e');
    }
  }

  /// Starts the club's one free trial (the server says no a second time).
  Future<void> startTrial() async {
    final c = await repo!.startTrial(proPlan.trialDays);
    if (c != null) _snap!.club = c;
    notifyListeners();
  }

  /// Sends a manual payment (receipt photo, payer) for the admin to approve.
  Future<void> submitPayment({
    required String period,
    required String method,
    required String payerName,
    required String payerNumber,
    required List<int> receipt,
    required String receiptExt,
    String code = '',
  }) async {
    await repo!.submitPayment(
      period: period,
      method: method,
      payerName: payerName,
      payerNumber: payerNumber,
      receipt: receipt,
      receiptExt: receiptExt,
      code: code,
    );
    payments = await repo!.loadPayments();
    notifyListeners();
  }

  /// What Pro costs for [period] with [code]; throws with the reason when
  /// the code can't be used.
  Future<ProQuote> quotePro(String period, [String code = '']) => repo!.quotePro(period, code, proPlan);

  /// Uses a free-days code: Pro turns on straight away.
  Future<void> redeemPromoDays(String code) async {
    final c = await repo!.redeemPromoDays(code);
    if (c != null && _snap != null) _snap!.club = c;
    await refreshBilling();
    notifyListeners();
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

  /// Where [m] stands with the club's fees today (or on [on]).
  FeeStatus feeStatusOf(Member m, [DateTime? on]) => feeStatus(m, data.entries, on ?? DateTime.now());

  /// The day dues for [month] are worked out on: today for this month, the
  /// last day of an earlier month.
  DateTime _duesDay(DateTime month) {
    final now = DateTime.now();
    final end = DateTime(month.year, month.month + 1, 0);
    return end.isBefore(now) ? end : now;
  }

  /// Active members who owe anything (admission, weekly or monthly fees),
  /// biggest amount first.
  List<DueRow> duesFor(DateTime month) {
    final day = _duesDay(month);
    final out = <DueRow>[
      for (final m in data.members.where((m) => m.active))
        if (feeStatusOf(m, day) case final st when st.owes) DueRow(m, st),
    ];
    out.sort((a, b) => b.owed.compareTo(a.owed));
    return out;
  }

  /// Active members who pay something: a weekly or monthly fee, or an
  /// admission fee that is still due.
  int payingMembers(DateTime month) {
    final day = _duesDay(month);
    return data.members.where((m) {
      if (!m.active) return false;
      final st = feeStatusOf(m, day);
      return st.owes || st.current.paying;
    }).length;
  }

  /// Fees (monthly, weekly and admission) received in [month].
  int collectedFees(DateTime month) => liveEntries
      .where((e) =>
          e.isIn &&
          feeCategories.contains(e.category) &&
          e.date.year == month.year &&
          e.date.month == month.month)
      .fold<int>(0, (s, e) => s + e.amount);

  /// Acts as someone with this role, in tests.
  @visibleForTesting
  String? roleForTest;

  /// The signed-in person's role in this club. On a phone without an
  /// account (demo or local club) the person is the owner.
  String? get myRole {
    if (roleForTest != null) return roleForTest;
    if (!connected) return 'owner';
    for (final c in myClubs) {
      if (c.$1 == club.id) return c.$3;
    }
    return null;
  }

  /// Only the owner sets fees. Others can still record payments.
  bool get canEditFees => myRole == 'owner';

  /// Who changes logos and photos: the people who run the club, not a
  /// member or supporter (a logo shows for everyone, on the stream too).
  bool get canEditPictures => const {'owner', 'admin', 'treasurer', 'scorer'}.contains(myRole);

  /// A player's photo: the member's own when the player is a member, so
  /// one photo shows in every squad, match and the members list.
  PicRef personPic(String playerId) => PicRef.person(clubPlayer(playerId)?.memberId ?? playerId);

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

enum PlanAlertKind { trialEnding, proEnding, grace, ended }

/// Something about the plan to tell the club: [at] is when it happens (the
/// end of the trial, of Pro, of the grace days), [days] how many are left.
class PlanAlert {
  final PlanAlertKind kind;
  final DateTime at;
  final int days;
  const PlanAlert(this.kind, this.at, this.days);
}
