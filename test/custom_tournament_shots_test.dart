// Screens for custom tournaments and scheduled matches, rendered with the
// real fonts to PNG files in test/shots/.
// Run: flutter test test/custom_tournament_shots_test.dart --update-goldens
@Tags(['screenshots'])
library;

import 'dart:io';

import 'package:cricket_club/data/app_state.dart';
import 'package:cricket_club/data/seed.dart' show newId;
import 'package:cricket_club/main.dart';
import 'package:cricket_club/models/models.dart';
import 'package:cricket_club/screens/matches/match_change_sheet.dart';
import 'package:cricket_club/screens/matches/matches_screen.dart';
import 'package:cricket_club/screens/matches/new_match_screen.dart';
import 'package:cricket_club/screens/matches/schedule_match_screen.dart';
import 'package:cricket_club/screens/tournaments/bracket_screen.dart';
import 'package:cricket_club/screens/tournaments/create_tournament_screen.dart';
import 'package:cricket_club/screens/tournaments/fixture_sheets.dart';
import 'package:cricket_club/screens/tournaments/stages_screen.dart';
import 'package:cricket_club/screens/tournaments/tournament_screen.dart';
import 'package:cricket_club/services/weather.dart';
import 'package:cricket_club/tournament/bracket.dart';
import 'package:cricket_club/widgets/ds.dart';
import 'package:cricket_club/widgets/search_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_weather.dart';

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
    WeatherStore.fetcher = (place) async => fakeWeather(DateTime.now(), place: place);
  });
  setUp(WeatherStore.instance.reset);

  NavigatorState nav(WidgetTester t) => t.state<NavigatorState>(find.byType(Navigator).first);
  BuildContext top(WidgetTester t) => t.element(find.byType(Scaffold).last);

  /// Boots the demo club, runs [then] (push screens, open sheets) and saves
  /// the screen as shots/[name].png. Fails on any exception or overflow.
  Future<void> shot(WidgetTester t, String name,
      {String lang = 'en', bool wide = false, required Future<void> Function(WidgetTester t, AppState s) then}) async {
    SharedPreferences.setMockInitialValues({'demo': true, 'lang': lang});
    final s = AppState();
    await t.runAsync(() => s.init());
    t.view.physicalSize = wide ? const Size(2560, 1600) : const Size(1080, 2340);
    t.view.devicePixelRatio = wide ? 2 : 2.75;
    await t.pumpWidget(ChangeNotifierProvider.value(value: s, child: const CricketApp()));
    await t.pumpAndSettle();
    await then(t, s);
    await t.pumpAndSettle();
    final e = t.takeException();
    if (e != null) fail('$name: ${e is FlutterError ? e.toStringDeep() : e}');
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/$name.png'));
  }

  Future<void> push(WidgetTester t, Widget w) async {
    nav(t).push(MaterialPageRoute(builder: (_) => w));
    await t.pumpAndSettle();
  }

  Future<void> tapText(WidgetTester t, String text) async {
    await t.ensureVisible(find.text(text).last);
    await t.pumpAndSettle();
    await t.tap(find.text(text).last);
    await t.pumpAndSettle();
  }

  /// A "start now" tournament: teams, no schedule, matches added as it goes.
  Tournament startNow(AppState s, {bool withMatches = false}) {
    final now = DateTime.now();
    final day = DateTime(now.year, now.month, now.day);
    final t = Tournament(
      id: 'tour_open',
      name: 'Friday Night Bash',
      format: 'league',
      overs: 8,
      startsOn: day,
      organiserName: 'Lions Cricket Club',
      open: true,
      teams: [
        for (final (i, n) in ['Lions', 'Eagles', 'Falcons', 'Tigers', 'Hawks', 'Sharks'].indexed)
          TournamentTeam(id: 'o$i', name: n),
      ],
    );
    if (withMatches) {
      Fixture f(String a, String b, DateTime at, {String ground = 'Model Town ground'}) =>
          Fixture(id: newId(), teamA: a, teamB: b, startsAt: at, ground: ground);
      t.fixtures = [
        f('o0', 'o1', day.add(const Duration(hours: 19)))
          ..status = 'done'
          ..aRuns = 96
          ..aWkts = 5
          ..aBalls = 48
          ..bRuns = 81
          ..bWkts = 9
          ..bBalls = 48
          ..winner = 'o0',
        f('o2', 'o3', day.add(const Duration(hours: 20, minutes: 30))),
        f('o4', 'o5', day.add(const Duration(days: 1, hours: 19)), ground: 'Johar Town ground'),
        f('o0', 'o2', day.add(const Duration(days: 2)))..noDate = true,
      ];
    }
    s.saveTournament(t);
    return t;
  }

  // ------------------------------------------------------------ create

  testWidgets('t_create_format', (t) => shot(t, 't_create_format', then: (t, s) async {
        await push(t, const CreateTournamentScreen());
        await t.enterText(find.byType(TextField).first, 'Lahore Winter Cup');
        await t.pumpAndSettle();
      }));
  testWidgets('t_create_start_now', (t) => shot(t, 't_create_start_now', then: (t, s) async {
        await push(t, const CreateTournamentScreen());
        await t.enterText(find.byType(TextField).first, 'Friday Night Bash');
        await tapText(t, 'IPL style');
        await t.drag(find.byType(ListView).first, const Offset(0, -900));
        await t.pumpAndSettle();
        await tapText(t, 'Start now');
      }));
  testWidgets('t_create_teams', (t) => shot(t, 't_create_teams', then: (t, s) async {
        await push(t, const CreateTournamentScreen());
        await t.enterText(find.byType(TextField).first, 'Lahore Winter Cup');
        await tapText(t, 'Next: teams');
        await t.enterText(find.byType(TextField).first, 'Lions\nEagles\nFalcons\nTigers\nHawks\nSharks\nKings\nStars\n');
        await t.pumpAndSettle();
        await t.drag(find.byType(ListView).first, const Offset(0, -500));
      }));
  // Every format can be played in groups: a double knockout for the top
  // two of two groups, each team showing its group.
  testWidgets('t_create_groups', (t) => shot(t, 't_create_groups', then: (t, s) async {
        await push(t, const CreateTournamentScreen());
        await t.enterText(find.byType(TextField).first, 'Lahore Winter Cup');
        await tapText(t, 'Double knockout');
        await tapText(t, 'Next: teams');
        await t.enterText(find.byType(TextField).first, 'Lions\nEagles\nFalcons\nTigers\nHawks\nSharks\nKings\nStars\n');
        await t.pumpAndSettle();
        await t.tap(find.text('No groups'));
        await t.pumpAndSettle();
        await t.tap(find.text('2 groups').last);
        await t.pumpAndSettle();
        await t.drag(find.byType(ListView).first, const Offset(0, -330));
      }));
  testWidgets('t_create_groups_top', (t) => shot(t, 't_create_groups_top', then: (t, s) async {
        await push(t, const CreateTournamentScreen());
        await t.enterText(find.byType(TextField).first, 'Lahore Winter Cup');
        await tapText(t, 'Single knockout');
        await tapText(t, 'Next: teams');
        await t.enterText(find.byType(TextField).first, 'Lions\nEagles\nFalcons\nTigers\nHawks\nSharks\nKings\nStars\nRiders\nKnights\nRangers\nWarriors\n');
        await t.pumpAndSettle();
        await t.tap(find.text('No groups'));
        await t.pumpAndSettle();
        await t.tap(find.text('4 groups').last);
        await t.pumpAndSettle();
      }));
  testWidgets('t_create_groups_menu', (t) => shot(t, 't_create_groups_menu', then: (t, s) async {
        await push(t, const CreateTournamentScreen());
        await t.enterText(find.byType(TextField).first, 'Lahore Winter Cup');
        await tapText(t, 'IPL style');
        await tapText(t, 'Next: teams');
        await t.enterText(find.byType(TextField).first, 'Lions\nEagles\nFalcons\nTigers\nHawks\nSharks\n');
        await t.pumpAndSettle();
        await t.tap(find.text('No groups'));
        await t.pumpAndSettle();
      }));
  testWidgets('t_create_groups_urdu', (t) => shot(t, 't_create_groups_urdu', lang: 'ur', then: (t, s) async {
        await push(t, const CreateTournamentScreen());
        await t.enterText(find.byType(TextField).first, 'لاہور ونٹر کپ');
        await tapText(t, 'آگے: ٹیمیں');
        await t.enterText(find.byType(TextField).first, 'Lions\nEagles\nFalcons\nTigers\nHawks\nSharks\n');
        await t.pumpAndSettle();
        await t.tap(find.text('کوئی گروپ نہیں'));
        await t.pumpAndSettle();
        await t.tap(find.text('2 گروپس').last);
        await t.pumpAndSettle();
      }));
  // Tick club teams and type new ones in one sheet, then add them all.
  testWidgets('t_team_picker_multi', (t) => shot(t, 't_team_picker_multi', then: (t, s) async {
        await push(t, const CreateTournamentScreen());
        await t.enterText(find.byType(TextField).first, 'Lahore Winter Cup');
        await tapText(t, 'Next: teams');
        await tapText(t, 'Pick teams, or add new ones');
        await tapText(t, 'Lions');
        await tapText(t, 'Hawks');
        await t.enterText(find.byType(TextField).last, 'Model Town Kings');
        await t.pumpAndSettle();
        await t.testTextInput.receiveAction(TextInputAction.done);
        await t.pumpAndSettle();
      }));
  testWidgets('t_tournament_teams_add', (t) => shot(t, 't_tournament_teams_add', then: (t, s) async {
        await push(t, const TournamentTeamsScreen(tournamentId: 'tour1'));
        await tapText(t, 'Add teams');
        await t.enterText(find.byType(TextField).last, 'Shad');
        await t.pumpAndSettle();
      }));
  testWidgets('t_create_rules', (t) => shot(t, 't_create_rules', then: (t, s) async {
        await push(t, const CreateTournamentScreen());
        await t.enterText(find.byType(TextField).first, 'Lahore Winter Cup');
        await tapText(t, 'Next: teams');
        await t.enterText(find.byType(TextField).first, 'Lions\nEagles\nFalcons\nTigers\n');
        await t.pumpAndSettle();
        await tapText(t, 'Next: overs and dates');
      }));
  testWidgets('t_create_urdu', (t) => shot(t, 't_create_urdu', lang: 'ur', then: (t, s) async {
        await push(t, const CreateTournamentScreen());
        await t.enterText(find.byType(TextField).first, 'لاہور ونٹر کپ');
        await t.pumpAndSettle();
      }));

  // ------------------------------------------------------------ run it

  testWidgets('t_start_now_empty', (t) => shot(t, 't_start_now_empty', then: (t, s) async {
        startNow(s);
        await push(t, const TournamentScreen(tournamentId: 'tour_open'));
      }));
  testWidgets('t_start_now_schedule', (t) => shot(t, 't_start_now_schedule', then: (t, s) async {
        startNow(s, withMatches: true);
        await push(t, const TournamentScreen(tournamentId: 'tour_open'));
      }));
  // Stages and the bracket open from the tournament screen, which first
  // brings older brackets up to date.
  testWidgets('t_stages', (t) => shot(t, 't_stages', then: (t, s) async {
        await push(t, const TournamentScreen(tournamentId: 'tour1'));
        await push(t, const StagesScreen(tournamentId: 'tour1'));
      }));
  testWidgets('t_add_stage', (t) => shot(t, 't_add_stage', then: (t, s) async {
        await push(t, const TournamentScreen(tournamentId: 'tour1'));
        await push(t, const StagesScreen(tournamentId: 'tour1'));
        showAppSheet(top(t), AddStageSheet(t: s.tournament('tour1')!));
        await t.pumpAndSettle();
        await tapText(t, 'Pre-semi final');
      }));
  testWidgets('t_fixture_actions', (t) => shot(t, 't_fixture_actions', then: (t, s) async {
        final tour = s.tournament('tour1')!;
        await push(t, const TournamentScreen(tournamentId: 'tour1'));
        openFixture(top(t), tour, tour.fixtures.firstWhere((f) => f.stage == 'group' && f.status != 'done'));
      }));
  testWidgets('t_fixture_edit', (t) => shot(t, 't_fixture_edit', then: (t, s) async {
        final tour = s.tournament('tour1')!;
        await push(t, const TournamentScreen(tournamentId: 'tour1'));
        showAppSheet(top(t), FixtureEditSheet(t: tour, f: tour.fixtures.firstWhere((f) => f.stage == 'semi'), teamsFirst: true));
      }));
  // One list per side: teams, places in the points table, winners and
  // losers of earlier matches.
  Future<void> sidePicker(WidgetTester t, AppState s, String stage, {String? search, String? scrollTo}) async {
    final tour = s.tournament('tour1')!;
    await push(t, const TournamentScreen(tournamentId: 'tour1'));
    showAppSheet(top(t), FixtureEditSheet(t: tour, f: tour.fixtures.firstWhere((f) => f.stage == stage), teamsFirst: true));
    await t.pumpAndSettle();
    await t.tap(find.byType(PickerField).first);
    await t.pumpAndSettle();
    if (search != null) {
      await t.enterText(find.byType(TextField).last, search);
      await t.pumpAndSettle();
      FocusManager.instance.primaryFocus?.unfocus();
    }
    if (scrollTo != null) {
      final list = find.descendant(of: find.byType(ListView).last, matching: find.byType(Scrollable)).first;
      await t.scrollUntilVisible(find.text(scrollTo), 300, scrollable: list);
      await Scrollable.ensureVisible(t.element(find.text(scrollTo)));
    }
  }

  testWidgets('t_side_picker_table', (t) => shot(t, 't_side_picker_table', then: (t, s) async {
        await sidePicker(t, s, 'semi', scrollTo: 'FROM THE POINTS TABLE');
      }));
  testWidgets('t_side_picker_winners', (t) => shot(t, 't_side_picker_winners', then: (t, s) async {
        await sidePicker(t, s, 'final', search: 'semi');
      }));
  testWidgets('t_fixture_edit_urdu', (t) => shot(t, 't_fixture_edit_urdu', lang: 'ur', then: (t, s) async {
        final tour = s.tournament('tour1')!;
        await push(t, const TournamentScreen(tournamentId: 'tour1'));
        showAppSheet(top(t), FixtureEditSheet(t: tour, f: tour.fixtures.firstWhere((f) => f.stage == 'final'), teamsFirst: true));
      }));
  testWidgets('t_bracket', (t) => shot(t, 't_bracket', then: (t, s) async {
        await push(t, const TournamentScreen(tournamentId: 'tour1'));
        await push(t, BracketScreen(t: s.tournament('tour1')!));
      }));
  testWidgets('t_bracket_double', (t) => shot(t, 't_bracket_double', then: (t, s) async {
        final now = DateTime.now();
        final d = Tournament(
          id: 'tour_dk',
          name: 'Double Trouble Cup',
          format: 'double_knockout',
          startsOn: DateTime(now.year, now.month, now.day + 1),
          teams: [
            for (final (i, n) in ['Lions', 'Eagles', 'Falcons', 'Tigers'].indexed) TournamentTeam(id: 'd$i', name: n),
          ],
        );
        generateFixtures(d, d.startsOn, ['Model Town ground'], newId: newId);
        await push(t, BracketScreen(t: d));
      }));

  // ------------------------------------------------------------ matches

  /// Scheduled matches of every kind: dated, no date yet, opponent not
  /// decided, and one in a tournament.
  void schedule(AppState s) {
    final now = DateTime.now();
    final day = DateTime(now.year, now.month, now.day);
    s.saveMatch(MatchRecord(
        id: 'sched_nodate',
        teamA: 'Lions',
        teamB: 'Tigers',
        teamAId: 'team_lions',
        overs: 15,
        ground: 'Model Town ground',
        startsAt: day.add(const Duration(days: 9, hours: 14)),
        details: {'no_date': '1'}));
    s.saveMatch(MatchRecord(
        id: 'sched_tbd',
        teamA: 'Lions',
        teamB: '',
        teamAId: 'team_lions',
        overs: 20,
        ballType: 'hard',
        startsAt: day.add(const Duration(days: 3, hours: 15)),
        details: {'report_at': '14:30', 'umpires': 'Asif, Kamran'}));
  }

  testWidgets('matches_upcoming', (t) => shot(t, 'matches_upcoming', then: (t, s) async {
        schedule(s);
        await push(t, const MatchesScreen());
        await t.tap(find.byType(GreenTab).at(1));
      }));
  testWidgets('match_add_menu', (t) => shot(t, 'match_add_menu', then: (t, s) async {
        await push(t, const MatchesScreen());
        MatchesScreen.add(top(t));
      }));
  testWidgets('match_actions', (t) => shot(t, 'match_actions', then: (t, s) async {
        schedule(s);
        await push(t, const MatchesScreen());
        openMatchActions(top(t), s.data.matches.firstWhere((m) => m.id == 'sched_tbd'));
      }));
  testWidgets('match_change', (t) => shot(t, 'match_change', then: (t, s) async {
        await push(t, const MatchesScreen());
        showAppSheet(top(t), MatchChangeSheet(m: s.data.matches.firstWhere((m) => m.id == 'match_next')));
      }));
  testWidgets('schedule_match', (t) => shot(t, 'schedule_match', then: (t, s) async {
        await push(t, const ScheduleMatchScreen());
      }));
  testWidgets('schedule_match_tournament', (t) => shot(t, 'schedule_match_tournament', then: (t, s) async {
        await push(t, const ScheduleMatchScreen(tournamentId: 'tour1'));
      }));
  testWidgets('schedule_match_details', (t) => shot(t, 'schedule_match_details', then: (t, s) async {
        schedule(s);
        await push(t, ScheduleMatchScreen(existing: s.data.matches.firstWhere((m) => m.id == 'sched_tbd')));
        await t.drag(find.byType(ListView).first, const Offset(0, -1400));
      }));
  testWidgets('schedule_match_wide', (t) => shot(t, 'schedule_match_wide', wide: true, then: (t, s) async {
        await push(t, const ScheduleMatchScreen());
      }));
  testWidgets('result_only', (t) => shot(t, 'result_only', then: (t, s) async {
        await push(t, ScheduleMatchScreen(existing: s.data.matches.firstWhere((m) => m.id == 'match_next'), resultOnly: true));
        await t.drag(find.byType(ListView).first, const Offset(0, -700));
      }));
  testWidgets('schedule_match_urdu', (t) => shot(t, 'schedule_match_urdu', lang: 'ur', then: (t, s) async {
        await push(t, const ScheduleMatchScreen());
      }));
  testWidgets('new_match_team_picker', (t) => shot(t, 'new_match_team_picker', then: (t, s) async {
        await push(t, const NewMatchScreen(teamB: 'Eagles Gulberg'));
        await tapText(t, 'Tap to pick a team');
      }));
}
