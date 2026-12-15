import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/features.dart';
import '../data/repository.dart';
import 'club_live.dart';
import 'live_stream.dart';

/// Who films the live: this phone, another phone or laptop that gets a
/// one-time link, or no camera ([score]: the studio shows the score screen,
/// and this phone can turn its camera on later). Every live is the match's
/// camera link, whoever films: the studio draws the strip and sends it to
/// the website and the Facebook places.
enum LiveCam {
  phone,
  link,
  score;

  /// This phone films (with its camera, or the score screen until it does).
  bool get onPhone => this != link;
}

/// What the scoring screen does once it opens after Start: film from this
/// phone, start with the camera off (the score screen), or send another
/// phone the link.
class LiveStart {
  final LiveCam cam;
  final String destinationId; // the main Facebook place, '' for the website only
  final String title, text;
  final bool strip, popups;
  const LiveStart(this.cam, this.destinationId, this.title, this.text, {this.strip = true, this.popups = true});
}

/// What the scorer picked on the Go live card: where it goes live (the
/// club website always, and up to three Facebook pages and profiles, the
/// main one first, or none), the post, and who films. The same plan, card and pickers on a new match, a tournament's
/// Start match, and a match that is already running ([now]).
class LivePlan extends ChangeNotifier {
  static const maxPlaces = 3;
  static const textMax = 1000;

  /// Goes live straight away (a running match), not when the match starts.
  final bool now;
  LivePlan({this.now = false});

  bool loaded = false;
  bool on = false;
  bool canStream = true; // the club's plan has live streaming
  ClubLive? club;
  LiveSettings? settings;
  List<String> picked = []; // destination ids, the main one first
  LiveCam cam = LiveCam.link;
  bool strip = true, popups = true;
  bool studio =
      false; // the club's relay runs the studio: the website live, and No camera

  // The post. Filled from the match until the scorer edits it.
  String title = '', text = '';
  bool titleEdited = false, textEdited = false;
  bool scoreLink = true, firstComment = true;
  String? link; // the match's public scorecard; null for a private match
  String linkLabel = ''; // "Live scorecard: <link>" in the scorer's language

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void changed() {
    if (!_disposed) notifyListeners();
  }

  /// Connected pages and profiles saved for the club (a row in its
  /// database, so a camera link can point at it).
  List<LiveDestination> get pages =>
      [for (final d in settings?.connected ?? const <LiveDestination>[]) if (d.hasDbId) d];

  /// The club has connected Facebook (in More › Live settings).
  bool get setUp => pages.isNotEmpty;

  /// Whether the platform lets live video show on club websites.
  bool websiteVideo = true;

  /// The live can go to the club's website (the studio sends it there,
  /// and the platform hasn't switched website video off).
  bool get website => studio && websiteVideo;

  /// The scorer's tick for the club website (the club's default to start).
  bool webPicked = true;

  /// This live shows on the club website.
  bool get toWebsite => website && webPicked;

  void toggleWebsite() {
    webPicked = !webPicked;
    changed();
  }

  LiveDestination? byId(String id) => pages.where((d) => d.id == id).firstOrNull;

  /// The picked places, the main one first.
  List<LiveDestination> get places => [for (final id in picked) ?byId(id)];

  /// Picked places Facebook won't let go live now: they are skipped.
  List<LiveDestination> get skipped => [for (final d in places) if (d.blocked != null) d];

  List<LiveDestination> get usable => [for (final d in places) if (d.blocked == null) d];

  /// The Facebook places the video goes to.
  List<LiveDestination> get going => usable;

  LiveDestination? get main => going.firstOrNull;

  /// No Facebook place: the live goes to the club website only, through a
  /// camera link (the studio), whoever films.
  bool get websiteOnly => picked.isEmpty;

  /// Switched on, on the club's plan, and somewhere to go: the website, or
  /// a Facebook place that can go live now.
  bool get ready => on && canStream && (websiteOnly ? toWebsite : main != null);

  /// Profiles Facebook keeps below Public (from "Who can see posts this
  /// app makes for you").
  List<LiveDestination> get capped =>
      [for (final d in going) if (d.kind == 'profile' && d.cap != null && d.audience == 'public') d];

  /// Ticks or unticks a place. False when three are ticked already.
  bool toggle(String id) {
    if (picked.remove(id)) {
      changed();
      return true;
    }
    if (picked.length >= maxPlaces) return false;
    picked.add(id);
    changed();
    return true;
  }

  /// Fills the post from the match, unless the scorer edited it.
  void draft({required String title, required String text}) {
    if (!titleEdited) this.title = title;
    if (!textEdited) this.text = text;
  }

  String get _linkLine => scoreLink && link != null ? linkLabel : '';

  /// The video's description: the text, then the scorecard link.
  String get postText {
    final t = text.trim();
    final l = _linkLine;
    final all = [if (t.isNotEmpty) t, if (l.isNotEmpty && !t.contains(link!)) l].join('\n\n');
    return all.length > textMax ? all.substring(0, textMax) : all;
  }

  /// What a page posts as the first comment once the video is on air:
  /// the scorecard link. Facebook lets apps comment as a page, not as a
  /// person, and doesn't let them pin a comment.
  String? get comment =>
      firstComment && link != null && going.any((d) => d.kind != 'profile') ? linkLabel : null;

  /// The camera link row (live_cameras) for this plan: every place, the
  /// post, who films, the strip. [overlay] is the strip as it stands.
  Map<String, dynamic> linkRow({
    required Map<String, dynamic> overlay,
    String subtitle = '',
    bool approval = true,
    Duration joinFor = const Duration(minutes: 30),
  }) {
    final to = going;
    String cut(String s, int n) => s.length > n ? s.substring(0, n) : s;
    return {
      'destination_id': to.firstOrNull?.id,
      'extra_destinations': [for (final d in to.skip(1)) d.id],
      'title': cut(title.trim(), 120),
      'subtitle': cut(subtitle, 160),
      'post': {'text': postText, 'comment': ?comment},
      'auto': false,
      'show_strip': strip,
      'show_popups': strip && popups,
      'website_on': toWebsite,
      'overlay': overlay,
      'overlay_seq': 1,
      'secure': true,
      'approval': approval,
      'join_until': DateTime.now().add(joinFor).toUtc().toIso8601String(),
      if (now) 'on_air_at': DateTime.now().toUtc().toIso8601String(),
    };
  }

  /// What the scoring screen does next for this phone, if anything.
  LiveStart? get next {
    final m = main;
    if (!ready) return null;
    // The camera link goes to the website, and to the Facebook places if any.
    return LiveStart(cam, m?.id ?? '', title.trim(), postText, strip: strip, popups: strip && popups);
  }

  static const _camKey = 'golive.cam', _linkKey = 'golive.link', _commentKey = 'golive.comment';

  /// The club's setup, this phone's last choices, and the places picked
  /// last time (the club's main page when none were).
  Future<void> load(Repository repo, {required bool canStream}) async {
    this.canStream = canStream;
    final s = await LiveSettings.load(repo: repo);
    settings = s;
    final row = await repo.loadClubLive();
    final c = row == null ? null : ClubLive.fromRow(row);
    club = c;
    try {
      studio = await repo.cameraStudio();
    } catch (_) {
      studio = false;
    }
    try {
      websiteVideo = await repo.cameraWebsite();
    } catch (_) {
      // Keep the last answer.
    }
    try {
      final p = await SharedPreferences.getInstance();
      cam = LiveCam.values.where((x) => x.name == p.getString(_camKey)).firstOrNull ?? LiveCam.link;
      if (cam == LiveCam.score && !studio) cam = LiveCam.link;
      // Only another phone or laptop films while the others are hidden.
      if (!Features.phoneCamera) cam = LiveCam.link;
      scoreLink = p.getBool(_linkKey) ?? true;
      firstComment = p.getBool(_commentKey) ?? true;
    } catch (_) {}
    if (c != null) {
      strip = c.strip;
      popups = c.popups;
      webPicked = c.websiteOn;
    }
    final ids = pages.map((d) => d.id).toSet();
    picked = [
      for (final id in {?c?.destinationId, ...?c?.extraDestinations})
        if (ids.contains(id)) id,
    ].take(maxPlaces).toList();
    // The club's main page, unless the club chose the website alone.
    if (picked.isEmpty && pages.isNotEmpty && !(c?.websiteOnly ?? false)) {
      picked = [pages.first.id];
    }
    on = (setUp || studio) && canStream && (now || (c?.autoStart ?? true));
    loaded = true;
    changed();
  }

  /// Keeps the picks for the club's next match, and this phone's choices.
  Future<void> remember(Repository repo) async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(_camKey, cam.name);
      await p.setBool(_linkKey, scoreLink);
      await p.setBool(_commentKey, firstComment);
    } catch (_) {}
    final c = club;
    if (c == null) return;
    final main = picked.firstOrNull, extra = picked.skip(1).toList();
    final only = picked.isEmpty;
    if (c.destinationId == main &&
        listEquals(c.extraDestinations, extra) &&
        c.websiteOnly == only &&
        c.websiteOn == webPicked &&
        c.strip == strip &&
        c.popups == popups) {
      return;
    }
    try {
      await repo.saveClubLive({
        'destination_id': main,
        'extra_destinations': extra,
        'website_only': only,
        'website_on': webPicked,
        'show_strip': strip,
        'show_popups': popups,
      });
      c
        ..destinationId = main
        ..extraDestinations = extra
        ..websiteOnly = only
        ..websiteOn = webPicked
        ..strip = strip
        ..popups = popups;
    } catch (e) {
      // A scorer can't change the club's setup: the picks still go live.
      debugPrint('live picks not saved: $e');
    }
  }

  /// Makes the match's live: one camera link with every place on it, for
  /// the phone or laptop that films, this one included. Returns false when
  /// it couldn't (the match still starts).
  Future<bool> start(Repository repo, String matchId,
      {required Map<String, dynamic> overlay, String subtitle = '', bool approval = true}) async {
    if (!ready) return true;
    await remember(repo);
    try {
      await repo.createCameraLink(
          {...linkRow(overlay: overlay, subtitle: subtitle, approval: approval), 'match_id': matchId});
      return true;
    } catch (e) {
      debugPrint('live start failed: $e');
      return false;
    }
  }

  /// Asks the server again whether Facebook lets these places go live
  /// (pages' followers, at most twice a day), then reads them again.
  Future<void> refreshChecks(Repository repo) async {
    try {
      await repo.fbCheckLives();
      await settings?.sync();
      changed();
    } catch (e) {
      debugPrint('live checks failed: $e');
    }
  }
}
