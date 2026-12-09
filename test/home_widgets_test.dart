import 'package:cricket_club/data/app_state.dart';
import 'package:cricket_club/main.dart';
import 'package:cricket_club/screens/home/home_widgets.dart';
import 'package:cricket_club/services/weather.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_weather.dart';

void main() {
  final noon = DateTime(2026, 12, 9, 12);

  group('cricket verdict', () {
    test('clear and mild is a great day', () {
      expect(cricketVerdict(fakeWeather(noon), noon), Verdict.great);
    });
    test('rain later today is a risk', () {
      expect(cricketVerdict(fakeWeather(noon, rainFrom: 3), noon), Verdict.rainRisk);
    });
    test('raining now means no play', () {
      expect(cricketVerdict(fakeWeather(noon, code: 63), noon), Verdict.rain);
    });
    test('very hot', () {
      expect(cricketVerdict(fakeWeather(noon, temp: 43), noon), Verdict.hot);
    });
    test('fog is poor light', () {
      expect(cricketVerdict(fakeWeather(noon, code: 45, visibility: 800), noon), Verdict.poorLight);
    });
    test('strong wind', () {
      expect(cricketVerdict(fakeWeather(noon, wind: 40), noon), Verdict.windy);
    });
    test('night looks at tomorrow', () {
      final night = DateTime(2026, 12, 9, 22);
      expect(cricketVerdict(fakeWeather(night, isDay: false), night), Verdict.tomorrow);
    });
  });

  test('sky follows code, day and heat', () {
    expect(skyOf(0), Sky.clear);
    expect(skyOf(2), Sky.partly);
    expect(skyOf(3), Sky.cloudy);
    expect(skyOf(45), Sky.fog);
    expect(skyOf(61), Sky.rain);
    expect(skyOf(95), Sky.storm);
    expect(skyOf(0, isDay: false), Sky.night);
    expect(skyOf(0, temp: 42), Sky.hot);
  });

  test('reads an Open-Meteo answer and keeps it as JSON', () {
    final j = {
      'current': {
        'temperature_2m': 23.6,
        'apparent_temperature': 22.1,
        'relative_humidity_2m': 40,
        'is_day': 1,
        'weather_code': 2,
        'wind_speed_10m': 11.2,
        'visibility': 24000,
        'uv_index': 3.5,
      },
      'hourly': {
        'time': ['2026-12-09T12:00', '2026-12-09T13:00'],
        'temperature_2m': [23.6, 24.4],
        'precipitation_probability': [0, 15],
        'weather_code': [2, 3],
        'is_day': [1, 1],
      },
      'daily': {
        'time': ['2026-12-09'],
        'weather_code': [2],
        'temperature_2m_max': [26.0],
        'temperature_2m_min': [13.0],
        'precipitation_probability_max': [15],
        'sunrise': ['2026-12-09T06:52'],
        'sunset': ['2026-12-09T17:16'],
        'uv_index_max': [4.1],
      },
    };
    final w = Weather.fromOpenMeteo('Lahore', j, noon);
    expect(w.temp, 23.6);
    expect(w.code, 2);
    expect(w.hours.length, 2);
    expect(w.hours[1].rain, 15);
    expect(w.today!.max, 26);
    expect(w.today!.sunset, DateTime(2026, 12, 9, 17, 16));
    final back = Weather.fromJson(w.toJson());
    expect(back.place, 'Lahore');
    expect(back.hours[1].temp, 24.4);
    expect(back.days.single.uv, 4.1);
    expect(w.hourAt(DateTime(2026, 12, 9, 13, 30))!.temp, 24.4);
    expect(w.hourAt(DateTime(2026, 12, 9, 18)), isNull);
  });

  group('home cards', () {
    setUp(() {
      WeatherStore.instance.reset();
      WeatherStore.fetcher = (place) async => fakeWeather(DateTime.now(), place: place);
    });
    tearDown(() {
      WeatherStore.fetcher = null;
      WeatherStore.instance.reset();
    });

    Future<AppState> open(WidgetTester t, {Map<String, Object> prefs = const {}, Size size = const Size(1080, 6000)}) async {
      SharedPreferences.setMockInitialValues({'demo': true, 'lang': 'en', ...prefs});
      final s = AppState();
      await t.runAsync(() => s.init());
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 2.75;
      addTearDown(t.view.reset);
      await t.pumpWidget(ChangeNotifierProvider.value(value: s, child: const CricketApp()));
      await t.pumpAndSettle();
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
      await t.pumpAndSettle();
      return s;
    }

    testWidgets('weather, form, stars and milestone show for the demo club', (t) async {
      await open(t);
      expect(find.byType(WeatherHero), findsOneWidget);
      expect(find.text('Lahore'), findsOneWidget);
      expect(find.text('CLUB FORM'), findsOneWidget);
      expect(find.textContaining('STARS OF'), findsOneWidget);
      expect(find.byType(MilestoneCard), findsOneWidget);
    });

    testWidgets('tapping weather opens the 7 day forecast', (t) async {
      await open(t);
      await t.tap(find.byType(WeatherHero));
      await t.pumpAndSettle();
      expect(find.byType(ForecastSheet), findsOneWidget);
      expect(find.text('NEXT 7 DAYS'), findsOneWidget);
    });

    testWidgets('a typed city wins over the club city', (t) async {
      await open(t, prefs: {'weather_city': 'Multan'});
      expect(find.text('Multan'), findsOneWidget);
    });

    testWidgets('no forecast and no network shows a retry', (t) async {
      WeatherStore.fetcher = (place) async => null;
      await open(t);
      expect(find.text("Couldn't load the weather"), findsOneWidget);
      expect(find.byTooltip('Try again'), findsOneWidget);
    });

    testWidgets('Urdu home has no overflow', (t) async {
      await open(t, prefs: {'lang': 'ur'});
      expect(find.byType(WeatherHero), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    for (final lang in ['en', 'ur']) {
      testWidgets('small phone in $lang has no overflow', (t) async {
        await open(t, prefs: {'lang': lang}, size: const Size(880, 5000));
        expect(find.byType(WeatherHero), findsOneWidget);
        expect(t.takeException(), isNull);
        await t.tap(find.byType(WeatherHero));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
      });
    }
  });
}
