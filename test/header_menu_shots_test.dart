// Every screen header: back, title and one ⋮ menu. Renders the top of each
// screen, and the menu open, to PNG files in test/shots/headers/.
// Run: flutter test test/header_menu_shots_test.dart --update-goldens
@Tags(['screenshots'])
library;

import 'dart:io';

import 'package:cricket_club/data/app_state.dart';
import 'package:cricket_club/main.dart';
import 'package:cricket_club/screens/matches/availability_screen.dart';
import 'package:cricket_club/screens/matches/awards_screens.dart';
import 'package:cricket_club/screens/matches/go_live_screen.dart';
import 'package:cricket_club/screens/matches/matches_screen.dart';
import 'package:cricket_club/screens/matches/scorecard_screen.dart';
import 'package:cricket_club/screens/matches/scoring_screen.dart';
import 'package:cricket_club/screens/money/ledger_screen.dart';
import 'package:cricket_club/screens/money/members_screen.dart';
import 'package:cricket_club/screens/more/notifications_screen.dart';
import 'package:cricket_club/screens/players/player_screens.dart';
import 'package:cricket_club/screens/teams/teams_screens.dart';
import 'package:cricket_club/screens/tournaments/tournament_report_screen.dart';
import 'package:cricket_club/screens/tournaments/tournament_screen.dart';
import 'package:cricket_club/services/notifications.dart';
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

  /// Opens the screen [build] makes, then with [menu] taps its ⋮.
  Future<void> shot(WidgetTester t, String name, Widget? Function(AppState s) build,
      {bool menu = false, String lang = 'en'}) async {
    SharedPreferences.setMockInitialValues({'demo': true, 'lang': lang});
    final s = AppState();
    await t.runAsync(() => s.init());
    t.view.physicalSize = const Size(1080, 1500);
    t.view.devicePixelRatio = 2.75;
    await t.pumpWidget(ChangeNotifierProvider.value(value: s, child: const CricketApp()));
    await t.pumpAndSettle();
    final now = DateTime.now();
    NotificationCenter.instance.debugSet([
      AppNotice(id: 'a', kind: 'payment', title: 'Ali Khan paid Rs 1,000', at: now),
      AppNotice(id: 'b', kind: 'match_result', title: 'Lions won by 23 runs', at: now),
    ], isDemo: false);
    await t.pump();
    final w = build(s);
    if (w != null) {
      t.state<NavigatorState>(find.byType(Navigator).first).push(MaterialPageRoute(builder: (_) => w));
    }
    await t.pump(const Duration(seconds: 1));
    await t.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 5));
    if (menu) {
      final dots = find.descendant(of: find.byType(AppBar).last, matching: find.byIcon(Icons.more_vert));
      await t.tap(dots.first);
      for (var i = 0; i < 10; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(find.byType(PopupMenuItem<String>), findsWidgets);
    }
    final e = t.takeException();
    if (e != null) fail('$name: ${e is FlutterError ? e.toStringDeep() : e}');
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/headers/$name.png'));
  }

  final screens = <String, Widget? Function(AppState s)>{
    'home': (s) => null, // Home keeps its bell, no ⋮
    'scoring': (s) => const ScoringScreen(matchId: 'match_live'),
    'scorecard': (s) => const ScorecardScreen(matchId: 'match_live'),
    'result': (s) => const MatchResultScreen(matchId: 'match_done'),
    'availability': (s) => const AvailabilityScreen(matchId: 'match_next'),
    'matches': (s) => const MatchesScreen(),
    'squad': (s) => const TeamSquadScreen(teamId: 'team_lions'),
    'player': (s) => PlayerProfileScreen(playerId: s.data.players.first.id),
    'member': (s) => MemberProfileScreen(memberId: s.data.members.first.id),
    'money': (s) => const LedgerScreen(),
    'notifications': (s) => const NotificationsScreen(),
    'tournament': (s) => const TournamentScreen(tournamentId: 'tour1'),
    'tournament_report': (s) => const TournamentReportScreen(tournamentId: 'tour1'),
    'tournament_awards': (s) => const TournamentAwardsScreen(tournamentId: 'tour1'),
    'go_live': (s) => const GoLiveScreen(matchId: 'match_live', innings: 0),
  };

  for (final e in screens.entries) {
    testWidgets(e.key, (t) => shot(t, e.key, e.value));
    if (Platform.environment['MENUS'] == '1' && e.key != 'go_live' && e.key != 'home') {
      testWidgets('${e.key}_menu', (t) => shot(t, '${e.key}_menu', e.value, menu: true));
    }
  }
}
