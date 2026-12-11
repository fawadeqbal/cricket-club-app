import 'package:cricket_club/widgets/ds.dart';
import 'package:cricket_club/data/app_state.dart';
import 'package:cricket_club/main.dart';
import 'package:cricket_club/models/models.dart';
import 'package:cricket_club/screens/matches/awards_screens.dart';
import 'package:cricket_club/screens/matches/new_match_screen.dart';
import 'package:cricket_club/screens/matches/scoring_screen.dart';
import 'package:cricket_club/widgets/pro_gate.dart';
import 'package:cricket_club/screens/players/player_screens.dart';
import 'package:cricket_club/screens/teams/teams_screens.dart';
import 'package:cricket_club/screens/tournaments/create_tournament_screen.dart';
import 'package:cricket_club/screens/tournaments/stages_screen.dart';
import 'package:cricket_club/screens/tournaments/tournament_screen.dart';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<AppState> boot(WidgetTester t, {String lang = 'en', double width = 1080}) async {
  SharedPreferences.setMockInitialValues({'demo': true, 'lang': lang});
  final s = AppState();
  await t.runAsync(() => s.init());
  // 1080 px wide is a 393 dp phone; 990 px is a small 360 dp phone.
  t.view.physicalSize = Size(width, 2340);
  t.view.devicePixelRatio = 2.75;
  await t.pumpWidget(ChangeNotifierProvider.value(value: s, child: const CricketApp()));
  await t.pumpAndSettle();
  return s;
}

final _rawKey = RegExp(r'^[a-z]+(_[a-z0-9]+)+( |$)');

void check(WidgetTester t, String what) {
  final e = t.takeException();
  if (e != null) fail('$what: ${e is FlutterError ? e.toStringDeep() : e}');
  // A missing translation shows its key, such as "filter_all".
  final raw = find
      .byType(Text)
      .evaluate()
      .map((el) => (el.widget as Text).data ?? '')
      .where(_rawKey.hasMatch)
      .toList();
  if (raw.isNotEmpty) fail('$what: untranslated $raw');
}

NavigatorState nav(WidgetTester t) => t.state<NavigatorState>(find.byType(Navigator).first);

Future<void> tapText(WidgetTester t, String label) async {
  final f = find.text(label);
  // The top-most scrollable belongs to the open sheet or the newest route.
  if (f.evaluate().isEmpty) {
    final list = find
        .byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down)
        .hitTestable()
        .evaluate()
        .last;
    await t.scrollUntilVisible(f, 300, scrollable: find.byElementPredicate((e) => e == list));
  }
  await t.ensureVisible(f.last);
  await t.pumpAndSettle();
  await t.tap(f.last);
  await t.pumpAndSettle();
}

Future<void> _font(String family, String path) async {
  final l = FontLoader(family)..addFont(Future.value(ByteData.sublistView(File(path).readAsBytesSync())));
  await l.load();
}

void main() {
  // Real fonts, so overflow checks match what a phone shows.
  setUpAll(() async {
    await _font('Inter', 'assets/fonts/Inter.ttf');
    await _font('SpaceGrotesk', 'assets/fonts/SpaceGrotesk.ttf');
    await _font('NotoNastaliqUrdu', 'assets/fonts/NotoNastaliqUrdu.ttf');
  });

  testWidgets('team, player and award screens render in English and Urdu', (t) async {
    for (final (lang, width) in [('en', 1080.0), ('ur', 1080.0), ('en', 990.0), ('ur', 990.0)]) {
      final s = await boot(t, lang: lang, width: width);
      final lions = s.squadOf('team_lions');
      final dup = s.duplicatesIn('team_lions');
      expect(dup, isNotEmpty, reason: 'demo data shows the duplicate check');
      final screens = <String, Widget>{
        'teams': const TeamsScreen(),
        'squad': const TeamSquadScreen(teamId: 'team_lions'),
        'empty squad': const TeamSquadScreen(teamId: 'team_falcons'),
        'new team': const NewTeamScreen(),
        'quick add': const QuickAddPlayersScreen(teamId: 'team_eagles'),
        'paste': const PastePlayersScreen(teamId: 'team_eagles'),
        'merge': MergePlayersScreen(a: dup.first.$1, b: dup.first.$2),
        'profile': PlayerProfileScreen(playerId: lions.first.id),
        'guest profile': const PlayerProfileScreen(playerId: 'a_guest_ali'),
        'leaderboards': const LeaderboardsScreen(),
        'new match': const NewMatchScreen(),
        'player of the match': const PlayerOfMatchScreen(matchId: 'match_done'),
        'result': const MatchResultScreen(matchId: 'match_done'),
        'award card': AwardCardScreen(matchId: 'match_done'),
        'tournament awards': const TournamentAwardsScreen(tournamentId: 'tour1'),
      };
      for (final e in screens.entries) {
        nav(t).push(MaterialPageRoute(builder: (_) => e.value));
        await t.pumpAndSettle();
        check(t, '$lang ${e.key}');
        if (e.value is PlayerProfileScreen) {
          for (final tab in find.byType(GreenTab).evaluate().toList()) {
            await t.tap(find.byWidget(tab.widget));
            await t.pumpAndSettle();
            check(t, '$lang ${e.key} tab');
          }
        }
        nav(t).pop();
        await t.pumpAndSettle();
      }
      // Tournament stats tab.
      nav(t).push(MaterialPageRoute(builder: (_) => const TournamentScreen(tournamentId: 'tour1')));
      await t.pumpAndSettle();
      await t.tap(find.byType(GreenTab).at(2));
      await t.pumpAndSettle();
      check(t, '$lang tournament stats');
      nav(t).pop();
      await t.pumpAndSettle();
    }
  });

  testWidgets('match setup walks from teams to scoring', (t) async {
    final s = await boot(t);
    final before = s.data.matches.length;
    final oldIds = {for (final x in s.data.matches) x.id};
    nav(t).push(MaterialPageRoute(builder: (_) => const NewMatchScreen(teamB: 'Eagles Gulberg')));
    await t.pumpAndSettle();
    // No team is picked for side A by default: open the picker and pick
    // Lions (a short list shows every team A to Z; a long one puts recent
    // teams first).
    expect(find.text('Tap to pick a team'), findsOneWidget);
    await tapText(t, 'Tap to pick a team');
    check(t, 'team picker');
    expect(find.text('ALL TEAMS (5)'), findsOneWidget);
    expect(find.text('Search or create a team'), findsOneWidget);
    await tapText(t, 'Lions');
    expect(find.text('Tap to pick a team'), findsNothing);
    await tapText(t, 'Next: players');
    check(t, 'players step');
    expect(find.textContaining('/11'), findsWidgets);
    // No separate roles step: the captain is a tap on C in the list.
    expect(find.text('Wicketkeeper'), findsNothing);
    await t.tap(find.byTooltip('Captain').at(1));
    await t.pumpAndSettle();
    await tapText(t, 'Next: toss');
    check(t, 'toss step');
    await tapText(t, 'Start scoring');
    check(t, 'scoring opens');
    expect(s.data.matches.length, before + 1);
    final m = s.data.matches.firstWhere((m) => m.status == MatchStatus.live && m.teamBId == 'team_eagles');
    expect(m.teamAId, 'team_lions');
    expect(m.squadA.length, 11);
    expect(m.squadB.length, 11);
    final made = s.data.matches.firstWhere((x) => !oldIds.contains(x.id));
    expect(made.captainA, isNotNull);
    expect([made.keeperA, made.keeperB], [null, null], reason: 'no keeper is asked for');
  });

  testWidgets('quick add saves players to the squad', (t) async {
    final s = await boot(t);
    final n = s.squadOf('team_falcons').length;
    nav(t).push(MaterialPageRoute(builder: (_) => const QuickAddPlayersScreen(teamId: 'team_falcons')));
    await t.pumpAndSettle();
    for (final name in ['Usman Tariq', 'Waqar Ali']) {
      await t.enterText(find.byType(TextField).first, name);
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
    }
    check(t, 'quick add');
    expect(s.squadOf('team_falcons').length, n + 2);
  });

  testWidgets('scoring adds a late player and opens the bowler picker', (t) async {
    final s = await boot(t);
    nav(t).push(MaterialPageRoute(builder: (_) => const ScoringScreen(matchId: 'match_live')));
    await t.pumpAndSettle();
    final m = s.data.matches.firstWhere((m) => m.id == 'match_live');
    final before = m.squadA.length + m.squadB.length;
    await t.tap(find.text('•••'));
    await t.pumpAndSettle();
    await tapText(t, 'Add player');
    check(t, 'late player sheet');
    expect(find.text('Add a late player or substitute'), findsOneWidget);
    await t.enterText(find.byType(TextField).last, 'Saqib Mehmood');
    await t.pumpAndSettle();
    await tapText(t, 'Add Saqib Mehmood');
    check(t, 'late player saved');
    final after = s.data.matches.firstWhere((m) => m.id == 'match_live');
    expect(after.squadA.length + after.squadB.length, before + 1);
    await t.tap(find.text('•••'));
    await t.pumpAndSettle();
    await tapText(t, 'Change bowler');
    check(t, 'bowler picker');
    expect(find.text('Search or type a new name'), findsOneWidget);
  });

  testWidgets('new tournament: tick club teams, add a new one, play in groups and move a team', (t) async {
    final s = await boot(t);
    final before = s.data.tournaments.length;
    nav(t).push(MaterialPageRoute(builder: (_) => const CreateTournamentScreen()));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).first, 'Winter Cup');
    await t.pumpAndSettle();
    expect(find.text('Groups + knockout'), findsNothing, reason: 'groups are a choice on every format');
    await tapText(t, 'Next: teams');
    check(t, 'teams step');

    // One sheet: tick teams, type a new name, add them all at once.
    await tapText(t, 'Pick teams, or add new ones');
    check(t, 'team picker');
    expect(find.text('Add teams'), findsWidgets);
    await tapText(t, 'Lions');
    await tapText(t, 'Hawks');
    await tapText(t, 'Tigers');
    await tapText(t, 'Falcons');
    await t.enterText(find.byType(TextField).last, 'Model Town Kings');
    await t.pumpAndSettle();
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    check(t, 'new name ticked');
    expect(find.text('NEW (1)'), findsOneWidget);
    await tapText(t, 'Add 5 teams');
    check(t, 'teams added');
    await t.enterText(find.byType(TextField).first, 'Johar Town\n');
    await t.pumpAndSettle();
    expect(find.text('TEAMS (6)'), findsOneWidget);

    // Two groups: each team shows its group, and one moves by hand.
    await t.tap(find.text('No groups'));
    await t.pumpAndSettle();
    await t.tap(find.text('2 groups').last);
    await t.pumpAndSettle();
    check(t, 'two groups');
    expect(find.text('A'), findsNWidgets(3));
    expect(find.text('B'), findsNWidgets(3));
    await t.tap(find.text('B').first);
    await t.pumpAndSettle();
    await t.tap(find.text('Group A').last);
    await t.pumpAndSettle();
    expect(find.text('A'), findsNWidgets(4));
    await tapText(t, 'Next: overs and dates');
    check(t, 'rules step');
    await tapText(t, 'Create and generate fixtures');
    check(t, 'created');

    expect(s.data.tournaments.length, before + 1);
    final tour = s.data.tournaments.firstWhere((x) => x.name == 'Winter Cup');
    expect(tour.format, 'groups_knockout');
    expect(tour.groupCount, 2);
    expect([for (final tm in tour.teams) tm.name], ['Lions', 'Hawks', 'Tigers', 'Falcons', 'Model Town Kings', 'Johar Town']);
    expect([for (final tm in tour.teams) tm.group], ['A', 'A', 'A', 'B', 'A', 'B']);
    expect(tour.fixtures.where((f) => f.stage == 'group' && f.group == 'A').length, 6);
    expect(tour.fixtures.where((f) => f.stage == 'group' && f.group == 'B').length, 1);

    // Tournament teams: several more at once, each into the smaller group.
    nav(t).push(MaterialPageRoute(builder: (_) => TournamentTeamsScreen(tournamentId: tour.id)));
    await t.pumpAndSettle();
    await tapText(t, 'Add teams');
    check(t, 'tournament teams picker');
    await t.enterText(find.byType(TextField).last, 'Shadman');
    await t.pumpAndSettle();
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).last, 'Gulberg Greens');
    await t.pumpAndSettle();
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    await tapText(t, 'Add 2 teams');
    check(t, 'tournament teams added');
    final after = s.tournament(tour.id)!;
    expect(after.teams.length, 8);
    expect(after.teams.where((x) => x.group == 'B').length, 4);
  });

  testWidgets('on the Free plan a league is free; knockouts and groups ask for Pro', (t) async {
    final s = await boot(t);
    s.club.trialEndsAt = DateTime.now().subtract(const Duration(days: 1));
    expect(s.isPro, isFalse);
    nav(t).push(MaterialPageRoute(builder: (_) => const CreateTournamentScreen()));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).first, 'Free Cup');
    await t.pumpAndSettle();
    expect(find.text('PRO'), findsNWidgets(5), reason: 'every format but the two leagues');

    // A knockout opens Pro and stays on the format step.
    await tapText(t, 'Single knockout');
    await tapText(t, 'Next: teams');
    expect(find.byType(ProFeatureSheet), findsOneWidget);
    nav(t).pop();
    await t.pumpAndSettle();
    expect(find.text('Step 1 of 3 · Format'), findsOneWidget);

    // A league goes on; groups on it need Pro too.
    await tapText(t, 'League');
    await tapText(t, 'Next: teams');
    check(t, 'free league teams step');
    expect(find.text('Free: up to 8 teams'), findsOneWidget);
    await t.enterText(find.byType(TextField).first, 'Lions\nEagles\nFalcons\nTigers\n');
    await t.pumpAndSettle();
    await t.tap(find.text('No groups'));
    await t.pumpAndSettle();
    await t.tap(find.text('2 groups').last);
    await t.pumpAndSettle();
    expect(find.textContaining('come with Pro'), findsOneWidget);
    await tapText(t, 'Next: overs and dates');
    expect(find.byType(ProFeatureSheet), findsOneWidget);
    nav(t).pop();
    await t.pumpAndSettle();
    await t.tap(find.text('2 groups'));
    await t.pumpAndSettle();
    await t.tap(find.text('No groups').last);
    await t.pumpAndSettle();
    await tapText(t, 'Next: overs and dates');
    check(t, 'free league rules step');
    expect(find.byType(ProFeatureSheet), findsNothing);
    await tapText(t, 'Create and generate fixtures');
    expect(s.data.tournaments.where((x) => x.name == 'Free Cup').single.format, 'league');
  });
}
