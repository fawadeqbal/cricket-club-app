import 'package:cricket_club/live/camera_link.dart';
import 'package:cricket_club/screens/matches/camera_link_panel.dart';
import 'package:flutter/material.dart';
import 'package:cricket_club/data/app_state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'fake_camera_db.dart';

String ago(int seconds) => DateTime.now().toUtc().subtract(Duration(seconds: seconds)).toIso8601String();

void main() {
  Future<CameraLinkController> setUp(WidgetTester t) async {
    final db = FakeCameraDb()..studio = true;
    final c = CameraLinkController(db, 'm', pollEvery: const Duration(hours: 1));
    await t.runAsync(() async {
      await c.init();
      await c.create(destinationId: 'd1', title: 'Eagles vs Lions');
    });
    return c;
  }

  Widget app(Widget body) => ChangeNotifierProvider.value(value: AppState(), child: MaterialApp(home: Scaffold(body: body)));
  Widget host(Widget child) => app(Column(children: [child]));

  testWidgets('the bar offers Go live, then shows the studio on air', (t) async {
    final c = await setUp(t);
    await t.pumpWidget(host(CameraLinkBar(controller: c, onCreate: () {}, onManage: () {}, onResend: () {})));
    expect(find.text('Go live'), findsOneWidget);

    await t.tap(find.text('Go live'));
    await t.pump();
    expect(find.text('Starting the live…'), findsOneWidget);

    c.active!.update({'studio': {'background': 'score', 'output': 'sending', 'at': ago(2)}});
    await t.pump(const Duration(seconds: 1));
    expect(find.text('Score screen'), findsOneWidget);
    expect(find.textContaining('Waiting for the camera'), findsOneWidget);

    // A camera joins two minutes in: the clock keeps counting from Go live.
    c.active!.update({'on_air_at': ago(125), 'state': 'live', 'camera_seen_at': ago(1), 'live_since': ago(5)});
    await t.pump(const Duration(seconds: 1));
    expect(find.textContaining('ON AIR 2:0'), findsOneWidget);
    expect(find.textContaining('ON AIR 0:0'), findsNothing);
    c.dispose();
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Manage lets the scorer choose what viewers see', (t) async {
    t.view.physicalSize = const Size(360, 740);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final c = await setUp(t);
    await t.pumpWidget(app(CameraManageSheet(controller: c, onResend: () {})));
    // Three tabs; the camera comes first, the picture is under Graphics.
    expect(find.text('Camera'), findsOneWidget);
    expect(find.text('Viewers'), findsOneWidget);
    expect(find.text('What viewers see'), findsNothing);
    expect(find.text('Go live'), findsOneWidget);
    await t.tap(find.text('Graphics'));
    await t.pump();
    expect(find.text('What viewers see'), findsOneWidget);
    await t.tap(find.text('Score screen'));
    await t.pump();
    expect(c.active!.background, 'score');
    c.dispose();
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('another phone directing: view only, with Take over', (t) async {
    final c = await setUp(t);
    c.active!.update({'director': 'phoneB-000000', 'director_name': 'Bilal', 'director_seen_at': ago(5)});
    await t.pumpWidget(host(CameraLinkBar(controller: c, onCreate: () {}, onManage: () {}, onResend: () {})));
    expect(find.text('Bilal is running the live'), findsOneWidget);
    expect(find.text('Take over'), findsOneWidget);

    c.active!.update({'director_seen_at': ago(90)});
    await t.pump(const Duration(seconds: 1));
    expect(find.text("Bilal's phone went quiet"), findsOneWidget);

    await t.tap(find.text('Take over'));
    await t.pumpAndSettle();
    expect(find.text('Take over the live?'), findsOneWidget);
    await t.runAsync(() async {
      await t.tap(find.text('Take over').last);
      await t.pump();
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await t.pump();
    expect(c.directing, isTrue);
    c.dispose();
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('a phone waiting at the link: Allow from the bar, then it shows in Cameras', (t) async {
    t.view.physicalSize = const Size(360, 740);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final db = FakeCameraDb();
    final c = CameraLinkController(db, 'm', pollEvery: const Duration(hours: 1));
    await t.runAsync(() async {
      await c.init();
      await c.create(destinationId: 'd1', title: 'Eagles vs Lions');
      db.rows['cam1']!['secure'] = true;
      db.opens('cam1', 'Android phone · Chrome');
      await c.refresh();
    });
    await t.pumpWidget(host(CameraLinkBar(controller: c, onCreate: () {}, onManage: () {}, onResend: () {})));
    expect(find.text('A camera wants to join'), findsOneWidget);
    expect(find.textContaining('code 4801'), findsOneWidget);
    await t.runAsync(() async {
      await t.tap(find.text('Allow'));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await t.pump();
    expect(find.text('A camera wants to join'), findsNothing);

    await t.pumpWidget(app(CameraManageSheet(controller: c, onResend: () {})));
    expect(find.text('Cameras'), findsOneWidget);
    expect(find.text('Can film · allowed by Fawad'), findsOneWidget);
    expect(find.text('Remove'), findsOneWidget);
    c.dispose();
    await t.pumpWidget(const SizedBox());
  });
}
