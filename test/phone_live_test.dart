import 'dart:convert';

import 'package:cricket_club/data/app_state.dart';
import 'package:cricket_club/live/live_plan.dart';
import 'package:cricket_club/live/live_stream.dart';
import 'package:cricket_club/live/phone_live.dart';
import 'package:cricket_club/main.dart';
import 'package:cricket_club/models/models.dart';
import 'package:cricket_club/screens/matches/scoring_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_camera_db.dart';
import 'teams_test.dart' show nav;

const lions = '0b6c1f2e-3d4a-4b5c-8d9e-0f1a2b3c4d5e';

/// The server's side of this phone's lives: one video per match, kept
/// until it is ended (or Facebook ends it), and what the club's relay does
/// with it ([standIn], set by each test).
class PhoneDb extends FakeCameraDb {
  final made = <String>[];
  final seen = <String>[];
  final away = <String>[];
  final ended = <String>[];
  final asked = <String>[]; // match ids
  final modes = <String>[]; // 'V1:score'
  final scores = <Map<String, dynamic>>[]; // the score sent for the score screen
  bool facebookEnded = false;
  bool scoreScreen = true; // false: a server from before the score screen
  String mode = 'auto';
  String? standIn; // the relay: starting | sending | null

  Map<String, dynamic> get _modes => scoreScreen ? {'mode': mode, 'wait': standIn != null} : {};

  @override
  Future<Map<String, dynamic>?> fbPhoneLive(String destinationId, String matchId, String title, String description) async {
    asked.add(matchId);
    final open = made.where((id) => !ended.contains(id)).lastOrNull;
    if (open != null && !facebookEnded) return {'url': 'rtmps://fb/$open', 'live_id': open, 'resumed': true, ..._modes};
    if (open != null) ended.add(open);
    facebookEnded = false;
    final id = 'V${made.length + 1}';
    made.add(id);
    mode = 'auto';
    return {'url': 'rtmps://fb/$id', 'live_id': id, 'resumed': false, ..._modes};
  }

  @override
  Future<Map<String, dynamic>?> fbPhoneSeen(String liveId, {Map<String, dynamic>? overlay, bool away = false}) async {
    (away ? this.away : seen).add(liveId);
    if (!scoreScreen) return null;
    if (overlay != null) scores.add(overlay);
    if (ended.contains(liveId)) return {'ended': true};
    return {'stand_in': standIn, 'mode': mode};
  }

  @override
  Future<Map<String, dynamic>?> fbPhoneMode(String liveId, String mode, {Map<String, dynamic>? overlay}) async {
    if (!scoreScreen) return null;
    if (ended.contains(liveId)) return {'ended': true};
    modes.add('$liveId:$mode');
    this.mode = mode;
    if (overlay != null) scores.add(overlay);
    return {'mode': mode, 'stand_in': standIn, 'wait': standIn != null};
  }

  @override
  Future<void> fbPhoneEnd(String liveId) async => ended.add(liveId);
}

void main() {
  final calls = <MethodCall>[];
  var allowCamera = true;
  MockStreamHandlerEventSink? events;

  setUp(() {
    calls.clear();
    allowCamera = true;
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    m.setMockMethodCallHandler(const MethodChannel('cricket_club/live'), (c) async {
      calls.add(c);
      return switch (c.method) { 'open' => 7, 'permissions' => allowCamera, _ => null };
    });
    m.setMockStreamHandler(const EventChannel('cricket_club/live/events'),
        MockStreamHandler.inline(onListen: (_, sink) {
          events = sink;
        }));
  });

  Future<PhoneDb> boot(WidgetTester t) async {
    SharedPreferences.setMockInitialValues({
      'demo': true,
      'lang': 'en',
      'live.dests': jsonEncode([
        {'id': lions, 'name': 'Lions CC', 'kind': 'page', 'fbPageId': '1047', 'accountId': '1001', 'accountName': 'Bilal Ahmed'},
      ]),
    });
    final s = AppState();
    await t.runAsync(() => s.init());
    final db = PhoneDb();
    await t.runAsync(() => db.load()); // the demo club, so scoring saves
    s.repo = db;
    s.club.plan = Plan.pro;
    t.view.physicalSize = const Size(1080, 2340);
    t.view.devicePixelRatio = 2.75;
    addTearDown(t.view.reset);
    await t.pumpWidget(ChangeNotifierProvider.value(value: s, child: const CricketApp()));
    await t.pumpAndSettle();
    return db;
  }

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 200));
    }
  }

  String? startedUrl() => calls.lastWhere((c) => c.method == 'start').arguments['url'] as String?;

  testWidgets('a phone live carries on after the app closes, and ends on Facebook when the scorer ends it',
      (t) async {
    final db = await boot(t);
    const start = LiveStart(LiveCam.phone, lions, 'Lions vs Eagles · T20 · LIVE', 'Come and support the team!');
    nav(t).push(MaterialPageRoute(builder: (_) => const ScoringScreen(matchId: 'match_live', start: start)));
    await settle(t);
    expect(db.made, ['V1']);
    expect(startedUrl(), 'rtmps://fb/V1');
    expect((await PhoneLiveSaved.load('match_live'))?.liveId, 'V1', reason: 'kept on the phone');

    // On air: the phone says it wants the live, with the score.
    await t.runAsync(() async {
      events?.success({'type': 'live'});
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await settle(t);
    expect(LiveStream.instance.state, LiveState.live);
    expect(db.seen.toSet(), {'V1'});
    expect(db.scores.last['team'], isNotEmpty, reason: 'the relay has the score if the app closes');

    // The scorer leaves the match: the stream stops, the video stays, and
    // the relay is told to send the score screen at once.
    nav(t).pop();
    await settle(t);
    expect(calls.map((c) => c.method), contains('close'));
    expect(db.ended, isEmpty);
    expect(db.away, ['V1']);

    // Back to the match: the same video carries on.
    nav(t).push(MaterialPageRoute(builder: (_) => const ScoringScreen(matchId: 'match_live')));
    await settle(t);
    expect(db.made, ['V1'], reason: 'no new video');
    expect(startedUrl(), 'rtmps://fb/V1');
    expect(find.text('Back on air on the same live.'), findsOneWidget);

    // The scorer ends the live: the video ends on Facebook too.
    await t.tap(find.byTooltip('End stream').first);
    await settle(t);
    await t.tap(find.widgetWithText(FilledButton, 'End stream'));
    await settle(t);
    expect(db.ended, ['V1']);
    expect(await PhoneLiveSaved.load('match_live'), isNull);

    // Coming back now doesn't go live by itself.
    nav(t).pop();
    await settle(t);
    nav(t).push(MaterialPageRoute(builder: (_) => const ScoringScreen(matchId: 'match_live')));
    await settle(t);
    expect(db.asked.length, 2);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Facebook had ended the video: a new one, and the scorer is told', (t) async {
    final db = await boot(t);
    await const PhoneLiveSaved('match_live', 'V1', LiveStart(LiveCam.phone, lions, 'Lions vs Eagles', '')).save();
    db
      ..made.add('V1')
      ..facebookEnded = true;
    nav(t).push(MaterialPageRoute(builder: (_) => const ScoringScreen(matchId: 'match_live')));
    await settle(t);
    expect(db.made, ['V1', 'V2']);
    expect(startedUrl(), 'rtmps://fb/V2');
    expect(find.text('Facebook had already ended the last video, so this is a new live.'), findsOneWidget);
    expect((await PhoneLiveSaved.load('match_live'))?.liveId, 'V2');
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('the camera is refused: the video Facebook made is ended at once', (t) async {
    final db = await boot(t);
    allowCamera = false;
    const start = LiveStart(LiveCam.phone, lions, 'Lions vs Eagles', '');
    nav(t).push(MaterialPageRoute(builder: (_) => const ScoringScreen(matchId: 'match_live', start: start)));
    await settle(t);
    expect(db.made, ['V1']);
    expect(db.ended, ['V1'], reason: 'nothing is left on Facebook with no picture');
    expect(await PhoneLiveSaved.load('match_live'), isNull);
    await t.pumpWidget(const SizedBox());
  });

  Future<void> lifecycle(WidgetTester t, List<AppLifecycleState> states) async {
    for (final s in states) {
      t.binding.handleAppLifecycleStateChanged(s);
      await t.pump();
    }
    await settle(t);
  }

  int count(String method) => calls.where((c) => c.method == method).length;

  testWidgets('Camera off: the relay sends the score screen; Camera on: the phone takes the live back',
      (t) async {
    final db = await boot(t);
    db.studio = true;
    const start = LiveStart(LiveCam.phone, lions, 'Lions vs Eagles', '');
    nav(t).push(MaterialPageRoute(builder: (_) => const ScoringScreen(matchId: 'match_live', start: start)));
    await settle(t);
    expect(count('start'), 1);

    // Camera off: the server is told, then the camera stops.
    await t.tap(find.text('Camera off'));
    await settle(t);
    expect(db.modes, ['V1:score']);
    expect(db.scores.last['team'], isNotEmpty, reason: 'the score goes with it');
    expect(LiveStream.instance.hasPreview, isFalse, reason: 'the camera is off');
    expect(find.text('Camera off. Viewers see the score screen.'), findsOneWidget);
    expect(find.text('Starting the score screen…'), findsOneWidget);
    expect(find.text('Camera on'), findsOneWidget);
    expect(find.byType(Texture), findsNothing);

    // The relay says it is sending: the bar says the score screen is on air.
    db.standIn = 'sending';
    await t.pump(const Duration(seconds: 8));
    await settle(t);
    expect(find.text('Score screen on air'), findsOneWidget);

    // A run: the score screen gets the new score within a second.
    final before = db.scores.length;
    await t.tap(find.ancestor(of: find.text('1'), matching: find.byType(InkWell)).first);
    await settle(t);
    expect(db.scores.length, greaterThan(before));
    expect(db.scores.last['thisOver'], contains('1'));
    expect(db.scores.last['popup'], isNull, reason: 'pop-ups stay on the phone picture');

    // Camera on: the camera opens, but the phone waits for the relay to
    // let go before it sends.
    await t.tap(find.text('Camera on'));
    await settle(t);
    expect(db.modes.last, 'V1:auto');
    expect(LiveStream.instance.hasPreview, isTrue);
    expect(count('start'), 1, reason: 'not while the relay still sends');
    expect(find.text('Switching to the camera…'), findsOneWidget);
    db.standIn = null; // the relay let go
    await t.pump(const Duration(seconds: 2));
    await settle(t);
    expect(count('start'), 2);
    expect(startedUrl(), 'rtmps://fb/V1', reason: 'the same live');
    expect(find.text('Camera off'), findsOneWidget);
    expect(db.made, ['V1']);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('the app goes to the background: the relay steps in at once and the phone takes the live back',
      (t) async {
    final db = await boot(t);
    const start = LiveStart(LiveCam.phone, lions, 'Lions vs Eagles', '');
    nav(t).push(MaterialPageRoute(builder: (_) => const ScoringScreen(matchId: 'match_live', start: start)));
    await settle(t);
    expect(count('start'), 1);

    await lifecycle(t, [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]);
    expect(LiveStream.instance.hasPreview, isFalse, reason: 'Android takes the camera away in the background');
    expect(db.away, ['V1']);
    final seenAway = db.seen.length;
    await t.pump(const Duration(seconds: 20));
    expect(db.seen.length, seenAway, reason: 'no "still here" while away');

    // Back: the same live, after the relay lets go.
    db.standIn = 'sending';
    await lifecycle(t, [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]);
    expect(db.made, ['V1']);
    expect(LiveStream.instance.hasPreview, isTrue);
    expect(count('start'), 1, reason: 'the relay still sends');
    db.standIn = null;
    await t.pump(const Duration(seconds: 2));
    await settle(t);
    expect(count('start'), 2);
    expect(startedUrl(), 'rtmps://fb/V1');
    expect(find.text('Back on air on the same live.'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  /// An event from the phone's streaming code, as Android sends it.
  Future<void> emit(WidgetTester t, Map<String, Object?> e) async {
    await t.runAsync(() async {
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
          'cricket_club/live/events', const StandardMethodCodec().encodeSuccessEnvelope(e), (_) {});
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    await t.pump();
  }

  testWidgets('back online while the relay has the live: the phone waits for it to let go, then sends', (t) async {
    final db = await boot(t);
    const start = LiveStart(LiveCam.phone, lions, 'Lions vs Eagles', '');
    nav(t).push(MaterialPageRoute(builder: (_) => const ScoringScreen(matchId: 'match_live', start: start)));
    await settle(t);
    await emit(t, {'type': 'live'});
    expect(LiveStream.instance.state, LiveState.live);

    // The phone lost its internet long enough for the relay to step in;
    // its "still here" gets through again while it is still reconnecting.
    await emit(t, {'type': 'reconnecting', 'reason': 'timeout', 'attempt': 3, 'max': 0});
    db.standIn = 'sending';
    await t.pump(const Duration(seconds: 8));
    await settle(t);
    expect(count('stop'), 1, reason: 'the phone stops trying while the relay sends');
    expect(find.text('Switching to the camera…'), findsOneWidget);
    await t.pump(const Duration(seconds: 2));
    await settle(t);
    expect(count('start'), 1, reason: 'the relay still sends');
    db.standIn = null;
    await t.pump(const Duration(seconds: 2));
    await settle(t);
    expect(count('start'), 2);
    expect(startedUrl(), 'rtmps://fb/V1');
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('No camera: the live starts with the score screen, and carries on after the app closes', (t) async {
    final db = await boot(t);
    db.studio = true;
    const start = LiveStart(LiveCam.score, lions, 'Lions vs Eagles', '');
    nav(t).push(MaterialPageRoute(builder: (_) => const ScoringScreen(matchId: 'match_live', start: start)));
    await settle(t);
    expect(db.made, ['V1']);
    expect(db.modes, ['V1:score']);
    expect(count('open'), 0, reason: 'no camera');
    expect(count('permissions'), 0);
    expect(find.text('Starting the score screen…'), findsOneWidget);
    expect((await PhoneLiveSaved.load('match_live'))?.liveId, 'V1');

    // The app closes: the relay carries on (camera off), nothing else to say.
    nav(t).pop();
    await settle(t);
    expect(db.away, isEmpty);
    expect(db.ended, isEmpty);

    // Back: the same live, still the score screen.
    db.standIn = 'sending';
    nav(t).push(MaterialPageRoute(builder: (_) => const ScoringScreen(matchId: 'match_live')));
    await settle(t);
    expect(db.made, ['V1']);
    expect(count('open'), 0);
    expect(find.text('Score screen on air'), findsOneWidget);

    // End: the video ends on Facebook.
    await t.tap(find.byTooltip('End stream').first);
    await settle(t);
    await t.tap(find.widgetWithText(FilledButton, 'End stream'));
    await settle(t);
    expect(db.ended, ['V1']);
    expect(find.text('Score screen on air'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('No camera on a server from before the score screen: the video is ended at once', (t) async {
    final db = await boot(t);
    db
      ..studio = true
      ..scoreScreen = false;
    const start = LiveStart(LiveCam.score, lions, 'Lions vs Eagles', '');
    nav(t).push(MaterialPageRoute(builder: (_) => const ScoringScreen(matchId: 'match_live', start: start)));
    await settle(t);
    expect(db.made, ['V1']);
    expect(db.ended, ['V1']);
    expect(find.textContaining('The score screen needs the latest server update.'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Camera off is not offered without the relay\'s studio', (t) async {
    await boot(t);
    const start = LiveStart(LiveCam.phone, lions, 'Lions vs Eagles', '');
    nav(t).push(MaterialPageRoute(builder: (_) => const ScoringScreen(matchId: 'match_live', start: start)));
    await settle(t);
    expect(find.byType(Texture), findsOneWidget);
    expect(find.text('Camera off'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  test('the saved live belongs to one match', () async {
    SharedPreferences.setMockInitialValues({});
    await const PhoneLiveSaved('m1', 'V9', LiveStart(LiveCam.phone, 'd1', 'T', 'x', popups: false)).save();
    expect(await PhoneLiveSaved.load('m2'), isNull);
    final s = await PhoneLiveSaved.load('m1');
    expect(s?.liveId, 'V9');
    expect(s?.start.destinationId, 'd1');
    expect(s?.start.popups, isFalse);
    await PhoneLiveSaved.clear('m2');
    expect(await PhoneLiveSaved.load('m1'), isNotNull, reason: 'another match\'s clear leaves it');
    await PhoneLiveSaved.clear('m1');
    expect(await PhoneLiveSaved.load('m1'), isNull);
    expect(PhoneLive.fromJson({'url': 'rtmps://x', 'live_id': 'L', 'resumed': true})?.resumed, isTrue);
    expect(PhoneLive.fromJson({'url': 'rtmps://x'})?.liveId, isNull, reason: 'an older server');
    expect(PhoneLive.fromJson(null), isNull);
    final back = PhoneLive.fromJson({'url': 'rtmps://x', 'live_id': 'L', 'resumed': true, 'mode': 'score', 'wait': true});
    expect(back?.mode, 'score');
    expect(back?.wait, isTrue);
    expect(PhoneLive.fromJson({'url': 'rtmps://x', 'live_id': 'L'})?.mode, isNull, reason: 'an older server');
  });
}
