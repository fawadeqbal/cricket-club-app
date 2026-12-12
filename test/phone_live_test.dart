import 'dart:convert';

import 'package:cricket_club/data/app_state.dart';
import 'package:cricket_club/live/live_plan.dart';
import 'package:cricket_club/live/live_stream.dart';
import 'package:cricket_club/live/phone_camera.dart';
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

/// The server's side of this phone filming a camera link: camera_self makes
/// the phone the link's camera and gives the relay's address; camera_report
/// says how it goes, and the server can tell it to stop.
class PhoneDb extends FakeCameraDb {
  final joined = <String>[]; // link ids
  final reports = <String>[]; // states
  final keys = <String>{};
  String? relay = 'relay.example:1935';
  bool stopNext = false; // the next report is told to stop (another camera took over)

  @override
  Future<Map<String, dynamic>?> cameraSelf(String id, String key, String device) async {
    joined.add(id);
    keys.add(key);
    final r = rows[id];
    if (r == null || r['stop_requested'] == true || r['state'] == 'ended') return {'state': 'ended'};
    if (relay == null) return {'state': 'no_relay'};
    r['on_air_at'] ??= DateTime.now().toUtc().toIso8601String();
    return {'state': 'ok', 'token': r['token'], 'url': 'rtmp://$relay/cam_${r['token']}?key=$key'};
  }

  @override
  Future<Map<String, dynamic>?> cameraReport(String token, String state, String key,
      {Map<String, dynamic>? camera}) async {
    reports.add(state);
    if (stopNext) return {'state': 'ok', 'stop': true};
    final r = rows.values.where((x) => x['token'] == token).firstOrNull;
    if (r == null) return {'state': 'missing'};
    if (r['stop_requested'] == true) return {'state': 'ended', 'stop': true};
    r['state'] = state;
    return {'state': 'ok', 'stop': false};
  }

  /// The match's camera link, as Start match makes it.
  Future<String> link() async {
    final r = await createCameraLink({
      'match_id': 'match_live',
      'destination_id': lions,
      'extra_destinations': <String>[],
      'title': 'Lions vs Eagles',
      'secure': true,
    });
    return r!['id'] as String;
  }
}

void main() {
  final calls = <MethodCall>[];
  var allowCamera = true;

  setUp(() {
    calls.clear();
    allowCamera = true;
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    m.setMockMethodCallHandler(const MethodChannel('cricket_club/live'), (c) async {
      calls.add(c);
      return switch (c.method) { 'open' => 7, 'permissions' => allowCamera, _ => null };
    });
    m.setMockStreamHandler(const EventChannel('cricket_club/live/events'), MockStreamHandler.inline(onListen: (_, _) {}));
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
    final db = PhoneDb()..studio = true;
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
  int count(String method) => calls.where((c) => c.method == method).length;

  Future<void> done(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 3));
  }

  testWidgets('this phone films the match\'s camera link: its picture goes to the relay, the studio does the rest',
      (t) async {
    final db = await boot(t);
    final id = await db.link();
    const start = LiveStart(LiveCam.phone, lions, 'Lions vs Eagles · T20 · LIVE', 'Come and support the team!');
    nav(t).push(MaterialPageRoute(builder: (_) => const ScoringScreen(matchId: 'match_live', start: start)));
    await settle(t);
    expect(db.joined, [id]);
    final key = db.keys.single;
    expect(key.length, 48);
    expect(startedUrl(), 'rtmp://relay.example:1935/cam_${db.rows[id]!['token']}?key=$key');
    expect(calls.where((c) => c.method == 'overlay' && c.arguments['png'] != null), isEmpty,
        reason: 'the studio draws the strip, not the phone');
    expect(await PhoneCamera.recall('match_live'), id);

    // It says how it goes every 2 s.
    await t.pump(const Duration(seconds: 4));
    expect(db.reports, isNotEmpty);

    // The scorer leaves the match: the picture stops, the live goes on.
    nav(t).pop();
    await settle(t);
    expect(calls.map((c) => c.method), contains('close'));
    expect(db.rows[id]!['stop_requested'], isFalse);

    // Back to the match: it films again, on the same link and key.
    nav(t).push(MaterialPageRoute(builder: (_) => const ScoringScreen(matchId: 'match_live')));
    await settle(t);
    expect(db.joined, [id, id]);
    expect(db.keys.length, 1);
    expect(count('start'), 2);
    expect(find.text('Back on air on the same live.'), findsOneWidget);

    // The scorer ends the live: the link ends, and coming back doesn't film.
    await t.tap(find.byTooltip('End stream').first);
    await settle(t);
    await t.tap(find.widgetWithText(FilledButton, 'End stream'));
    await settle(t);
    expect(db.rows[id]!['stop_requested'], isTrue);
    expect(await PhoneCamera.recall('match_live'), isNull);
    await done(t);
  });

  testWidgets('Camera off: the studio shows the score screen; Camera on films again', (t) async {
    final db = await boot(t);
    final id = await db.link();
    const start = LiveStart(LiveCam.phone, lions, 'Lions vs Eagles', '');
    nav(t).push(MaterialPageRoute(builder: (_) => const ScoringScreen(matchId: 'match_live', start: start)));
    await settle(t);
    expect(count('start'), 1);

    await t.tap(find.text('Camera off'));
    await settle(t);
    expect(LiveStream.instance.hasPreview, isFalse, reason: 'the camera is off');
    expect(find.text('Camera off. Viewers see the score screen.'), findsOneWidget);
    expect(find.text('Camera on'), findsOneWidget);
    expect(db.rows[id]!['stop_requested'], isFalse, reason: 'the live goes on');

    await t.tap(find.text('Camera on'));
    await settle(t);
    expect(count('start'), 2);
    expect(db.joined, [id, id]);
    expect(find.text('Camera on'), findsNothing);
    await done(t);
  });

  testWidgets('the app goes to the background: the phone lets go, and films again when it is back', (t) async {
    final db = await boot(t);
    await db.link();
    const start = LiveStart(LiveCam.phone, lions, 'Lions vs Eagles', '');
    nav(t).push(MaterialPageRoute(builder: (_) => const ScoringScreen(matchId: 'match_live', start: start)));
    await settle(t);
    for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
      t.binding.handleAppLifecycleStateChanged(s);
      await t.pump();
    }
    await settle(t);
    expect(LiveStream.instance.hasPreview, isFalse, reason: 'Android takes the camera away in the background');
    final sent = db.reports.length;
    await t.pump(const Duration(seconds: 6));
    expect(db.reports.length, sent, reason: 'no reports while away');
    for (final s in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      t.binding.handleAppLifecycleStateChanged(s);
      await t.pump();
    }
    await settle(t);
    expect(LiveStream.instance.hasPreview, isTrue);
    expect(count('start'), 2);
    await done(t);
  });

  testWidgets('another camera takes over: this phone stops and says so', (t) async {
    final db = await boot(t);
    await db.link();
    const start = LiveStart(LiveCam.phone, lions, 'Lions vs Eagles', '');
    nav(t).push(MaterialPageRoute(builder: (_) => const ScoringScreen(matchId: 'match_live', start: start)));
    await settle(t);
    db.stopNext = true;
    await t.pump(const Duration(seconds: 3));
    await settle(t);
    expect(LiveStream.instance.hasPreview, isFalse);
    expect(find.textContaining('This phone is no longer the camera'), findsOneWidget);
    expect(await PhoneCamera.recall('match_live'), isNull);
    await done(t);
  });

  testWidgets('No camera: the score screen goes on air, and Camera on films', (t) async {
    final db = await boot(t);
    final id = await db.link();
    const start = LiveStart(LiveCam.score, lions, 'Lions vs Eagles', '');
    nav(t).push(MaterialPageRoute(builder: (_) => const ScoringScreen(matchId: 'match_live', start: start)));
    await settle(t);
    expect(count('open'), 0, reason: 'no camera');
    expect(db.rows[id]!['on_air_at'], isNotNull, reason: 'the studio goes on air with the score screen');
    expect(find.text('Score screen on air'), findsOneWidget);
    await t.tap(find.text('Camera on'));
    await settle(t);
    expect(count('start'), 1);
    expect(db.joined, [id]);
    await done(t);
  });

  testWidgets('the camera is refused: the phone doesn\'t become the camera', (t) async {
    final db = await boot(t);
    await db.link();
    allowCamera = false;
    const start = LiveStart(LiveCam.phone, lions, 'Lions vs Eagles', '');
    nav(t).push(MaterialPageRoute(builder: (_) => const ScoringScreen(matchId: 'match_live', start: start)));
    await settle(t);
    expect(db.joined, isEmpty);
    expect(count('start'), 0);
    await done(t);
  });

  testWidgets('no relay set up: the scorer is told', (t) async {
    final db = await boot(t);
    await db.link();
    db.relay = null;
    const start = LiveStart(LiveCam.phone, lions, 'Lions vs Eagles', '');
    nav(t).push(MaterialPageRoute(builder: (_) => const ScoringScreen(matchId: 'match_live', start: start)));
    await settle(t);
    expect(count('start'), 0);
    expect(find.textContaining("live server isn't set up"), findsOneWidget);
    await done(t);
  });

  test('the device key is made once and kept', () async {
    SharedPreferences.setMockInitialValues({});
    final a = await PhoneCamera.deviceKey();
    expect(a, matches(RegExp(r'^[0-9a-f]{48}$')));
    expect(await PhoneCamera.deviceKey(), a);
    await PhoneCamera.remember('m1', 'cam1');
    expect(await PhoneCamera.recall('m2'), isNull);
    expect(await PhoneCamera.recall('m1'), 'cam1');
    await PhoneCamera.forget('m1');
    expect(await PhoneCamera.recall('m1'), isNull);
  });
}
