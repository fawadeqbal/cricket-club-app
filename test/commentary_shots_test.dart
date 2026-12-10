// Renders the Commentary tab (English and Urdu, a ball opened to its shot)
// and the shot picker to files in test/shots/.
// Run: flutter test test/commentary_shots_test.dart --update-goldens
@Tags(['screenshots'])
library;

import 'dart:io';

import 'package:cricket_club/data/app_state.dart';
import 'package:cricket_club/main.dart';
import 'package:cricket_club/screens/matches/scorecard_screen.dart';
import 'package:cricket_club/screens/matches/shot_picker.dart';
import 'package:cricket_club/widgets/charts.dart';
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
    await _font('NotoNastaliqUrdu', 'assets/fonts/NotoNastaliqUrdu.ttf');
    final sdk = Platform.environment['FLUTTER_ROOT'] ?? '/opt/sdk/flutter';
    await _font('MaterialIcons', '$sdk/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  });

  Future<AppState> open(WidgetTester t, {String lang = 'en', double height = 2340}) async {
    SharedPreferences.setMockInitialValues({'demo': true, 'lang': lang});
    final s = AppState();
    await t.runAsync(() => s.init());
    t.view.physicalSize = Size(1080, height);
    t.view.devicePixelRatio = 2.625;
    await t.pumpWidget(ChangeNotifierProvider.value(value: s, child: const CricketApp()));
    await t.pumpAndSettle();
    return s;
  }

  NavigatorState nav(WidgetTester t) => t.state<NavigatorState>(find.byType(Navigator).first);

  for (final lang in ['en', 'ur']) {
    testWidgets('commentary $lang', (t) async {
      final s = await open(t, lang: lang, height: 3400);
      final m = s.data.matches.firstWhere((x) => x.id == 'match_live');
      nav(t).push(MaterialPageRoute(
          builder: (_) => ScorecardScreen(matchId: m.id, initialTab: m.superOvers > 0 ? 3 : 2)));
      await t.pumpAndSettle();
      await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/commentary_$lang.png'));
      // Open the first ball that has a shot.
      await t.tap(find.byType(WagonWheel).first);
      await t.pumpAndSettle();
      await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/commentary_${lang}_open.png'));
    });
  }

  testWidgets('commentary filters', (t) async {
    final s = await open(t, height: 3000);
    final m = s.data.matches.firstWhere((x) => x.id == 'match_live');
    nav(t).push(MaterialPageRoute(builder: (_) => ScorecardScreen(matchId: m.id, initialTab: m.superOvers > 0 ? 3 : 2)));
    await t.pumpAndSettle();
    await t.tap(find.text('Boundaries'));
    await t.pumpAndSettle();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/commentary_boundaries.png'));
    await t.tap(find.text('Overs'));
    await t.pumpAndSettle();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/commentary_overs.png'));
  });

  for (final (name, lefty) in [('shot_picker_precise', false), ('shot_picker_lefty', true)]) {
    testWidgets(name, (t) async {
      await open(t, height: 2340);
      nav(t).push(MaterialPageRoute(
          builder: (c) => Scaffold(
                body: Center(
                  child: FilledButton(
                    onPressed: () => pickShotDirection(c, 2,
                        earlier: const [(30, 1, 35), (250, 4, null), (300, 6, null), (95, 2, 70), (205, 1, 40)],
                        batter: 'Imran',
                        leftHanded: lefty),
                    child: const Text('go'),
                  ),
                ),
              )));
      await t.pumpAndSettle();
      await t.tap(find.text('go'));
      await t.pumpAndSettle();
      // Tap out near the rope, behind point on the picture.
      final field = find.byKey(const ValueKey('shot_field'));
      final box = t.getRect(field);
      final at = box.center + Offset(box.width * .36, box.height * .16);
      final g = await t.startGesture(at);
      await t.pump(const Duration(milliseconds: 100));
      await t.pump(const Duration(milliseconds: 400));
      await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/$name.png'));
      await g.up();
      await t.pump(const Duration(milliseconds: 100));
      await t.pump(const Duration(seconds: 2));
      await t.pumpAndSettle();
    });
  }
}
