import 'package:cricket_club/services/weather.dart';

/// A made-up forecast for tests and screenshots: [code] now, [rainFrom]
/// hours ahead the rain chance jumps, days around [temp].
Weather fakeWeather(
  DateTime now, {
  String place = 'Lahore',
  int code = 1,
  double temp = 24,
  bool isDay = true,
  int? rainFrom,
  double wind = 9,
  double? visibility = 20000,
  int humidity = 38,
}) {
  final start = DateTime(now.year, now.month, now.day);
  return Weather(
    place: place,
    fetchedAt: now,
    temp: temp,
    feelsLike: temp - 1,
    code: code,
    humidity: humidity,
    isDay: isDay,
    wind: wind,
    visibility: visibility,
    uv: temp > 38 ? 10 : 4,
    hours: [
      for (var h = 0; h < 24 * 7; h++)
        () {
          final t = start.add(Duration(hours: h));
          final hod = t.hour;
          double c(int hod) => hod < 6 ? -9 : hod < 15 ? -9 + (hod - 6) * 1.3 : 3.0 - (hod - 15) * 1.1;
          final curve = c(hod) - c(now.hour) + 2;
          final ahead = t.difference(now).inHours;
          final wet = rainFrom != null && ahead >= rainFrom && t.day == now.day;
          return HourWx(t, temp - 2 + curve, wet ? 70 : (hod >= 18 && hod <= 21 ? 10 + (hod - 18) * 5 : 0),
              wet ? 61 : code, hod >= 7 && hod < 17);
        }(),
    ],
    days: [
      for (var d = 0; d < 7; d++)
        DayWx(
          start.add(Duration(days: d)),
          d == 2 ? 61 : (d == 0 ? code : (d == 3 ? 2 : 0)),
          temp - 11 - (d % 3),
          temp + 2 - (d == 2 ? 7 : d % 2),
          d == 2 ? 60 : (d == 0 ? (rainFrom != null ? 70 : 0) : (d == 3 ? 10 : 0)),
          DateTime(start.year, start.month, start.day + d, 6, 52),
          DateTime(start.year, start.month, start.day + d, 17, 16),
          temp > 38 ? 10 : 4,
        ),
    ],
  );
}
