// Renders the long-over and long-name edge cases to PNG files in
// test/shots/: the scorer on a small phone and in landscape with a 13-ball
// over, and the phone's own stream with a 50-over stress match.
// Run: flutter test test/edge_shots_test.dart --update-goldens
@Tags(['screenshots'])
library;

import 'dart:io';

import 'package:cricket_club/data/app_state.dart';
import 'package:cricket_club/live/overlay.dart';
import 'package:cricket_club/main.dart';
import 'package:cricket_club/models/models.dart';
import 'package:cricket_club/scoring/engine.dart';
import 'package:cricket_club/screens/matches/scoring_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'edge_cases_test.dart' as edge;

Future<void> _font(String family, String path) async {
  final l = FontLoader(family)..addFont(Future.value(ByteData.sublistView(File(path).readAsBytesSync())));
  await l.load();
}

void main() {
  setUpAll(() async {
    await _font('Inter', 'assets/fonts/Inter.ttf');
    await _font('SpaceGrotesk', 'assets/fonts/SpaceGrotesk.ttf');
    final sdk = Platform.environment['FLUTTER_ROOT'] ?? '/opt/sdk/flutter';
    await _font('MaterialIcons', '$sdk/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  });

  /// Opens the scorer on the demo live match after bowling [edge.longOver]
  /// in it (two dots first, so the over is a fresh one).
  Future<void> scorer(WidgetTester t, String name, {required double width, required double height, bool openOver = false}) async {
    SharedPreferences.setMockInitialValues({'demo': true, 'lang': 'en'});
    final s = AppState();
    await t.runAsync(() => s.init());
    final m = s.data.matches.firstWhere((x) => x.id == 'match_live');
    final inn = m.inningsAt(m.innings.length - 1);
    while (inn.thisOver.isNotEmpty) {
      inn.add(const Ball());
    }
    if (inn.needsBowler) inn.add(NewBowler(m.squadB.skip(3).firstWhere((p) => inn.canBowl(p.id)).id));
    for (final b in edge.longOver.take(10)) {
      inn.add(b);
    }
    t.view.physicalSize = Size(width, height);
    t.view.devicePixelRatio = width > height ? 2.625 : 3;
    await t.pumpWidget(ChangeNotifierProvider.value(value: s, child: const CricketApp()));
    await t.pumpAndSettle();
    t.state<NavigatorState>(find.byType(Navigator).first)
        .push(MaterialPageRoute(builder: (_) => const ScoringScreen(matchId: 'match_live')));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull); // no overflow
    if (openOver) {
      await t.tap(find.textContaining(RegExp(r'^\+\d+$')).first);
      await t.pumpAndSettle();
    }
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/edge_$name.png'));
  }

  testWidgets('scorer long over, whole over sheet',
      (t) => scorer(t, 'scorer_over_sheet', width: 1080, height: 1920, openOver: true));
  testWidgets('scorer long over, small phone', (t) => scorer(t, 'scorer_small', width: 1080, height: 1920));
  testWidgets('scorer long over, landscape', (t) => scorer(t, 'scorer_landscape', width: 2340, height: 1080));

  Future<void> stream(WidgetTester t, String name, MatchRecord m, GraphicKind? k) async {
    t.view.physicalSize = const Size(1280, 720);
    t.view.devicePixelRatio = 1;
    final d = OverlayData.fromMatch(m, 0,
        club: 'Gulberg Gymkhana Cricket Club', graphic: k == null ? null : OverlayGraphic.build(k, m, 0));
    await t.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: RepaintBoundary(
        child: Container(
          color: const Color(0xFF4A8C3A),
          child: CustomPaint(painter: OverlayPainter(d), size: const Size(1280, 720)),
        ),
      ),
    ));
    await expectLater(find.byType(RepaintBoundary).first, matchesGoldenFile('shots/edge_$name.png'));
  }

  testWidgets('stream strip mid long over', (t) => stream(t, 'stream_strip', edge.stressMatch(), null));
  testWidgets('stream over card, long over', (t) => stream(t, 'stream_over', edge.stressMatch(finishOver: true), GraphicKind.over));
  testWidgets('stream batter, long innings', (t) => stream(t, 'stream_batter', edge.stressMatch(), GraphicKind.batter));
}
