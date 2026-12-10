// Renders the scorer with the live info panel and the stream graphics
// controls to PNG files in test/shots/.
// Run: flutter test test/scorer_shots_test.dart --update-goldens
@Tags(['screenshots'])
library;

import 'dart:io';

import 'package:cricket_club/data/app_state.dart';
import 'package:cricket_club/live/graphics.dart';
import 'package:cricket_club/main.dart';
import 'package:cricket_club/screens/matches/scoring_screen.dart';
import 'package:cricket_club/screens/matches/shot_picker.dart';
import 'package:cricket_club/screens/matches/stream_graphics.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

  Future<AppState> open(WidgetTester t, {double height = 2340, double width = 1080}) async {
    SharedPreferences.setMockInitialValues({'demo': true, 'lang': 'en'});
    final s = AppState();
    await t.runAsync(() => s.init());
    t.view.physicalSize = Size(width, height);
    t.view.devicePixelRatio = height < 2000 ? 3 : 2.625;
    await t.pumpWidget(ChangeNotifierProvider.value(value: s, child: const CricketApp()));
    await t.pumpAndSettle();
    return s;
  }

  testWidgets('scorer filled', (t) async {
    await open(t);
    t.state<NavigatorState>(find.byType(Navigator).first)
        .push(MaterialPageRoute(builder: (_) => const ScoringScreen(matchId: 'match_live')));
    await t.pumpAndSettle();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/scorer_filled.png'));
  });

  testWidgets('scorer small phone', (t) async {
    await open(t, width: 1080, height: 1920);
    t.state<NavigatorState>(find.byType(Navigator).first)
        .push(MaterialPageRoute(builder: (_) => const ScoringScreen(matchId: 'match_live')));
    await t.pumpAndSettle();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/scorer_small.png'));
  });

  testWidgets('stream rail states and sheet', (t) async {
    final s = await open(t, height: 1600);
    final m = s.data.matches.firstWhere((m) => m.id == 'match_live');
    final n = m.innings.length - 1;
    final idle = GraphicsDirector(onAir: () {});
    final on = GraphicsDirector(onAir: () {})..show(GraphicKind.batting);
    final next = GraphicsDirector(onAir: () {})..suggest(GraphicKind.over);
    t.state<NavigatorState>(find.byType(Navigator).first).push(MaterialPageRoute(
        builder: (_) => Scaffold(
              backgroundColor: const Color(0xFFE4EAE7),
              body: SafeArea(
                child: Column(children: [
                  for (final d in [idle, on, next]) ...[
                    StreamRail(director: d, match: m, innings: n),
                    const SizedBox(height: 12),
                  ],
                ]),
              ),
            )));
    await t.pumpAndSettle();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/stream_rail.png'));
    await t.tap(find.byIcon(Icons.menu).first);
    await t.pumpAndSettle();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/stream_sheet.png'));
    for (final d in [idle, on, next]) {
      d.dispose();
    }
  });

  testWidgets('shot picker', (t) async {
    await open(t, height: 1920);
    t.state<NavigatorState>(find.byType(Navigator).first).push(MaterialPageRoute(
        builder: (c) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () => pickShotDirection(c, 4, earlier: const [(30, 1, 35), (250, 4, null), (300, 6, null), (95, 2, 70)], batter: 'Imran'),
                  child: const Text('go'),
                ),
              ),
            )));
    await t.pumpAndSettle();
    await t.tap(find.text('go'));
    await t.pumpAndSettle();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/shot_picker.png'));
  });
}
