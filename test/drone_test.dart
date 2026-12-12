import 'package:cricket_club/data/app_state.dart';
import 'package:cricket_club/live/camera_link.dart';
import 'package:cricket_club/screens/matches/camera_link_panel.dart';
import 'package:cricket_club/screens/matches/drone_sheets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'fake_camera_db.dart';

String ago(int seconds) => DateTime.now().toUtc().subtract(Duration(seconds: seconds)).toIso8601String();

void main() {
  late FakeCameraDb db;
  Future<CameraLinkController> setUp(WidgetTester t) async {
    db = FakeCameraDb()..studio = true;
    final c = CameraLinkController(db, 'm', pollEvery: const Duration(hours: 1));
    await t.runAsync(() async {
      await c.init();
      await c.create(destinationId: 'd1', title: 'Eagles vs Lions');
    });
    c.active!.update({
      'on_air_at': ago(300),
      'state': 'live',
      'camera_seen_at': ago(1),
      'live_since': ago(290),
      'studio': {'background': 'camera', 'output': 'sending', 'at': ago(2), 'drone': 'off', 'drone_view': 'off'},
    });
    return c;
  }

  Widget app(Widget body) => ChangeNotifierProvider.value(value: AppState(), child: MaterialApp(home: Scaffold(body: body)));
  Widget host(Widget child) => app(Column(children: [child]));

  test('a drone cut runs out by itself', () {
    final l = CameraLink(id: 'x', token: 'ABCDEFGHJK', matchId: 'm', createdAt: DateTime.now());
    expect(l.droneAsked(), isFalse);
    l.update({'drone_show': 'full', 'drone_until': DateTime.now().add(const Duration(seconds: 20)).toUtc().toIso8601String()});
    expect(l.droneAsked(), isTrue);
    expect(l.droneAsked(DateTime.now().add(const Duration(seconds: 30))), isFalse);
    l.update({'drone_show': 'corner', 'drone_until': null});
    expect(l.droneUntil, isNull);
    expect(l.droneAsked(DateTime.now().add(const Duration(hours: 1))), isTrue);
  });

  testWidgets('the bar shows Drone only while the drone sends, then Back while it is on', (t) async {
    final c = await setUp(t);
    await t.pumpWidget(host(CameraLinkBar(controller: c, onCreate: () {}, onManage: () {}, onResend: () {})));
    expect(find.byKey(const ValueKey('bar_drone')), findsNothing);

    c.active!.update({'studio': {'background': 'camera', 'output': 'sending', 'at': ago(1), 'drone': 'sending', 'drone_view': 'off'}});
    await t.pump(const Duration(seconds: 1));
    expect(find.byKey(const ValueKey('bar_drone')), findsOneWidget);
    expect(find.text('Drone'), findsOneWidget);

    // Cut: 45 s, full screen.
    await t.tap(find.byKey(const ValueKey('bar_drone')));
    await t.pumpAndSettle();
    expect(find.text('Full screen'), findsOneWidget);
    await t.tap(find.text('45s'));
    await t.pump();
    await t.runAsync(() async {
      await t.tap(find.byKey(const ValueKey('drone_full')));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await t.pumpAndSettle();
    expect(db.updates.last['drone_show'], 'full');
    final until = DateTime.parse(db.updates.last['drone_until'] as String);
    expect(until.difference(DateTime.now()).inSeconds, inInclusiveRange(40, 45));

    // The studio puts it on: the bar offers Back.
    c.active!.update({'studio': {'background': 'drone', 'output': 'sending', 'at': ago(1), 'drone': 'sending', 'drone_view': 'full'}});
    await t.pump(const Duration(seconds: 1));
    expect(find.text('Back'), findsOneWidget);
    await t.runAsync(() async {
      await t.tap(find.byKey(const ValueKey('bar_drone')));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await t.pump();
    expect(db.updates.last, {'drone_show': 'off', 'drone_until': null});
    c.dispose();
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Connect shows the RTMP address and steps for a phone or a screen controller', (t) async {
    t.view.physicalSize = const Size(400, 1400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final c = await setUp(t);
    await t.pumpWidget(app(DroneSetupSheet(controller: c)));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await t.pump();
    expect(find.text('rtmp://cam.145-241-156-60.sslip.io/live/k7qx2m9plar4tw8e'), findsOneWidget);
    expect(find.text('k7qx2m9plar4tw8e'), findsOneWidget);
    expect(find.textContaining('Clip the pilot'), findsOneWidget);
    await t.tap(find.text('Screen controller'));
    await t.pump();
    expect(find.textContaining('hotspot'), findsWidgets);
    expect(find.textContaining('Clip the pilot'), findsNothing);
    c.dispose();
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Manage has the drone card', (t) async {
    t.view.physicalSize = const Size(360, 1600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final c = await setUp(t);
    await t.pumpWidget(app(CameraManageSheet(controller: c, onResend: () {})));
    expect(find.text('Drone'), findsOneWidget);
    expect(find.text('Not sending yet'), findsOneWidget);
    expect(find.byKey(const ValueKey('drone_cut')), findsNothing);
    c.active!.update({'studio': {'background': 'camera', 'output': 'sending', 'at': ago(1), 'drone': 'sending', 'drone_view': 'off'}});
    await t.pump(const Duration(seconds: 1));
    expect(find.byKey(const ValueKey('drone_cut')), findsOneWidget);
    c.dispose();
    await t.pumpWidget(const SizedBox());
  });
}
