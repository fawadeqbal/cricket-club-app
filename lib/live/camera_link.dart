import 'dart:async';

import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/env.dart';
import '../data/repository.dart';
import 'fans.dart';
import 'live_stream.dart';

/// Where a camera link stands, as the scorer sees it.
enum CameraStatus { waiting, live, reconnecting, lost, ended }

/// One place (page or profile) a link goes live on, as the scorer sees it:
/// waiting for the camera, post made on Facebook, live, failed or ended.
enum PlaceState { waiting, made, live, failed, ended }

/// One place's live video, from the server (live_cameras.lives) and the
/// relay's report (studio.targets).
class LivePlace {
  final String id;
  final bool main;
  final PlaceState state;
  final String error;
  final String? reason; // followers, age, expired ...
  final String? url; // the video on Facebook
  final int? viewers, peak, reactions, comments;
  final DateTime? since, ended;
  const LivePlace({
    required this.id,
    required this.main,
    required this.state,
    this.error = '',
    this.reason,
    this.url,
    this.viewers,
    this.peak,
    this.reactions,
    this.comments,
    this.since,
    this.ended,
  });

  /// How long the video ran, when it has ended.
  Duration? get length => since == null || ended == null ? null : ended!.difference(since!);
}

/// One camera link (a row of live_cameras): another phone or laptop opens
/// `<site>/cam/#<token>` and streams the match to Facebook through the club's
/// relay server, while this phone only scores.
class CameraLink {
  final String id, token, matchId;

  /// The main page or profile. Null on a website-only live, or once the
  /// scorer ended the last Facebook place during the live.
  String? destinationId;

  /// Whether the club website shows the video (the scorer can turn it off
  /// during the live; the score page stays up).
  bool websiteOn = true;

  /// Where the video goes: page, profile or group (from live_destinations).
  /// Null when the app couldn't read it.
  String? destinationKind;

  /// The page or profile's name, as saved in live_destinations.
  String destinationName = '';

  /// The live video's title on Facebook ("Lions vs Eagles").
  String title = '';
  final DateTime createdAt;
  String state; // waiting | live | reconnecting | ended, as the camera page reports it
  Map<String, dynamic> camera; // device, height, kbps, fps, attempt, reconnects, error ...
  Map<String, dynamic> relay; // state: sending | retrying | idle, note
  DateTime? seenAt, liveSince, endedAt;
  DateTime? endAt; // set a minute after the result: the link stops by itself then
  bool stopRequested;
  bool auto; // made by Start match for the club camera
  int seq;
  bool strip, popups;
  LiveFans? fans; // viewers, reactions and comments, from Facebook through the server
  Map<String, dynamic>? savedPoll; // the poll on the strip when this phone last wrote it
  // The relay's studio (when it's on): the stream starts at Go live, before
  // any camera joins, and keeps going while the camera is away.
  DateTime? onAirAt; // the scorer tapped Go live
  String background = 'auto'; // the scorer's choice: auto, camera or score
  Map<String, dynamic> studio = const {}; // what the studio shows: background, output, at
  String note = ''; // one line for viewers on the score screen
  // The drone: the scorer's cut (off, full or corner) and when it goes back
  // by itself (null: when the scorer says). What viewers see is
  // studio['drone_view'], and whether the drone sends is studio['drone'].
  String droneShow = 'off';
  DateTime? droneUntil;
  DateTime? droneCutAt; // when the cut on screen now began (a swap keeps it)
  // More places the camera goes live on (up to two), each place's video as
  // the server says, and the Facebook post (text, first comment).
  List<String> extraDestinations = const [];
  Map<String, dynamic> lives = const {};
  Map<String, dynamic> post = const {};
  // The director: the one scorer's phone whose strip goes on the stream.
  // Known cameras: a secure link goes live only from a device the scorer
  // allowed (pairing QR, or approving it), and new devices may join until
  // joinUntil.
  bool secure = false;
  bool approval = true;
  DateTime? joinUntil;
  String? director; // that phone's device id
  String? directorName;
  DateTime? directorSeenAt;

  CameraLink({
    required this.id,
    required this.token,
    required this.matchId,
    this.destinationId,
    required this.createdAt,
    this.state = 'waiting',
    this.camera = const {},
    this.relay = const {},
    this.seenAt,
    this.liveSince,
    this.endedAt,
    this.endAt,
    this.stopRequested = false,
    this.auto = false,
    this.seq = 0,
    this.strip = true,
    this.popups = true,
  });

  static DateTime? _time(Object? v) => v == null ? null : DateTime.tryParse('$v')?.toLocal();

  factory CameraLink.fromRow(Map<String, dynamic> r) => CameraLink(
        id: '${r['id']}',
        token: '${r['token']}',
        matchId: '${r['match_id'] ?? ''}',
        destinationId: r['destination_id'] as String?,
        createdAt: _time(r['created_at']) ?? DateTime.now(),
        auto: r['auto'] == true,
      )..update(r);

  /// Takes the fresh values from a row read again from the database.
  void update(Map<String, dynamic> r) {
    state = '${r['state'] ?? state}';
    camera = r['camera'] is Map ? Map<String, dynamic>.from(r['camera'] as Map) : camera;
    relay = r['relay'] is Map ? Map<String, dynamic>.from(r['relay'] as Map) : relay;
    seenAt = _time(r['camera_seen_at']) ?? seenAt;
    liveSince = _time(r['live_since']) ?? liveSince;
    endedAt = _time(r['ended_at']) ?? endedAt;
    endAt = _time(r['end_at']) ?? endAt;
    stopRequested = r['stop_requested'] == true || stopRequested;
    if (r['overlay_seq'] is int && (r['overlay_seq'] as int) > seq) seq = r['overlay_seq'] as int;
    if (r['show_strip'] is bool) strip = r['show_strip'] as bool;
    if (r['show_popups'] is bool) popups = r['show_popups'] as bool;
    if (r['fans'] is Map) fans = LiveFans.fromJson(r['fans']) ?? fans;
    if (r['poll'] is Map) savedPoll = Map<String, dynamic>.from(r['poll'] as Map);
    onAirAt = _time(r['on_air_at']) ?? onAirAt;
    if (r['background'] is String) background = r['background'] as String;
    if (r['studio'] is Map) studio = Map<String, dynamic>.from(r['studio'] as Map);
    if (r['note'] is String) note = r['note'] as String;
    if (r['drone_show'] is String) {
      droneShow = r['drone_show'] as String;
      droneUntil = _time(r['drone_until']);
      droneCutAt = _time(r['drone_cut_at']);
    }
    if (r.containsKey('destination_id')) destinationId = r['destination_id'] as String?;
    if (r['website_on'] is bool) websiteOn = r['website_on'] as bool;
    if (r['extra_destinations'] is List) extraDestinations = [for (final x in r['extra_destinations'] as List) '$x'];
    if (r['lives'] is Map) lives = Map<String, dynamic>.from(r['lives'] as Map);
    if (r['post'] is Map) post = Map<String, dynamic>.from(r['post'] as Map);
    if (r['dest'] case {'kind': final String k}) destinationKind = k;
    if (r['dest'] case {'name': final String n}) destinationName = n;
    if (r['title'] is String) title = r['title'] as String;
    if (r['secure'] is bool) secure = r['secure'] as bool;
    if (r['approval'] is bool) approval = r['approval'] as bool;
    joinUntil = _time(r['join_until']) ?? joinUntil;
    if (r.containsKey('director')) director = r['director'] as String?;
    if (r['director_name'] is String) directorName = r['director_name'] as String;
    directorSeenAt = _time(r['director_seen_at']) ?? directorSeenAt;
  }

  /// Every place the link goes live on, the main one first.
  List<String> get placeIds => [?destinationId, ...extraDestinations.where((x) => x != destinationId)];

  /// One place as it stands. The relay reports each place it sends to
  /// (studio.targets); a relay from before several places reports only the
  /// main one, as relay.state.
  LivePlace place(String id) {
    final p = lives[id] is Map ? Map<String, dynamic>.from(lives[id] as Map) : const <String, dynamic>{};
    final main = id == destinationId;
    final target = studio['targets'] is Map ? (studio['targets'] as Map)[id] : null;
    final sending = target == 'sending' ||
        (main && target == null && (relayState == 'sending' || studioOutput == 'sending'));
    final made = p['state'] == 'made';
    final st = p['ended'] != null || status() == CameraStatus.ended
        ? PlaceState.ended
        : target == 'failed' || (p['state'] == 'failed' && !sending)
            ? PlaceState.failed
            : sending && (made || main)
                ? PlaceState.live
                : made
                    ? PlaceState.made
                    : PlaceState.waiting;
    int? n(String k) => (p[k] as num?)?.toInt();
    return LivePlace(
      id: id,
      main: main,
      state: st,
      error: '${p['error'] ?? ''}',
      reason: p['reason'] as String?,
      url: p['url'] as String?,
      viewers: n('viewers'),
      peak: n('peak'),
      reactions: n('reactions'),
      comments: n('comments'),
      since: _time(p['since']),
      ended: _time(p['ended']),
    );
  }

  List<LivePlace> get places => [for (final id in placeIds) place(id)];

  /// Places the scorer ended during the live: no longer sent to, their
  /// video ended on Facebook. Shown as Ended so nothing just disappears.
  List<LivePlace> get endedPlaces => [
        for (final e in lives.entries)
          if (!placeIds.contains(e.key) && e.value is Map && (e.value as Map)['ended'] != null)
            LivePlace(
              id: e.key,
              main: false,
              state: PlaceState.ended,
              url: (e.value as Map)['url'] as String?,
              since: _time((e.value as Map)['since']),
              ended: _time((e.value as Map)['ended']),
            ),
      ];

  /// How many seconds the camera picture reaches the studio late (the
  /// studio holds the score back as much). Null when no camera is shown.
  double? get cameraLag => (studio['camera_lag'] as num?)?.toDouble();

  /// Whether a Facebook post is up now: a place has its post made or is
  /// live. The Facebook post screen (comments, reactions, polls) shows only
  /// then, not before the live starts, after it ends or when every place
  /// failed, and never on a website-only live.
  bool get facebookOn => places.any((p) => p.state == PlaceState.made || p.state == PlaceState.live);

  /// The club website, which the studio always sends first. Null when no
  /// studio has picked the link up (a relay without the studio).
  LivePlace? get website {
    if (studio.isEmpty) return null;
    final at = _time(studio['at']);
    final fresh = at != null && DateTime.now().difference(at).inSeconds <= 45;
    final web = '${studio['web'] ?? studio['output'] ?? ''}';
    final st = status() == CameraStatus.ended
        ? PlaceState.ended
        : web == 'sending' && fresh
            ? PlaceState.live
            : web == 'retrying'
                ? PlaceState.failed
                : PlaceState.waiting;
    return LivePlace(id: 'website', main: false, state: st);
  }

  /// The video goes on a person's profile. Facebook gives apps only the
  /// counts there (viewers, reactions, how many comments): no comment text,
  /// and no liking, answering or hiding comments, so no polls either. Pages
  /// can do all of it.
  bool get onProfile => destinationKind == 'profile';

  /// The director's phone hasn't been heard from for a minute (app closed,
  /// phone dead, no signal): any scorer's phone may carry on.
  bool directorQuiet([DateTime? now]) =>
      directorSeenAt == null || (now ?? DateTime.now()).difference(directorSeenAt!).inSeconds > 60;

  /// Whether the studio is sending this link to Facebook now: it reports at
  /// least every 20 s while it holds the stream.
  bool studioLive([DateTime? now]) {
    final at = _time(studio['at']);
    if (at == null || studio['output'] == 'idle') return false;
    return (now ?? DateTime.now()).difference(at).inSeconds <= 45;
  }

  /// What viewers see, as the studio says: camera, held (the last picture,
  /// up to 15 s after the camera drops) or score (the score screen).
  String get studioBackground => '${studio['background'] ?? ''}';
  String get studioOutput => '${studio['output'] ?? ''}';
  String get studioNote => '${studio['note'] ?? ''}';

  /// The drone's connection, as the studio sees it (relay/studio/studio.js):
  /// none (nothing has come), connecting, nopicture (connected, no picture
  /// after 10 s), ready, weak (under 20 fps), lost (no picture, waiting for
  /// it to reconnect) or gone (lost 2 minutes). none while the studio is off.
  String droneState([DateTime? now]) {
    if (!studioLive(now)) return 'none';
    final s = studio['drone_state'];
    if (s is String && droneStates.contains(s)) return s;
    return studio['drone'] == 'sending' ? 'ready' : 'none'; // a studio from before the states
  }

  static const droneStates = {'none', 'connecting', 'nopicture', 'ready', 'weak', 'lost', 'gone'};

  /// The drone's picture reaches the studio now: it can go on screen.
  bool droneSending([DateTime? now]) => const {'ready', 'weak'}.contains(droneState(now));

  int? get droneFps => (studio['drone_fps'] as num?)?.toInt();

  /// "720p" from the drone's picture size ("1280x720").
  String get droneQuality {
    final m = RegExp(r'^(\d+)x(\d+)$').firstMatch('${studio['drone_size'] ?? ''}');
    return m == null ? '' : '${m.group(2)}p';
  }

  /// When the last drone picture came.
  DateTime? get droneSeen => _time(studio['drone_seen']);

  /// The studio ended the cut on screen now because the drone was lost: it
  /// won't come back on by itself, the scorer starts a new cut.
  bool get droneCutLost {
    final lost = _time(studio['drone_cut_lost']);
    return lost != null && droneCutAt != null && lost.isAtSameMomentAs(droneCutAt!);
  }

  /// What the drone adds on the stream now, as the studio says: off, full
  /// or corner.
  String droneView([DateTime? now]) =>
      studioLive(now) && (studio['drone_view'] == 'full' || studio['drone_view'] == 'corner')
          ? '${studio['drone_view']}'
          : 'off';

  /// The scorer's cut is still on (the time hasn't run out, the drone wasn't
  /// lost on screen).
  bool droneAsked([DateTime? now]) =>
      droneShow != 'off' && !droneCutLost && (droneUntil == null || droneUntil!.isAfter(now ?? DateTime.now()));

  /// When the live video began: Go live, or the camera's first picture.
  DateTime? get onAirSince => switch ((onAirAt, liveSince)) {
        (final a?, final b?) => a.isBefore(b) ? a : b,
        (final a, final b) => a ?? b,
      };

  /// The link the scorer sends to whoever films.
  String get url {
    final base = Env.publicUrl.endsWith('/') ? Env.publicUrl : '${Env.publicUrl}/';
    return '${base}cam/#$token';
  }

  /// The token spaced for reading out: "7KQ4M 2ABXY".
  String get shortCode => token.length == 10 ? '${token.substring(0, 5)} ${token.substring(5)}' : token;

  CameraStatus status([DateTime? now]) {
    now ??= DateTime.now();
    if (stopRequested || state == 'ended') return CameraStatus.ended;
    if (endAt != null && now.isAfter(endAt!)) return CameraStatus.ended;
    final age = seenAt == null ? null : now.difference(seenAt!).inSeconds;
    if (state == 'live' && age != null && age <= 10) return CameraStatus.live;
    if (age != null && age <= 60 && (state == 'live' || state == 'reconnecting')) return CameraStatus.reconnecting;
    if (liveSince != null) return CameraStatus.lost;
    return CameraStatus.waiting;
  }

  /// "Android phone", "iPhone", "Windows laptop" ...
  String get device => '${camera['device'] ?? ''}';
  int get height => (camera['height'] as num?)?.toInt() ?? 0;
  int get kbps => (camera['kbps'] as num?)?.toInt() ?? 0;
  int get attempt => (camera['attempt'] as num?)?.toInt() ?? 0;
  int get reconnects => (camera['reconnects'] as num?)?.toInt() ?? 0;
  int get fps => (camera['fps'] as num?)?.toInt() ?? 0;

  /// The camera page says its network is weak (packets lost, slow round
  /// trip) and has lowered its picture to stay on time.
  bool get weakSignal => camera['weak'] == true;
  int get lossPct => (camera['loss'] as num?)?.toInt() ?? 0;

  /// The lens the camera page films with ("Back camera" ...), when it says.
  String get lens => '${camera['camera'] ?? ''}'.trim();

  /// Whether the camera page sends sound. Null when it hasn't said.
  bool? get mic => camera['mic'] is bool ? camera['mic'] as bool : null;

  /// Battery percent of the filming phone, when its browser tells (Chrome
  /// does; iPhones don't).
  int? get battery {
    final b = camera['battery'];
    return b is Map && b['level'] is num ? (b['level'] as num).round().clamp(0, 100) : null;
  }

  bool get charging {
    final b = camera['battery'];
    return b is Map && b['charging'] == true;
  }

  /// Low enough that the camera may die before the match ends.
  bool get batteryLow => battery != null && battery! <= 20 && !charging;
  String get relayState => '${relay['state'] ?? ''}';
  String get relayNote => '${relay['note'] ?? ''}';
}

/// A device that opened a secure camera link (a row of camera_devices).
class CameraDevice {
  final String id, name, code, via; // via: qr | link
  final String status; // waiting | allowed | denied | removed
  final String decidedName;
  final DateTime? createdAt, lastSeenAt;
  const CameraDevice({
    required this.id,
    required this.name,
    required this.code,
    required this.via,
    required this.status,
    this.decidedName = '',
    this.createdAt,
    this.lastSeenAt,
  });

  factory CameraDevice.fromRow(Map<String, dynamic> r) => CameraDevice(
        id: '${r['id']}',
        name: '${r['name'] ?? ''}'.trim(),
        code: '${r['code'] ?? ''}',
        via: '${r['via'] ?? 'link'}',
        status: '${r['status'] ?? 'waiting'}',
        decidedName: '${r['decided_name'] ?? ''}',
        createdAt: CameraLink._time(r['created_at']),
        lastSeenAt: CameraLink._time(r['last_seen_at']),
      );

  bool get waiting => status == 'waiting';
  bool get allowed => status == 'allowed';
}

/// Keeps the scoring screen's camera link in step with the database: reads
/// how the camera is doing every few seconds, and writes the score strip
/// after every ball for the camera page to draw.
class CameraLinkController extends ChangeNotifier {
  final Repository repo;
  final String matchId;
  final Duration pollEvery;
  CameraLinkController(this.repo, this.matchId, {this.pollEvery = const Duration(seconds: 3)});

  CameraLink? link;
  bool loading = false;
  Object? error;
  Timer? _poll, _push;
  Map<String, dynamic>? _pending; // strip not written yet
  bool _disposed = false;

  // Fans: what the scorer shows of them on the video. The scoring screen
  // adds [fanOverlay] to the strip and pushes it again on [onFansChanged].
  FanSettings fanSettings = FanSettings();
  FanComment? shout; // a comment on the video for [shoutFor]
  FanPoll? poll;
  VoidCallback? onFansChanged;
  Timer? _shoutTimer;
  static const shoutFor = Duration(seconds: 10);
  static const _fanKey = 'fan_settings.v2'; // v2: reactions start off

  bool get available => repo.supportsCameraLinks;

  /// The club's pages and profiles by id: each place's name, kind and who
  /// can watch, for the places list. The scoring screen fills it.
  Map<String, LiveDestination> placeDests = {};

  /// Whether the relay's studio holds the streams (Go live from the app, the
  /// score screen while the camera is away). Asked once at the start.
  bool studioOn = false;

  /// The platform lets live video show on club websites (admin switch).
  /// Off: no Club website row, and nobody can turn it on.
  bool websiteVideo = true;

  /// Devices that opened the link (secure links only), newest first.
  List<CameraDevice> devices = const [];

  /// A device waiting for the scorer to allow it, if any.
  CameraDevice? get asking => devices.where((d) => d.waiting).firstOrNull;

  /// The scorer's choice for new links: a phone that opens the link waits
  /// for approval. Kept on this phone.
  bool approval = true;
  static const _approvalKey = 'camera_approval';

  /// How long a sent link lets new devices join.
  static const joinFor = Duration(minutes: 30);

  /// This phone, as the director channel knows it (kept on the phone).
  String? deviceId;
  static const _deviceKey = 'camera_device_id';

  /// Another scorer's phone sends the strip: this one only watches until
  /// the scorer takes over (or that phone goes quiet for a minute and this
  /// one scores a ball).
  bool get viewOnly {
    final l = active;
    return l != null && l.director != null && deviceId != null && l.director != deviceId && !l.directorQuiet();
  }

  /// This phone sends the strip.
  bool get directing {
    final l = active;
    return l != null && deviceId != null && l.director == deviceId;
  }

  Map<String, dynamic>? _last; // the newest strip this phone made, for Take over
  DateTime? _pendingAt; // when the strip not written yet was made
  Timer? _beat;
  static const beatEvery = Duration(seconds: 20);

  /// Pop-ups and moments older than this are dropped from a strip that waited
  /// offline: viewers get the score, not a four from two overs ago.
  Duration staleMoment = const Duration(seconds: 30);

  /// The link to show: none once it has ended.
  CameraLink? get active => link == null || link!.status() == CameraStatus.ended ? null : link;

  /// The live as viewers have it: live while the camera streams, and also
  /// while the studio sends the live without one (the score screen or the
  /// held picture), so cards and the strip keep going. Null with no link.
  CameraStatus? get streamStatus {
    final l = active;
    if (l == null) return null;
    final st = l.status();
    if (st != CameraStatus.live && studioOn && l.studioLive()) return CameraStatus.live;
    return st;
  }

  Future<void> init() async {
    if (!available) return;
    await _loadFanSettings();
    unawaited(_loadStudio());
    await _loadDevice();
    try {
      final row = await repo.loadCameraLink(matchId);
      if (row != null) {
        link = CameraLink.fromRow(row);
        poll = FanPoll.fromJson(link!.savedPoll); // a poll still running after the app restarted
        _startPolling();
        _notify();
      }
    } catch (e) {
      debugPrint('camera link load failed: $e');
    }
  }

  Future<void> _loadDevice() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      approval = prefs.getBool(_approvalKey) ?? true;
      deviceId = prefs.getString(_deviceKey);
      if (deviceId == null) {
        final r = Random.secure();
        deviceId = List.generate(16, (_) => r.nextInt(16).toRadixString(16)).join();
        await prefs.setString(_deviceKey, deviceId!);
      }
    } catch (_) {
      final r = Random();
      deviceId ??= List.generate(16, (_) => r.nextInt(16).toRadixString(16)).join();
    }
  }

  Future<void> _loadStudio() async {
    try {
      studioOn = await repo.cameraStudio();
      websiteVideo = await repo.cameraWebsite();
      _notify();
    } catch (_) {
      // Off: the camera page sends the stream itself.
    }
  }

  Future<void> _loadFanSettings() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_fanKey);
      if (raw != null) fanSettings = FanSettings.fromJson(jsonDecode(raw));
    } catch (_) {
      // Defaults.
    }
  }

  /// The fans' part of the strip: what to show, the comment on the video,
  /// and the poll.
  Map<String, dynamic> get fanOverlay => {
        'fans': fanSettings.videoJson(),
        if (shout case final c?) 'shout': {'name': c.who, 'text': c.text},
        'poll': ?poll?.toJson(),
      };

  /// Turns the viewer count, reactions or comments on the video on or off,
  /// and sets which comments go into the match commentary.
  Future<void> setFans(
      {bool? viewers, bool? reactions, String? comments, String? commentary, bool? shortNames}) async {
    if (viewers != null) fanSettings.viewers = viewers;
    if (reactions != null) fanSettings.reactions = reactions;
    if (comments != null) fanSettings.comments = comments;
    if (commentary != null) fanSettings.commentary = commentary;
    if (shortNames != null) fanSettings.shortNames = shortNames;
    _fansChanged();
    try {
      await (await SharedPreferences.getInstance()).setString(_fanKey, jsonEncode(fanSettings.toJson()));
    } catch (_) {
      // Kept for this match only.
    }
  }

  /// Puts a fan's comment on the video for a few seconds.
  void showComment(FanComment c) {
    _shoutTimer?.cancel();
    shout = c;
    _shoutTimer = Timer(shoutFor, () {
      shout = null;
      _fansChanged();
    });
    _fansChanged();
  }

  void hideComment() {
    _shoutTimer?.cancel();
    shout = null;
    _fansChanged();
  }

  /// The live video on Facebook, to open in the Facebook app. Null when the
  /// server can't tell.
  Future<String?> liveUrl() async {
    final l = active;
    if (l == null) return null;
    try {
      return await repo.fanLiveUrl(l.id);
    } catch (_) {
      return null;
    }
  }

  /// Likes, hides or answers a comment on Facebook, comments as the club, or
  /// changes or deletes one of the club's own (action: like, unlike, hide,
  /// unhide, reply, post, edit, delete). Null when done, else what went
  /// wrong.
  Future<String?> fanAct(String action, {FanComment? comment, String? message}) async {
    final l = active;
    if (l == null) return null;
    try {
      final r = await repo.fanAct(l.id, action, comment: comment?.id, message: message);
      if (r == null) return '';
      if (r['ok'] != true) return '${r['error'] ?? ''}';
      await refresh();
      return null;
    } catch (e) {
      return '';
    }
  }

  /// Starts a poll: fans answer by commenting a number.
  void startPoll(FanPoll p) {
    poll = p;
    _fansChanged();
  }

  /// Stops counting votes. The result stays for the innings break card.
  void endPoll() {
    final p = poll;
    if (p == null || !p.open) return;
    p.until = DateTime.now();
    _fansChanged();
  }

  /// Takes the poll off the video altogether.
  void clearPoll() {
    poll = null;
    _fansChanged();
  }

  void _fansChanged() {
    _notify();
    onFansChanged?.call();
  }

  /// Makes the match's link from a whole row (LivePlan.linkRow): the
  /// places, the post, who films. Stops an older link first.
  Future<CameraLink> createRow(Map<String, dynamic> row) async {
    loading = true;
    error = null;
    _notify();
    try {
      final old = link;
      if (old != null && old.status() != CameraStatus.ended) {
        await repo.updateCameraLink(old.id, {'stop_requested': true});
      }
      final made = await repo.createCameraLink({...row, 'match_id': matchId});
      if (made == null) throw StateError('no camera links here');
      link = CameraLink.fromRow(made);
      _startPolling();
      return link!;
    } catch (e) {
      error = e;
      rethrow;
    } finally {
      loading = false;
      _notify();
    }
  }

  /// Asks Facebook again, now, for every place that failed.
  Future<void> retry() async {
    final l = active;
    if (l == null) return;
    await repo.cameraRetry(l.id);
    await refresh();
  }

  /// Shows or hides the video on the club website. The score page stays
  /// up; viewers there see the score until the video comes back.
  Future<void> setWebsite(bool on) async {
    final l = active;
    if (l == null || l.websiteOn == on) return;
    l.websiteOn = on;
    _notify();
    try {
      await repo.updateCameraLink(l.id, {'website_on': on});
    } catch (e) {
      l.websiteOn = !on;
      _notify();
      rethrow;
    }
  }

  /// Whether [id] can be ended on its own: any extra place, and the main
  /// one once it is the last Facebook place left.
  bool canEndPlace(String id) {
    final l = active;
    if (l == null || !l.placeIds.contains(id)) return false;
    return id != l.destinationId || l.placeIds.length == 1;
  }

  /// Stops sending to one place. During the live the server ends its video
  /// on Facebook for good; before Go live the place is simply left out.
  Future<void> endPlace(String id) async {
    final l = active;
    if (l == null || !canEndPlace(id)) return;
    final was = (l.destinationId, l.extraDestinations);
    final main = id == l.destinationId;
    if (main) {
      l.destinationId = null;
    } else {
      l.extraDestinations = [for (final x in l.extraDestinations) if (x != id) x];
    }
    _notify();
    try {
      await repo.updateCameraLink(
        l.id,
        main ? {'destination_id': null} : {'extra_destinations': l.extraDestinations},
      );
    } catch (e) {
      l.destinationId = was.$1;
      l.extraDestinations = was.$2;
      _notify();
      rethrow;
    }
    await refresh();
  }

  Future<CameraLink> create({
    required String destinationId,
    required String title,
    String subtitle = '',
    Map<String, dynamic>? overlay,
  }) async {
    loading = true;
    error = null;
    _notify();
    try {
      // One link at a time for a match: stop an older one first.
      final old = link;
      if (old != null && old.status() != CameraStatus.ended) {
        await repo.updateCameraLink(old.id, {'stop_requested': true});
      }
      final row = await repo.createCameraLink({
        'match_id': matchId,
        'destination_id': destinationId,
        'title': title.length > 120 ? title.substring(0, 120) : title,
        'subtitle': subtitle.length > 160 ? subtitle.substring(0, 160) : subtitle,
        'overlay': ?overlay,
        if (overlay != null) 'overlay_seq': 1,
        'secure': true,
        'approval': approval,
        'join_until': DateTime.now().add(joinFor).toUtc().toIso8601String(),
      });
      if (row == null) throw StateError('no camera links here');
      link = CameraLink.fromRow(row);
      _startPolling();
      return link!;
    } catch (e) {
      error = e;
      rethrow;
    } finally {
      loading = false;
      _notify();
    }
  }

  /// Sends the strip to the camera page (or the studio), at most a few
  /// times a second. Only the director's phone writes; another scorer's
  /// phone keeps the strip for Take over.
  void pushOverlay(Map<String, dynamic> json) {
    if (active == null) return;
    _last = json;
    if (viewOnly) return;
    _pending = json;
    _pendingAt = DateTime.now();
    _push ??= Timer(const Duration(milliseconds: 250), _flush);
  }

  Future<void> _flush() async {
    _push = null;
    final l = active;
    var json = _pending;
    if (l == null || json == null) return;
    final madeAt = _pendingAt ?? DateTime.now();
    _pending = null;
    if (DateTime.now().difference(madeAt) > staleMoment) {
      json = Map.of(json)
        ..remove('popup')
        ..remove('moment');
    }
    try {
      await _direct(l, json);
    } catch (e) {
      // Offline: try again shortly with the newest strip.
      if (_pending == null) {
        _pending = json;
        _pendingAt = madeAt;
      }
      if (!_disposed) _push ??= Timer(const Duration(seconds: 3), _flush);
    }
  }

  /// Writes through the director channel: the strip goes on only if this
  /// phone is (or may become) the director.
  Future<bool> _direct(CameraLink l, Map<String, dynamic>? json, {bool take = false}) async {
    if (deviceId == null) await _loadDevice();
    final device = deviceId!;
    final r = await repo.cameraDirect(l.id, device, overlay: json, seq: json == null ? null : l.seq + 1, take: take);
    if (r == null) return false;
    if (r['seq'] is int && (r['seq'] as int) > l.seq) l.seq = r['seq'] as int;
    if (r['director_name'] is String) l.directorName = r['director_name'] as String;
    final ok = r['ok'] == true;
    if (ok) {
      l.director = device;
      l.directorSeenAt = DateTime.now();
      _beat ??= Timer.periodic(beatEvery, (_) => _heartbeat());
    } else {
      if (r['director_seen_at'] != null) l.directorSeenAt = DateTime.tryParse('${r['director_seen_at']}')?.toLocal();
      l.director = 'other';
      _pending = null;
    }
    _notify();
    return ok;
  }

  /// Tells the server this phone is still directing, so a quiet over doesn't
  /// look like a phone that died.
  Future<void> _heartbeat() async {
    final l = active;
    if (l == null || !directing || _pending != null) return;
    try {
      await _direct(l, null);
    } catch (_) {
      // Offline: the next ball or beat tries again.
    }
  }

  /// Makes this phone the director: its strip goes on the stream now, and
  /// the other phone becomes view only.
  Future<void> takeOver() async {
    final l = active;
    if (l == null) return;
    final ok = await _direct(l, _last, take: true);
    if (!ok) throw StateError('take over refused');
  }

  /// One line for viewers on the score screen ("Rain delay, back at 4:30").
  Future<void> setNote(String text) async {
    final l = active;
    if (l == null) return;
    final t = text.trim();
    final v = t.length > 80 ? t.substring(0, 80) : t;
    await repo.updateCameraLink(l.id, {'note': v});
    l.note = v;
    _notify();
  }

  Future<void> setStrip({bool? strip, bool? popups}) async {
    final l = active;
    if (l == null) return;
    if (strip != null) l.strip = strip;
    if (popups != null) l.popups = popups;
    _notify();
    await repo.updateCameraLink(l.id, {
      'show_strip': ?strip,
      'show_popups': ?popups,
    });
  }

  /// Starts the live video now, before the camera joins: the studio shows
  /// "Starting soon", then the score screen, until the camera's picture comes.
  Future<void> goLive() async {
    final l = active;
    if (l == null || l.onAirAt != null) return;
    l.onAirAt = DateTime.now();
    _notify();
    try {
      await repo.updateCameraLink(l.id, {'on_air_at': l.onAirAt!.toUtc().toIso8601String()});
    } catch (e) {
      l.onAirAt = null;
      _notify();
      rethrow;
    }
  }

  /// What viewers see: auto (the camera when there is one, else the score
  /// screen), camera, or score.
  Future<void> setBackground(String mode) async {
    final l = active;
    if (l == null || !const {'auto', 'camera', 'score'}.contains(mode)) return;
    final was = l.background;
    l.background = mode;
    _notify();
    try {
      await repo.updateCameraLink(l.id, {'background': mode});
    } catch (e) {
      l.background = was;
      _notify();
      rethrow;
    }
  }

  /// Cuts to the drone: [view] full (the drone takes the screen) or corner
  /// (small, top left), for [length] (null: until [droneBack]). The studio
  /// goes back by itself when the time is up or the drone stops sending.
  Future<void> showDrone(String view, Duration? length) async {
    final l = active;
    if (l == null || !const {'full', 'corner'}.contains(view)) return;
    final was = (l.droneShow, l.droneUntil, l.droneCutAt);
    l.droneShow = view;
    l.droneUntil = length == null ? null : DateTime.now().add(length);
    // A new cut: one the drone's loss ended stays ended in the studio.
    l.droneCutAt = DateTime.now();
    _notify();
    try {
      await repo.updateCameraLink(l.id, {
        'drone_show': view,
        'drone_until': l.droneUntil?.toUtc().toIso8601String(),
        'drone_cut_at': l.droneCutAt!.toUtc().toIso8601String(),
      });
    } catch (e) {
      l.droneShow = was.$1;
      l.droneUntil = was.$2;
      l.droneCutAt = was.$3;
      _notify();
      rethrow;
    }
  }

  /// Full screen ⇄ corner while the drone is on screen: the same cut, the
  /// same time left.
  Future<void> swapDrone() async {
    final l = active;
    if (l == null || !l.droneAsked()) return;
    final was = l.droneShow;
    final to = was == 'full' ? 'corner' : 'full';
    l.droneShow = to;
    _notify();
    try {
      await repo.updateCameraLink(l.id, {'drone_show': to});
    } catch (e) {
      l.droneShow = was;
      _notify();
      rethrow;
    }
  }

  /// When this phone gave out the drone address for a link (the app says
  /// Waiting from then on, and offers help after a minute of nothing).
  final Map<String, DateTime> droneSharedAt = {};

  void markDroneShared() {
    final l = active;
    if (l == null || droneSharedAt.containsKey(l.id)) return;
    // No notify: it's called while the drone sheet opens (in a build), and
    // the screens that show it tick every second.
    droneSharedAt[l.id] = DateTime.now();
  }

  /// Back to the ground camera now.
  Future<void> droneBack() async {
    final l = active;
    if (l == null) return;
    l.droneShow = 'off';
    l.droneUntil = null;
    _notify();
    await repo.updateCameraLink(l.id, {'drone_show': 'off', 'drone_until': null});
  }

  /// Where the drone streams: {server, key, url}. Null when unknown.
  Future<Map<String, dynamic>?> droneAddress() async {
    final l = active;
    if (l == null) return null;
    return repo.droneAddress(l.id);
  }

  /// The pairing QR's address: a code that works once, for 2 minutes.
  /// Null when the database can't pair (the QR then shows the link).
  Future<({String url, DateTime until})?> pairing() async {
    final l = active;
    if (l == null) return null;
    final r = await repo.cameraPairCode(l.id);
    final code = r?['code'];
    if (code is! String || code.isEmpty) return null;
    l.secure = true;
    final base = Env.publicUrl.endsWith('/') ? Env.publicUrl : '${Env.publicUrl}/';
    return (
      url: '${base}cam/#pair-$code',
      until: DateTime.tryParse('${r?['until']}')?.toLocal() ?? DateTime.now().add(const Duration(minutes: 2)),
    );
  }

  /// Sending the link again lets new devices join for another 30 minutes.
  Future<void> renewJoin() async {
    final l = active;
    if (l == null || !l.secure) return;
    l.joinUntil = DateTime.now().add(joinFor);
    try {
      await repo.updateCameraLink(l.id, {'join_until': l.joinUntil!.toUtc().toIso8601String()});
    } catch (_) {
      // The link still works for devices already allowed.
    }
  }

  /// Whether a phone that opens the link must wait for the scorer. Kept as
  /// this phone's choice for new links too.
  Future<void> setApproval(bool on) async {
    approval = on;
    final l = active;
    if (l != null) l.approval = on;
    _notify();
    try {
      await (await SharedPreferences.getInstance()).setBool(_approvalKey, on);
    } catch (_) {
      // For this match only.
    }
    if (l != null) await repo.updateCameraLink(l.id, {'approval': on});
  }

  /// Lets a waiting device film. False when another one already may.
  Future<bool> allow(CameraDevice d) async {
    final r = await repo.cameraDecide(d.id, true);
    await _loadDevices();
    return r?['ok'] != false;
  }

  Future<void> deny(CameraDevice d) async {
    await repo.cameraDecide(d.id, false);
    await _loadDevices();
  }

  /// Ends a device's pass: it stops filming at once and can't come back.
  Future<void> remove(CameraDevice d) async {
    await repo.cameraRemove(d.id);
    await _loadDevices();
  }

  Future<void> _loadDevices() async {
    final l = active;
    if (l == null || !l.secure) return;
    try {
      devices = [for (final r in await repo.cameraDevices(l.id)) CameraDevice.fromRow(r)];
      _notify();
    } catch (_) {
      // Keep the last list.
    }
  }

  /// Ends the link [after] from now (a minute after the result), even if
  /// this phone is closed by then: the camera page stops at that time.
  Future<void> endAfter(Duration after) async {
    final l = active;
    if (l == null) return;
    l.endAt = DateTime.now().add(after);
    await repo.updateCameraLink(l.id, {'end_at': l.endAt!.toUtc().toIso8601String()});
  }

  /// Stops the camera: its page ends the stream within a couple of seconds.
  Future<void> end() async {
    final l = link;
    if (l == null) return;
    final neverCame = l.status() == CameraStatus.waiting;
    l.stopRequested = true;
    _notify();
    await repo.updateCameraLink(l.id, {
      'stop_requested': true,
      if (neverCame) 'state': 'ended',
      if (neverCame) 'ended_at': DateTime.now().toUtc().toIso8601String(),
    });
  }

  void _startPolling() {
    _poll?.cancel();
    _poll = Timer.periodic(pollEvery, (_) => refresh());
  }

  Future<void> refresh() async {
    final l = link;
    if (l == null || _disposed) return;
    try {
      final row = await repo.cameraLinkStatus(l.id);
      if (row == null) {
        link = null;
        _poll?.cancel();
      } else {
        l.update(row);
        if (l.status() == CameraStatus.ended && l.endedAt != null) _poll?.cancel();
      }
      _notify();
      await _loadDevices();
    } catch (_) {
      // Keep the last known state; the next poll tries again.
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _poll?.cancel();
    _push?.cancel();
    _beat?.cancel();
    _shoutTimer?.cancel();
    if (_pending != null) unawaited(_flush());
    super.dispose();
  }
}
