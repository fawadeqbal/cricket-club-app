// Renders each stream graphic as the scorer's own phone draws it
// (OverlayPainter + GraphicPainter) to PNG files in test/shots/.
// Run: flutter test test/graphics_painter_shots_test.dart --update-goldens
@Tags(['screenshots'])
library;

import 'dart:io';

import 'package:cricket_club/live/overlay.dart';
import 'package:cricket_club/live/sponsors.dart';
import 'package:cricket_club/models/models.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'live_graphics_test.dart' as sample;

Future<void> _font(String family, String path) async {
  final l = FontLoader(family)..addFont(Future.value(ByteData.sublistView(File(path).readAsBytesSync())));
  await l.load();
}

void main() {
  setUpAll(() async {
    await _font('Inter', 'assets/fonts/Inter.ttf');
    await _font('SpaceGrotesk', 'assets/fonts/SpaceGrotesk.ttf');
  });

  Future<void> shot(WidgetTester t, String name, MatchRecord m, int n, GraphicKind k) async {
    t.view.physicalSize = const Size(1280, 720);
    t.view.devicePixelRatio = 1;
    final d = OverlayData.fromMatch(m, n,
        club: 'Lions Cricket Club',
        graphic: OverlayGraphic.build(k, m, n,
            career: (_) => OverlayGraphic.careerFigures(
                matches: 14, innings: 13, runs: 412, average: '34.3', strikeRate: '138.2', best: '78', fifties: 3, hundreds: 0)));
    await t.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: RepaintBoundary(
        child: Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xFFA9C9E0), Color(0xFF6F8597), Color(0xFF3E7A35), Color(0xFF4A8C3A)],
              stops: [0, .3, .4, 1],
            ),
          ),
          child: CustomPaint(painter: OverlayPainter(d), size: const Size(1280, 720)),
        ),
      ),
    ));
    await expectLater(find.byType(RepaintBoundary).first, matchesGoldenFile('shots/phone_gfx_$name.png'));
  }

  final first = sample.match();
  sample.play(first, 0, 72);
  final full = sample.match();
  sample.play(full, 0, 120);
  sample.play(full, 1, 84, seed: 7);

  testWidgets('projected', (t) => shot(t, 'projected', first, 0, GraphicKind.projected));
  testWidgets('over', (t) => shot(t, 'over', first, 0, GraphicKind.over));
  testWidgets('batting', (t) => shot(t, 'batting', full, 0, GraphicKind.batting));
  testWidgets('bowling', (t) => shot(t, 'bowling', full, 0, GraphicKind.bowling));
  testWidgets('chase', (t) => shot(t, 'chase', full, 1, GraphicKind.chase));
  testWidgets('predictor', (t) => shot(t, 'predictor', full, 1, GraphicKind.predictor));
  testWidgets('partnership', (t) => shot(t, 'partnership', full, 1, GraphicKind.partnership));
  testWidgets('batter', (t) => shot(t, 'batter', full, 1, GraphicKind.batter));
  testWidgets('wicket', (t) => shot(t, 'wicket', full, 1, GraphicKind.wicket));
  testWidgets('summary', (t) => shot(t, 'summary', full, 1, GraphicKind.summary));
  testWidgets('sponsor', (t) async {
    SharedPreferences.setMockInitialValues({});
    Sponsors.instance.book = () => [
          MoneyEntry(id: 's1', direction: Direction.inflow, amount: 25000, partyType: PartyType.sponsor,
              partyName: 'Malik Sports', category: 'Sponsorship', date: DateTime(2026, 12, 2)),
        ];
    await Sponsors.instance.set(Sponsors.instance.all.first, line: 'Sports goods · Model Town');
    addTearDown(Sponsors.instance.debugReset);
    await shot(t, 'sponsor', first, 0, GraphicKind.sponsor);
  });
}
