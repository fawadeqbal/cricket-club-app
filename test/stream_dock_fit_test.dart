// The stream panel fits the room under the score on every phone: the score
// never has to scroll away and nothing overflows, open or folded.
import 'dart:io';

import 'package:cricket_club/data/app_state.dart';
import 'package:cricket_club/live/graphics.dart';
import 'package:cricket_club/main.dart';
import 'package:cricket_club/screens/matches/scoring_screen.dart';
import 'package:cricket_club/screens/matches/stream_dock.dart';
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

void main() {
  setUpAll(() async {
    await _font('Inter', 'assets/fonts/Inter.ttf');
    await _font('SpaceGrotesk', 'assets/fonts/SpaceGrotesk.ttf');
  });

  String ago(Duration d) => DateTime.now().toUtc().subtract(d).toIso8601String();

  // Physical size, pixel ratio and system font size of common phones.
  const phones = <(String, Size, double, double)>[
    ('small android', Size(720, 1520), 2, 1),
    ('iPhone SE', Size(750, 1334), 2, 1),
    ('pixel', Size(1080, 2400), 2.625, 1.15),
    ('galaxy', Size(1080, 2340), 2.75, 1),
    ('big font', Size(1440, 3200), 3.5, 1.3),
    ('tablet', Size(1600, 2560), 2, 1),
  ];

  for (final (name, size, dpr, scale) in phones) {
    testWidgets('fits on $name', (t) async {
      SharedPreferences.setMockInitialValues({'demo': true, 'lang': 'en'});
      final s = AppState();
      await t.runAsync(() => s.init());
      s.repo = FakeCameraDb()
        ..rows['cam1'] = {
          'id': 'cam1',
          'token': '7KQ4M2ABXY',
          'match_id': 'match_live',
          'created_at': ago(const Duration(minutes: 45)),
          'stop_requested': false,
          'overlay_seq': 3,
          'state': 'live',
          'camera_seen_at': ago(const Duration(seconds: 1)),
          'live_since': ago(const Duration(minutes: 40)),
          'camera': {'device': 'Android phone', 'height': 720},
          'relay': {'state': 'sending'},
        };
      t.view.physicalSize = size;
      t.view.devicePixelRatio = dpr;
      t.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      addTearDown(t.view.reset);
      await t.pumpWidget(ChangeNotifierProvider.value(value: s, child: const CricketApp()));
      await t.pumpAndSettle();
      t.state<NavigatorState>(find.byType(Navigator).first)
          .push(MaterialPageRoute(builder: (_) => const ScoringScreen(matchId: 'match_live')));
      for (var i = 0; i < 8; i++) {
        await t.pump(const Duration(milliseconds: 150));
      }
      final d = t.widget<StreamDock>(find.byType(StreamDock)).director;

      Future<void> check(String state) async {
        for (var i = 0; i < 3; i++) {
          await t.pump(const Duration(milliseconds: 100));
        }
        expect(t.takeException(), isNull, reason: '$name, $state: overflow');
        final pos = t.state<ScrollableState>(find.descendant(
                of: find.byType(ScoringScreen), matching: find.byType(Scrollable)).first).position;
        expect(pos.maxScrollExtent, lessThan(1), reason: '$name, $state: the score would scroll away');
      }

      await check('ready');
      d.show(GraphicKind.batting);
      await check('on stream');
      d.keep();
      await check('kept');
      d.hide();
      d.suggest(GraphicKind.over);
      await check('up next');
      d.skip();
      d.togglePanel(true);
      await check('folded');
      d.togglePanel(false);
      await t.pumpWidget(const SizedBox());
    });
  }
}
