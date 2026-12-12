import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../widgets/player_picker.dart';
import '../players/player_screens.dart';
import 'awards_screens.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../data/app_state.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../scoring/engine.dart';
import '../../theme/tokens.dart';
import '../../public/share_sheet.dart';
import '../../widgets/ds.dart';
import 'scorecard_screen.dart';
import 'live_panel.dart';
import '../../live/camera_link.dart';
import '../../live/club_live.dart';
import '../../data/repository.dart';
import '../../live/live_plan.dart';
import '../../live/phone_live.dart';
import '../../live/live_stream.dart';
import '../../live/fan_commentary.dart';
import '../../live/fans.dart';
import '../../live/overlay.dart';
import 'camera_link_panel.dart';
import 'fans_screen.dart';
import 'live_setup_card.dart';
import 'innings_summary_screen.dart';
import 'score_feedback.dart';
import 'stream_dock.dart';
import 'stream_graphics.dart';
import '../../widgets/charts.dart' show Shot;
import 'shot_picker.dart';
import '../../stats/stats.dart';
import '../../widgets/pro_gate.dart';
import '../../widgets/touch.dart' show withTick;

/// Score on top, 15-key keypad below. Every tap is saved to the phone first.
class ScoringScreen extends StatefulWidget {
  final String matchId;

  /// Started with Live on Facebook, needing this phone: stream from its
  /// camera, or send another phone the camera link.
  final LiveStart? start;
  const ScoringScreen({super.key, required this.matchId, this.start});
  @override
  State<ScoringScreen> createState() => _ScoringScreenState();
}

class _ScoringScreenState extends State<ScoringScreen> with WidgetsBindingObserver {
  /// The keypad: messages float clear of it, so no key is ever covered.
  final _keypadKey = GlobalKey();
  void _toast(String msg, {String? action, VoidCallback? onAction}) =>
      toast(context, msg, action: action, onAction: onAction, clear: _keypadKey);

  late MatchRecord m;
  late int n; // current innings index
  late Innings inn;
  bool _prompting = false;

  // Live stream
  final live = LiveStream.instance;
  // Banners on the stream. On the left, one at a time for 6 seconds: the
  // 4/6/W pop-up, then any milestones (fifty, 3 wickets ...). On the right,
  // the summary of an over that just ended, for 8 seconds.
  final List<Object> _banners = []; // OverlayPopup or OverlayMoment; the first is showing
  Timer? _bannerTimer;
  OverlayOverSummary? _overSummary;
  Timer? _overTimer;
  OverlayPopup? get _popup => _banners.firstOrNull is OverlayPopup ? _banners.first as OverlayPopup : null;
  OverlayMoment? get _moment => _banners.firstOrNull is OverlayMoment ? _banners.first as OverlayMoment : null;
  bool get _streamingThis => live.matchId == m.id && live.hasPreview;

  // This phone's live video on Facebook for the match: kept, so coming back
  // to the match carries on with the same video, and ended when the scorer
  // ends the live. While the app is open and wants the live it says so every
  // 8 s, with the score. The club's relay sends the score screen to the same
  // live while the camera is off, the app is away or the phone is offline,
  // and lets go when the phone sends its picture again.
  String? _phoneLiveId;
  String? _phoneUrl; // where the phone sends its picture
  LiveStart? _phoneStart;
  String _phoneMode = 'auto'; // 'auto': camera on; 'score': camera off
  bool _phoneModes = false; // the server knows the score screen
  String? _standIn; // what the relay says it does: starting | sending | null
  DateTime? _scoreAsked; // when the camera went off, for "taking long"
  bool _handing = false; // camera coming on: waiting for the relay to let go
  bool _away = false; // the app is in the background
  Timer? _seenTimer;
  Timer? _overlaySync;
  String? _sentOverlay; // the score last sent for the score screen (JSON)
  bool _resuming = false;

  /// This phone's live has the camera off: the relay sends the score screen.
  bool get _phoneScore => _phoneLiveId != null && _phoneMode == 'score';

  /// Camera off is offered: the server and the club's relay can send the
  /// score screen to this phone's live.
  bool get _canCameraOff => _phoneLiveId != null && _phoneModes && (_cam?.studioOn ?? false);

  // Camera link: another phone or laptop films through a web page.
  CameraLinkController? _cam;
  Future<void>? _camReady; // the match's link, read once at the start
  bool get _camOn => _cam?.active != null;
  ClubLive? _club; // the club's Facebook live settings, when set up

  // Ask where each scoring shot went, for wagon wheels (the scorer's choice).
  bool _shotDirs = false;

  /// Scores [r] off the bat, asking first where it went when that is on.
  Future<void> _runs(int r) async {
    final boundary = r == 4 || r == 6;
    ShotPick? shot;
    if (_shotDirs && r > 0 && inn.striker != null) {
      final id = inn.striker!;
      final app = context.read<AppState>();
      final earlier = <Shot>[
        for (final l in inn.log)
          if (l.striker == id && l.ball.dir != null && l.ball.offBat > 0)
            (l.ball.dir!, l.ball.runs, l.ball.dist),
      ];
      final lefty = m.leftHanded(id, app.data.matches);
      shot = await pickShotDirection(context, r,
          earlier: earlier, batter: m.playerName(id).split(' ').first, leftHanded: lefty);
      if (!mounted) return;
      final p = m.playerById(id);
      if (shot != null && p != null && (p.leftHanded ?? false) != shot.leftHanded) {
        // Saved with the match, and used for this batter's next matches.
        p.leftHanded = shot.leftHanded;
      }
    }
    _add(Ball(runs: r, boundary: boundary, dir: shot?.dir, dist: shot?.dist));
  }

  // Full graphics (scorecards, charts) the scorer puts on a camera link stream.
  late final GraphicsDirector _gfx = GraphicsDirector(onAir: _pushOverlay)..load();
  // What each tap did, as a pill under the app bar.
  final _cues = ScoreCues();

  late final AppState _app; // for dispose, where the context can't be read

  @override
  void initState() {
    super.initState();
    _app = context.read<AppState>();
    m = _app.data.matches.firstWhere((x) => x.id == widget.matchId);
    if (m.innings.isEmpty) m.innings.add([]);
    n = m.innings.length - 1;
    inn = m.inningsAt(n);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _cues.attach(context);
      _ensure();
      final start = widget.start;
      if (start != null && mounted) {
        _afterStart(start);
      } else {
        _resumePhoneLive();
      }
    });
    WidgetsBinding.instance.addObserver(this);
    ShotDirections.load().then((v) {
      if (mounted) setState(() => _shotDirs = v);
    });
    live.addListener(_onLive);
    final repo = context.read<AppState>().repo;
    if (repo != null && repo.supportsCameraLinks) {
      _cam = CameraLinkController(repo, m.id)
        ..addListener(_onCam)
        ..onFansChanged = _pushOverlay;
      _camReady = _cam!.init();
      _loadClub(repo);
      _loadPlaces(repo);
    }
  }

  /// The club's pages and profiles, for each place's name in the status.
  Future<void> _loadPlaces(Repository repo, [LiveSettings? known]) async {
    try {
      final s = known ?? await LiveSettings.load(repo: repo);
      final cam = _cam;
      if (cam == null || !mounted) return;
      cam.placeDests = {for (final d in s.destinations) d.id: d};
      setState(() {});
    } catch (e) {
      debugPrint('live places load failed: $e');
    }
  }

  Future<void> _loadClub(Repository repo) async {
    try {
      final r = await repo.loadClubLive();
      if (r != null && mounted) _club = ClubLive.fromRow(r);
    } catch (e) {
      debugPrint('club live load failed: $e');
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _seenTimer?.cancel();
    _overlaySync?.cancel();
    // Leaving the match: the relay sends the score screen until the scorer
    // is back (the camera stops below).
    final id = _phoneLiveId, repo = _app.repo;
    if (id != null && repo != null && !_away && _phoneMode == 'auto') {
      repo.fbPhoneSeen(id, away: true).catchError((Object e) {
        debugPrint('phone live away failed: $e');
        return null;
      });
    }
    live.removeListener(_onLive);
    _cam?.removeListener(_onCam);
    _cam?.dispose();
    _bannerTimer?.cancel();
    _overTimer?.cancel();
    _gfx.dispose();
    _cues.dispose();
    // The camera is only shown here: leaving the scorer stops the stream.
    // The video stays on Facebook a while, and coming back carries on with it.
    if (live.matchId == m.id) live.close();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _goingAway();
    } else if (state == AppLifecycleState.resumed) {
      // Back from another app: the phone stopped sending meanwhile.
      _away = false;
      if (_phoneScore) {
        _syncSeen();
      } else {
        _resumePhoneLive();
      }
    }
  }

  /// The app went to the background, where Android takes the camera away:
  /// the phone lets go of the live and the relay sends the score screen
  /// until the app is back.
  Future<void> _goingAway() async {
    if (_phoneLiveId == null || _away) return;
    _away = true;
    _syncSeen();
    if (_phoneMode == 'auto' && live.matchId == m.id) await live.close();
    await _seen(away: true);
  }

  LiveState? _lastLiveState;
  void _onLive() {
    if (!mounted) return;
    if (live.state == LiveState.failed && _lastLiveState != LiveState.failed && live.matchId == m.id) {
      _toast(context.trr('stream_failed', {'reason': live.error ?? ''}),
          action: context.trr('stream_retry'), onAction: () => live.start());
    }
    _syncSeen();
    _lastLiveState = live.state;
    setState(() {});
  }

  /// The app wants this phone's live now: the phone is sending or trying
  /// to, the camera is coming on, or the camera is off (the relay sends the
  /// score screen). Otherwise the relay steps in after 20 s.
  bool get _wantsPhoneLive =>
      _phoneLiveId != null &&
      !_away &&
      (_phoneMode == 'score' || _handing || (live.matchId == m.id && live.onAir));

  /// Says every 8 s that the app wants the live, while it does.
  void _syncSeen() {
    final want = _wantsPhoneLive;
    if (want && _seenTimer == null) {
      _seen();
      _seenTimer = Timer.periodic(const Duration(seconds: 8), (_) => _seen());
    } else if (!want && _seenTimer != null) {
      _seenTimer?.cancel();
      _seenTimer = null;
    }
  }

  /// The score for the relay's score screen, when it changed since it was
  /// last sent: its JSON and the map. Pop-ups stay on the phone's picture.
  (String, Map<String, dynamic>)? _scoreForRelay() {
    final j = _overlay().withBanners().toJson();
    final s = jsonEncode(j);
    return s == _sentOverlay ? null : (s, j);
  }

  /// Tells the server the app wants the live (or, [away], that it went to
  /// the background), with the score when it changed. Returns the server's
  /// answer: what the relay does, or that the live has ended.
  Future<Map<String, dynamic>?> _seen({bool away = false}) async {
    final id = _phoneLiveId;
    if (!mounted || id == null || (_away && !away)) return null;
    final repo = context.read<AppState>().repo;
    if (repo == null) return null;
    final score = _scoreForRelay();
    try {
      final r = await repo.fbPhoneSeen(id, overlay: score?.$2, away: away);
      if (score != null && r != null) _sentOverlay = score.$1;
      if (mounted && id == _phoneLiveId) _phoneState(r);
      return r;
    } catch (e) {
      debugPrint('phone live seen failed: $e');
      return null;
    }
  }

  /// The score changed: the relay gets it within a second (for the score
  /// screen it may be sending now, or in a moment).
  void _syncScore() {
    if (_phoneLiveId == null || _away || !_phoneModes) return;
    _overlaySync?.cancel();
    _overlaySync = Timer(const Duration(milliseconds: 800), () {
      if (mounted && _scoreForRelay() != null) _seen();
    });
  }

  /// The server's word on this phone's live: what the relay does, or that
  /// the live has ended (from another phone, or after a long time away).
  void _phoneState(Map<String, dynamic>? r) {
    if (r == null || !mounted) return;
    if (r['ended'] == true) {
      _phoneLiveGone();
      return;
    }
    if (r.containsKey('mode')) _phoneModes = true;
    final was = _standIn;
    final st = r['stand_in'];
    _standIn = st is String && st.isNotEmpty ? st : null;
    // Back online while the relay had the live: the phone stops trying,
    // waits for the relay to let go, then sends its picture again.
    if (_standIn != null &&
        _phoneMode == 'auto' &&
        !_handing &&
        live.matchId == m.id &&
        (live.state == LiveState.reconnecting || live.state == LiveState.connecting)) {
      unawaited(_takeBack());
    }
    if (was != _standIn || (_phoneScore && _standIn != 'sending')) setState(() {});
  }

  /// Facebook's live has ended without this phone (another phone ended it,
  /// or the app was away too long): the camera stops.
  Future<void> _phoneLiveGone() async {
    _phoneLiveId = null;
    _phoneMode = 'auto';
    _standIn = null;
    _syncSeen();
    await PhoneLiveSaved.clear(m.id);
    if (live.matchId == m.id) await live.close();
    if (mounted) {
      setState(() {});
      _toast(context.tr('phone_live_ended'));
    }
  }

  /// Waits until the relay has let go of the live (at most 20 s), so the
  /// phone and the relay don't send to it at the same time.
  Future<void> _waitForRelay() async {
    final until = DateTime.now().add(const Duration(seconds: 20));
    while (mounted && _phoneLiveId != null && !_away && DateTime.now().isBefore(until)) {
      await Future<void>.delayed(const Duration(seconds: 2));
      if (!mounted) return;
      final r = await _seen();
      if (r == null || r['ended'] == true || _standIn == null) return;
    }
  }

  /// The relay has the live while this phone tries to send again: the
  /// phone pauses, the relay lets go, and the phone's picture goes out.
  Future<void> _takeBack() async {
    if (_handing) return;
    setState(() => _handing = true);
    try {
      if (live.matchId == m.id && live.onAir) await live.stop();
      await _waitForRelay();
      if (mounted && _phoneMode == 'auto' && _phoneLiveId != null && live.matchId == m.id && !live.onAir) {
        await live.start();
      }
    } finally {
      _handing = false;
      if (mounted) {
        _syncSeen();
        setState(() {});
      }
    }
  }

  /// Camera off: viewers see the score screen, which the relay sends to the
  /// same live, and this phone's camera stops. Camera on brings it back.
  Future<void> _cameraOff() async {
    final id = _phoneLiveId;
    final repo = context.read<AppState>().repo;
    if (id == null || repo == null || _phoneMode == 'score' || _handing) return;
    final score = _overlay().withBanners().toJson();
    try {
      final r = await repo.fbPhoneMode(id, 'score', overlay: score);
      if (!mounted || id != _phoneLiveId) return;
      if (r == null) throw StateError('no score screen');
      if (r['ended'] == true) {
        await _phoneLiveGone();
        return;
      }
      _sentOverlay = jsonEncode(score);
      _phoneMode = 'score';
      _scoreAsked = DateTime.now();
      _phoneState(r);
      // The phone lets go of the live, so the relay can take it.
      if (live.matchId == m.id) await live.close();
      _syncSeen();
      if (mounted) {
        setState(() {});
        _toast(context.tr('phone_cam_off_done'));
      }
    } catch (e) {
      debugPrint('camera off failed: $e');
      if (mounted) _toast(context.tr('cam_bg_failed'));
    }
  }

  /// Camera on: the camera opens, the relay lets go of the live, and this
  /// phone's picture goes out on it again.
  Future<void> _cameraOn() async {
    final id = _phoneLiveId, url = _phoneUrl, p = _phoneStart;
    final repo = context.read<AppState>().repo;
    if (id == null || url == null || p == null || repo == null || _phoneMode != 'score' || _handing) return;
    if (!await live.askPermissions()) {
      if (mounted) _toast(context.tr('camera_denied'));
      return;
    }
    if (!mounted) return;
    setState(() => _handing = true);
    try {
      final r = await repo.fbPhoneMode(id, 'auto');
      if (!mounted || id != _phoneLiveId) return;
      if (r == null) throw StateError('no score screen');
      if (r['ended'] == true) {
        await _phoneLiveGone();
        return;
      }
      _phoneMode = 'auto';
      _phoneState(r);
      try {
        await _openCamera(p, url);
      } on PlatformException catch (e) {
        // No camera after all: the score screen stays on.
        _phoneMode = 'score';
        await repo.fbPhoneMode(id, 'score').catchError((Object _) => null);
        if (mounted) _toast(context.trr('camera_failed', {'reason': e.message ?? e.code}));
        return;
      }
      if (r['wait'] == true || _standIn != null) await _waitForRelay();
      if (mounted && _phoneMode == 'auto' && id == _phoneLiveId && live.matchId == m.id && !live.onAir) {
        await live.start();
        _pushOverlay();
      }
    } catch (e) {
      debugPrint('camera on failed: $e');
      if (mounted) _toast(context.tr('cam_bg_failed'));
    } finally {
      _handing = false;
      if (mounted) {
        _syncSeen();
        setState(() {});
      }
    }
  }

  /// Opens this phone's camera for its live (the picture shows; sending
  /// starts with live.start()).
  Future<void> _openCamera(LiveStart p, String url) async {
    final st = await LiveSettings.load(repo: context.read<AppState>().repo);
    st
      ..currentId = p.destinationId
      ..strip = p.strip
      ..popups = p.popups
      ..liveUrl = url;
    if (live.matchId == m.id) await live.close();
    await live.open(m.id, st);
    _pushOverlay();
  }

  /// Ends this phone's video on Facebook and forgets it. Carries on after
  /// the scorer has left the screen.
  Future<void> _endPhoneLive() async {
    final repo = context.read<AppState>().repo;
    final known = _phoneLiveId;
    _phoneLiveId = null;
    _phoneMode = 'auto';
    _standIn = null;
    _seenTimer?.cancel();
    _seenTimer = null;
    _overlaySync?.cancel();
    final id = known ?? (await PhoneLiveSaved.load(m.id))?.liveId;
    await PhoneLiveSaved.clear(m.id);
    if (id == null || repo == null) return;
    try {
      await repo.fbPhoneEnd(id);
    } catch (e) {
      debugPrint('phone live end failed: $e');
    }
  }

  /// Back to a match this phone was live on (the app closed, or the scorer
  /// left the match without ending the live): the same video carries on.
  Future<void> _resumePhoneLive() async {
    if (_resuming || !LiveStream.supported || m.status == MatchStatus.completed) return;
    if (_handing || _phoneScore || (live.matchId == m.id && live.onAir)) return;
    _resuming = true;
    try {
      final saved = await PhoneLiveSaved.load(m.id);
      if (saved == null || !mounted) return;
      if (live.matchId == m.id) await live.close();
      if (mounted) await _phoneLive(saved.start, resume: true);
    } finally {
      _resuming = false;
    }
  }

  CameraStatus? _lastCam;
  void _onCam() {
    if (!mounted) return;
    final st = _cam?.streamStatus;
    // A live that just came on air (camera or studio) gets the strip as it is now.
    if (st != _lastCam && st == CameraStatus.live) _pushOverlay();
    _lastCam = st;
    _pickFans();
    setState(() {});
  }

  /// The score as the strip on the video shows it: "LIONS 112/4 · 13 ov · Need 46 off 42".
  String _scoreLine() {
    final d = _overlay();
    return [
      '${(d.teamShort.isEmpty ? d.team : d.teamShort).toUpperCase()} ${d.score}/${d.wickets}',
      '${d.overs} ov',
      if (d.equation.isNotEmpty) d.equation,
    ].join(' · ');
  }

  /// Fans' comments for the commentary: the phone that sends the strip picks
  /// them from the newest comments, and they're saved with the match.
  void _pickFans() {
    final cam = _cam;
    final l = cam?.active;
    final latest = l?.fans?.latest;
    if (cam == null || l == null || l.onProfile || cam.viewOnly || latest == null || latest.isEmpty) return;
    if (FanCommentary.update(m, latest, cam.fanSettings)) context.read<AppState>().saveMatch(m);
  }

  /// The strip as it is now, with the banners showing. The camera page hides
  /// the banners itself when the scorer turns pop-ups off.
  OverlayData _overlay() {
    final s = context.read<AppState>();
    return OverlayData.fromMatch(m, n,
        club: s.club.name,
        clubPic: PicRef.club(s.club.id),
        event: s.tournament(m.tournamentId)?.name,
        link: m.isPublic ? publicLink('m', m.id) : null,
        popup: _popup,
        moment: _moment,
        overSummary: _overSummary,
        graphic: _gfx.showing == null
            ? null
            : OverlayGraphic.build(_gfx.showing!, m, n, playerId: _gfx.player, career: (id) {
                // The club's figures from finished matches, for the batter card.
                final p = s.stats()[s.resolve(id)];
                if (p == null || p.innings == 0) return null;
                return OverlayGraphic.careerFigures(
                  matches: p.matches,
                  innings: p.innings,
                  runs: p.runs,
                  average: fmt1(p.average),
                  strikeRate: p.strikeRate.toStringAsFixed(1),
                  best: p.best,
                  fifties: p.fifties,
                  hundreds: p.hundreds,
                );
              }));
  }

  /// The strip for a camera link: the score, and what the scorer shows of
  /// the fans (viewers, reactions, a comment, the poll).
  Map<String, dynamic> _camOverlay() => {..._overlay().toJson(), ...?_cam?.fanOverlay};

  /// Redraws the score strip on the stream after a change: on this phone's
  /// stream, and for the camera page of a camera link.
  Future<void> _pushOverlay() async {
    if (_camOn) _cam!.pushOverlay(_camOverlay());
    _syncScore();
    if (!_streamingThis) return;
    final st = live.settings;
    if (!st.strip) {
      await live.setOverlay(null);
      return;
    }
    final d = st.popups ? _overlay() : _overlay().withBanners();
    final png = await renderOverlayPng(d, width: st.width, height: st.height);
    if (_streamingThis) await live.setOverlay(png);
  }

  /// Queues the banners for the ball just scored. A new pop-up replaces an
  /// older one at once; milestones not shown in full yet wait after it.
  void _showBanners(OverlayPopup? popup, List<OverlayMoment> moments, OverlayOverSummary? over) {
    if (over != null) {
      _overTimer?.cancel();
      _overSummary = over;
      _overTimer = Timer(const Duration(seconds: 8), () {
        _overSummary = null;
        _pushOverlay();
      });
    }
    if (popup == null && moments.isEmpty) return;
    if (popup == null) {
      // A new batter or bowler: after whatever is showing now.
      final idle = _banners.isEmpty;
      _banners.addAll(moments);
      if (idle) _nextBanner();
      return;
    }
    final waiting = _banners.whereType<OverlayMoment>().toList();
    _banners
      ..clear()
      ..addAll([popup, ...moments, ...waiting]);
    _nextBanner();
  }

  void _nextBanner() {
    _bannerTimer?.cancel();
    if (_banners.isEmpty) return;
    _bannerTimer = Timer(const Duration(seconds: 6), () {
      if (_banners.isNotEmpty) _banners.removeAt(0);
      _nextBanner();
      _pushOverlay();
    });
  }

  void _clearBanners() {
    _bannerTimer?.cancel();
    _overTimer?.cancel();
    _banners.clear();
    _overSummary = null;
  }

  Future<void> _endStream() async {
    final yes = await confirmDialog(
      context,
      icon: Icons.stop_circle_outlined,
      danger: true,
      title: context.tr('end_stream_q'),
      body: context.tr('end_stream_body'),
      yes: context.tr('end_stream'),
    );
    if (!yes) return;
    await live.close();
    await _endPhoneLive();
    if (mounted) setState(() {}); // the camera-off bar goes too
  }

  String get _camTitle => '${m.teamA} ${context.tr('vs')} ${m.teamB}';
  String get _camSubtitle {
    final t = context.read<AppState>().tournament(m.tournamentId);
    return [if (t != null) t.name, m.format, if (m.ground.isNotEmpty) m.ground].join(' · ');
  }

  /// What the Facebook post is made from.
  LivePostInfo _postInfo() {
    final s = context.read<AppState>();
    List<String> xi(String side) => [for (final p in m.squad(side)) p.name];
    final toss = m.tossWinner == null || m.tossDecision == null
        ? ''
        : context.trr(m.tossDecision == 'bat' ? 'gl_toss_bat' : 'gl_toss_bowl',
            {'team': m.tossWinner == 'A' ? m.teamA : m.teamB});
    return LivePostInfo(
      teamA: m.teamA,
      teamB: m.teamB,
      format: m.format,
      ground: m.ground,
      tournament: s.tournament(m.tournamentId)?.name ?? '',
      toss: toss,
      xiA: xi('A'),
      xiB: xi('B'),
      link: m.isPublic ? publicLink('m', m.id) : null,
    );
  }

  /// Go live on Facebook during the match: the same card and pickers as
  /// Start match, and Go live now.
  Future<void> _goLiveSheet() async {
    final cam = _cam;
    if (cam == null) {
      _toast(context.tr('cam_not_online'));
      return;
    }
    if (_streamingThis || _phoneLiveId != null) {
      _toast(context.tr('cam_phone_live_first'));
      return;
    }
    final plan = LivePlan(now: true);
    final went = await showAppSheet<bool>(
        context, GoLiveSheet(plan: plan, info: _postInfo(), onGo: () => _goLive(plan)));
    if (went != true || !mounted) return;
    final repo = context.read<AppState>().repo;
    if (repo != null && plan.settings != null) _loadPlaces(repo, plan.settings);
    // Another phone films: send it the link now.
    if (plan.cam == LiveCam.link && cam.active != null) _cameraLink();
  }

  /// Starts the live from the Go live sheet. True when it did.
  Future<bool> _goLive(LivePlan plan) async {
    final cam = _cam;
    final repo = context.read<AppState>().repo;
    if (cam == null || repo == null) return false;
    if (plan.phoneStreams) {
      await plan.remember(repo);
      final next = plan.next;
      return next != null && await _phoneLive(next);
    }
    try {
      await plan.remember(repo);
      await cam.createRow(plan.linkRow(overlay: _camOverlay(), subtitle: _camSubtitle, approval: cam.approval));
      _pushOverlay();
      return true;
    } catch (e) {
      debugPrint('go live failed: $e');
      if (mounted) _toast(context.tr('gl_failed'));
      return false;
    }
  }

  /// This phone films and streams to one place. True once it is going.
  /// [resume]: back to the match after the app closed; the same video
  /// carries on while Facebook still has it.
  Future<bool> _phoneLive(LiveStart p, {bool resume = false}) async {
    if (!LiveStream.supported) {
      _toast(context.tr('live_android_only'));
      return false;
    }
    final app = context.read<AppState>();
    final oldServer = context.tr('phone_score_old');
    String? made; // a video made just now: ended again if the phone can't start
    try {
      // The server keeps this match's live video on the page or profile:
      // the one it had while Facebook still takes it, else a new one.
      final got = PhoneLive.fromJson(await app.repo?.fbPhoneLive(p.destinationId, m.id, p.title, p.text));
      if (got == null) throw StateError('offline');
      if (!got.resumed) made = got.liveId;
      _phoneLiveId = got.liveId;
      _phoneUrl = got.url;
      _phoneStart = p;
      _phoneModes = got.mode != null;
      _standIn = null;
      _sentOverlay = null;
      // Camera off, from the start (No camera) or because the scorer had
      // turned it off before the app closed: the relay sends the score screen.
      final cameraOff = got.resumed ? got.mode == 'score' : p.cam == LiveCam.score;
      if (cameraOff) {
        final id = got.liveId;
        if (!_phoneModes || id == null) throw ServerMessage(oldServer);
        _phoneMode = 'score';
        _scoreAsked = DateTime.now();
        if (live.matchId == m.id) await live.close();
        if (!got.resumed) {
          final score = _overlay().withBanners().toJson();
          final r = await app.repo!.fbPhoneMode(id, 'score', overlay: score);
          if (r == null || r['ended'] == true) throw StateError('no score screen');
          _sentOverlay = jsonEncode(score);
          _phoneState(r);
        }
        await PhoneLiveSaved(m.id, id, p).save();
        _syncSeen();
        if (mounted) setState(() {});
        if (resume && mounted) _toast(context.tr(got.resumed ? 'gl_resumed' : 'gl_resumed_new'));
        return true;
      }
      _phoneMode = 'auto';
      if (!await live.askPermissions()) {
        if (mounted) _toast(context.tr('camera_denied'));
        await _dropPhoneLive(app.repo, made);
        return false;
      }
      await _openCamera(p, got.url);
      await PhoneLiveSaved(m.id, got.liveId, p).save();
      // The relay was sending the score screen while the app was away: it
      // lets go of the live first.
      if (got.wait) {
        if (mounted) setState(() => _handing = true);
        try {
          await _waitForRelay();
        } finally {
          _handing = false;
        }
      }
      if (!mounted || _phoneLiveId != got.liveId || live.matchId != m.id) return false;
      await live.start();
      _pushOverlay();
      if (resume && mounted) _toast(context.tr(got.resumed ? 'gl_resumed' : 'gl_resumed_new'));
      return true;
    } on PlatformException catch (e) {
      await live.close();
      await _dropPhoneLive(app.repo, made);
      if (mounted) _toast(context.trr('camera_failed', {'reason': e.message ?? e.code}));
    } catch (e) {
      await _dropPhoneLive(app.repo, made);
      if (mounted) {
        final why = e is ServerMessage ? e.message : context.trr('fbl_connect_failed');
        _toast(context.trr('fbl_stream_failed', {'reason': why}));
      }
    }
    return false;
  }

  /// The phone couldn't start: the video Facebook made for it ([made]) is
  /// ended, so nothing is left on Facebook with no picture.
  Future<void> _dropPhoneLive(Repository? repo, String? made) async {
    _phoneLiveId = null;
    _phoneMode = 'auto';
    _standIn = null;
    _syncSeen();
    await PhoneLiveSaved.clear(m.id);
    if (made == null || repo == null) return;
    try {
      await repo.fbPhoneEnd(made);
    } catch (e) {
      debugPrint('phone live end failed: $e');
    }
  }

  /// Right after Start match with Live on Facebook: this phone goes live,
  /// or the link is ready to send to the phone that films.
  Future<void> _afterStart(LiveStart start) async {
    if (start.cam.onPhone) {
      await _phoneLive(start);
      return;
    }
    await _camReady;
    if (mounted && _cam?.active != null) _cameraLink();
  }

  /// Send the camera link again, or go live when there is none.
  Future<void> _cameraLink() async {
    final cam = _cam;
    if (cam == null) {
      _toast(context.tr('cam_not_online'));
      return;
    }
    if (_streamingThis || _phoneLiveId != null) {
      _toast(context.tr('cam_phone_live_first'));
      return;
    }
    if (cam.active == null) {
      if (await requirePro(context, 'live_stream') && mounted) await _goLiveSheet();
      return;
    }
    if (!mounted) return;
    final settings = await LiveSettings.load(repo: context.read<AppState>().repo);
    if (!mounted) return;
    await showAppSheet(
      context,
      CameraLinkSheet(
        controller: cam,
        settings: settings,
        title: _camTitle,
        subtitle: _camSubtitle,
        overlay: _camOverlay,
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _manageCamera() async {
    final cam = _cam;
    if (cam == null) return;
    await showAppSheet(
        context,
        CameraManageSheet(
          controller: cam,
          onResend: () {
            Navigator.pop(context);
            _cameraLink();
          },
          onFans: () {
            Navigator.pop(context);
            _openFans();
          },
        ));
  }

  /// The fans on the stream: viewers, reactions, comments and polls.
  void _openFans() {
    final cam = _cam;
    if (cam == null) return;
    Navigator.push(
        context,
        MaterialPageRoute(
            builder: (_) => FansScreen(
                  controller: cam,
                  polls: () => FanPoll.presets(m, n),
                  match: m,
                  onMatchChanged: () => context.read<AppState>().saveMatch(m),
                  scoreLine: _scoreLine,
                )));
  }

  String get batSide => m.battingSide(n);
  String get bowlSide => m.other(batSide);
  String name(String? id) => id == null ? '—' : m.playerName(id);

  void _commit() {
    m.innings[n] = inn.events;
    context.read<AppState>().saveMatch(m);
    setState(() {});
    // A fan poll stops counting when the innings ends; the result shows on
    // the innings break card.
    if (inn.isComplete && (_cam?.poll?.open ?? false)) _cam!.endPoll();
    _pushOverlay();
  }

  bool _add(ScoreEvent e) {
    // Balls keep when they were scored, to place fan comments between them.
    if (e is Ball && e.at == null) e = e.stamped(DateTime.now());
    final facing = inn.striker;
    final oversBefore = inn.overs.length;
    final runsBefore = facing == null ? 0 : inn.batters[facing]?.runs ?? 0;
    try {
      inn.add(e);
    } on StateError catch (err) {
      _toast(err.message);
      return false;
    }
    HapticFeedback.lightImpact();
    _cues.show(_cuesFor(e, facing, oversBefore, runsBefore));
    if (e is Ball && (_streamingThis || _camOn)) {
      _showBanners(OverlayPopup.forBall(m, inn, e, facing), OverlayMoment.forLastBall(m, inn, n),
          OverlayOverSummary.forLastBall(m, inn, n));
    } else if ((e is NewBatter || e is NewBowler) && (_streamingThis || _camOn)) {
      _showBanners(null, OverlayMoment.forLastEvent(m, inn, n), null);
    }
    _commit();
    if (_camOn || _streamingThis || _phoneScore) _gfx.afterChange(m, n);
    WidgetsBinding.instance.addPostFrameCallback((_) => _ensure());
    return true;
  }

  /// A short name for an event, for "Undone: ...".
  String _eventName(ScoreEvent e) => switch (e) {
        Ball b => b.label,
        NewBatter b => context.tr('fb_batter_in', {'name': m.playerName(b.player)}),
        NewBowler b => context.tr('fb_bowler', {'name': m.playerName(b.player)}),
        SwapStrike _ => context.tr('fb_swap'),
        _ => '',
      };

  /// The cues for one event just added: what happened, then the end of the
  /// over or a milestone if it brought one.
  List<ScoreCue> _cuesFor(ScoreEvent e, String? facing, int oversBefore, int runsBefore) {
    String name(String? id) => id == null ? '' : m.playerName(id);
    switch (e) {
      case NewBatter b:
        return [ScoreCue(context.tr('fb_batter_in', {'name': name(b.player)}), CueKind.info)];
      case NewBowler b:
        return [ScoreCue(context.tr('fb_bowler', {'name': name(b.player)}), CueKind.info)];
      case SwapStrike _:
        return [ScoreCue(context.tr('fb_strike', {'name': name(inn.striker)}), CueKind.info)];
      case Ball b:
        final out = <ScoreCue>[];
        if (b.wicket != null && b.wicket!.countsAsWicket) {
          out.add(ScoreCue(context.tr('fb_wicket', {'name': name(b.outPlayer ?? facing)}), CueKind.wicket));
        } else if (b.extra == Extra.wide) {
          out.add(ScoreCue(context.tr('fb_wide', {'n': b.total}), CueKind.extra));
        } else if (b.extra == Extra.noBall) {
          out.add(ScoreCue(context.tr(inn.freeHitNext ? 'fb_noball' : 'fb_noball_plain', {'n': b.total}), CueKind.extra));
          // A four or six hit off the no ball is still the batter's boundary.
          if (b.batBoundary && b.runs == 6) out.add(ScoreCue(context.tr('fb_six'), CueKind.six));
          if (b.batBoundary && b.runs == 4) out.add(ScoreCue(context.tr('fb_four'), CueKind.four));
        } else if (b.extra == Extra.bye) {
          out.add(ScoreCue(context.tr('fb_byes', {'n': b.runs}), CueKind.extra));
        } else if (b.extra == Extra.legBye) {
          out.add(ScoreCue(context.tr('fb_legbyes', {'n': b.runs}), CueKind.extra));
        } else if (b.boundary && b.runs == 6) {
          out.add(ScoreCue(context.tr('fb_six'), CueKind.six));
        } else if (b.boundary && b.runs == 4) {
          out.add(ScoreCue(context.tr('fb_four'), CueKind.four));
        } else if (b.runs == 0) {
          out.add(ScoreCue(context.tr('fb_dot'), CueKind.dot));
        } else {
          out.add(ScoreCue(context.tr(b.runs == 1 ? 'fb_runs' : 'fb_runs_pl', {'n': b.runs}), CueKind.runs));
        }
        // A 50 or 100 for the batter who faced.
        final now = facing == null ? 0 : inn.batters[facing]?.runs ?? 0;
        for (final (mark, key) in [(100, 'fb_hundred'), (50, 'fb_fifty')]) {
          if (runsBefore < mark && now >= mark) {
            out.add(ScoreCue(context.tr(key, {'name': name(facing)}), CueKind.milestone));
            break;
          }
        }
        if (inn.overs.length > oversBefore && inn.overs.isNotEmpty) {
          final runs = inn.overs.last.fold<int>(0, (a, x) => a + x.total);
          out.add(ScoreCue(context.tr('fb_over', {'o': inn.overs.length, 'r': runs}), CueKind.over));
        }
        return out;
      default:
        return const [];
    }
  }

  void _undo() {
    _clearBanners(); // a pop-up or milestone for the ball taken back
    _gfx.clearQueue();
    final last = inn.events.isEmpty ? null : inn.events.last;
    if (last != null) _cues.show([ScoreCue(context.tr('fb_undo', {'what': _eventName(last)}), CueKind.undo)]);
    if (inn.undo()) {
      HapticFeedback.selectionClick();
      _commit();
    } else if (n > 0) {
      // Undo back into the first innings.
      m.innings.removeLast();
      n--;
      inn = m.inningsAt(n);
      m.status = MatchStatus.live;
      m.result = '';
      inn.undo();
      _commit();
    }
  }

  /// Ask for whatever the Laws need next: batter, bowler, or innings end.
  Future<void> _ensure() async {
    if (_prompting || !mounted) return;
    _prompting = true;
    try {
      while (mounted) {
        if (inn.isComplete) {
          await _inningsOver();
          break;
        }
        if (inn.needsBatter) {
          final id = await _pickBatter();
          if (id == null) break;
          _add(NewBatter(id, striker: inn.striker == null));
          continue;
        }
        if (inn.needsBowler) {
          final id = await _pickBowler();
          if (id == null) break;
          _add(NewBowler(id));
          continue;
        }
        break;
      }
    } finally {
      _prompting = false;
    }
  }

  /// Suggestions from the side's saved squad for a typed name.
  List<PickOption> _squadSuggest(String side, String typed) {
    final s = context.read<AppState>();
    final teamId = m.teamId(side);
    if (teamId == null) return [];
    return [
      for (final p in s.similarIn(teamId, typed).where((p) => m.player(p.id) == null))
        PickOption(p.id, p.name, subtitle: context.trr('in_squad_use', {'name': p.name}))
    ];
  }

  /// Turns a picker result into a player id in this match, adding the player
  /// to the XI (and the team squad) when new.
  Future<String?> _resolvePick(PickResult? r, String side) async {
    if (r == null) return null;
    final s = context.read<AppState>();
    if (r.id != null) {
      if (m.player(r.id!) != null) return r.id;
      final cp = s.clubPlayer(r.id);
      if (cp == null) return null;
      final p = await s.addMatchPlayer(m, side, cp.name, existing: cp);
      _refreshRules();
      return p.id;
    }
    final p = await s.addMatchPlayer(m, side, r.newName!);
    _refreshRules();
    return p.id;
  }

  /// Squad size changed: replay the innings with the new all-out limit.
  void _refreshRules() {
    m.innings[n] = inn.events;
    inn = m.inningsAt(n);
    context.read<AppState>().saveMatch(m);
  }

  Future<String?> _pickBatter() async {
    final batted = inn.batters.entries
        .where((e) => e.value.how != Dismissal.retiredHurt)
        .map((e) => e.key)
        .toSet();
    // Super Over: a batter out in an earlier one can't bat again.
    final barred = MatchRecord.isSuperOver(n) ? m.superOverBarredBatters(MatchRecord.superOverOf(n)) : const <String>{};
    final options = m.eleven(batSide)
        .where((p) => !batted.contains(p.id) && p.id != inn.striker && p.id != inn.nonStriker && !barred.contains(p.id))
        .toList();
    final team = m.team(batSide);
    final title = inn.batters.isEmpty
        ? (inn.striker == null ? context.trr('striker') : context.trr('non_striker'))
        : '${context.trr('next_batter')} · $team';
    final r = await showPlayerPicker(
      context,
      title: title,
      badge: inn.wickets > 0 ? context.trr('n_down', {'n': inn.wickets}) : null,
      header: Text(context.trr('yet_to_bat_n', {'n': options.length}), style: T.sub),
      options: [
        for (var i = 0; i < options.length; i++)
          PickOption(
            options[i].id,
            options[i].name,
            highlight: i == 0,
            subtitle: i == 0 ? context.trr('next_in_order') : _playerLine(options[i].id),
            tags: [
              if (m.captain(batSide) == options[i].id) 'C',
              if (m.keeper(batSide) == options[i].id) 'WK',
            ],
          ),
      ],
      addNote: context.trr('not_listed_note', {'team': team}),
      suggest: (t) => _squadSuggest(batSide, t),
      confirm: (n) => context.trr('walks_in', {'name': n}),
    );
    return _resolvePick(r, batSide);
  }

  int? get _quota => m.overs <= 0 || MatchRecord.isSuperOver(n) ? null : (m.overs / 5).ceil();

  Future<String?> _pickBowler({bool change = false}) async {
    final bpo = inn.rules.ballsPerOver;
    final quota = _quota;
    final pool = m.eleven(bowlSide);
    // Super Over: whoever bowled the last one can't bowl this one.
    final barred = MatchRecord.isSuperOver(n) ? m.superOverBarredBowlers(MatchRecord.superOverOf(n)) : const <String>{};
    String? why(Player p) {
      if (barred.contains(p.id)) return context.trr('so_bowled_last');
      if (p.id == inn.lastOverBowler && !change) return context.trr('just_bowled');
      final c = inn.bowlers[p.id];
      if (quota != null && c != null && c.legalBalls >= quota * bpo) {
        return context.trr('quota_full', {'n': quota});
      }
      return null;
    }

    var disabled = {for (final p in pool) p.id: why(p)};
    if (pool.isNotEmpty && disabled.values.every((v) => v != null)) {
      disabled = {for (final p in pool) p.id: p.id == inn.lastOverBowler || barred.contains(p.id) ? why(p) : null};
    }
    String sub(Player p) {
      final c = inn.bowlers[p.id];
      if (c == null) return context.trr('not_bowled_yet');
      final left = quota == null ? null : quota - c.legalBalls ~/ bpo;
      return '${c.overs(bpo)}-${c.maidens}-${c.runs}-${c.wickets}'
          '${left == null ? '' : ' · ${context.trr('overs_left', {'n': left})}'}';
    }

    final last = inn.overs.isNotEmpty && inn.thisOver.isEmpty ? inn.overs.last : null;
    final header = last == null || change
        ? null
        : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(context.trr('over_done', {'n': inn.overs.length, 'r': last.fold<int>(0, (a, b) => a + b.total)}),
                style: T.sub),
            const SizedBox(height: 6),
            Wrap(spacing: 4, runSpacing: 4, children: [for (final b in last) BallChip(b.label)]),
            if (inn.striker != null) ...[
              const SizedBox(height: 6),
              Text(context.trr('faces_next', {'name': name(inn.striker)}), style: T.inter(13, 600, C.g700)),
            ],
          ]);
    final ordered = List.of(pool)
      ..sort((a, b) {
        final da = disabled[a.id] != null ? 1 : 0, db = disabled[b.id] != null ? 1 : 0;
        if (da != db) return da - db;
        return (inn.bowlers[b.id]?.legalBalls ?? -1).compareTo(inn.bowlers[a.id]?.legalBalls ?? -1);
      });
    final r = await showPlayerPicker(
      context,
      title: change
          ? context.trr('change_bowler')
          : MatchRecord.isSuperOver(n)
              ? '${_superOverName()} · ${m.team(bowlSide)}'
              : inn.legalBalls == 0
                  ? context.trr('opening_bowler')
                  : context.trr('next_bowler'),
      header: header,
      options: [
        for (final p in ordered)
          PickOption(p.id, p.name, subtitle: sub(p), disabled: disabled[p.id]),
      ],
      addNote: context.trr('not_listed_note', {'team': m.team(bowlSide)}),
      suggest: (t) => _squadSuggest(bowlSide, t),
      confirm: (n) => change ? n : context.trr('start_over_n', {'n': inn.overs.length + 1}),
    );
    return _resolvePick(r, bowlSide);
  }

  Future<String?> _pick(String title, List<Player> players, {Map<String, String> disabled = const {}}) {
    return showAppSheet<String>(
      context,
      ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * .75),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 8), child: Text(title, style: T.h2)),
          Flexible(
            child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 0, 16, 24), children: [
              ListGroup(children: [
                for (final p in players)
                  ListRow(
                    leading: Avatar(initialsOf(p.name), pic: context.read<AppState>().personPic(p.id)),
                    title: p.name,
                    subtitle: _playerLine(p.id) ?? disabled[p.id],
                    titleStyle: disabled.containsKey(p.id) ? T.title.copyWith(color: C.muted) : null,
                    onTap: disabled.containsKey(p.id) ? null : () => Navigator.pop(context, p.id),
                  ),
              ]),
            ]),
          ),
        ]),
      ),
    );
  }

  String? _playerLine(String id) {
    final b = inn.bowlers[id];
    if (b != null) return '${b.overs(inn.rules.ballsPerOver)} ov · ${b.wickets}-${b.runs}';
    final c = inn.batters[id];
    if (c != null && c.how == Dismissal.retiredHurt) return '${c.runs} (${c.balls}) · retired hurt';
    return null;
  }

  /// "Super Over" or "Super Over 2" for the innings being scored.
  String _superOverName([int? at]) {
    final k = MatchRecord.superOverOf(at ?? n);
    return k <= 1 ? context.trr('super_over') : context.trr('super_over_n', {'n': k});
  }

  Future<void> _inningsOver() async {
    final s = context.read<AppState>();
    // The first innings of the match or of a Super Over: a break, then the chase.
    if (n.isEven) {
      final so = MatchRecord.isSuperOver(n);
      // The full card of the innings just ended, with the target.
      final next = m.rulesFor(n + 1);
      final balls = so ? next.ballsPerOver : next.overs * next.ballsPerOver;
      final need = inn.score + 1;
      final go = await Navigator.of(context).push<bool>(MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => InningsSummaryScreen(
          match: m,
          innings: n,
          title: so ? _superOverName() : context.tr('innings_break'),
          headline: context.tr('ib_need', {'team': m.team(bowlSide), 'r': need}),
          subline: balls > 0
              ? context.tr('ib_need_sub', {'b': balls, 'rr': (need * next.ballsPerOver / balls).toStringAsFixed(2)})
              : null,
          go: context.tr(so ? 'start_chase' : 'start_2nd'),
        ),
      ));
      if (go == true) {
        _nextInnings();
      } else {
        _undo();
      }
      return;
    }

    // Scores level: the scorer may play a Super Over, or another one if the
    // last was tied as well.
    if (m.winnerSide == 'tie') {
      final again = m.superOvers > 0;
      final last = m.inningsAt(n);
      final choice = await showAppDialog<String>(
        context,
        dismissible: false,
        icon: Icons.balance,
        title: context.tr(again ? 'so_tied' : 'match_tied'),
        body: again
            ? context.tr('so_tied_body', {'score': last.score})
            : context.tr('tied_body', {'score': last.score, 'team': m.team(m.battingSide(n + 1))}),
        actions: [
          DialogAction(context.tr(again ? 'play_another_so' : 'play_super_over'), value: 'so'),
          DialogAction(context.tr('finish_tied'), value: 'finish', kind: DialogButton.secondary),
          DialogAction(context.tr('undo_last_ball'), value: 'undo', kind: DialogButton.quiet),
        ],
      );
      if (choice == 'so') {
        _nextInnings();
      } else if (choice == 'finish') {
        m.result = m.computeResult();
        _finish(s);
      } else {
        _undo();
      }
      return;
    }

    m.result = m.computeResult();
    // The full card of the last innings, with the result over it.
    final finish = await Navigator.of(context).push<bool>(MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => InningsSummaryScreen(
        match: m,
        innings: n,
        title: context.tr('match_over'),
        headline: m.result,
        go: context.tr('finish_match'),
      ),
    ));
    if (finish == true) {
      _finish(s);
    } else {
      m.result = '';
      _undo();
    }
  }

  /// Starts the next innings: the chase, or a Super Over.
  void _nextInnings() {
    // Cards about the innings just ended don't carry over into the next.
    _gfx.clearQueue();
    _gfx.hide();
    m.innings.add([]);
    n = m.innings.length - 1;
    inn = m.inningsAt(n);
    final t = inn.rules.target;
    if (t != null) _cues.show([ScoreCue(context.tr('fb_innings', {'team': m.team(m.battingSide(n)), 't': t}), CueKind.over)]);
    if (n.isEven && MatchRecord.isSuperOver(n) && (_streamingThis || _camOn)) {
      _showBanners(null, [OverlayMoment.superOver(m, n)], null);
    }
    _commit();
    _prompting = false;
    WidgetsBinding.instance.addPostFrameCallback((_) => _ensure());
  }

  void _finish(AppState s) {
    m.status = MatchStatus.completed;
    _updateFixture(s);
    _commit();
    // The camera stays on air a minute so viewers see the result.
    if (_camOn && (_club?.endAfterResult ?? true)) {
      _cam!.endAfter(const Duration(minutes: 1)).catchError((Object e) => debugPrint('camera end failed: $e'));
    }
    // This phone stops sending when the scorer moves on: its video ends too.
    if (_phoneLiveId != null || _streamingThis) unawaited(_endPhoneLive());
    if (mounted) {
      Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => PlayerOfMatchScreen(matchId: m.id)));
    }
  }

  /// A match scored in the app updates its tournament fixture.
  void _updateFixture(AppState s) {
    if (m.tournamentId == null || m.fixtureId == null) return;
    final t = s.data.tournaments.where((t) => t.id == m.tournamentId).firstOrNull;
    final f = t?.fixtures.where((f) => f.id == m.fixtureId).firstOrNull;
    if (t == null || f == null) return;
    final aSide = t.teamName(f.teamA) == m.teamA ? 'A' : 'B';
    // The match's own innings; a Super Over only decides the winner.
    for (var k = 0; k < m.mainInnings; k++) {
      final i = m.inningsAt(k);
      final isA = m.battingSide(k) == aSide;
      if (isA) {
        f
          ..aRuns = i.score
          ..aWkts = i.wickets
          ..aBalls = i.legalBalls
          ..aAllOut = i.wickets >= i.wicketLimit;
      } else {
        f
          ..bRuns = i.score
          ..bWkts = i.wickets
          ..bBalls = i.legalBalls
          ..bAllOut = i.wickets >= i.wicketLimit;
      }
    }
    f.status = 'done';
    f.matchId = m.id;
    final w = m.winnerSide;
    f.winner = w == null || w == 'tie' ? 'tie' : (w == aSide ? f.teamA : f.teamB);
    s.saveTournament(t);
  }

  // ------------------------------------------------------------- sheets

  Future<void> _wicketSheet() async {
    final r = await showAppSheet<Ball>(
      context,
      _WicketSheet(
        striker: inn.striker!,
        nonStriker: inn.nonStriker,
        fielders: m.squad(bowlSide),
        name: name,
        freeHit: inn.freeHitNext,
      ),
    );
    if (r != null) _add(r);
  }

  Future<void> _extraSheet(Extra x) async {
    final r = await showAppSheet<Ball>(
      context,
      _ExtraSheet(extra: x, team: m.team(batSide), striker: name(inn.striker), bowler: name(inn.bowler)),
    );
    if (r != null) _add(r);
  }

  Future<void> _moreSheet() async {
    final choice = await showAppSheet<String>(
      context,
      SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(context.tr('more_options'), style: T.h2),
          const SizedBox(height: 12),
          ListGroup(children: [
            for (final (k, icon) in [
              ('add_player', Icons.person_add_alt),
              ('edit_player', Icons.edit_outlined),
              ('runout', Icons.directions_run),
              ('swap_strike', Icons.swap_horiz),
              ('change_bowler', Icons.sports_baseball_outlined),
              ('retired_hurt', Icons.healing_outlined),
              ('retired_out', Icons.logout),
              ('penalty', Icons.gavel),
              ('end_innings', Icons.stop_circle_outlined),
            ])
              ListRow(
                leading: IconCircle(icon),
                title: k == 'runout' ? 'Run out' : context.tr(k),
                onTap: () => Navigator.pop(context, k),
              ),
          ]),
        ]),
      ),
    );
    if (!mounted || choice == null) return;
    switch (choice) {
      case 'runout':
        final r = await showAppSheet<Ball>(
          context,
          _WicketSheet(
            striker: inn.striker!,
            nonStriker: inn.nonStriker,
            fielders: m.squad(bowlSide),
            name: name,
            freeHit: inn.freeHitNext,
            initial: Dismissal.runOut,
          ),
        );
        if (r != null) _add(r);
      case 'swap_strike':
        _add(const SwapStrike());
      case 'add_player':
        await _addLatePlayer();
      case 'edit_player':
        final who = await _pick(context.trr('edit_player'), [...m.squadA, ...m.squadB]);
        if (who != null) await _editPlayer(who);
      case 'change_bowler':
        final id = await _pickBowler(change: true);
        if (id != null) _add(NewBowler(id));
      case 'retired_hurt':
      case 'retired_out':
        final who = await _pick(context.trr('retire'), [
          for (final id in [inn.striker, inn.nonStriker])
            if (id != null) Player(id, name(id))
        ]);
        if (who != null) {
          _add(NonBallDismissal(who, choice == 'retired_hurt' ? Dismissal.retiredHurt : Dismissal.retiredOut));
        }
      case 'penalty':
        final toBat = await showAppDialog<bool>(
          context,
          icon: Icons.gavel,
          title: context.tr('penalty'),
          actions: [
            DialogAction('${context.tr('penalty_bat')} (${m.team(batSide)})', value: true, kind: DialogButton.secondary),
            DialogAction('${context.tr('penalty_field')} (${m.team(bowlSide)})', value: false, kind: DialogButton.secondary),
            DialogAction(context.tr('cancel'), kind: DialogButton.quiet),
          ],
        );
        if (toBat != null) _add(PenaltyRuns(5, toBatting: toBat));
      case 'end_innings':
        final ok = await confirmDialog(
          context,
          icon: Icons.flag_outlined,
          danger: true,
          title: context.tr('end_innings_q'),
          body: context.tr('end_innings_body', {'s': '${inn.score}/${inn.wickets}', 'o': inn.oversText}),
          yes: context.tr('end_innings'),
        );
        if (ok) _add(const EndInnings());
    }
  }

  Future<void> _editPlayer(String id) async {
    final s = context.read<AppState>();
    final changed = await showAppSheet<bool>(
      context,
      EditPlayerSheet(player: s.clubPlayer(id), match: m, matchPlayerId: id),
    );
    if (changed == true && mounted) {
      m = s.data.matches.firstWhere((x) => x.id == m.id);
      inn = m.inningsAt(n);
      setState(() {});
    }
  }

  /// A late arrival joins the XI; a substitute only fields.
  Future<void> _addLatePlayer() async {
    final s = context.read<AppState>();
    final r = await showAppSheet<(String, String, ClubPlayer?, bool, bool)>(context, _LatePlayerSheet(match: m, batSide: batSide));
    if (r == null || !mounted) return;
    final (side, nm, existing, sub, save) = r;
    await s.addMatchPlayer(m, side, nm, existing: existing, saveToSquad: save, sub: sub);
    _refreshRules();
    setState(() {});
    if (mounted) _toast(context.trr('player_added', {'name': nm}));
  }

  // --------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    // The scorer is a dense control surface: it sizes to the screen, a bit
    // smaller on a narrow or short phone and a bit bigger on a tablet, and
    // a large system font is capped so the keypad and score still fit.
    final mq = MediaQuery.of(context);
    final k = scorerScale(mq.size);
    final text = k * math.min(mq.textScaler.scale(14) / 14, 1.0);
    return MediaQuery(
      data: mq.copyWith(textScaler: TextScaler.linear(text)),
      child: _screen(context, k),
    );
  }

  Widget _screen(BuildContext context, double k) {
    context.watch<AppState>();
    final bpo = inn.rules.ballsPerOver;
    final striker = inn.striker == null ? null : inn.batters[inn.striker];
    final non = inn.nonStriker == null ? null : inn.batters[inn.nonStriker];
    final bowler = inn.bowler == null ? null : inn.bowlers[inn.bowler];
    final p = inn.currentPartnership;
    final ready = !inn.needsBatter && !inn.needsBowler && !inn.isComplete;

    // Sideways and live the players take less height, so the keypad keeps
    // its room: no strike rate ([sr] false), or name and runs on one line
    // ([line]) on a short phone.
    Widget batterCell(BatterCard? c, bool isStriker, {bool line = false, bool sr = true}) {
      final mark = Icon(isStriker ? Icons.radio_button_checked : Icons.radio_button_off,
          size: (line ? 18 : 20) * k, color: isStriker ? C.g700 : C.muted);
      final who = Text(c == null ? '—' : name(c.id),
          overflow: TextOverflow.ellipsis,
          maxLines: 1,
          style: T.inter(line ? 14 : 15, isStriker ? 700 : 400, C.ink));
      final runs = Text.rich(
        TextSpan(children: [
          TextSpan(text: '${c?.runs ?? 0}', style: T.grotesk(line ? 18 : 24, 700, C.ink)),
          TextSpan(text: ' (${c?.balls ?? 0})', style: T.sub),
        ]),
        maxLines: 1,
      );
      return InkWell(
        onTap: c == null || isStriker ? null : () => _add(const SwapStrike()),
        onLongPress: c == null ? null : () => _editPlayer(c.id),
        child: line
            ? Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(children: [mark, const SizedBox(width: 5), Flexible(child: who), const SizedBox(width: 6), runs]),
              )
            : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [mark, const SizedBox(width: 6), Flexible(child: who)]),
                const SizedBox(height: 4),
                runs,
                if (sr) Text('SR ${(c?.strikeRate ?? 0).toStringAsFixed(1)}', style: T.sub),
              ]),
      );
    }

    final land = MediaQuery.of(context).orientation == Orientation.landscape;
    final streaming = _streamingThis;
    final app = context.watch<AppState>();

    final appBar = AppBar(
      toolbarHeight: land ? 48 : null,
      title: Text('${m.teamA} ${context.tr('vs')} ${m.teamB}'),
      actions: [
        AppMenuButton<String>(
          onSelected: (v) async {
            if (v == 'scorecard') {
              Navigator.push(context, MaterialPageRoute(builder: (_) => ScorecardScreen(matchId: m.id)));
            } else if (v == 'link') {
              showMatchShare(context, m);
            } else if (v == 'commentary') {
              Navigator.push(context,
                  MaterialPageRoute(builder: (_) => ScorecardScreen(matchId: m.id, initialTab: 2)));
            } else if (v == 'end') {
              // Ending an innings early is big: ask first, say what happens.
              final ok = await confirmDialog(
                context,
                icon: Icons.flag_outlined,
                danger: true,
                title: context.tr('end_innings_q'),
                body: context.tr('end_innings_body', {'s': '${inn.score}/${inn.wickets}', 'o': inn.oversText}),
                yes: context.tr('end_innings'),
              );
              if (ok) _add(const EndInnings());
            } else if (v == 'camera') {
              _manageCamera();
            } else if (v == 'golive') {
              if (await requirePro(context, 'live_stream') && mounted) _goLiveSheet();
            } else if (v == 'shots') {
              setState(() => _shotDirs = !_shotDirs);
              ShotDirections.save(_shotDirs);
              _toast(context.tr(_shotDirs ? 'shot_on' : 'shot_off'));
            } else if (v == 'fans') {
              _openFans();
            }
          },
          items: [
            AppMenuItem(value: 'scorecard', icon: Icons.table_chart_outlined, label: context.tr('scorecard')),
            AppMenuItem(
                value: 'commentary', icon: Icons.subject, label: context.tr('commentary')),
            AppMenuItem(value: 'link', icon: Icons.link, label: context.tr('share_link')),
            if (!streaming && _cam != null && !_camOn)
              AppMenuItem(
                value: 'golive',
                icon: Icons.sensors,
                label: context.tr('go_live_fb'),
                badge: const ProTag(feature: 'live_stream'),
                dividerAbove: true,
              ),
            if (!streaming && _cam != null && _camOn)
              AppMenuItem(
                value: 'camera',
                icon: Icons.videocam_outlined,
                label: context.tr('cam_menu'),
                sub: context.tr(switch (_cam!.streamStatus) {
                  null || CameraStatus.ended => 'menu_cam_none',
                  CameraStatus.waiting => 'menu_cam_waiting',
                  CameraStatus.live => 'menu_cam_live',
                  CameraStatus.reconnecting || CameraStatus.lost => 'menu_cam_down',
                }),
                dividerAbove: true,
              ),
            if (!streaming && _camOn)
              AppMenuItem(value: 'fans', icon: Icons.forum_outlined, label: context.tr('fans_title')),
            AppMenuItem(
              value: 'shots',
              icon: Icons.explore_outlined,
              label: context.tr('shot_record'),
              on: _shotDirs,
              dividerAbove: true,
            ),
            AppMenuItem(
              value: 'end',
              icon: Icons.flag_outlined,
              label: context.tr('end_innings'),
              sub: inn.isComplete ? context.tr('menu_end_done') : null,
              danger: true,
              enabled: !inn.isComplete && inn.log.isNotEmpty,
              dividerAbove: true,
            ),
          ],
        ),
      ],
    );

    final scoreLine = FittedBox(
      fit: BoxFit.scaleDown,
      alignment: AlignmentDirectional.centerStart,
      child: Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
        AppChip(
          label: m.team(batSide),
          icon: const Icon(Icons.swap_vert, size: 18, color: C.g700),
          onTap: m.innings.length > 1 || n > 0
              ? () => Navigator.push(context,
                  MaterialPageRoute(builder: (_) => ScorecardScreen(matchId: m.id)))
              : null,
        ),
        const SizedBox(width: 12),
        Text('${inn.score}/${inn.wickets}', style: T.grotesk(land ? 30 : 40, 700, C.ink)),
        const SizedBox(width: 6),
        Text('(${inn.oversText}/${inn.rules.overs})', style: T.grotesk(land ? 14 : 16, 500, C.muted)),
        if (MatchRecord.isSuperOver(n)) ...[
          const SizedBox(width: 10),
          Pill(_superOverName().toUpperCase(), color: C.dueFg),
        ],
      ]),
    );

    // Between overs the last over shows faded until the next ball.
    final lastOver = inn.thisOver.isEmpty && inn.overs.isNotEmpty;
    final thisOverRow = Row(children: [
      Pill(context.tr('this_over')),
      const SizedBox(width: 6),
      Expanded(
        child: lastOver
            ? Opacity(opacity: .45, child: OverBalls([for (final b in inn.overs.last) b.label], size: 32 * k))
            : OverBalls(
                [for (final b in inn.thisOver) b.label],
                size: 32 * k,
                slots: inn.rules.ballsPerOver - inn.thisOver.where((b) => b.legal).length,
              ),
      ),
    ]);

    // The whole cell is the tap target, big enough for a thumb.
    Widget bowlerCell({bool line = false, bool sr = true}) {
      final figures = Text.rich(
        TextSpan(children: [
          TextSpan(
              text: '${bowler?.wickets ?? 0}-${bowler?.runs ?? 0}',
              style: T.grotesk(line ? 18 : (land ? 20 : 24), 700, C.ink)),
          TextSpan(text: ' (${bowler?.overs(bpo) ?? '0'})', style: T.sub),
        ]),
        maxLines: 1,
      );
      return InkWell(
        onTap: inn.bowler == null ? null : () => _editPlayer(inn.bowler!),
        child: line
            ? Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                  Flexible(
                    child: Text(name(inn.bowler),
                        style: T.inter(14, 400, C.ink), overflow: TextOverflow.ellipsis, maxLines: 1),
                  ),
                  const SizedBox(width: 6),
                  figures,
                ]),
              )
            : Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text(name(inn.bowler), style: T.inter(15, 400, C.ink), overflow: TextOverflow.ellipsis, maxLines: 1),
                const SizedBox(height: 4),
                if (sr) ...[
                  Text('${bowler?.wickets ?? 0}-${bowler?.runs ?? 0}', style: T.grotesk(land ? 20 : 24, 700, C.ink)),
                  Text('(${bowler?.overs(bpo) ?? '0'} ov)', style: T.sub),
                ] else
                  figures,
              ]),
      );
    }

    Widget players({bool line = false, bool sr = true}) => Row(
          crossAxisAlignment: line ? CrossAxisAlignment.center : CrossAxisAlignment.start,
          children: [
            // A gap between the three, so long names never run together.
            Expanded(child: batterCell(striker, true, line: line, sr: sr)),
            const SizedBox(width: Sp.s),
            Expanded(child: batterCell(non, false, line: line, sr: sr)),
            const SizedBox(width: Sp.s),
            Expanded(child: bowlerCell(line: line, sr: sr)),
          ],
        );
    final batterBowler = players();

    final needText = inn.runsNeeded != null && inn.ballsLeft != null
        ? '${m.team(batSide)} ${context.tr('need', {'r': inn.runsNeeded!, 'b': inn.ballsLeft!})}'
        : null;
    final rateText = inn.requiredRate != null
        ? '${context.tr('rrr')} ${inn.requiredRate!.toStringAsFixed(2)} · ${context.tr('target')} ${inn.rules.target}'
        : '${context.tr('crr')} ${inn.runRate.toStringAsFixed(2)}';

    final prompt = !ready && !inn.isComplete
        ? OutlinedButton(
            onPressed: _ensure,
            child: Text(inn.needsBatter ? context.tr('select_batter') : context.tr('select_bowler')),
          )
        : null;

    /// The space between the score and the keypad when not streaming.
    Widget gap({bool fill = false}) {
      return RecentOversPanel(
        inn: inn,
        fill: fill,
        need: needText,
        needSub: needText == null ? null : rateText,
        footer: land
            ? '${context.tr('pship')} ${p?.runs ?? 0} (${p?.balls ?? 0}) · ${context.tr('extras')} ${inn.extras.total}'
            : null,
      );
    }

    // The space left above the keypad: the runs chart when it fits, else
    // two more quick facts when a row fits, so the screen has no empty gap.
    Widget fillRest() => SliverLayoutBuilder(builder: (context, c) {
          final scale = MediaQuery.textScalerOf(context).scale(1);
          final left = c.viewportMainAxisExtent - c.precedingScrollExtent;
          final plot = math.min(left - 20 - 64 * scale, 480.0);
          if (plot >= 70) {
            return SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
              sliver: SliverToBoxAdapter(
                child: LiveInfoPanel(match: m, innings: n, chartOnly: true, chartHeight: plot),
              ),
            );
          }
          return SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
            sliver: SliverToBoxAdapter(
              child: left - 18 >= 52 * scale
                  ? LiveInfoPanel(match: m, innings: n, moreOnly: true)
                  : const SizedBox.shrink(),
            ),
          );
        });

    final infoRow = Row(children: [
      if (inn.runsNeeded != null && inn.ballsLeft != null && !inn.isComplete)
        _info('${context.tr('need_short')} ', '${inn.runsNeeded} (${inn.ballsLeft})')
      else
        _info('${context.tr('extras')} ', '${inn.extras.total}'),
      const SizedBox(width: 6),
      if (inn.requiredRate != null)
        _info('${context.tr('rrr')} ', inn.requiredRate!.toStringAsFixed(2))
      else
        _info('${context.tr('crr')} ', inn.runRate.toStringAsFixed(2)),
      const SizedBox(width: 6),
      _info('${context.tr('pship')} ', '${p?.runs ?? 0} (${p?.balls ?? 0})'),
    ]);

    final keypad = _Keypad(
      key: _keypadKey,
      enabled: ready,
      fill: land,
      onRuns: _runs,
      onWicket: _wicketSheet,
      onMore: _moreSheet,
      onUndo: _undo,
      onExtra: _extraSheet,
      scale: k,
    );

    // Stream graphics, in one row over the keypad, while a stream is on.
    final rail = _camOn || streaming || _phoneScore ? StreamRail(director: _gfx, match: m, innings: n) : null;

    final camLink = _cam?.active;
    final banners = [
      // This phone's live with the camera off: the score screen is on air.
      if (_phoneScore && !streaming)
        PhoneScoreBar(
          sending: _standIn == 'sending',
          slow: _scoreAsked != null && DateTime.now().difference(_scoreAsked!) > const Duration(seconds: 40),
          busy: _handing,
          compact: land,
          onCameraOn: LiveStream.supported ? _cameraOn : null,
          onStop: _endStream,
        ),
      if (_cam != null && !streaming && _camOn)
        CameraLinkBar(
          controller: _cam!,
          onCreate: _cameraLink,
          onManage: _manageCamera,
          onResend: _cameraLink,
          compact: true, // one thin line, so the score has the room
        ),
      // Each place while they start, or one Facebook refused: it folds into
      // the bar once every place is live.
      if (_cam != null && !streaming && camLink != null && !land && LivePlacesList.worthShowing(camLink))
        Material(
          color: Colors.white,
          child: InkWell(
            onTap: _manageCamera,
            child: Container(
              decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: C.line))),
              padding: const EdgeInsets.fromLTRB(12, 2, 12, 2),
              child: LivePlacesList(controller: _cam!),
            ),
          ),
        ),
      if (app.offline) InfoBanner(context.tr('saved_offline')),
      if (inn.freeHitNext) InfoBanner(context.tr('free_hit_on'), kind: BannerKind.error),
    ];

    // Score + need, used beside / under the camera picture.
    final scoreCard = AppCard(
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
      child: Row(children: [
        Expanded(child: scoreLine),
        const SizedBox(width: 8),
        Flexible(
          // Short: the team is already in the score line beside it.
          child: Text(
              needText == null
                  ? rateText
                  : '${context.tr('need_short')} ${inn.runsNeeded} (${inn.ballsLeft})\n$rateText',
              textAlign: TextAlign.end,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: T.inter(12, 600, needText == null ? C.muted : C.g700)),
        ),
      ]),
    );
    final playersCard = prompt ??
        AppCard(padding: const EdgeInsets.fromLTRB(12, 6, 12, 6), child: batterBowler);

    if (land && streaming) {
      // Sideways and live: everything about the picture on the left (the
      // picture, its controls and the stream graphics), everything for
      // scoring on the right. The keypad always keeps three rows a thumb can
      // hit: the picture gets smaller first, the players go on one line, and
      // on a very short phone the cards above the keypad scroll.
      return Scaffold(
        appBar: appBar,
        backgroundColor: C.ground,
        body: SafeArea(
          top: false,
          child: Column(children: [
            ...banners,
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
                child: LayoutBuilder(builder: (context, box) {
                  const controlsH = 40.0, railH = 56.0;
                  final picH = box.maxHeight - controlsH - 8 - (rail == null ? 0 : railH + 6);
                  final leftW = (picH * 16 / 9).clamp(box.maxWidth * .38, box.maxWidth * .5).toDouble();
                  final keypadMin = 3 * 46 * k + 8;
                  // Players on two lines while the keypad still gets rows of
                  // about 56 × k; on one line on a shorter phone.
                  final roomy = box.maxHeight >= 345 * k;
                  return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    SizedBox(
                      width: leftW,
                      child: Column(children: [
                        Flexible(child: LivePreview(onCameraOff: _canCameraOff && !_handing ? _cameraOff : null)),
                        const SizedBox(height: 8),
                        LiveControls(onStop: _endStream, handing: _handing),
                        if (rail != null) ...[
                          const SizedBox(height: 6),
                          ClipRRect(borderRadius: BorderRadius.circular(12), child: rail),
                        ],
                      ]),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        ConstrainedBox(
                          constraints: BoxConstraints(maxHeight: math.max(0.0, box.maxHeight - keypadMin - 6)),
                          child: SingleChildScrollView(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                              scoreCard,
                              const SizedBox(height: 6),
                              prompt ??
                                  AppCard(
                                    padding: roomy
                                        ? const EdgeInsets.fromLTRB(12, 6, 12, 6)
                                        : const EdgeInsets.symmetric(horizontal: 10),
                                    child: players(line: !roomy, sr: false),
                                  ),
                              const SizedBox(height: 6),
                              thisOverRow,
                            ]),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Expanded(child: keypad),
                      ]),
                    ),
                  ]);
                }),
              ),
            ),
          ]),
        ),
      );
    }

    if (!land && streaming) {
      // Upright and live: the picture on top, clear, then its controls,
      // then the score, and the keypad at the bottom.
      return Scaffold(
        appBar: appBar,
        backgroundColor: Colors.white,
        body: Column(children: [
          ...banners,
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
            child: Column(children: [
              LivePreview(onCameraOff: _canCameraOff && !_handing ? _cameraOff : null),
              const SizedBox(height: 6),
              LiveControls(onStop: _endStream, handing: _handing),
            ]),
          ),
          Expanded(
            child: CustomScrollView(slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
                sliver: SliverToBoxAdapter(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    scoreLine,
                    if (needText != null) ...[
                      const SizedBox(height: 2),
                      Text('$needText · $rateText', style: T.inter(13, 600, C.g700)),
                    ],
                    const SizedBox(height: 8),
                    prompt ?? batterBowler,
                    const SizedBox(height: 8),
                    thisOverRow,
                    const SizedBox(height: 8),
                    infoRow,
                  ]),
                ),
              ),
              fillRest(),
            ]),
          ),
          if (rail != null)
            DecoratedBox(
              decoration: const BoxDecoration(border: Border(top: BorderSide(color: C.line))),
              child: rail,
            ),
          keypad,
        ]),
      );
    }

    if (land) {
      // Phone sideways, not live: Go live or recent overs on the left, keypad on the right.
      return Scaffold(
        appBar: appBar,
        backgroundColor: C.ground,
        body: SafeArea(
          top: false,
          child: Column(children: [
            ...banners,
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
                child: LayoutBuilder(builder: (context, box) {
                  final leftW = (box.maxWidth * .57).clamp(260.0, 640.0);
                  return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    SizedBox(
                      width: leftW,
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        // As many recent overs as the height allows, so the
                        // column is filled rather than left half empty.
                        Expanded(child: gap(fill: true)),
                        const SizedBox(height: 8),
                        playersCard,
                      ]),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        scoreCard,
                        const SizedBox(height: 6),
                        thisOverRow,
                        const SizedBox(height: 6),
                        if (rail != null) ...[
                          ClipRRect(borderRadius: BorderRadius.circular(12), child: rail),
                          const SizedBox(height: 6),
                        ],
                        Expanded(child: keypad),
                      ]),
                    ),
                  ]);
                }),
              ),
            ),
          ]),
        ),
      );
    }

    return Scaffold(
      appBar: appBar,
      body: Column(children: [
        ...banners,
        Expanded(
          child: ColoredBox(
            color: Colors.white,
            child: CustomScrollView(slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                sliver: SliverToBoxAdapter(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                scoreLine,
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  decoration: BoxDecoration(color: C.g700, borderRadius: BorderRadius.circular(14)),
                  child: Row(children: [
                    Expanded(child: Text(context.tr('batsman'), style: T.inter(12, 700, Colors.white).copyWith(letterSpacing: .6))),
                    Text(context.tr('bowler'), style: T.inter(12, 700, Colors.white).copyWith(letterSpacing: .6)),
                  ]),
                ),
                const SizedBox(height: 10),
                batterBowler,
                const SizedBox(height: 10),
                thisOverRow,
                const SizedBox(height: 10),
                infoRow,
                if (prompt != null) ...[const SizedBox(height: 12), prompt],
                // With a camera on, the stream panel takes this space: no
                // extra stats, so the scorer sees only what they need.
                if (!_camOn) ...[
                  const SizedBox(height: 10),
                  LiveInfoPanel(match: m, innings: n, showChart: false),
                ],
              ]),
                ),
              ),
              if (!_camOn)
                fillRest()
              else
                // The stream panel takes the room left under the score, at
                // the bottom, in the size that fits: the score never scrolls
                // away and there is no gap, on any phone.
                SliverLayoutBuilder(builder: (context, c) {
                  final left = math.max(0.0, c.viewportMainAxisExtent - c.precedingScrollExtent);
                  return SliverToBoxAdapter(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(minHeight: left),
                      child: Align(
                        alignment: Alignment.bottomCenter,
                        child: ListenableBuilder(
                          listenable: _cam!,
                          builder: (context, _) => StreamDock(
                            director: _gfx,
                            match: m,
                            innings: n,
                            camera: _cam!.streamStatus,
                            room: left,
                          ),
                        ),
                      ),
                    ),
                  );
                }),
            ]),
          ),
        ),
        if (rail != null && !_camOn)
          DecoratedBox(
            decoration: const BoxDecoration(border: Border(top: BorderSide(color: C.line))),
            child: rail,
          ),
        keypad,
      ]),
    );
  }

  Widget _info(String k, String v) => Expanded(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          decoration: BoxDecoration(color: C.g50, borderRadius: BorderRadius.circular(8)),
          // The value never cuts off ("P'ship 102 (64)" on a small phone):
          // the text shrinks to fit instead.
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            child: Text.rich(
              TextSpan(children: [
                TextSpan(text: k, style: T.inter(13, 400, C.ink)),
                TextSpan(text: v, style: T.inter(13, 700, C.ink)),
              ]),
              maxLines: 1,
            ),
          ),
        ),
      );
}

/// How big the scorer draws for a screen of [size] (logical pixels): 1 on a
/// typical 440 × 960 phone, down to 0.78 on a small or short one and up to
/// 1.2 on a tablet. Works the same turned sideways.
double scorerScale(Size size) {
  final short = math.min(size.width, size.height), long = math.max(size.width, size.height);
  return math.min(short / 440, long / 960).clamp(.78, 1.2).toDouble();
}

class _Keypad extends StatelessWidget {
  final bool enabled;
  /// Sideways layout: keys stretch to fill the space given.
  final bool fill;
  final ValueChanged<int> onRuns;
  final VoidCallback onWicket, onMore, onUndo;
  final ValueChanged<Extra> onExtra;
  /// [scorerScale] for this screen: key height and spacing follow it.
  final double scale;
  const _Keypad({
    super.key,
    required this.enabled,
    this.fill = false,
    this.scale = 1,
    required this.onRuns,
    required this.onWicket,
    required this.onMore,
    required this.onUndo,
    required this.onExtra,
  });

  @override
  Widget build(BuildContext context) {
    Widget key(String label, Color bg, VoidCallback onTap, {double size = 26, bool always = false}) => Expanded(
          child: Padding(
            padding: EdgeInsets.all(fill ? 3 : 4 * scale),
            child: Material(
              color: (enabled || always) ? bg : bg.withValues(alpha: .45),
              borderRadius: BorderRadius.circular(10),
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: (enabled || always) ? onTap : null,
                child: SizedBox(
                  height: fill ? double.infinity : 68 * scale,
                  child: Center(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(label, style: T.grotesk(fill ? size * .85 : size, 700, Colors.white)),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
    Widget row(List<Widget> keys) => fill
        ? Expanded(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: keys))
        : Row(children: keys);
    return Container(
      decoration: BoxDecoration(color: C.keypadBg, borderRadius: fill ? BorderRadius.circular(10) : null),
      padding: fill
          ? const EdgeInsets.all(4)
          : EdgeInsets.fromLTRB(8, 8, 8, 8 + MediaQuery.of(context).padding.bottom),
      child: Column(mainAxisSize: fill ? MainAxisSize.max : MainAxisSize.min, children: [
        row([
          key('7', C.keyDefault, () => onRuns(7)),
          key('5', C.keyDefault, () => onRuns(5)),
          key('6', C.six, () => onRuns(6)),
          key('4', C.four, () => onRuns(4)),
          key('1', C.keyDefault, () => onRuns(1)),
        ]),
        row([
          key('W', C.danger, onWicket),
          key('3', C.keyDefault, () => onRuns(3)),
          key('2', C.keyDefault, () => onRuns(2)),
          key('0', C.keyDefault, () => onRuns(0)),
          key('•••', C.g900, onMore, always: true),
        ]),
        row([
          key('UNDO', C.keyExtra, onUndo, size: 15, always: true),
          key('LB', C.keyExtra, () => onExtra(Extra.legBye), size: 20),
          key('B', C.keyExtra, () => onExtra(Extra.bye), size: 20),
          key('NB', C.danger, () => onExtra(Extra.noBall), size: 22),
          key('WD', C.keyExtra, () => onExtra(Extra.wide), size: 20),
        ]),
      ]),
    );
  }
}

class _RunPicker extends StatelessWidget {
  final int value, from, to;
  final ValueChanged<int> onChanged;
  const _RunPicker({required this.value, required this.onChanged, this.from = 0, this.to = 7});
  @override
  Widget build(BuildContext context) => Wrap(spacing: 8, runSpacing: 8, children: [
        for (var r = from; r <= to; r++)
          SizedBox(
            width: 52,
            height: 48,
            child: Material(
              color: r == value ? C.g700 : Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
                side: BorderSide(color: r == value ? C.g700 : C.inputBorder),
              ),
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () => onChanged(r),
                child: Center(child: Text('$r', style: T.grotesk(20, 700, r == value ? Colors.white : C.ink))),
              ),
            ),
          ),
      ]);
}

class _ExtraSheet extends StatefulWidget {
  final Extra extra;
  final String team, striker, bowler;
  const _ExtraSheet({required this.extra, required this.team, required this.striker, required this.bowler});
  @override
  State<_ExtraSheet> createState() => _ExtraSheetState();
}

class _ExtraSheetState extends State<_ExtraSheet> {
  late int runs = widget.extra == Extra.bye || widget.extra == Extra.legBye ? 1 : 0;
  Extra nbAs = Extra.none;
  bool boundary = false;

  Ball get ball => Ball(
        runs: runs,
        extra: widget.extra,
        nbRunsAs: widget.extra == Extra.noBall ? nbAs : Extra.none,
        boundary: boundary && (runs == 4 || runs == 6),
      );

  String get preview {
    final b = ball;
    switch (widget.extra) {
      case Extra.noBall:
        final toBat = nbAs == Extra.none ? ' · $runs to ${widget.striker}' : '';
        final bowlerRuns = 1 + (nbAs == Extra.none ? runs : 0);
        return 'NB${runs > 0 ? ' + $runs' : ''} · ${b.total} runs to ${widget.team}$toBat · '
            '$bowlerRuns against ${widget.bowler} · free hit next ball';
      case Extra.wide:
        return '${b.total} wide${b.total == 1 ? '' : 's'} to ${widget.team} · ${b.total} against ${widget.bowler}';
      default:
        return '$runs ${widget.extra == Extra.bye ? 'bye' : 'leg bye'}${runs == 1 ? '' : 's'} · not against the bowler';
    }
  }

  @override
  Widget build(BuildContext context) {
    final (title, sub) = switch (widget.extra) {
      Extra.noBall => (context.tr('nb_title'), context.tr('nb_sub')),
      Extra.wide => (context.tr('wd_title'), context.tr('wd_sub')),
      Extra.bye => (context.tr('b_title'), ''),
      _ => (context.tr('lb_title'), ''),
    };
    final isBye = widget.extra == Extra.bye || widget.extra == Extra.legBye;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(title, style: T.h2),
        if (sub.isNotEmpty) Text(sub, style: T.sub),
        const SizedBox(height: 12),
        if (widget.extra == Extra.noBall) ...[
          Text(context.tr('runs_were'), style: T.inter(14, 600)),
          const SizedBox(height: 6),
          ChoiceChips<Extra>(
            value: nbAs,
            onChanged: (v) => setState(() => nbAs = v),
            options: [
              (Extra.none, context.tr('off_bat')),
              (Extra.bye, context.tr('byes')),
              (Extra.legBye, context.tr('leg_byes')),
            ],
          ),
          const SizedBox(height: 12),
        ],
        _RunPicker(
          value: runs,
          from: isBye ? 1 : 0,
          to: widget.extra == Extra.wide ? 5 : 7,
          onChanged: (r) => setState(() {
            runs = r;
            boundary = r == 4 || r == 6;
          }),
        ),
        if (runs == 4 || runs == 6)
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: boundary,
            title: Text(context.tr('boundary'), style: T.body),
            onChanged: withTick((v) => setState(() => boundary = v ?? false)),
          ),
        const SizedBox(height: 8),
        AppCard(color: C.g50, borderColor: C.g100, padding: const EdgeInsets.all(12), child: Text(preview, style: T.sub)),
        const SizedBox(height: 12),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: widget.extra == Extra.noBall ? C.danger : C.g700),
          onPressed: () => Navigator.pop(context, ball),
          child: Text('${context.tr('record')} ${ball.label}'),
        ),
      ]),
    );
  }
}

class _WicketSheet extends StatefulWidget {
  final String striker;
  final String? nonStriker;
  final List<Player> fielders;
  final String Function(String?) name;
  final bool freeHit;
  final Dismissal? initial;
  const _WicketSheet({
    required this.striker,
    required this.nonStriker,
    required this.fielders,
    required this.name,
    required this.freeHit,
    this.initial,
  });
  @override
  State<_WicketSheet> createState() => _WicketSheetState();
}

class _WicketSheetState extends State<_WicketSheet> {
  late Dismissal how = widget.initial ?? (widget.freeHit ? Dismissal.runOut : Dismissal.bowled);
  String? fielder;
  late String out = widget.striker;
  int runs = 0;
  bool crossed = false;
  Extra on = Extra.none;
  bool showMore = false;

  bool get needsFielder =>
      how == Dismissal.caught || how == Dismissal.runOut || how == Dismissal.stumped;

  static const _labels = {
    Dismissal.bowled: 'Bowled',
    Dismissal.caught: 'Caught',
    Dismissal.lbw: 'LBW',
    Dismissal.runOut: 'Run out',
    Dismissal.stumped: 'Stumped',
    Dismissal.hitWicket: 'Hit wicket',
    Dismissal.obstructing: 'Obstructing the field',
    Dismissal.hitTwice: 'Hit the ball twice',
  };

  @override
  Widget build(BuildContext context) {
    final main = [Dismissal.bowled, Dismissal.caught, Dismissal.lbw, Dismissal.runOut, Dismissal.stumped, Dismissal.hitWicket];
    final more = [Dismissal.obstructing, Dismissal.hitTwice];
    final canPickBatter = how == Dismissal.runOut || how == Dismissal.obstructing;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(context.tr('wicket_how'), style: T.h2),
          if (widget.freeHit) Text('${context.tr('free_hit_on')}: run out only', style: T.err),
          const SizedBox(height: 12),
          ChoiceChips<Dismissal>(
            value: how,
            onChanged: (d) => setState(() {
              how = d;
              if (!(d == Dismissal.runOut || d == Dismissal.obstructing)) out = widget.striker;
              // Keep the delivery only if this dismissal can happen off it.
              if (on == Extra.noBall && !d.allowedOnNoBall) on = Extra.none;
              if (on == Extra.wide && !d.allowedOnWide) on = Extra.none;
            }),
            options: [for (final d in showMore ? [...main, ...more] : main) (d, _labels[d]!)],
          ),
          if (!showMore)
            TextButton(
              onPressed: () => setState(() => showMore = true),
              child: const Text('More: obstructing, hit twice'),
            ),
          // Off a wide: run out, stumped, hit wicket, obstructing (Law 22).
          // Off a no ball: run out, obstructing, hit twice (Law 21).
          if (how.allowedOnWide || how.allowedOnNoBall) ...[
            const SizedBox(height: 8),
            Text('Delivery', style: T.inter(14, 600)),
            const SizedBox(height: 6),
            ChoiceChips<Extra>(
              value: on,
              onChanged: (v) => setState(() => on = v),
              options: [
                (Extra.none, 'Legal'),
                if (how.allowedOnWide) (Extra.wide, 'Wide'),
                if (how.allowedOnNoBall) (Extra.noBall, 'No ball'),
              ],
            ),
          ],
          if (needsFielder) ...[
            const SizedBox(height: 12),
            Text(how == Dismissal.stumped ? 'Keeper' : context.tr('caught_by'), style: T.inter(14, 600)),
            const SizedBox(height: 6),
            DropdownButtonFormField<String>(
              initialValue: fielder,
              isExpanded: true,
              items: [for (final p in widget.fielders) DropdownMenuItem(value: p.id, child: Text(p.name))],
              onChanged: (v) => setState(() => fielder = v),
            ),
          ],
          if (canPickBatter && widget.nonStriker != null) ...[
            const SizedBox(height: 12),
            Text(context.tr('batter_out'), style: T.inter(14, 600)),
            const SizedBox(height: 6),
            ChoiceChips<String>(
              value: out,
              onChanged: (v) => setState(() => out = v),
              options: [
                (widget.striker, '${widget.name(widget.striker)} (striker)'),
                (widget.nonStriker!, widget.name(widget.nonStriker)),
              ],
            ),
          ],
          if (how == Dismissal.runOut) ...[
            const SizedBox(height: 12),
            Text(context.tr('runs_completed'), style: T.inter(14, 600)),
            const SizedBox(height: 6),
            _RunPicker(value: runs, to: 4, onChanged: (r) => setState(() => runs = r)),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: crossed,
              title: Text(context.tr('crossed'), style: T.body),
              onChanged: withTick((v) => setState(() => crossed = v ?? false)),
            ),
          ],
          const SizedBox(height: 12),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: C.danger),
            onPressed: needsFielder && fielder == null && how != Dismissal.runOut
                ? null
                : () => Navigator.pop(
                      context,
                      Ball(
                        runs: how == Dismissal.runOut ? runs : 0,
                        extra: on,
                        wicket: how,
                        outPlayer: out,
                        fielder: fielder,
                        crossed: crossed,
                      ),
                    ),
            child: Text(context.tr('confirm_wicket')),
          ),
        ]),
      ),
    );
  }
}


/// Add a player to the match: a late player in the XI or a substitute fielder.
class _LatePlayerSheet extends StatefulWidget {
  final MatchRecord match;
  final String batSide;
  const _LatePlayerSheet({required this.match, required this.batSide});
  @override
  State<_LatePlayerSheet> createState() => _LatePlayerSheetState();
}

class _LatePlayerSheetState extends State<_LatePlayerSheet> {
  late String side = widget.batSide;
  final name = TextEditingController();
  ClubPlayer? existing;
  bool sub = false, save = true;

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final m = widget.match;
    final teamId = m.teamId(side);
    final found = teamId == null || name.text.trim().length < 2
        ? <ClubPlayer>[]
        : s.similarIn(teamId, name.text).where((p) => m.player(p.id) == null).toList();
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(context.tr('add_to_match'), style: T.h2),
        const SizedBox(height: 12),
        FieldBlock(
          label: context.tr('team'),
          child: Segmented(
            options: [m.teamA, m.teamB],
            index: side == 'A' ? 0 : 1,
            onChanged: (i) => setState(() {
              side = i == 0 ? 'A' : 'B';
              existing = null;
            }),
          ),
        ),
        const SizedBox(height: 12),
        FieldBlock(
          label: context.tr('name'),
          child: TextField(
            controller: name,
            autofocus: true,
            textCapitalization: TextCapitalization.words,
            onChanged: (_) => setState(() => existing = null),
            decoration: InputDecoration(
              helperText: existing != null
                  ? context.tr('using_squad_player', {'team': m.team(side)})
                  : found.isNotEmpty
                      ? context.tr('found_in_squad_tap', {'team': m.team(side)})
                      : null,
              helperMaxLines: 2,
            ),
          ),
        ),
        if (found.isNotEmpty && existing == null)
          Wrap(spacing: 8, children: [
            for (final p in found.take(3))
              ActionChip(
                label: Text(p.name),
                onPressed: () => setState(() {
                  existing = p;
                  name.text = p.name;
                }),
              ),
          ]),
        const SizedBox(height: 12),
        SectionLabel(context.tr('joins_as')),
        ListGroup(children: [
          for (final (v, t, sb) in [
            (false, context.tr('late_player'), context.tr('late_player_sub')),
            (true, context.tr('sub_fielder'), context.tr('sub_fielder_sub')),
          ])
            ListTile(
              leading: Icon(sub == v ? Icons.radio_button_checked : Icons.radio_button_off,
                  color: sub == v ? C.g700 : C.muted),
              title: Text(t, style: T.title),
              subtitle: Text(sb, style: T.sub),
              onTap: () => setState(() => sub = v),
            ),
        ]),
        if (existing == null && teamId != null)
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: save,
            onChanged: withTick((v) => setState(() => save = v ?? true)),
            title: Text(context.tr('save_to_squad', {'team': m.team(side)}), style: T.body),
          ),
        const SizedBox(height: 8),
        FilledButton(
          onPressed: name.text.trim().isEmpty
              ? null
              : () => Navigator.pop(context, (side, name.text.trim(), existing, sub, save)),
          child: Text(context.tr('add_name', {'name': name.text.trim()})),
        ),
      ]),
    );
  }
}
