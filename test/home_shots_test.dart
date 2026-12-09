// Renders the home screen cards to PNG files in test/shots/.
// Run: flutter test test/home_shots_test.dart --update-goldens
@Tags(['screenshots'])
library;

import 'dart:io';

import 'package:cricket_club/data/app_state.dart';
import 'package:cricket_club/main.dart';
import 'package:cricket_club/screens/home/home_widgets.dart';
import 'package:cricket_club/services/weather.dart';
import 'package:cricket_club/theme/tokens.dart';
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
    WeatherStore.fetcher = (place) async => fakeWeather(DateTime.now(), place: place);
  });
  tearDown(() => WeatherStore.fetcher = null);

  Future<AppState> open(WidgetTester t, {String lang = 'en', double height = 2340}) async {
    SharedPreferences.setMockInitialValues({'demo': true, 'lang': lang});
    final s = AppState();
    await t.runAsync(() => s.init());
    t.view.physicalSize = Size(1080, height);
    t.view.devicePixelRatio = 2.75;
    await t.pumpWidget(ChangeNotifierProvider.value(value: s, child: const CricketApp()));
    await t.pumpAndSettle();
    await t.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
    await t.pumpAndSettle();
    return s;
  }

  testWidgets('home_widgets', (t) async {
    await open(t, height: 5600);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/home_widgets.png'));
  });

  testWidgets('home_widgets_urdu', (t) async {
    await open(t, lang: 'ur', height: 5600);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/home_widgets_urdu.png'));
  });

  testWidgets('home_forecast_sheet', (t) async {
    await open(t);
    await t.tap(find.byType(WeatherHero));
    await t.pumpAndSettle();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/home_forecast_sheet.png'));
  });

  testWidgets('home_weather_states', (t) async {
    await open(t, height: 7200);
    final now = DateTime.now();
    final noon = DateTime(now.year, now.month, now.day, 12);
    final night = DateTime(now.year, now.month, now.day, 21);
    Widget label(String s) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 16, 4, 8), child: Text(s, style: T.inter(13, 700, C.g700)));
    t.state<NavigatorState>(find.byType(Navigator).first).push(MaterialPageRoute(
        builder: (_) => Scaffold(
              backgroundColor: C.ground,
              body: ListView(padding: const EdgeInsets.all(16), children: [
                label('1 · CLEAR DAY'),
                WeatherHero(weather: fakeWeather(noon), now: noon),
                label('2 · RAIN COMING'),
                WeatherHero(weather: fakeWeather(noon, temp: 17, code: 3, rainFrom: 3, humidity: 82), now: noon),
                label('3 · RAINING'),
                WeatherHero(weather: fakeWeather(noon, temp: 15, code: 63), now: noon),
                label('4 · HOT DAY'),
                WeatherHero(weather: fakeWeather(noon, place: 'Multan', temp: 43, code: 0), now: noon),
                label('5 · NIGHT'),
                WeatherHero(weather: fakeWeather(night, temp: 14, code: 0, isDay: false), now: night),
                label('6 · FOG'),
                WeatherHero(weather: fakeWeather(noon, temp: 11, code: 45, visibility: 800), now: noon),
                label('7 · OFFLINE (LAST SAVED)'),
                WeatherHero(weather: fakeWeather(noon.subtract(const Duration(hours: 2)), temp: 22, code: 2), now: noon, offline: true),
                label('8 · LOADING'),
                const WeatherSkeleton(),
              ]),
            )));
    await t.pumpAndSettle();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/home_weather_states.png'));
  });
}
