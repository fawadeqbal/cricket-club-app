// The drone on the live stream: the bar's Drone button, the cut sheet, and
// the setup sheet for a phone on the controller or a screen controller.
// Run: flutter test test/drone_shots_test.dart --update-goldens
@Tags(['screenshots'])
library;

import 'dart:io';

import 'package:cricket_club/data/app_state.dart';
import 'package:cricket_club/live/camera_link.dart';
import 'package:cricket_club/screens/matches/camera_link_panel.dart';
import 'package:cricket_club/screens/matches/drone_sheets.dart';
import 'package:cricket_club/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_camera_db.dart';

Future<void> _font(String family, String path) async {
  final l = FontLoader(family)..addFont(Future.value(ByteData.sublistView(File(path).readAsBytesSync())));
  await l.load();
}

String ago(int seconds) => DateTime.now().toUtc().subtract(Duration(seconds: seconds)).toIso8601String();

void main() {
  setUpAll(() async {
    await _font('Inter', 'assets/fonts/Inter.ttf');
    await _font('SpaceGrotesk', 'assets/fonts/SpaceGrotesk.ttf');
    await _font('NotoNastaliqUrdu', 'assets/fonts/NotoNastaliqUrdu.ttf');
    final sdk = Platform.environment['FLUTTER_ROOT'] ?? '/opt/sdk/flutter';
    await _font('MaterialIcons', '$sdk/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  });

  Future<void> shot(WidgetTester t, String name, {String lang = 'en', String view = 'off', bool sending = true,
      Future<void> Function(WidgetTester t, CameraLinkController c)? then}) async {
    SharedPreferences.setMockInitialValues({'demo': true, 'lang': lang});
    final s = AppState();
    await t.runAsync(() => s.init());
    final db = FakeCameraDb()..studio = true;
    final c = CameraLinkController(db, 'm', pollEvery: const Duration(hours: 1));
    await t.runAsync(() async {
      await c.init();
      await c.create(destinationId: 'd1', title: 'Lions vs Eagles');
    });
    c.active!.update({
      'on_air_at': ago(1500),
      'state': 'live',
      'camera_seen_at': ago(1),
      'live_since': ago(1490),
      'camera': {'device': 'Galaxy A54', 'battery': 71, 'kbps': 2400, 'height': 720},
      'drone_show': view,
      'drone_until': view == 'off' ? null : DateTime.now().add(const Duration(seconds: 14)).toUtc().toIso8601String(),
      'studio': {'background': view == 'full' ? 'drone' : 'camera', 'output': 'sending', 'at': ago(1),
        'drone': sending ? 'sending' : 'off', 'drone_view': view},
    });
    t.view.physicalSize = const Size(1080, 2340);
    t.view.devicePixelRatio = 2.75;
    await t.pumpWidget(ChangeNotifierProvider.value(
      value: s,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light(urdu: lang == 'ur'),
        builder: (context, child) => Directionality(textDirection: lang == 'ur' ? TextDirection.rtl : TextDirection.ltr, child: child!),
        home: Scaffold(
          appBar: AppBar(title: const Text('Lions vs Eagles')),
          body: Column(children: [
            CameraLinkBar(controller: c, onCreate: () {}, onManage: () {}, onResend: () {}),
            const Expanded(child: SizedBox()),
          ]),
        ),
      ),
    ));
    await t.pump(const Duration(milliseconds: 300));
    if (then != null) {
      await then(t, c);
      for (var i = 0; i < 8; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await t.pump(const Duration(milliseconds: 150));
      }
    }
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/$name.png'));
    c.dispose();
    await t.pumpWidget(const SizedBox());
  }

  BuildContext ctx(WidgetTester t) => t.element(find.byType(CameraLinkBar));

  testWidgets('bar: drone ready', (t) => shot(t, 'drone_bar_ready'));
  testWidgets('bar: drone on screen', (t) => shot(t, 'drone_bar_on', view: 'full'));
  testWidgets('cut sheet', (t) => shot(t, 'drone_cut_sheet', then: (t, c) async {
        unawaited(openDroneCut(ctx(t), c));
      }));
  testWidgets('setup: phone', (t) => shot(t, 'drone_setup_phone', sending: false, then: (t, c) async {
        unawaited(openDroneSetup(ctx(t), c));
      }));
  testWidgets('setup: screen controller', (t) => shot(t, 'drone_setup_screen', sending: false, then: (t, c) async {
        unawaited(openDroneSetup(ctx(t), c));
        for (var i = 0; i < 8; i++) {
          await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
          await t.pump(const Duration(milliseconds: 150));
        }
        await t.drag(find.byType(DroneSetupSheet), const Offset(0, -500));
        await t.pump(const Duration(milliseconds: 300));
        await t.tap(find.text('Screen controller'));
      }));
  testWidgets('setup: Urdu', (t) => shot(t, 'drone_setup_urdu', lang: 'ur', then: (t, c) async {
        unawaited(openDroneSetup(ctx(t), c));
      }));

  testWidgets('every drone state', (t) async {
    SharedPreferences.setMockInitialValues({'demo': true, 'lang': 'en'});
    final s = AppState();
    await t.runAsync(() => s.init());
    final db = FakeCameraDb()..studio = true;
    final c = CameraLinkController(db, 'm', pollEvery: const Duration(hours: 1));
    await t.runAsync(() async {
      await c.init();
      await c.create(destinationId: 'd1', title: 'Lions vs Eagles');
    });
    CameraLink link(String id, String state, {String view = 'off', int fps = 30, bool shared = true, int sharedAgo = 10}) {
      final l = CameraLink(id: id, token: 'ABCDEFGHJK', matchId: 'm', createdAt: DateTime.now())
        ..update({
          'drone_show': view,
          'drone_until': view == 'off' ? null : DateTime.now().add(const Duration(seconds: 14)).toUtc().toIso8601String(),
          'studio': {
            'output': 'sending', 'at': ago(1), 'drone_state': state, 'drone_view': view, 'drone_fps': fps,
            'drone_size': '1280x720', 'drone_seen': ago(200),
          },
        });
      if (shared) c.droneSharedAt[id] = DateTime.now().subtract(Duration(seconds: sharedAgo));
      return l;
    }
    final rows = <(String, CameraLink)>[
      ('Not set up', link('a', 'none', shared: false)),
      ('Waiting, over a minute', link('b', 'none', sharedAgo: 70)),
      ('Connecting', link('c', 'connecting')),
      ('No picture', link('d', 'nopicture')),
      ('Ready', link('e', 'ready')),
      ('Weak', link('f', 'weak', fps: 12)),
      ('On screen (full)', link('g', 'ready', view: 'full')),
      ('Lost', link('h', 'lost')),
      ('Gone', link('i', 'gone')),
    ];
    t.view.physicalSize = const Size(1080 * 2, 3600);
    t.view.devicePixelRatio = 2.75;
    await t.pumpWidget(ChangeNotifierProvider.value(
      value: s,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light(),
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(12),
            child: Wrap(spacing: 12, runSpacing: 10, children: [
              for (final (name, l) in rows)
                SizedBox(
                  width: 370,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(name, style: const TextStyle(fontFamily: 'Inter', fontWeight: FontWeight.w700, fontSize: 13, color: Colors.black)),
                    const SizedBox(height: 4),
                    DroneCard(controller: c, link: l),
                  ]),
                ),
            ]),
          ),
        ),
      ),
    ));
    await t.pump(const Duration(milliseconds: 300));
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/drone_states.png'));
    c.dispose();
    await t.pumpWidget(const SizedBox());
  });
}

void unawaited(Future<void> f) {}
