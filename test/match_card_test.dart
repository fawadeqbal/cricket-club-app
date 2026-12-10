import 'package:cricket_club/models/models.dart';
import 'package:cricket_club/services/weather.dart';
import 'package:cricket_club/widgets/match_card.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_weather.dart';

Weather _wx(DateTime day, {double temp = 24, int rainAt = -1, int humidNight = 40}) {
  final start = DateTime(day.year, day.month, day.day);
  return Weather(
    place: 'Lahore',
    fetchedAt: day,
    temp: temp,
    feelsLike: temp,
    code: 1,
    humidity: 40,
    isDay: true,
    wind: 8,
    hours: [
      for (var h = 0; h < 48; h++)
        HourWx(start.add(Duration(hours: h)), temp, h % 24 == rainAt ? 70 : 0, h % 24 == rainAt ? 61 : 1,
            h % 24 >= 7 && h % 24 < 18,
            humidity: h % 24 >= 18 ? humidNight : 40),
    ],
    days: const [],
  );
}

void main() {
  final now = DateTime(2026, 12, 11, 10);
  final start = DateTime(2026, 12, 11, 14);
  final len = matchLength(20);

  test('a T20 takes about three hours, with the break', () {
    expect(len, const Duration(hours: 3));
  });

  test('good weather says so, with the temperature at the start', () {
    final c = cricketCue(_wx(now), start, len, now: now)!;
    expect(c.kind, CueKind.good);
    expect(c.temp, 24);
  });

  test('rain during the match comes first, with its hour', () {
    final c = cricketCue(_wx(now, temp: 39, rainAt: 16), start, len, now: now)!;
    expect(c.kind, CueKind.rain);
    expect(c.rain, 70);
    expect(c.at!.hour, 16);
  });

  test('rain after the match is not a risk', () {
    expect(cricketCue(_wx(now, rainAt: 22), start, len, now: now)!.kind, CueKind.good);
  });

  test('heat over 35 degrees', () {
    expect(cricketCue(_wx(now, temp: 37), start, len, now: now)!.kind, CueKind.hot);
  });

  test('dew on a humid evening, from the first damp hour after dark', () {
    final c = cricketCue(_wx(now, humidNight: 85), DateTime(2026, 12, 11, 16), len, now: now)!;
    expect(c.kind, CueKind.dew);
    expect(c.at!.hour, 18);
  });

  test('no chip beyond the forecast', () {
    expect(cricketCue(_wx(now), DateTime(2026, 12, 20, 14), len, now: now), isNull);
  });

  test('a finished match: played in, or rain stopped play when no result', () {
    final w = _wx(now, rainAt: 15);
    expect(cricketCue(w, DateTime(2026, 12, 11, 8), len, now: now, finished: true)!.kind, CueKind.played);
    expect(cricketCue(w, start, len, now: now, finished: true, noResult: true)!.kind, CueKind.rainedOff);
  });

  test('the forecast keeps hourly humidity offline', () {
    final w = fakeWeather(now);
    final h = HourWx(now, 20, 0, 1, true, humidity: 80);
    expect(HourWx.fromJson(h.toJson()).humidity, 80);
    expect(Weather.fromJson(w.toJson()).hours.length, w.hours.length);
  });

  MatchRecord match(MatchStatus st) => MatchRecord(id: 'm', teamA: 'Lions', teamB: 'Hawks', startsAt: start, status: st);

  test('phases: upcoming, result, no result typed in', () {
    expect(matchPhase(match(MatchStatus.upcoming)), MatchPhase.upcoming);
    final nr = match(MatchStatus.completed)..manualScore = {'winner': 'nr'};
    expect(matchPhase(nr), MatchPhase.abandoned);
    final won = match(MatchStatus.completed)..manualScore = {'winner': 'A', 'a_runs': 150, 'b_runs': 120};
    expect(matchPhase(won), MatchPhase.result);
  });
}
