// Match days: matches a day, start times and days off at tournament
// creation, swapping two matches, and re-planning from the tournament.
// Rendered with the real fonts to PNG files in test/shots/.
// Run: flutter test test/match_days_shots_test.dart --update-goldens
@Tags(['screenshots'])
library;

import 'dart:io';

import 'package:cricket_club/data/app_state.dart';
import 'package:cricket_club/main.dart';
import 'package:cricket_club/screens/tournaments/create_tournament_screen.dart';
import 'package:cricket_club/screens/tournaments/fixture_sheets.dart';
import 'package:cricket_club/screens/tournaments/tournament_screen.dart';
import 'package:cricket_club/services/weather.dart';
import 'package:cricket_club/tournament/schedule.dart';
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

  Future<void> shot(WidgetTester t, String name,
      {String lang = 'en', double height = 2340, required Future<void> Function(WidgetTester t, AppState s) then}) async {
    SharedPreferences.setMockInitialValues({'demo': true, 'lang': lang});
    final s = AppState();
    await t.runAsync(() => s.init());
    t.view.physicalSize = Size(1080, height);
    t.view.devicePixelRatio = 2.75;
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

  /// The create screen at step 3 with 8 teams in a league.
  Future<void> toRules(WidgetTester t, {bool urdu = false}) async {
    await push(t, const CreateTournamentScreen());
    await t.enterText(find.byType(TextField).first, urdu ? 'لاہور ونٹر کپ' : 'Lahore Winter Cup');
    await tapText(t, urdu ? 'آگے: ٹیمیں' : 'Next: teams');
    await t.enterText(find.byType(TextField).first, 'Lions\nEagles\nFalcons\nTigers\nHawks\nSharks\nKings\nStars\n');
    await t.pumpAndSettle();
    await t.tap(find.byType(FilledButton).last);
    await t.pumpAndSettle();
  }

  Future<void> toMatchDays(WidgetTester t) async {
    await t.drag(find.byType(ListView).first, const Offset(0, -520));
    await t.pumpAndSettle();
  }

  // ------------------------------------------------------------ create

  testWidgets('md_create_two_a_day', (t) => shot(t, 'md_create_two_a_day', then: (t, s) async {
        await toRules(t);
        await toMatchDays(t);
      }));

  testWidgets('md_create_three_a_day_friday_off', (t) => shot(t, 'md_create_three_a_day_friday_off', then: (t, s) async {
        await toRules(t);
        await toMatchDays(t);
        await t.tap(find.descendant(of: find.byKey(const ValueKey('md_per_day')), matching: find.text('3')));
        await t.pumpAndSettle();
        await t.tap(find.byKey(const ValueKey('md_rest_5')));
        await t.pumpAndSettle();
      }));

  testWidgets('md_create_one_a_day', (t) => shot(t, 'md_create_one_a_day', then: (t, s) async {
        await toRules(t);
        await toMatchDays(t);
        await t.tap(find.descendant(of: find.byKey(const ValueKey('md_per_day')), matching: find.text('1')));
        await t.pumpAndSettle();
      }));

  testWidgets('md_create_urdu', (t) => shot(t, 'md_create_urdu', lang: 'ur', then: (t, s) async {
        await toRules(t, urdu: true);
        await toMatchDays(t);
        await t.tap(find.descendant(of: find.byKey(const ValueKey('md_per_day')), matching: find.text('3')));
        await t.pumpAndSettle();
        await t.tap(find.byKey(const ValueKey('md_rest_5')));
        await t.pumpAndSettle();
      }));

  // ------------------------------------------------------------ the result

  testWidgets('md_schedule_made', (t) => shot(t, 'md_schedule_made', then: (t, s) async {
        await toRules(t);
        await toMatchDays(t);
        await t.tap(find.descendant(of: find.byKey(const ValueKey('md_per_day')), matching: find.text('3')));
        await t.pumpAndSettle();
        await t.tap(find.byKey(const ValueKey('md_rest_5')));
        await t.pumpAndSettle();
        await t.tap(find.text('Create and generate fixtures'));
        await t.pumpAndSettle(const Duration(seconds: 3));
        final made = s.data.tournaments.firstWhere((x) => x.name == 'Lahore Winter Cup');
        expect(made.schedule, MatchSchedule.standard(3, rest: {5}));
      }));

  // ------------------------------------------------------------ swap

  testWidgets('md_swap_action', (t) => shot(t, 'md_swap_action', then: (t, s) async {
        await push(t, const TournamentScreen(tournamentId: 'tour1'));
        final tour = s.tournament('tour1')!;
        final f = tour.fixtures.firstWhere((x) => x.status == 'scheduled' && x.teamA.isNotEmpty);
        openFixture(top(t), tour, f);
        await t.pumpAndSettle();
      }));

  testWidgets('md_swap_pick', (t) => shot(t, 'md_swap_pick', then: (t, s) async {
        await push(t, const TournamentScreen(tournamentId: 'tour1'));
        final tour = s.tournament('tour1')!;
        final f = tour.fixtures.firstWhere((x) => x.status == 'scheduled' && x.teamA.isNotEmpty);
        swapFixture(top(t), tour, f);
        await t.pumpAndSettle();
      }));

  testWidgets('md_swap_done', (t) => shot(t, 'md_swap_done', then: (t, s) async {
        await push(t, const TournamentScreen(tournamentId: 'tour1'));
        final tour = s.tournament('tour1')!;
        final open = tour.fixtures.where((x) => x.status == 'scheduled' && x.teamA.isNotEmpty).toList();
        final a = open.first, b = open[2];
        final aAt = a.startsAt, bAt = b.startsAt;
        swapFixture(top(t), tour, a);
        await t.pumpAndSettle();
        await t.tap(find.byKey(ValueKey('swap_${b.id}')));
        await t.pumpAndSettle();
        expect((a.startsAt, b.startsAt), (bAt, aAt));
      }));

  // ------------------------------------------------------------ re-plan

  testWidgets('md_replan_sheet', (t) => shot(t, 'md_replan_sheet', then: (t, s) async {
        await push(t, const TournamentScreen(tournamentId: 'tour1'));
        await t.tap(find.byTooltip('More options').last);
        await t.pumpAndSettle();
        await tapText(t, 'Match days and times');
      }));
}
