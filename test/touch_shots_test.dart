// Renders taps and long presses (quick actions, player preview, links on
// the match card, pressed card) to PNG files in test/shots/.
// Run: flutter test test/touch_shots_test.dart --update-goldens
@Tags(['screenshots'])
library;

import 'dart:io';

import 'package:cricket_club/data/app_state.dart';
import 'package:cricket_club/main.dart';
import 'package:cricket_club/screens/matches/scorecard_screen.dart';
import 'package:cricket_club/services/weather.dart';
import 'package:cricket_club/widgets/ds.dart';
import 'package:cricket_club/widgets/match_card.dart';
import 'package:cricket_club/widgets/touch.dart';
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
  });
  setUp(() {
    WeatherStore.instance.reset();
    WeatherStore.fetcher = (place) async => fakeWeather(DateTime.now(), place: place, rainFrom: 5);
  });
  tearDown(() => WeatherStore.fetcher = null);

  Future<void> open(WidgetTester t, {String lang = 'en'}) async {
    SharedPreferences.setMockInitialValues({'demo': true, 'lang': lang});
    final s = AppState();
    await t.runAsync(() => s.init());
    t.view.physicalSize = const Size(1080, 2340);
    t.view.devicePixelRatio = 2.75;
    addTearDown(t.view.reset);
    await t.pumpWidget(ChangeNotifierProvider.value(value: s, child: const CricketApp()));
    await t.pumpAndSettle();
    await t.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
    await t.pumpAndSettle();
  }

  Future<void> nav(WidgetTester t, String label) async {
    await t.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text(label)));
    await t.pumpAndSettle();
  }

  Future<void> shot(String name) => expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/touch_$name.png'));

  Finder card(WidgetTester t, MatchPhase phase) => find
      .byWidgetPredicate((w) => w is StandardMatchCard && w.data.phase == phase && w.data.matchId != null)
      .first;

  Future<void> completed(WidgetTester t) async {
    await nav(t, 'Matches');
    await t.tap(find.byType(GreenTab).at(2));
    await t.pumpAndSettle();
  }

  testWidgets('match long press', (t) async {
    await open(t);
    await completed(t);
    await t.longPress(card(t, MatchPhase.result));
    await t.pumpAndSettle();
    expect(find.byType(QuickActionsSheet), findsOneWidget);
    await shot('match_quick');
  });

  testWidgets('card pressed', (t) async {
    await open(t);
    await completed(t);
    final g = await t.startGesture(t.getCenter(card(t, MatchPhase.result)));
    await t.pump(const Duration(milliseconds: 150));
    await shot('card_pressed');
    await g.up();
    await t.pumpAndSettle();
  });

  testWidgets('score opens scorecard, player peek', (t) async {
    await open(t);
    await completed(t);
    final c = card(t, MatchPhase.result);
    final score = find.descendant(of: c, matching: find.byType(TapZone)).at(1);
    await t.tap(score);
    await t.pumpAndSettle();
    expect(find.byType(ScorecardScreen), findsOneWidget);
    await shot('scorecard');
    final row = find.descendant(of: find.byType(DsTable).first, matching: find.byType(InkWell)).first;
    await t.longPress(row);
    await t.pumpAndSettle();
    await shot('player_peek');
  });

  testWidgets('weather chip opens forecast', (t) async {
    await open(t);
    await nav(t, 'Matches');
    await t.tap(find.byType(GreenTab).at(1));
    await t.pumpAndSettle();
    final chip = find.ancestor(of: find.byType(WeatherCueChip), matching: find.byType(TapZone)).first;
    await t.tap(chip);
    await t.pumpAndSettle();
    await shot('forecast');
  });

  testWidgets('next match long press', (t) async {
    await open(t);
    await t.scrollUntilVisible(find.text('NEXT MATCH'), 300, scrollable: find.byType(Scrollable).first);
    await t.pumpAndSettle();
    await t.longPress(find.byType(StandardMatchCard).last);
    await t.pumpAndSettle();
    await shot('next_match_quick');
  });

  testWidgets('tournament long press', (t) async {
    await open(t);
    await nav(t, 'Tournaments');
    await t.longPress(find.text('Lahore Winter Cup 2026').first);
    await t.pumpAndSettle();
    await shot('tournament_quick');
  });

  testWidgets('ledger long press', (t) async {
    await open(t);
    await nav(t, 'Money');
    await t.longPress(find.byType(ListRow).first);
    await t.pumpAndSettle();
    await shot('ledger_quick');
  });

  testWidgets('tab re-tap scrolls to top', (t) async {
    await open(t);
    final list = find.byType(Scrollable).first;
    await t.drag(list, const Offset(0, -900));
    await t.pumpAndSettle();
    final pos = t.state<ScrollableState>(list).position;
    expect(pos.pixels, greaterThan(0));
    await nav(t, 'Home');
    expect(pos.pixels, 0);
  });

  testWidgets('match long press urdu', (t) async {
    await open(t, lang: 'ur');
    await nav(t, 'میچز');
    await t.tap(find.byType(GreenTab).at(2));
    await t.pumpAndSettle();
    await t.longPress(card(t, MatchPhase.result));
    await t.pumpAndSettle();
    await shot('match_quick_urdu');
  });
}
