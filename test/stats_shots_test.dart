// Renders the stats screens with charts to PNG files in test/shots/.
// Run: flutter test test/stats_shots_test.dart --update-goldens
@Tags(['screenshots'])
library;

import 'dart:io';

import 'package:cricket_club/widgets/ds.dart';
import 'package:cricket_club/data/app_state.dart';
import 'package:cricket_club/main.dart';
import 'package:cricket_club/screens/players/player_screens.dart';
import 'package:cricket_club/screens/players/stats_views.dart';
import 'package:cricket_club/stats/stats.dart';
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

  Future<void> shot(WidgetTester t, String name, Widget Function(AppState s) page,
      {double height = 2340, Future<void> Function(WidgetTester t)? then}) async {
    SharedPreferences.setMockInitialValues({'demo': true, 'lang': 'en'});
    final s = AppState();
    await t.runAsync(() => s.init());
    t.view.physicalSize = Size(1080, height);
    t.view.devicePixelRatio = 2.625;
    await t.pumpWidget(ChangeNotifierProvider.value(value: s, child: const CricketApp()));
    await t.pumpAndSettle();
    t.state<NavigatorState>(find.byType(Navigator).first).push(MaterialPageRoute(builder: (_) => page(s)));
    await t.pumpAndSettle();
    if (then != null) {
      await then(t);
      await t.pumpAndSettle();
    }
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/$name.png'));
  }

  String top(AppState s) => leaderboard(s.stats(), Board.runs).first.playerId;
  String second(AppState s) => leaderboard(s.stats(), Board.wickets).first.playerId;

  for (final (i, tab) in ['overview', 'batting', 'bowling'].indexed) {
    testWidgets('player_$tab', (t) => shot(t, 'stats_player_$tab', (s) => PlayerProfileScreen(playerId: tab == 'bowling' ? second(s) : top(s)),
        height: 5200, then: (t) async {
          if (i > 0) {
            await t.tap(find.byType(GreenTab).at(i));
            await t.pumpAndSettle();
          }
        }));
  }
  testWidgets('compare', (t) => shot(t, 'stats_compare', (s) => ComparePlayersScreen(a: top(s), b: second(s)), height: 5000));
  testWidgets('leaderboards', (t) => shot(t, 'stats_leaderboards', (s) => const LeaderboardsScreen(), height: 5000));
  testWidgets('team', (t) => shot(t, 'stats_team', (s) => TeamStatsScreen(teamId: s.ownTeam!.id), height: 4600));
}
