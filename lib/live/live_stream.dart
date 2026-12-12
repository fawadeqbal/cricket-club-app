import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/repository.dart';
import '../data/seed.dart' as seed;

/// Facebook's RTMPS ingest. The stream key from Live Producer goes after it.
const facebookServer = 'rtmps://live-api-s.facebook.com:443/rtmp/';

enum LiveState { off, preview, connecting, live, reconnecting, failed }

/// A saved place to stream to: a Facebook page, profile or group and its
/// stream key. Set up once, then picked each time. A page connected with
/// Facebook Login has no key: the server starts a live video on it for each
/// match, public straight away.
class LiveDestination {
  String id;
  String name; // the scorer's own label, e.g. "Lions CC page"
  String kind; // page, profile, group
  String key; // stream key, or a full rtmp(s):// URL
  String? fbPageId; // connected with Facebook Login
  String audience; // who can watch a connected one: public, friends, only_me
  bool pending; // changed on this phone, not yet saved to the club's database
  // The Facebook account it was connected with, to list pages under it.
  String? accountId, accountName;
  // Whether Facebook lets it go live through apps, as the server last found:
  // {ok, reason (followers | age | expired | unknown), n, at}. Facebook asks
  // for 100 followers and an account at least 60 days old.
  int? followers; // a page's followers
  Map<String, dynamic>? liveCheck;
  String? cap; // a profile's videos can't be more public than this (friends, only_me)

  LiveDestination(
      {required this.id,
      this.name = '',
      this.kind = 'page',
      this.key = '',
      this.fbPageId,
      this.audience = 'public',
      this.pending = false,
      this.accountId,
      this.accountName,
      this.followers,
      this.liveCheck,
      this.cap});

  /// Goes live by itself, with no Go live button in Facebook.
  bool get connected => (fbPageId ?? '').isNotEmpty;

  /// Something to stream to: a connected page or a key.
  bool get usable => connected || key.trim().isNotEmpty;

  /// Why Facebook won't let it go live now (followers, age, expired), or
  /// null when it can, or nobody knows yet.
  String? get blocked => liveCheck?['ok'] == false ? '${liveCheck?['reason'] ?? 'refused'}' : null;

  /// Its followers, when Facebook said.
  int? get followerCount => followers ?? (liveCheck?['n'] as num?)?.toInt();

  static String newId() => seed.newId();

  static final _uuidRe = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$');
  bool get hasDbId => _uuidRe.hasMatch(id);

  /// Last four characters only, so the key isn't shown on screen.
  String get masked {
    final k = key.trim();
    return k.length <= 4 ? '••••' : '•••• ${k.substring(k.length - 4)}';
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'kind': kind,
        'key': key,
        if (connected) 'fbPageId': fbPageId,
        'audience': audience,
        'pending': pending,
        'accountId': ?accountId,
        'accountName': ?accountName,
        'followers': ?followers,
        'liveCheck': ?liveCheck,
        'cap': ?cap,
      };
  factory LiveDestination.fromJson(Map<String, dynamic> j) => LiveDestination(
        id: j['id'] as String? ?? newId(),
        name: j['name'] as String? ?? '',
        kind: j['kind'] as String? ?? 'page',
        key: j['key'] as String? ?? '',
        fbPageId: j['fbPageId'] as String?,
        audience: j['audience'] as String? ?? 'public',
        pending: j['pending'] as bool? ?? false,
        accountId: j['accountId'] as String?,
        accountName: j['accountName'] as String?,
        followers: (j['followers'] as num?)?.toInt(),
        liveCheck: j['liveCheck'] is Map ? Map<String, dynamic>.from(j['liveCheck'] as Map) : null,
        cap: j['cap'] as String?,
      );

  /// A row of the club's live_destinations table.
  Map<String, dynamic> toRow() =>
      {'id': id, 'name': name, 'kind': kind, 'stream_key': key.trim(),
        if (connected) 'fb_page_id': fbPageId, if (connected) 'audience': audience};
  factory LiveDestination.fromRow(Map<String, dynamic> r) => LiveDestination(
        id: r['id'] as String,
        name: r['name'] as String? ?? '',
        kind: r['kind'] as String? ?? 'page',
        key: r['stream_key'] as String? ?? '',
        fbPageId: r['fb_page_id'] as String?,
        audience: r['audience'] as String? ?? 'public',
        accountId: r['fb_account_id'] as String?,
        accountName: r['fb_account_name'] as String?,
        followers: (r['followers'] as num?)?.toInt(),
        liveCheck: r['live_check'] is Map ? Map<String, dynamic>.from(r['live_check'] as Map) : null,
        cap: r['cap'] as String?,
      );
}

/// Settings for going live, saved only on this phone (stream keys never
/// leave it).
class LiveSettings {
  List<LiveDestination> destinations;
  String? currentId; // the destination used last / picked now
  int res; // picture height to start at: 480, 720 or 1080 (auto quality may go lower)
  bool upright; // phone stands upright on the tripod
  bool strip, popups;

  /// The club's database, when signed in to one. Destinations are saved
  /// there so every scorer's phone has them; this phone keeps a copy for
  /// when it is offline.
  Repository? repo;
  /// Deleted on this phone while offline; deleted from the database next time.
  List<String> deletedIds = [];

  bool get _remote => repo?.isRemote ?? false;

  LiveSettings({
    List<LiveDestination>? destinations,
    this.currentId,
    this.res = 720,
    this.upright = false,
    this.strip = true,
    this.popups = true,
  }) : destinations = destinations ?? [];

  /// Pages and profiles connected with Facebook Login. Stream keys are no
  /// longer offered; any saved on a phone before are left out.
  List<LiveDestination> get connected => [for (final d in destinations) if (d.connected) d];

  LiveDestination? get current {
    final list = connected;
    for (final d in list) {
      if (d.id == currentId) return d;
    }
    return list.isEmpty ? null : list.first;
  }

  String get streamKey => current?.key ?? '';

  /// Adds [d] or replaces the one with the same id, and picks it.
  void put(LiveDestination d) {
    final i = destinations.indexWhere((x) => x.id == d.id);
    i < 0 ? destinations.add(d) : destinations[i] = d;
    currentId = d.id;
  }

  void remove(String id) {
    destinations.removeWhere((d) => d.id == id);
    if (currentId == id) currentId = destinations.isEmpty ? null : destinations.first.id;
  }

  /// Adds or changes [d], picks it, and saves it on the phone and to the
  /// club's database (later, if offline).
  Future<void> saveDestination(LiveDestination d) async {
    d.key = d.key.trim();
    d.pending = true;
    put(d);
    await save();
    await _pushPending();
  }

  /// Removes it from the phone and from the club's database.
  Future<void> deleteDestination(String id) async {
    remove(id);
    if (_remote) deletedIds.add(id);
    await save();
    await _pushPending();
  }

  /// Sends changes made on this phone to the club's database. Returns false
  /// when something is still waiting (offline).
  Future<bool> _pushPending() async {
    final r = repo;
    if (r == null || !r.isRemote) return true;
    var ok = true;
    for (final id in List.of(deletedIds)) {
      try {
        await r.deleteLiveDestination(id);
        deletedIds.remove(id);
      } catch (_) {
        ok = false;
      }
    }
    for (final d in destinations.where((d) => d.pending || !d.hasDbId).toList()) {
      if (!d.hasDbId) {
        final old = d.id;
        d.id = LiveDestination.newId();
        if (currentId == old) currentId = d.id;
      }
      try {
        await r.saveLiveDestination(d.toRow());
        d.pending = false;
      } catch (_) {
        ok = false;
      }
    }
    await save();
    return ok;
  }

  /// Sends this phone's changes, then takes the club's list from the
  /// database (another scorer may have added or changed one). Keeps the
  /// phone's copy when offline.
  Future<void> sync() async {
    final r = repo;
    if (r == null || !r.isRemote) return;
    await _pushPending();
    try {
      final rows = await r.loadLiveDestinations();
      if (rows == null) return;
      final waiting = destinations.where((d) => d.pending).toList();
      destinations = [
        for (final row in rows)
          if (!waiting.any((w) => w.id == row['id']) && !deletedIds.contains(row['id'])) LiveDestination.fromRow(row),
        ...waiting,
      ];
      await save();
    } catch (_) {
      // Offline: keep using the copy on the phone.
    }
  }

  int get height => res;
  int get width => switch (res) { 1080 => 1920, 480 => 848, _ => 1280 };
  int get bitrate => switch (res) { 1080 => 4500000, 480 => 1200000, _ => 2500000 };

  /// Where this phone sends its picture: the club relay's address for the
  /// match's camera link (the studio sends the live on), from the server.
  String? liveUrl;

  /// Full ingest URL. A pasted full URL is used as it is.
  String get url {
    if (liveUrl != null) return liveUrl!;
    final k = streamKey.trim();
    if (k.startsWith('rtmp://') || k.startsWith('rtmps://')) return k;
    return '$facebookServer$k';
  }

  /// Loads from the phone, then (with [repo] signed in to a club) syncs with
  /// the club's database.
  static Future<LiveSettings> load({Repository? repo}) async {
    final s = await _loadLocal();
    s.repo = repo;
    await s.sync();
    return s;
  }

  static Future<LiveSettings> _loadLocal() async {
    final p = await SharedPreferences.getInstance();
    final dests = <LiveDestination>[];
    try {
      for (final j in jsonDecode(p.getString('live.dests') ?? '[]') as List) {
        dests.add(LiveDestination.fromJson(Map<String, dynamic>.from(j as Map)));
      }
    } catch (_) {}
    // Before saved destinations there was one key; keep it.
    final oldKey = p.getString('live.key') ?? '';
    if (dests.isEmpty && oldKey.isNotEmpty) {
      dests.add(LiveDestination(id: LiveDestination.newId(), kind: p.getString('live.dest') ?? 'page', key: oldKey));
    }
    return LiveSettings(
      destinations: dests,
      currentId: p.getString('live.destId'),
      res: p.getInt('live.res') ?? ((p.getBool('live.hd') ?? false) ? 1080 : 720),
      upright: p.getBool('live.upright') ?? false,
      strip: p.getBool('live.strip') ?? true,
      popups: p.getBool('live.popups') ?? true,
    )..deletedIds = p.getStringList('live.deleted') ?? [];
  }

  Future<void> save() async {
    final p = await SharedPreferences.getInstance();
    for (final d in destinations) {
      d.key = d.key.trim();
    }
    await p.setString('live.dests', jsonEncode([for (final d in destinations) d.toJson()]));
    await p.setStringList('live.deleted', deletedIds);
    final c = current;
    c == null ? await p.remove('live.destId') : await p.setString('live.destId', c.id);
    await p.remove('live.key');
    await p.remove('live.dest');
    await p.setInt('live.res', res);
    await p.setBool('live.upright', upright);
    await p.setBool('live.strip', strip);
    await p.setBool('live.popups', popups);
  }
}

/// Talks to the Android camera + streaming code (LiveStreamPlugin.kt).
/// One stream at a time, shared across screens.
class LiveStream extends ChangeNotifier {
  LiveStream._();
  static final instance = LiveStream._();

  static const _ch = MethodChannel('cricket_club/live');
  static const _ev = EventChannel('cricket_club/live/events');

  /// True on platforms with the native side (Android).
  static bool get supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  LiveState state = LiveState.off;
  int? textureId;
  String? matchId;
  String? error;
  int bitrate = 0; // bits per second reaching Facebook, while live
  /// Auto quality: picture height now and the one picked, the video bitrate
  /// the phone aims for now and the most it would use at this size.
  int qHeight = 0, qTopHeight = 0, qTarget = 0, qMax = 0, fps = 0;
  bool get qualityLowered => qHeight > 0 && qHeight < qTopHeight;
  /// 0..1: how much of the best quality the network allows right now.
  double get qualityShare => qMax == 0 ? 1 : qTarget / qMax;
  /// While reconnecting: why the last try failed, and which try this is.
  String? retryReason;
  int retryAttempt = 0, retryMax = 10;
  DateTime? liveSince;
  bool muted = false;
  LiveSettings settings = LiveSettings();
  StreamSubscription? _sub;

  bool get onAir => state == LiveState.connecting || state == LiveState.live || state == LiveState.reconnecting;
  bool get hasPreview => textureId != null;

  void _listen() {
    _sub ??= _ev.receiveBroadcastStream().listen((e) {
      final m = Map<String, dynamic>.from(e as Map);
      switch (m['type']) {
        case 'connecting':
          state = LiveState.connecting;
        case 'live':
          state = LiveState.live;
          liveSince ??= DateTime.now();
          error = null;
          retryReason = null;
          retryAttempt = 0;
        case 'reconnecting':
          state = LiveState.reconnecting;
          retryReason = m['reason'] as String?;
          retryAttempt = (m['attempt'] as num?)?.toInt() ?? retryAttempt + 1;
          retryMax = (m['max'] as num?)?.toInt() ?? retryMax;
        case 'bitrate':
          bitrate = (m['bps'] as num).toInt();
        case 'quality':
          qHeight = (m['height'] as num).toInt();
          qTopHeight = (m['topHeight'] as num).toInt();
          qTarget = (m['target'] as num).toInt();
          qMax = (m['max'] as num).toInt();
          fps = (m['fps'] as num).toInt();
        case 'failed':
          state = LiveState.failed;
          error = m['reason'] as String?;
          liveSince = null;
        case 'auth':
          state = LiveState.failed;
          error = 'Facebook did not accept the stream key';
          liveSince = null;
        case 'disconnected':
          if (state != LiveState.failed && state != LiveState.preview) state = LiveState.reconnecting;
      }
      notifyListeners();
    });
  }

  /// A plain-words hint for a connection error from the phone's network
  /// stack: 'no_internet' or 'fb_closed' (both translation keys), or null.
  static String? reasonHint(String? reason) {
    final r = (reason ?? '').toLowerCase();
    if (r.isEmpty) return null;
    if (r.contains('resolve') || r.contains('unreachable') || r.contains('timeout') ||
        r.contains('timed out') || r.contains('network')) {
      return 'no_internet';
    }
    if (r.contains('refused') || r.contains('broken pipe') || r.contains('reset') ||
        r.contains('closed') || r.contains('eof')) {
      return 'fb_closed';
    }
    return null;
  }

  Future<bool> askPermissions() async => await _ch.invokeMethod<bool>('permissions') ?? false;

  /// Starts the camera preview for [match]. Throws a [PlatformException] if
  /// the phone can't record at the chosen size.
  Future<void> open(String match, LiveSettings s) async {
    _listen();
    settings = s;
    final id = await _ch.invokeMethod<int>('open', {
      'width': s.width,
      'height': s.height,
      'bitrate': s.bitrate,
    });
    textureId = id;
    matchId = match;
    _lastOverlay = null; // a new camera has no strip yet: always send the next one
    state = LiveState.preview;
    error = null;
    muted = false;
    notifyListeners();
  }

  Future<void> start() async {
    error = null;
    retryReason = null;
    retryAttempt = 0;
    liveSince = null;
    state = LiveState.connecting;
    notifyListeners();
    await _ch.invokeMethod('start', {'url': settings.url});
  }

  Future<void> stop() async {
    await _ch.invokeMethod('stop');
    state = hasPreview ? LiveState.preview : LiveState.off;
    liveSince = null;
    bitrate = 0;
    notifyListeners();
  }

  /// Ends the stream and turns the camera off.
  Future<void> close() async {
    if (state == LiveState.off) return;
    await _ch.invokeMethod('close');
    _lastOverlay = null;
    state = LiveState.off;
    textureId = null;
    matchId = null;
    liveSince = null;
    bitrate = 0;
    notifyListeners();
  }

  Future<void> switchCamera() => _ch.invokeMethod('switchCamera');

  Future<void> toggleMute() async {
    muted = !muted;
    notifyListeners();
    await _ch.invokeMethod('mute', {'muted': muted});
  }

  Uint8List? _lastOverlay;

  /// Sends a new strip image (PNG the size of the video), or clears it.
  Future<void> setOverlay(Uint8List? png) async {
    if (!hasPreview) return;
    if (png != null && _lastOverlay != null && listEquals(png, _lastOverlay)) return;
    _lastOverlay = png;
    await _ch.invokeMethod('overlay', {'png': png});
  }
}
