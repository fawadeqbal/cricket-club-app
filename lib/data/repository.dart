import '../models/models.dart';

/// A refusal the server explains in words a person can read (for example
/// Facebook's reason for not starting a live video).
class ServerMessage implements Exception {
  final String message;
  const ServerMessage(this.message);
  @override
  String toString() => message;
}

class Snapshot {
  Club club;
  List<Member> members;
  List<MoneyEntry> entries;
  List<FundGoal> goals;
  List<MatchRecord> matches;
  List<Tournament> tournaments;
  List<Team> teams;
  List<ClubPlayer> players;
  Snapshot({
    required this.club,
    List<Member>? members,
    List<MoneyEntry>? entries,
    List<FundGoal>? goals,
    List<MatchRecord>? matches,
    List<Tournament>? tournaments,
    List<Team>? teams,
    List<ClubPlayer>? players,
  })  : teams = teams ?? [],
        players = players ?? [],
        members = members ?? [],
        entries = entries ?? [],
        goals = goals ?? [],
        matches = matches ?? [],
        tournaments = tournaments ?? [];

  Map<String, dynamic> toJson() => {
        'club': club.toJson(),
        'members': members.map((e) => e.toJson()).toList(),
        'entries': entries.map((e) => e.toJson()).toList(),
        'goals': goals.map((e) => e.toJson()).toList(),
        'matches': matches.map((e) => e.toJson()).toList(),
        'tournaments': tournaments.map((e) => e.toJson()).toList(),
        'teams': teams.map((e) => e.toJson()).toList(),
        'players': players.map((e) => e.toJson()).toList(),
      };

  factory Snapshot.fromJson(Map<String, dynamic> j) {
    List<Map<String, dynamic>> l(String k) => ((j[k] as List?) ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    return Snapshot(
      club: Club.fromJson(Map<String, dynamic>.from(j['club'] as Map)),
      members: l('members').map(Member.fromJson).toList(),
      entries: l('entries').map(MoneyEntry.fromJson).toList(),
      goals: l('goals').map(FundGoal.fromJson).toList(),
      matches: l('matches').map(MatchRecord.fromJson).toList(),
      tournaments: l('tournaments').map(Tournament.fromJson).toList(),
      teams: l('teams').map(Team.fromJson).toList(),
      players: l('players').map(ClubPlayer.fromJson).toList(),
    );
  }
}

/// Storage behind the app. [LocalRepository] keeps everything on the phone;
/// [SupabaseRepository] keeps a local cache and writes through to Supabase.

/// The Android app's own link scheme: Facebook Login's tab comes back to
/// that scheme's facebook address and closes.
const fbReturnScheme = 'com.cricketclubmanager.app';

/// What a swipe can delete. Ledger entries are never deleted: they are
/// voided so the club's totals can always be checked.
enum DeleteKind {
  member('club_members'),
  goal('fund_goals'),
  tournament('tournaments'),
  team('teams'),
  player('players');

  /// The table the row lives in on the server.
  final String table;
  const DeleteKind(this.table);
}

abstract class Repository {
  String get label;
  bool get isRemote;

  /// Number of writes waiting to reach the server (0 for local storage).
  int get pending => 0;

  /// True when writes are waiting and the last try to send them failed
  /// (no internet, or the server is down). They are retried by themselves.
  bool get behind => false;

  /// Stops any background work (the club was closed).
  void close() {}

  /// Puts a logo in the club's public "logos" storage, for the live stream.
  /// [path] is "kind/name.ext" inside the club's folder. Returns its public
  /// address, or null where there is no server (demo, a local club).
  Future<String?> uploadLogo(String path, List<int> bytes) async => null;

  Future<Snapshot> load();
  Future<void> saveClub(Club c);
  Future<void> saveMember(Member m);
  Future<void> saveEntry(MoneyEntry e);
  Future<void> saveGoal(FundGoal g);
  Future<void> saveMatch(MatchRecord m);
  Future<void> deleteMatch(String id);
  Future<void> saveTournament(Tournament t);
  Future<void> saveTeam(Team t);
  Future<void> savePlayers(List<ClubPlayer> players);

  /// Removes one row of [kind] for good (a swipe to delete).
  Future<void> deleteRow(DeleteKind kind, String id);

  /// The club's saved Facebook live destinations (rows with id, name, kind,
  /// stream_key). Null when this storage keeps them only on the phone.
  /// Throws when the server can't be reached.
  Future<List<Map<String, dynamic>>?> loadLiveDestinations() async => null;
  Future<void> saveLiveDestination(Map<String, dynamic> row) async {}
  Future<void> deleteLiveDestination(String id) async {}

  /// Camera links (live_cameras): another phone or laptop films the match
  /// through a web page while this phone scores. Only the club's database
  /// can hold them, so storage on the phone says no.
  bool get supportsCameraLinks => false;

  /// Makes a link for [row] (match_id, destination_id, title, subtitle,
  /// overlay) and returns the saved row with its token.
  Future<Map<String, dynamic>?> createCameraLink(Map<String, dynamic> row) async => null;

  /// The match's newest link that hasn't been stopped, if any.
  Future<Map<String, dynamic>?> loadCameraLink(String matchId) async => null;

  /// The link's row as it is now (state, camera, relay ...).
  Future<Map<String, dynamic>?> cameraLinkStatus(String id) async => null;
  Future<void> updateCameraLink(String id, Map<String, dynamic> fields) async {}

  /// Writes the strip through the director channel (camera_direct): only
  /// one scorer's phone at a time. Returns {ok, seq, director_name}. Here,
  /// with no server, every phone directs.
  Future<Map<String, dynamic>?> cameraDirect(String id, String device,
      {Map<String, dynamic>? overlay, int? seq, bool take = false}) async {
    if (overlay != null) await updateCameraLink(id, {'overlay': overlay, 'overlay_seq': ?seq});
    return {'ok': true, 'seq': ?seq};
  }

  /// Known cameras for a secure link (camera_devices), newest first.
  Future<List<Map<String, dynamic>>> cameraDevices(String linkId) async => const [];

  /// A pairing code for the QR: {code, until}. Null where pairing isn't there.
  Future<Map<String, dynamic>?> cameraPairCode(String linkId) async => null;
  Future<Map<String, dynamic>?> cameraDecide(String deviceId, bool allow) async => null;
  Future<void> cameraRemove(String deviceId) async {}

  /// Likes, hides or answers a comment on the live video, comments as the
  /// club, or changes or deletes the club's own (fan_act). Returns {ok, error?}.
  Future<Map<String, dynamic>?> fanAct(String linkId, String action, {String? comment, String? message}) async => null;

  /// The address of the link's live video on Facebook (fan_live_url), or null.
  Future<String?> fanLiveUrl(String linkId) async => null;

  /// Every camera link a match had, oldest first, with each place's video
  /// (lives), for the list of Facebook videos after the match.
  Future<List<Map<String, dynamic>>> cameraLinksForMatch(String matchId) async => const [];

  /// Asks Facebook again, now, for every place of the link that failed.
  Future<void> cameraRetry(String id) async {}

  /// Where a drone streams for this link: {server, key, url} (RTMP). Null
  /// when the relay has no address.
  Future<Map<String, dynamic>?> droneAddress(String id) async => null;

  /// Whether Facebook lets a page or profile go live through apps now
  /// (fb_check_live). [force] makes a profile's hidden test video.
  Future<Map<String, dynamic>?> fbCheckLive(String destinationId, {bool force = false}) async => null;

  /// Checks the club's pages not checked for a while (fb_check_lives).
  Future<void> fbCheckLives() async {}

  /// Whether the relay's studio holds the streams (relay_private.config.studio).
  Future<bool> cameraStudio() async => false;

  /// The club's Facebook live setup (club_live): default page, what happens
  /// when a match starts and ends, and the club camera link. Null when none
  /// is saved yet, or this storage can't hold it.
  Future<Map<String, dynamic>?> loadClubLive() async => null;

  /// A one-time code for one Facebook Login that offers the person's profile
  /// and every page they manage (through the fb-oauth Edge Function). Null
  /// where there is no server.
  Future<String?> fbConnectStart() async => null;

  /// The URL that starts Facebook Login for [state]. When Facebook is done
  /// the tab goes to [fbReturnScheme]://facebook?choice=... (or ?error=...).
  String fbConnectUrl(String state) => '';

  /// The same login for [state] on another device (a phone or computer on
  /// Wi-Fi), for when Facebook won't load in this phone's tab. That page
  /// ends there; this phone waits with [fbConnectResult].
  String fbConnectElsewhereUrl(String state) => '';

  /// While the login happens on another device: {state: ok, choice} once
  /// Facebook is done, {state: waiting} until then, {state: expired} after
  /// 30 minutes.
  Future<Map<String, dynamic>?> fbConnectResult(String state) async => null;

  /// After the login: the Facebook account and its profile and pages to
  /// pick from ({state, account: {id, name}, items: [{id, name, kind,
  /// category, on}]}), without tokens.
  Future<Map<String, dynamic>?> fbConnectOptions(String choice) async => null;

  /// Keeps the picked ids as places to go live and drops the account's others.
  Future<Map<String, dynamic>?> fbConnectChoose(String choice, List<String> ids) async => null;

  /// A new live video on a connected page, for a phone streaming this match:
  /// the address to send the video to.
  Future<String?> fbStreamUrl(String destinationId, String title, String description) async => null;

  /// This phone's live video for [matchId] on a connected page or profile:
  /// the one it had while Facebook still takes it (the same post carries
  /// on), else a new one. {url, live_id, resumed}; null where there is no
  /// server.
  Future<Map<String, dynamic>?> fbPhoneLive(String destinationId, String matchId, String title, String description) async {
    final url = await fbStreamUrl(destinationId, title, description);
    return url == null ? null : {'url': url};
  }

  /// The app is open and wants this live (every few seconds), with the
  /// score for the relay's score screen when it changed; or, with [away],
  /// the app is going to the background, so the relay steps in at once.
  /// {stand_in: starting | sending | null, mode} or {ended: true}; null
  /// where there is no server, or one from before the score screen.
  Future<Map<String, dynamic>?> fbPhoneSeen(String liveId, {Map<String, dynamic>? overlay, bool away = false}) async =>
      null;

  /// The scorer's choice for this phone's live: 'auto' (camera on) or
  /// 'score' (camera off: the relay sends the score screen to the same
  /// live). {mode, stand_in, wait} or {ended: true}; null where there is no
  /// server.
  Future<Map<String, dynamic>?> fbPhoneMode(String liveId, String mode, {Map<String, dynamic>? overlay}) async =>
      null;

  /// Ends this phone's live video on Facebook (the scorer ended the live, or
  /// the phone couldn't start it).
  Future<void> fbPhoneEnd(String liveId) async {}

  /// Saves [fields] (destination_id, auto_start, show_strip, show_popups,
  /// end_after_result) and returns the whole row, with the camera token.
  Future<Map<String, dynamic>?> saveClubLive(Map<String, dynamic> fields) async => null;

  // ------------------------------------------------------------ plans

  /// The plan catalogue (free, pro) as the admin set it in the admin panel.
  /// Null where there is no server: the app's defaults apply.
  Future<Map<String, PlanLimits>?> loadPlans() async => null;

  /// The accounts to pay into for Pro. Null where there is no server.
  Future<PayInfo?> loadPayInfo() async => null;

  /// The club's payments sent for checking, newest first.
  Future<List<PaymentRequest>> loadPayments() async => const [];

  /// Starts the club's one free trial and returns the club as it is now.
  Future<Club?> startTrial(int days) async => null;

  /// Sends a payment for the admin to check: the receipt photo, who paid
  /// and from which number.
  Future<void> submitPayment({
    required String period,
    required String method,
    required String payerName,
    required String payerNumber,
    required List<int> receipt,
    required String receiptExt,
    String code = '',
  }) async =>
      throw UnsupportedError('Payments need the club to be online.');

  /// The price for [period] with [code] (a promo or invite code, or none).
  /// Throws with a message to show when the code can't be used. Without a
  /// server only the plan price is known and codes can't be checked.
  Future<ProQuote> quotePro(String period, String code, PlanLimits pro) async {
    if (code.trim().isNotEmpty) throw UnsupportedError('Codes need the club to be online.');
    return ProQuote(period: period, list: period == 'year' ? pro.priceYear : pro.priceMonth);
  }

  /// Uses a free-days code and returns the club as it is now.
  Future<Club?> redeemPromoDays(String code) async =>
      throw UnsupportedError('Codes need the club to be online.');

  /// The club's plan history apart from payments (trial, free days,
  /// rewards, admin changes), newest first.
  Future<List<BillingEvent>> loadBillingHistory() async => const [];

  /// Saves the club that invited this one, from its invite code. Throws
  /// with a message to show when the code can't be used.
  Future<SignupCode> setClubReferrer(String code) async =>
      throw UnsupportedError('Codes need the club to be online.');

  /// The club's invite code and the clubs that used it. Null offline.
  Future<ReferralInfo?> loadReferrals() async => null;

  /// The club's row from the server (plan, trial), or null.
  Future<Club?> reloadClub() async => null;

  /// Retry queued writes. Returns true when everything is synced.
  Future<bool> sync() async => true;
}
