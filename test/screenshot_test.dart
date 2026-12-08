// Renders key screens with the real fonts to PNG files in test/shots/.
// Run: flutter test test/screenshot_test.dart --update-goldens
@Tags(['screenshots'])
library;

import 'dart:io';

import 'package:cricket_club/data/app_state.dart';
import 'package:cricket_club/main.dart';
import 'package:cricket_club/public/share_sheet.dart';
import 'package:cricket_club/screens/matches/awards_screens.dart';
import 'package:cricket_club/screens/matches/new_match_screen.dart';
import 'package:cricket_club/screens/matches/scorecard_screen.dart';
import 'package:cricket_club/screens/matches/scoring_screen.dart';
import 'package:cricket_club/screens/money/statement_screen.dart';
import 'package:cricket_club/screens/players/player_screens.dart';
import 'package:cricket_club/screens/teams/teams_screens.dart';
import 'package:cricket_club/screens/tournaments/tournament_screen.dart';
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

  Future<void> shot(WidgetTester t, String name,
      {String lang = 'en', Widget? push, int tab = -1, Future<void> Function(WidgetTester t, AppState s)? then}) async {
    SharedPreferences.setMockInitialValues({'demo': true, 'lang': lang});
    final s = AppState();
    await t.runAsync(() => s.init());
    t.view.physicalSize = const Size(1080, 2340);
    t.view.devicePixelRatio = 2.75;
    await t.pumpWidget(ChangeNotifierProvider.value(value: s, child: const CricketApp()));
    await t.pumpAndSettle();
    if (tab >= 0) {
      await t.tap(find.byType(NavigationDestination).at(tab));
      await t.pumpAndSettle();
    }
    if (push != null) {
      t.state<NavigatorState>(find.byType(Navigator).first).push(MaterialPageRoute(builder: (_) => push));
      await t.pumpAndSettle();
    }
    if (then != null) {
      await then(t, s);
      await t.pumpAndSettle();
    }
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/$name.png'));
  }

  testWidgets('home', (t) => shot(t, 'home'));
  testWidgets('share_link', (t) => shot(t, 'share_link',
      push: const ScoringScreen(matchId: 'match_live'),
      then: (t, s) async {
        showMatchShare(t.element(find.byType(ScoringScreen)), s.data.matches.firstWhere((m) => m.id == 'match_live'));
      }));
  testWidgets('share_link_urdu', (t) => shot(t, 'share_link_urdu',
      lang: 'ur',
      push: const ScoringScreen(matchId: 'match_live'),
      then: (t, s) async {
        showMatchShare(t.element(find.byType(ScoringScreen)), s.data.matches.firstWhere((m) => m.id == 'match_live'));
      }));
  testWidgets('home_urdu', (t) => shot(t, 'home_urdu', lang: 'ur'));
  testWidgets('money', (t) => shot(t, 'money', tab: 1));
  testWidgets('matches', (t) => shot(t, 'matches', tab: 2));
  testWidgets('more', (t) => shot(t, 'more', tab: 4));
  testWidgets('scoring', (t) => shot(t, 'scoring', push: const ScoringScreen(matchId: 'match_live')));
  testWidgets('scorecard', (t) => shot(t, 'scorecard', push: const ScorecardScreen(matchId: 'match_live')));
  testWidgets('statement', (t) => shot(t, 'statement', push: const StatementScreen()));
  testWidgets('points', (t) => shot(t, 'tournament', push: const TournamentScreen(tournamentId: 'tour1')));
  testWidgets('teams', (t) => shot(t, 'teams', push: const TeamsScreen()));
  testWidgets('squad', (t) => shot(t, 'squad', push: const TeamSquadScreen(teamId: 'team_lions')));
  testWidgets('player', (t) => shot(t, 'player', push: const PlayerProfileScreen(playerId: 'a_m1')));
  testWidgets('leaderboards', (t) => shot(t, 'leaderboards', push: const LeaderboardsScreen()));
  testWidgets('new_match', (t) => shot(t, 'new_match', push: const NewMatchScreen(teamB: 'Eagles Gulberg')));
  testWidgets('player_of_match', (t) => shot(t, 'player_of_match', push: const PlayerOfMatchScreen(matchId: 'match_done')));
  testWidgets('result', (t) => shot(t, 'result', push: const MatchResultScreen(matchId: 'match_done')));
  testWidgets('tournament_awards',
      (t) => shot(t, 'tournament_awards', push: const TournamentAwardsScreen(tournamentId: 'tour1')));
  testWidgets('squad_urdu', (t) => shot(t, 'squad_urdu', lang: 'ur', push: const TeamSquadScreen(teamId: 'team_lions')));
}
