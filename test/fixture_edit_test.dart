// The Edit match sheet: one list per side, in cricket words.
import 'package:cricket_club/data/app_state.dart';
import 'package:cricket_club/data/seed.dart' show newId;
import 'package:cricket_club/main.dart';
import 'package:cricket_club/models/models.dart';
import 'package:cricket_club/screens/tournaments/fixture_sheets.dart';
import 'package:cricket_club/services/weather.dart';
import 'package:cricket_club/tournament/bracket.dart';
import 'package:cricket_club/widgets/ds.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_weather.dart';

void main() {
  setUpAll(() {
    WeatherStore.fetcher = (place) async => fakeWeather(DateTime.now(), place: place);
  });
  setUp(WeatherStore.instance.reset);

  const tapToPick = 'To be decided. Tap to pick.';

  /// Groups A and B, then two semi-finals and a final whose teams are not
  /// set yet.
  Tournament cup() {
    final now = DateTime.now();
    final t = Tournament(
      id: 'cup',
      name: 'Winter Cup',
      format: 'groups_knockout',
      startsOn: DateTime(now.year, now.month, now.day + 1),
      groupCount: 2,
      qualify: 2,
      teams: [
        for (final (i, n) in ['Lions', 'Eagles', 'Falcons', 'Tigers', 'Hawks', 'Sharks', 'Kings', 'Stars'].indexed)
          TournamentTeam(id: 'c$i', name: n, group: i.isEven ? 'A' : 'B'),
      ],
    );
    generateFixtures(t, t.startsOn, ['Model Town ground'], newId: newId);
    // Named like stages added by hand, so the app leaves them as they are.
    for (final f in t.fixtures.where(isKnockout)) {
      f
        ..round = f.stage == 'final' ? 'Final' : 'Semi-final'
        ..srcA = ''
        ..srcB = ''
        ..teamA = ''
        ..teamB = '';
    }
    return t;
  }

  Future<AppState> boot(WidgetTester t) async {
    SharedPreferences.setMockInitialValues({'demo': true, 'lang': 'en'});
    final s = AppState();
    await t.runAsync(() => s.init());
    t.view.physicalSize = const Size(1080, 2340);
    t.view.devicePixelRatio = 2.75;
    addTearDown(t.view.reset);
    await t.pumpWidget(ChangeNotifierProvider.value(value: s, child: const CricketApp()));
    await t.pumpAndSettle();
    return s;
  }

  Future<void> edit(WidgetTester t, Tournament tour, Fixture f) async {
    showAppSheet(t.element(find.byType(Scaffold).last), FixtureEditSheet(t: tour, f: f, teamsFirst: true));
    await t.pumpAndSettle();
  }

  /// Opens the first empty side, searches [search] and picks [name].
  Future<void> pick(WidgetTester t, String search, String name) async {
    await t.tap(find.text(tapToPick).first);
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).last, search);
    await t.pumpAndSettle();
    await t.tap(find.text(name).last);
    await t.pumpAndSettle();
  }

  Future<void> save(WidgetTester t) async {
    await t.tap(find.text('Save changes'));
    await t.pumpAndSettle();
  }

  testWidgets('a semi-final takes Group A winner and Group B runner-up from one list per side', (t) async {
    final s = await boot(t);
    final tour = cup();
    await s.saveTournament(tour);
    final semis = tour.fixtures.where((f) => f.stage == 'semi').toList();
    await edit(t, tour, semis.first);
    expect(find.text(tapToPick), findsNWidgets(2));
    expect(find.textContaining('Group A winner or Winner of Semi-final 1'), findsOneWidget);

    // The list: teams, then places in the points table. The final comes
    // later, so its winner is not offered.
    await t.tap(find.text(tapToPick).first);
    await t.pumpAndSettle();
    expect(find.text('TEAMS'), findsOneWidget);
    expect(find.text('FROM THE POINTS TABLE'), findsOneWidget);
    await t.enterText(find.byType(TextField).last, 'final');
    await t.pumpAndSettle();
    expect(find.text('Winner of Final'), findsNothing);
    await t.enterText(find.byType(TextField).last, 'Group A w');
    await t.pumpAndSettle();
    await t.tap(find.text('Group A winner').last);
    await t.pumpAndSettle();

    expect(find.text('Group A winner'), findsOneWidget);
    await pick(t, 'Group B r', 'Group B runner-up');
    await save(t);
    expect([semis.first.srcA, semis.first.srcB], ['G:A:1', 'G:B:2']);
    expect([sideName(t.element(find.byType(Scaffold).last), tour, semis.first, 'A')], ['Group A winner']);
  });

  testWidgets('the final takes the winners of the semi-finals', (t) async {
    final s = await boot(t);
    final tour = cup();
    await s.saveTournament(tour);
    final semis = tour.fixtures.where((f) => f.stage == 'semi').toList();
    final fin = tour.fixtures.firstWhere((f) => f.stage == 'final');
    await edit(t, tour, fin);

    await t.tap(find.text(tapToPick).first);
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).last, 'Semi-final 1');
    await t.pumpAndSettle();
    expect(find.text('Loser of Semi-final 1'), findsOneWidget);
    await t.tap(find.text('Winner of Semi-final 1').last);
    await t.pumpAndSettle();
    await pick(t, 'Semi-final 2', 'Winner of Semi-final 2');
    await save(t);
    expect([fin.srcA, fin.srcB], ['W:${semis[0].id}', 'W:${semis[1].id}']);
  });

  testWidgets('a picked place shows the team once the table is done', (t) async {
    final s = await boot(t);
    final tour = cup();
    final semi = tour.fixtures.firstWhere((f) => f.stage == 'semi')..srcA = 'G:A:1';
    for (final f in tour.fixtures.where((f) => f.stage == 'group')) {
      // The team listed first wins: Lions top Group A.
      final aWins = int.parse(f.teamA.substring(1)) < int.parse(f.teamB.substring(1));
      f
        ..status = 'done'
        ..aRuns = aWins ? 150 : 120
        ..aBalls = 120
        ..bRuns = aWins ? 120 : 150
        ..bBalls = 120
        ..winner = aWins ? f.teamA : f.teamB;
    }
    resolveBracket(tour);
    await s.saveTournament(tour);
    expect(semi.teamA, 'c0');
    await edit(t, tour, semi);
    expect(find.text('Group A winner'), findsOneWidget);
    // In the sheet: the home screen behind it has Lions on its match card.
    expect(find.descendant(of: find.byType(FixtureEditSheet), matching: find.text('Lions')), findsOneWidget);
  });

  testWidgets('a league match lists the teams only', (t) async {
    final s = await boot(t);
    final tour = cup();
    await s.saveTournament(tour);
    final g = tour.fixtures.firstWhere((f) => f.stage == 'group');
    await edit(t, tour, g);
    expect(find.text('Pick the two teams playing this match.'), findsOneWidget);
    await t.tap(find.text(tour.teamName(g.teamA)).first);
    await t.pumpAndSettle();
    expect(find.text('TEAMS'), findsNothing);
    expect(find.text('FROM THE POINTS TABLE'), findsNothing);
    expect(find.text('Group A winner'), findsNothing);
  });
}
