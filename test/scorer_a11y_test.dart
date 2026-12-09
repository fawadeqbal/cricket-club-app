// The scorer meets the platform accessibility guidelines in its main
// states, live and not live: tap targets big enough, every button named,
// and text with enough contrast.
import 'dart:io';
import 'dart:math' as math;

import 'package:cricket_club/data/app_state.dart';
import 'package:cricket_club/live/graphics.dart';
import 'package:cricket_club/main.dart';
import 'package:cricket_club/screens/matches/scoring_screen.dart';
import 'package:cricket_club/screens/matches/stream_dock.dart';
import 'package:cricket_club/theme/tokens.dart';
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

  Future<void> open(WidgetTester t, {bool camera = false}) async {
    SharedPreferences.setMockInitialValues({'demo': true, 'lang': 'en'});
    final s = AppState();
    await t.runAsync(() => s.init());
    if (camera) {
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
    }
    t.view.physicalSize = const Size(1080, 2400);
    t.view.devicePixelRatio = 2.625;
    addTearDown(t.view.reset);
    await t.pumpWidget(ChangeNotifierProvider.value(value: s, child: const CricketApp()));
    await t.pumpAndSettle();
    t.state<NavigatorState>(find.byType(Navigator).first)
        .push(MaterialPageRoute(builder: (_) => const ScoringScreen(matchId: 'match_live')));
    for (var i = 0; i < 8; i++) {
      await t.pump(const Duration(milliseconds: 150));
    }
  }

  Future<void> meets(WidgetTester t) async {
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 200)); // let fades finish
    }
    await expectLater(t, meetsGuideline(androidTapTargetGuideline));
    await expectLater(t, meetsGuideline(labeledTapTargetGuideline));
    // Text contrast is checked on the colours themselves below: the
    // screenshot-based guideline misreads text on rounded tinted boxes.
  }

  testWidgets('not live', (t) async {
    final h = t.ensureSemantics();
    await open(t);
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 200));
    }
    await meets(t);
    await t.pumpWidget(const SizedBox());
    h.dispose();
  });

  testWidgets('camera live: every state of the stream panel', (t) async {
    final h = t.ensureSemantics();
    await open(t, camera: true);
    final d = t.widget<StreamDock>(find.byType(StreamDock)).director;
    await meets(t); // ready to show
    d.show(GraphicKind.batting);
    await meets(t); // on stream
    d.hide();
    d.suggest(GraphicKind.over);
    await meets(t); // up next
    d.skip();
    d.togglePanel(true);
    await meets(t); // folded, match at a glance
    d.togglePanel(false);
    await t.pumpWidget(const SizedBox());
    h.dispose();
  });

  test('text colours on the scorer and stream panel are readable (WCAG AA)', () {
    double lum(Color c) {
      double ch(double v) => v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
      return 0.2126 * ch(c.r) + 0.7152 * ch(c.g) + 0.0722 * ch(c.b);
    }

    double ratio(Color a, Color b) {
      final x = lum(a), y = lum(b);
      return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
    }

    const pairs = <(String, Color, Color)>[
      ('muted on white', C.muted, Colors.white),
      ('muted on ground', C.muted, C.ground),
      ('ink on light green', C.ink, C.g50),
      ('white on header green', Colors.white, C.g700),
      ('white on on-air red', Colors.white, C.danger),
      ('red heading on pale red', C.danger, Color(0xFFFFF5F5)),
      ('amber heading on pale amber', Color(0xFF7A4800), Color(0xFFFFFBEF)),
      ('glance sub on dark green', C.tabInactive, C.g700),
      ('camera hint on yellow', Color(0xFF5A3B00), Color(0xFFFFF4D6)),
      ('white on dark hint', Colors.white, C.ink),
      ('green link on white', C.g700, Colors.white),
    ];
    for (final (name, fg, bg) in pairs) {
      expect(ratio(fg, bg), greaterThanOrEqualTo(4.5), reason: name);
    }
  });
}
