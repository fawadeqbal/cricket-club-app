// This phone and No camera are hidden for now (Features.phoneCamera):
// another phone or laptop films, and Go live doesn't ask who films.
import 'dart:convert';

import 'package:cricket_club/config/features.dart';
import 'package:cricket_club/data/app_state.dart';
import 'package:cricket_club/live/live_plan.dart';
import 'package:cricket_club/main.dart';
import 'package:cricket_club/models/models.dart';
import 'package:cricket_club/screens/matches/live_setup_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_camera_db.dart';

const lions = '0b6c1f2e-3d4a-4b5c-8d9e-0f1a2b3c4d5e';

Map<String, Object> prefs(String? cam) => {
      'demo': true,
      'lang': 'en',
      'live.dests': jsonEncode([
        {'id': lions, 'name': 'Lions CC', 'kind': 'page', 'fbPageId': '1047', 'accountId': '1001', 'accountName': 'Bilal Ahmed'},
      ]),
      'golive.cam': ?cam,
    };

Map<String, dynamic> clubRow() => {
      'destination_id': lions,
      'extra_destinations': <String>[],
      'auto_start': true,
      'show_strip': true,
      'show_popups': true,
      'camera_token': 'LIONS7K2345A',
    };

const info = LivePostInfo(teamA: 'Lions', teamB: 'Eagles', format: 'T20');

void main() {
  tearDown(() => Features.phoneCamera = false);

  test('a phone that last went live with This phone or No camera now uses a link', () async {
    for (final saved in ['phone', 'score', 'link']) {
      SharedPreferences.setMockInitialValues(prefs(saved));
      final p = LivePlan();
      await p.load(FakeCameraDb()
        ..clubLive = clubRow()
        ..studio = true, canStream: true);
      expect(p.cam, LiveCam.link, reason: 'saved $saved');
      expect(p.next?.cam, LiveCam.link);
    }
    // Turned back on, the saved choice comes back.
    Features.phoneCamera = true;
    SharedPreferences.setMockInitialValues(prefs('phone'));
    final p = LivePlan();
    await p.load(FakeCameraDb()..clubLive = clubRow(), canStream: true);
    expect(p.cam, LiveCam.phone);
  });

  Future<void> card(WidgetTester t, LivePlan plan) async {
    SharedPreferences.setMockInitialValues(prefs('phone'));
    final s = AppState();
    await t.runAsync(() => s.init());
    s.repo = FakeCameraDb()
      ..clubLive = clubRow()
      ..studio = true;
    s.club.plan = Plan.pro;
    t.view.physicalSize = const Size(1080, 2340);
    t.view.devicePixelRatio = 2.75;
    addTearDown(t.view.reset);
    await t.pumpWidget(ChangeNotifierProvider.value(value: s, child: const CricketApp()));
    await t.pumpAndSettle();
    t.state<NavigatorState>(find.byType(Navigator).first).push(MaterialPageRoute(
        builder: (_) => Scaffold(body: ListView(children: [LiveSetupCard(plan: plan, info: info)]))));
    await t.pumpAndSettle();
  }

  testWidgets('Go live shows the link camera, with no Change and no Who films?', (t) async {
    final plan = LivePlan();
    await card(t, plan);
    final row = find.byKey(const ValueKey('live_camera_row'));
    expect(row, findsOneWidget);
    expect(find.descendant(of: row, matching: find.text('Another phone or laptop')), findsOneWidget);
    expect(find.descendant(of: row, matching: find.text('You send it a link after Start')), findsOneWidget);
    expect(find.descendant(of: row, matching: find.byType(OutlinedButton)), findsNothing);
    // The other rows still change.
    expect(find.descendant(of: find.byKey(const ValueKey('live_places_row')), matching: find.text('Change')),
        findsOneWidget);
    await t.tap(row);
    await t.pumpAndSettle();
    expect(find.text('Who films?'), findsNothing);
    expect(find.byType(LiveCameraSheet), findsNothing);
    expect(plan.cam, LiveCam.link);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('turned back on, Change opens Who films? as before', (t) async {
    Features.phoneCamera = true;
    final plan = LivePlan();
    await card(t, plan);
    final row = find.byKey(const ValueKey('live_camera_row'));
    expect(find.descendant(of: row, matching: find.text('This phone films')), findsOneWidget, reason: 'the saved choice');
    await t.tap(find.descendant(of: row, matching: find.byType(OutlinedButton)));
    await t.pumpAndSettle();
    expect(find.text('Who films?'), findsOneWidget);
    expect(find.byKey(const ValueKey('cam_score')), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });
}
