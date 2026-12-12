// Pull to refresh with the cricket ball: it follows the finger, spins while
// the refresh runs and leaves when it ends. With SHOTS=1 it also writes
// PNGs of each step to test/shots/ball_refresh/.
// Run: SHOTS=1 flutter test test/ball_refresh_test.dart --update-goldens
import 'dart:async';
import 'dart:io';

import 'package:cricket_club/theme/app_theme.dart';
import 'package:cricket_club/widgets/motion.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

final _shots = Platform.environment['SHOTS'] == '1';

Future<void> _font(String family, String path) async {
  final l = FontLoader(family)..addFont(Future.value(ByteData.sublistView(File(path).readAsBytesSync())));
  await l.load();
}

Widget _app(Future<void> Function() onRefresh) => MaterialApp(
  debugShowCheckedModeBanner: false,
  theme: AppTheme.light(),
  home: Scaffold(
    appBar: AppBar(title: const Text('Matches')),
    body: BallRefresh(
      onRefresh: onRefresh,
      child: ListView(
        padding: const EdgeInsets.all(16),
        physics: const AlwaysScrollableScrollPhysics(parent: ClampingScrollPhysics()),
        children: [
          for (final (a, b, sa, sb) in [
            ('Lahore Lions', 'Karachi Kings XI', '142/4 (16.2)', 'Yet to bat'),
            ('Gulberg CC', 'Model Town CC', '—', '—'),
            ('Johar Town CC', 'DHA Strikers', '168/7', '164/9'),
            ('Defence CC', 'Garden Town XI', '201/5', '187/8'),
          ])
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(children: [
                  Row(children: [Expanded(child: Text(a)), Text(sa, style: const TextStyle(fontWeight: FontWeight.w700))]),
                  const SizedBox(height: 6),
                  Row(children: [Expanded(child: Text(b)), Text(sb, style: const TextStyle(fontWeight: FontWeight.w700))]),
                ]),
              ),
            ),
        ],
      ),
    ),
  ),
);

void main() {
  setUpAll(() async {
    if (!_shots) return;
    await _font('Inter', 'assets/fonts/Inter.ttf');
    await _font('SpaceGrotesk', 'assets/fonts/SpaceGrotesk.ttf');
    await _font('NotoNastaliqUrdu', 'assets/fonts/NotoNastaliqUrdu.ttf');
    final sdk = Platform.environment['FLUTTER_ROOT'] ?? '/opt/sdk/flutter';
    await _font('MaterialIcons', '$sdk/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  });

  Future<void> shot(WidgetTester t, String name) async {
    if (_shots) await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/ball_refresh/$name.png'));
  }

  testWidgets('ball follows the pull, spins while refreshing, then goes', (t) async {
    t.view.physicalSize = const Size(1080, 1500);
    t.view.devicePixelRatio = 2.75;
    addTearDown(t.view.reset);
    final done = Completer<void>();
    var calls = 0;
    await t.pumpWidget(_app(() {
      calls++;
      return done.future;
    }));
    final ball = find.byWidgetPredicate((w) => w is CustomPaint && w.painter is CricketBallPainter);
    expect(ball, findsNothing);

    final g = await t.startGesture(t.getCenter(find.text('Gulberg CC')));
    for (var i = 0; i < 6; i++) {
      await g.moveBy(const Offset(0, 10));
      await t.pump(const Duration(milliseconds: 16));
    }
    expect(ball, findsOneWidget);
    await shot(t, '1_pulling');

    for (var i = 0; i < 30; i++) {
      await g.moveBy(const Offset(0, 10));
      await t.pump(const Duration(milliseconds: 16));
    }
    await t.pump(const Duration(milliseconds: 200));
    expect(find.text('Release to refresh'), findsOneWidget);
    await shot(t, '2_release');

    await g.up();
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(milliseconds: 37));
    }
    expect(calls, 1);
    expect(find.text('Updating…'), findsOneWidget);
    await shot(t, '3_refreshing');

    done.complete();
    await t.pump();
    await t.pump(const Duration(milliseconds: 120));
    await shot(t, '4_done_hop');
    await t.pumpAndSettle();
    expect(ball, findsNothing);
    await shot(t, '5_settled');
  });

  testWidgets('a short pull that is let go puts the ball away', (t) async {
    var calls = 0;
    await t.pumpWidget(_app(() async => calls++));
    final g = await t.startGesture(t.getCenter(find.text('Gulberg CC')));
    for (var i = 0; i < 4; i++) {
      await g.moveBy(const Offset(0, 10));
      await t.pump(const Duration(milliseconds: 16));
    }
    await g.up();
    await t.pumpAndSettle();
    expect(calls, 0);
    expect(find.byWidgetPredicate((w) => w is CustomPaint && w.painter is CricketBallPainter), findsNothing);
  });
}
