// Renders the More screen, the tournament fixtures and a swiped fixture
// card to PNG files in test/shots/.
// Run: flutter test test/more_fixtures_shots_test.dart --update-goldens
@Tags(['screenshots'])
library;

import 'dart:io';

import 'package:cricket_club/data/app_state.dart';
import 'package:cricket_club/main.dart';
import 'package:cricket_club/services/weather.dart';
import 'package:cricket_club/widgets/match_card.dart';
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

  Future<void> open(WidgetTester t, {double height = 2400}) async {
    SharedPreferences.setMockInitialValues({'demo': true, 'lang': 'en'});
    final s = AppState();
    await t.runAsync(() => s.init());
    t.view.physicalSize = Size(1080, height);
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

  Future<void> shot(String name) => expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/mf_$name.png'));

  testWidgets('more', (t) async {
    await open(t, height: 5200);
    await nav(t, 'More');
    await shot('more');
  });

  Future<void> tournament(WidgetTester t) async {
    await open(t);
    await nav(t, 'Tournaments');
    await t.tap(find.text('Lahore Winter Cup 2026').first);
    await t.pumpAndSettle();
  }

  testWidgets('fixtures', (t) async {
    await tournament(t);
    await shot('fixtures');
  });

  testWidgets('fixtures upcoming', (t) async {
    await tournament(t);
    // Scroll down past the played matches to the ones still to come.
    final list = find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).first;
    bool upcoming() => find
        .byWidgetPredicate((w) => w is StandardMatchCard && w.data.phase == MatchPhase.upcoming)
        .evaluate()
        .isNotEmpty;
    for (var i = 0; i < 40 && !upcoming(); i++) {
      await t.drag(list, const Offset(0, -200));
      await t.pumpAndSettle();
    }
    await t.drag(list, const Offset(0, -300));
    await t.pumpAndSettle();
    await shot('fixtures_upcoming');
  });

  testWidgets('fixtures swiped', (t) async {
    await tournament(t);
    final cards = find.byType(StandardMatchCard);
    // An upcoming card: swipe it left to show Delete.
    Finder? target;
    for (var i = 0; i < cards.evaluate().length; i++) {
      final w = t.widget<StandardMatchCard>(cards.at(i));
      if (w.data.phase == MatchPhase.upcoming) {
        target = cards.at(i);
        break;
      }
    }
    await t.drag(target ?? cards.first, const Offset(-70, 0));
    await t.pump();
    await t.pumpAndSettle();
    await shot('fixtures_swiped');
  });
}
