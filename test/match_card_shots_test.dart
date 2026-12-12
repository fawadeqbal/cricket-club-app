// Renders the standard match card on every list to PNG files in test/shots/.
// Run: flutter test test/match_card_shots_test.dart --update-goldens
@Tags(['screenshots'])
library;

import 'dart:io';

import 'package:cricket_club/widgets/ds.dart';
import 'package:cricket_club/data/app_state.dart';
import 'package:cricket_club/main.dart';
import 'package:cricket_club/services/weather.dart';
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
    t.view.physicalSize = const Size(1080, 3400);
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

  Future<void> shot(String name) =>
      expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/match_card_$name.png'));

  testWidgets('home', (t) async {
    await open(t);
    await t.scrollUntilVisible(find.text('NEXT MATCH'), 300, scrollable: find.byType(Scrollable).first);
    await t.pumpAndSettle();
    await shot('home');
  });

  for (final (i, tab) in ['live', 'upcoming', 'completed'].indexed) {
    testWidgets('matches $tab', (t) async {
      await open(t);
      await nav(t, 'Matches');
      await t.tap(find.byType(GreenTab).at(i));
      await t.pumpAndSettle();
      await shot('matches_$tab');
    });
  }

  testWidgets('tournament fixtures', (t) async {
    await open(t);
    await nav(t, 'Tournaments');
    await t.tap(find.text('Lahore Winter Cup 2026').first);
    await t.pumpAndSettle();
    await shot('tournament');
  });

  testWidgets('matches upcoming urdu', (t) async {
    await open(t, lang: 'ur');
    await nav(t, 'میچز');
    await t.tap(find.byType(GreenTab).at(1));
    await t.pumpAndSettle();
    await shot('matches_upcoming_urdu');
  });
}
