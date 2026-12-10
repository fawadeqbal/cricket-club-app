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
/// until it is ended (or Facebook ends it).
class PhoneDb extends FakeCameraDb {
  final made = <String>[];
  final seen = <String>[];
  final ended = <String>[];
  final asked = <String>[]; // match ids
  bool facebookEnded = false;

  @override
  Future<Map<String, dynamic>?> fbPhoneLive(String destinationId, String matchId, String title, String description) async {
    asked.add(matchId);
    final open = made.where((id) => !ended.contains(id)).lastOrNull;
    if (open != null && !facebookEnded) return {'url': 'rtmps://fb/$open', 'live_id': open, 'resumed': true};
    if (open != null) ended.add(open);
    facebookEnded = false;
    final id = 'V${made.length + 1}';
    made.add(id);
    return {'url': 'rtmps://fb/$id', 'live_id': id, 'resumed': false};
  }

  @override
  Future<void> fbPhoneSeen(String liveId) async => seen.add(liveId);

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

    // On air: the phone says it is sending.
    await t.runAsync(() async {
      events?.success({'type': 'live'});
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await settle(t);
    expect(LiveStream.instance.state, LiveState.live);
    expect(db.seen, ['V1']);

    // The app closes (the scorer leaves the match): the stream stops, the
    // video stays.
    nav(t).pop();
    await settle(t);
    expect(calls.map((c) => c.method), contains('close'));
    expect(db.ended, isEmpty);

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
  });
}
