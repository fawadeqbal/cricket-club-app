// Swipe a row to edit or delete it: renders the real rows part-way and
// fully open to test/shots/swipe_*.png.
// Run: flutter test test/swipe_shots_test.dart --update-goldens
@Tags(['screenshots'])
library;

import 'dart:io';

import 'package:cricket_club/data/app_state.dart';
import 'package:cricket_club/screens/matches/matches_screen.dart';
import 'package:cricket_club/screens/money/ledger_screen.dart';
import 'package:cricket_club/screens/teams/teams_screens.dart';
import 'package:cricket_club/theme/app_theme.dart';
import 'package:cricket_club/widgets/swipe_row.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _font(String family, String path) async {
  final l = FontLoader(family)..addFont(Future.value(ByteData.sublistView(File(path).readAsBytesSync())));
  await l.load();
}

void main() {
  setUpAll(() async {
    await initializeDateFormatting();
    await _font('Inter', 'assets/fonts/Inter.ttf');
    await _font('SpaceGrotesk', 'assets/fonts/SpaceGrotesk.ttf');
    final sdk = Platform.environment['FLUTTER_ROOT'] ?? '/opt/sdk/flutter';
    await _font('MaterialIcons', '$sdk/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  });

  Future<void> open(WidgetTester t, Widget screen) async {
    SharedPreferences.setMockInitialValues({'demo': true, 'lang': 'en'});
    final s = AppState();
    await t.runAsync(() => s.init());
    t.view.physicalSize = const Size(1080, 2000);
    t.view.devicePixelRatio = 2.625;
    addTearDown(t.view.reset);
    await t.pumpWidget(ChangeNotifierProvider.value(
      value: s,
      child: MaterialApp(debugShowCheckedModeBanner: false, theme: AppTheme.light(), home: screen),
    ));
    await t.pumpAndSettle();
  }

  Finder row(String name) => find.ancestor(of: find.text(name), matching: find.byType(SwipeRow)).first;

  Future<void> hold(WidgetTester t, Finder f, double dx) async {
    final g = await t.startGesture(t.getCenter(f));
    for (var i = 0; i < 10; i++) {
      await g.moveBy(Offset(dx / 10, 0));
      await t.pump(const Duration(milliseconds: 16));
    }
  }

  Future<void> swipe(WidgetTester t, Finder f, double dx) async {
    await t.drag(f, Offset(dx, 0));
    await t.pumpAndSettle();
  }

  testWidgets('squad', (t) async {
    await open(t, const TeamSquadScreen(teamId: 'team_lions'));
    await swipe(t, row('Ali'), -150);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/swipe_squad_left.png'));
    await swipe(t, row('Ali'), 120);
    await t.pumpAndSettle();
    await swipe(t, row('Ali'), 120);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/swipe_squad_right.png'));
  });

  testWidgets('dragging', (t) async {
    await open(t, const TeamSquadScreen(teamId: 'team_lions'));
    await hold(t, row('Ali'), -90);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/swipe_squad_dragging.png'));
    await hold(t, row('Ali'), -200);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/swipe_squad_long.png'));
  });

  testWidgets('teams', (t) async {
    await open(t, const TeamsScreen());
    await swipe(t, row('Tigers'), -120);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/swipe_teams.png'));
  });

  testWidgets('matches', (t) async {
    await open(t, const MatchesScreen());
    await t.tap(find.text('UPCOMING'));
    await t.pumpAndSettle();
    final card = find.byType(SwipeRow).first;
    await swipe(t, card, -120);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/swipe_matches.png'));
  });

  testWidgets('ledger', (t) async {
    await open(t, const LedgerScreen());
    await swipe(t, find.byType(SwipeRow).first, -120);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/swipe_ledger.png'));
  });
}
