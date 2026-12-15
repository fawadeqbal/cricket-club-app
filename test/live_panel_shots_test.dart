// The live panel's three tabs (Camera, Graphics, Viewers) on a live the
// studio sends to the club website and two pages, with one place failed.
// Run: flutter test test/live_panel_shots_test.dart --update-goldens
@Tags(['screenshots'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:cricket_club/data/app_state.dart';
import 'package:cricket_club/main.dart';
import 'package:cricket_club/models/models.dart';
import 'package:cricket_club/screens/matches/scoring_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_camera_db.dart';

const lions = '0b6c1f2e-3d4a-4b5c-8d9e-0f1a2b3c4d5e';
const juniors = '7e1d2c3b-4a59-4687-9a0b-1c2d3e4f5a6b';
const bilal = '5a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d';

Future<void> _font(String family, String path) async {
  final l = FontLoader(family)..addFont(Future.value(ByteData.sublistView(File(path).readAsBytesSync())));
  await l.load();
}

void main() {
  setUpAll(() async {
    await _font('Inter', 'assets/fonts/Inter.ttf');
    await _font('SpaceGrotesk', 'assets/fonts/SpaceGrotesk.ttf');
    await _font('NotoNastaliqUrdu', 'assets/fonts/NotoNastaliqUrdu.ttf');
    final sdk = Platform.environment['FLUTTER_ROOT'] ?? '/opt/sdk/flutter';
    await _font('MaterialIcons', '$sdk/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  });
  Future<void> shot(WidgetTester t, String name,
      {String? tab, bool failed = false, bool fbOff = false, Future<void> Function(WidgetTester t)? then}) async {
    SharedPreferences.setMockInitialValues({
      'demo': true,
      'lang': 'en',
      'live.dests': jsonEncode([
        {'id': lions, 'name': 'Lions CC', 'kind': 'page', 'fbPageId': '1047', 'accountId': '1001', 'accountName': 'Bilal Ahmed'},
        {'id': juniors, 'name': 'Lions Juniors', 'kind': 'page', 'fbPageId': '1048', 'accountId': '1001', 'accountName': 'Bilal Ahmed'},
        {'id': bilal, 'name': 'Bilal Ahmed', 'kind': 'profile', 'fbPageId': '1001', 'accountId': '1001', 'accountName': 'Bilal Ahmed'},
      ]),
    });
    final s = AppState();
    await t.runAsync(() => s.init());
    final now = DateTime.now().toUtc();
    String ago(Duration d) => now.subtract(d).toIso8601String();
    final db = FakeCameraDb()..studio = true;
    db.rows['cam1'] = {
      'id': 'cam1',
      'token': '7KQ4M2ABXY',
      'match_id': 'match_live',
      'created_at': ago(const Duration(minutes: 44)),
      'stop_requested': false,
      'overlay_seq': 3,
      'state': 'live',
      'camera_seen_at': ago(const Duration(seconds: 1)),
      'live_since': ago(const Duration(minutes: 42, seconds: 18)),
      'on_air_at': ago(const Duration(minutes: 42)),
      'destination_id': lions,
      'extra_destinations': [juniors, bilal],
      'background': 'auto',
      'camera': {
        'device': 'Android phone',
        'camera': 'Back camera',
        'height': 720,
        'kbps': 2400,
        'fps': 30,
        'mic': true,
        'battery': {'level': 78, 'charging': false},
      },
      'relay': {'state': 'sending'},
      'studio': {
        'output': 'sending',
        'web': 'sending',
        'background': 'camera',
        'at': now.toIso8601String(),
        'targets': fbOff
            ? {lions: 'idle', juniors: 'idle', bilal: 'idle'}
            : {lions: 'sending', juniors: 'sending', bilal: failed ? 'failed' : 'sending'},
      },
      'lives': fbOff
          ? {
              for (final id in [lions, juniors, bilal]) id: {'state': 'made', 'ended': ago(const Duration(minutes: 5))},
            }
          : {
        lions: {'state': 'made', 'viewers': 120},
        juniors: {'state': 'made', 'viewers': 30},
        bilal: failed ? {'state': 'failed', 'error': 'Facebook said no (#200)'} : {'state': 'made', 'viewers': 12},
      },
    };
    s.repo = db;
    s.club.plan = Plan.pro;
    t.view.physicalSize = const Size(1080, 2340);
    t.view.devicePixelRatio = 2.75;
    addTearDown(t.view.reset);
    await t.pumpWidget(ChangeNotifierProvider.value(value: s, child: const CricketApp()));
    await t.pumpAndSettle();
    t.state<NavigatorState>(find.byType(Navigator).first)
        .push(MaterialPageRoute(builder: (_) => const ScoringScreen(matchId: 'match_live')));
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 250));
    }
    if (then != null) {
      await then(t);
      for (var i = 0; i < 4; i++) {
        await t.pump(const Duration(milliseconds: 250));
      }
      await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/$name.png'));
      await t.pumpWidget(const SizedBox());
      return;
    }
    await t.tap(find.text('Manage'));
    for (var i = 0; i < 4; i++) {
      await t.pump(const Duration(milliseconds: 250));
    }
    if (tab != null) {
      await t.tap(find.text(tab));
      for (var i = 0; i < 4; i++) {
        await t.pump(const Duration(milliseconds: 250));
      }
    }
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/$name.png'));
    await t.pumpWidget(const SizedBox());
  }

  testWidgets('live_panel_camera', (t) => shot(t, 'live_panel_camera'));
  testWidgets('live_panel_graphics', (t) => shot(t, 'live_panel_graphics', tab: 'Graphics'));
  testWidgets('live_panel_viewers', (t) => shot(t, 'live_panel_viewers', tab: 'Control'));
  // A place failed: the panel opens on Viewers, with Retry.
  testWidgets('live_panel_failed', (t) => shot(t, 'live_panel_failed', failed: true));
  // The match menu while on air: Live, Facebook post, Web score link.
  testWidgets('live_menu', (t) => shot(t, 'live_menu', then: (t) => t.tap(find.byIcon(Icons.more_vert))));
  // Facebook's lives ended, the website still on: no Facebook post item.
  testWidgets('live_menu_fb_off', (t) => shot(t, 'live_menu_fb_off', fbOff: true, then: (t) async {
        await t.tap(find.byIcon(Icons.more_vert));
        for (var i = 0; i < 4; i++) {
          await t.pump(const Duration(milliseconds: 250));
        }
        expect(find.text('Facebook post'), findsNothing);
      }));
  testWidgets('live_web_score', (t) => shot(t, 'live_web_score', then: (t) async {
        await t.tap(find.byIcon(Icons.more_vert));
        for (var i = 0; i < 4; i++) {
          await t.pump(const Duration(milliseconds: 250));
        }
        await t.tap(find.text('Web score link'));
      }));
}
