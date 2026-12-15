// The live control room (Manage › Control room) in every state it can be
// in: all live, a page failed while the camera reconnects, the website off
// with a page ended and the drone on air, before Go live, the confirm to
// end a page, and the same in Urdu and with large text.
// Run: flutter test test/control_room_shots_test.dart --update-goldens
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

enum S { live, trouble, mixed, before }

void main() {
  setUpAll(() async {
    await _font('Inter', 'assets/fonts/Inter.ttf');
    await _font('SpaceGrotesk', 'assets/fonts/SpaceGrotesk.ttf');
    await _font('NotoNastaliqUrdu', 'assets/fonts/NotoNastaliqUrdu.ttf');
    final sdk = Platform.environment['FLUTTER_ROOT'] ?? '/opt/sdk/flutter';
    await _font('MaterialIcons', '$sdk/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  });

  Map<String, dynamic> row(S s) {
    final now = DateTime.now().toUtc();
    String ago(Duration d) => now.subtract(d).toIso8601String();
    final before = s == S.before;
    return {
      'id': 'cam1',
      'token': '7KQ4M2ABXY',
      'match_id': 'match_live',
      'created_at': ago(const Duration(minutes: 44)),
      'stop_requested': false,
      'overlay_seq': 3,
      'state': switch (s) {
        S.before => 'waiting',
        S.trouble => 'reconnecting',
        _ => 'live',
      },
      if (!before) 'camera_seen_at': ago(Duration(seconds: s == S.trouble ? 20 : 1)),
      if (!before) 'live_since': ago(const Duration(minutes: 42, seconds: 18)),
      if (!before) 'on_air_at': ago(const Duration(minutes: 42)),
      'destination_id': lions,
      'extra_destinations': s == S.mixed ? [bilal] : [juniors, bilal],
      'website_on': s != S.mixed,
      'background': 'auto',
      if (s == S.mixed) 'drone_show': 'full',
      if (s == S.mixed) 'drone_cut_at': ago(const Duration(seconds: 12)),
      'camera': {
        'device': 'Android phone',
        'camera': 'Back camera',
        'height': 720,
        'kbps': s == S.trouble ? 600 : 2400,
        'fps': 25,
        'attempt': 2,
        if (s == S.mixed) 'weak': true,
        if (s == S.mixed) 'loss': 7,
        'mic': true,
        'battery': {'level': 78, 'charging': false},
      },
      'relay': {'state': before ? 'idle' : 'sending'},
      'studio': before
          ? {}
          : {
              'output': 'sending',
              'web': 'sending',
              'background': 'camera',
              'at': now.toIso8601String(),
              'camera_lag': s == S.trouble ? 3.2 : 1.4,
              'drone_state': switch (s) {
                S.live => 'ready',
                S.trouble => 'lost',
                _ => 'ready',
              },
              'drone_fps': 30,
              'drone_size': '1280x720',
              if (s == S.mixed) 'drone_view': 'full',
              'targets': {
                lions: 'sending',
                if (s != S.mixed) juniors: 'sending',
                bilal: s == S.trouble ? 'failed' : 'sending',
              },
            },
      'lives': before
          ? {}
          : {
              lions: {'state': 'made', 'viewers': 120, 'url': 'https://facebook.com/1047/videos/1'},
              juniors: s == S.mixed
                  ? {'state': 'made', 'viewers': 4, 'ended': ago(const Duration(minutes: 3))}
                  : {'state': 'made', 'viewers': 30},
              bilal: s == S.trouble
                  ? {'state': 'failed', 'error': 'Facebook said no (#200)'}
                  : {'state': 'made', 'viewers': 12},
            },
    };
  }

  Future<void> shot(WidgetTester t, String name, S s,
      {String lang = 'en', double text = 1, bool website = true, Future<void> Function(WidgetTester t)? then}) async {
    SharedPreferences.setMockInitialValues({
      'demo': true,
      'lang': lang,
      'live.dests': jsonEncode([
        {'id': lions, 'name': 'Lions CC', 'kind': 'page', 'fbPageId': '1047', 'accountId': '1001', 'accountName': 'Bilal Ahmed'},
        {'id': juniors, 'name': 'Lions Juniors Cricket Academy', 'kind': 'page', 'fbPageId': '1048', 'accountId': '1001', 'accountName': 'Bilal Ahmed'},
        {'id': bilal, 'name': 'Bilal Ahmed', 'kind': 'profile', 'fbPageId': '1001', 'accountId': '1001', 'accountName': 'Bilal Ahmed'},
      ]),
    });
    final st = AppState();
    await t.runAsync(() => st.init());
    final db = FakeCameraDb()
      ..studio = true
      ..website = website;
    db.rows['cam1'] = row(s);
    st.repo = db;
    st.club.plan = Plan.pro;
    t.view.physicalSize = const Size(1080, 2340);
    t.view.devicePixelRatio = 2.75;
    t.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await t.pumpWidget(ChangeNotifierProvider.value(value: st, child: const CricketApp()));
    await t.pumpAndSettle();
    t.state<NavigatorState>(find.byType(Navigator).first)
        .push(MaterialPageRoute(builder: (_) => const ScoringScreen(matchId: 'match_live')));
    Future<void> settle() async {
      for (var i = 0; i < 5; i++) {
        await t.pump(const Duration(milliseconds: 250));
      }
    }

    await settle();
    // The bar opens Manage; before Go live, tapping the bar does.
    final manage = find.text(lang == 'ur' ? 'سنبھالیں' : 'Manage');
    await t.tap(manage.evaluate().isNotEmpty ? manage.first : find.textContaining('Waiting for the camera ·').first);
    await settle();
    await t.tap(find.text(lang == 'ur' ? 'کنٹرول' : 'Control'));
    await settle();
    // Scroll the control room into view.
    await t.drag(find.byType(SingleChildScrollView).last, const Offset(0, -260));
    await settle();
    if (then != null) {
      await then(t);
      await settle();
    }
    expect(t.takeException(), isNull);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/$name.png'));
    await t.pumpWidget(const SizedBox());
  }

  testWidgets('cr_live', (t) => shot(t, 'cr_live', S.live));
  testWidgets('cr_trouble', (t) => shot(t, 'cr_trouble', S.trouble));
  testWidgets('cr_mixed', (t) => shot(t, 'cr_mixed', S.mixed));
  testWidgets('cr_before_go_live', (t) => shot(t, 'cr_before_go_live', S.before));
  testWidgets('cr_end_confirm', (t) => shot(t, 'cr_end_confirm', S.live, then: (t) async {
        await t.tap(find.byKey(const ValueKey('cr_place_switch_$juniors')));
      }));
  // The admin panel switched website video off for every club: no row.
  testWidgets('cr_no_website', (t) => shot(t, 'cr_no_website', S.live, website: false, then: (t) async {
        expect(find.byKey(const ValueKey('cr_website')), findsNothing);
      }));
  testWidgets('cr_live_ur', (t) => shot(t, 'cr_live_ur', S.live, lang: 'ur'));
  testWidgets('cr_mixed_ur', (t) => shot(t, 'cr_mixed_ur', S.mixed, lang: 'ur'));
  testWidgets('cr_trouble_large', (t) => shot(t, 'cr_trouble_large', S.trouble, text: 1.6));
  testWidgets('cr_mixed_ur_large', (t) => shot(t, 'cr_mixed_ur_large', S.mixed, lang: 'ur', text: 1.6));
}
