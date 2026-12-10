import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// Forecast from Open-Meteo (free, no key). Kept on the phone so the home
/// screen still shows the last forecast offline.
class Weather {
  final String place;
  final DateTime fetchedAt;
  final double temp, feelsLike;
  final int code, humidity;
  final bool isDay;
  final double wind; // km/h
  final double? visibility; // metres
  final double? uv;
  final List<HourWx> hours;
  final List<DayWx> days;

  Weather({
    required this.place,
    required this.fetchedAt,
    required this.temp,
    required this.feelsLike,
    required this.code,
    required this.humidity,
    required this.isDay,
    required this.wind,
    this.visibility,
    this.uv,
    required this.hours,
    required this.days,
  });

  DayWx? get today => days.isEmpty ? null : days.first;

  /// The forecast hour at or just before [t], when it is in range.
  HourWx? hourAt(DateTime t) {
    HourWx? best;
    for (final h in hours) {
      if (h.time.isAfter(t)) break;
      best = h;
    }
    if (best == null || t.difference(best.time) > const Duration(hours: 1)) return null;
    return best;
  }

  /// Hours from now on, every [step] hours.
  List<HourWx> upcoming(DateTime now, {int count = 5, int step = 3}) {
    final start = hours.indexWhere((h) => !h.time.isBefore(DateTime(now.year, now.month, now.day, now.hour)));
    if (start < 0) return const [];
    return [for (var i = start; i < hours.length && (i - start) ~/ step < count; i += step) hours[i]];
  }

  /// Rain chance for the rest of today's daylight.
  int rainLater(DateTime now) {
    var p = 0;
    for (final h in hours) {
      if (h.time.isBefore(now) || h.time.day != now.day) continue;
      if (h.rain > p) p = h.rain;
    }
    return p;
  }

  /// First hour later today with a rain chance of 50% or more.
  DateTime? rainFrom(DateTime now) {
    for (final h in hours) {
      if (h.time.isBefore(now) || h.time.day != now.day) continue;
      if (h.rain >= 50) return h.time;
    }
    return null;
  }

  Map<String, dynamic> toJson() => {
        'place': place,
        'at': fetchedAt.toIso8601String(),
        'temp': temp,
        'feels': feelsLike,
        'code': code,
        'hum': humidity,
        'day': isDay,
        'wind': wind,
        'vis': visibility,
        'uv': uv,
        'hours': [for (final h in hours) h.toJson()],
        'days': [for (final d in days) d.toJson()],
      };

  factory Weather.fromJson(Map<String, dynamic> j) => Weather(
        place: j['place'] as String,
        fetchedAt: DateTime.parse(j['at'] as String),
        temp: (j['temp'] as num).toDouble(),
        feelsLike: (j['feels'] as num).toDouble(),
        code: j['code'] as int,
        humidity: j['hum'] as int,
        isDay: j['day'] as bool,
        wind: (j['wind'] as num).toDouble(),
        visibility: (j['vis'] as num?)?.toDouble(),
        uv: (j['uv'] as num?)?.toDouble(),
        hours: [for (final h in j['hours'] as List) HourWx.fromJson(h as Map<String, dynamic>)],
        days: [for (final d in j['days'] as List) DayWx.fromJson(d as Map<String, dynamic>)],
      );

  /// Reads Open-Meteo's forecast answer.
  factory Weather.fromOpenMeteo(String place, Map<String, dynamic> j, DateTime now) {
    final c = j['current'] as Map<String, dynamic>;
    final h = j['hourly'] as Map<String, dynamic>;
    final d = j['daily'] as Map<String, dynamic>;
    double n(Object? v) => (v as num?)?.toDouble() ?? 0;
    int i(Object? v) => (v as num?)?.round() ?? 0;
    final ht = h['time'] as List;
    final dt = d['time'] as List;
    return Weather(
      place: place,
      fetchedAt: now,
      temp: n(c['temperature_2m']),
      feelsLike: n(c['apparent_temperature'] ?? c['temperature_2m']),
      code: i(c['weather_code']),
      humidity: i(c['relative_humidity_2m']),
      isDay: i(c['is_day']) == 1,
      wind: n(c['wind_speed_10m']),
      visibility: (c['visibility'] as num?)?.toDouble(),
      uv: (c['uv_index'] as num?)?.toDouble(),
      hours: [
        for (var k = 0; k < ht.length; k++)
          HourWx(
            DateTime.parse(ht[k] as String),
            n((h['temperature_2m'] as List)[k]),
            i((h['precipitation_probability'] as List?)?[k]),
            i((h['weather_code'] as List)[k]),
            i((h['is_day'] as List?)?[k] ?? 1) == 1,
            humidity: (h['relative_humidity_2m'] as List?)?[k] == null ? null : i((h['relative_humidity_2m'] as List)[k]),
          ),
      ],
      days: [
        for (var k = 0; k < dt.length; k++)
          DayWx(
            DateTime.parse(dt[k] as String),
            i((d['weather_code'] as List)[k]),
            n((d['temperature_2m_min'] as List)[k]),
            n((d['temperature_2m_max'] as List)[k]),
            i((d['precipitation_probability_max'] as List?)?[k]),
            DateTime.tryParse('${(d['sunrise'] as List?)?[k]}'),
            DateTime.tryParse('${(d['sunset'] as List?)?[k]}'),
            (d['uv_index_max'] as List?)?[k] == null ? null : n((d['uv_index_max'] as List)[k]),
          ),
      ],
    );
  }
}

class HourWx {
  final DateTime time;
  final double temp;
  final int rain; // chance, %
  final int code;
  final bool isDay;
  final int? humidity; // %, when the forecast has it
  HourWx(this.time, this.temp, this.rain, this.code, this.isDay, {this.humidity});
  Map<String, dynamic> toJson() =>
      {'t': time.toIso8601String(), 'temp': temp, 'rain': rain, 'code': code, 'day': isDay, 'hum': ?humidity};
  factory HourWx.fromJson(Map<String, dynamic> j) => HourWx(DateTime.parse(j['t'] as String),
      (j['temp'] as num).toDouble(), j['rain'] as int, j['code'] as int, j['day'] as bool,
      humidity: (j['hum'] as num?)?.toInt());
}

class DayWx {
  final DateTime date;
  final int code;
  final double min, max;
  final int rain;
  final DateTime? sunrise, sunset;
  final double? uv;
  DayWx(this.date, this.code, this.min, this.max, this.rain, this.sunrise, this.sunset, this.uv);
  Map<String, dynamic> toJson() => {
        'd': date.toIso8601String(),
        'code': code,
        'min': min,
        'max': max,
        'rain': rain,
        'rise': sunrise?.toIso8601String(),
        'set': sunset?.toIso8601String(),
        'uv': uv,
      };
  factory DayWx.fromJson(Map<String, dynamic> j) => DayWx(
        DateTime.parse(j['d'] as String),
        j['code'] as int,
        (j['min'] as num).toDouble(),
        (j['max'] as num).toDouble(),
        j['rain'] as int,
        j['rise'] == null ? null : DateTime.parse(j['rise'] as String),
        j['set'] == null ? null : DateTime.parse(j['set'] as String),
        (j['uv'] as num?)?.toDouble(),
      );
}

/// The look of the sky, which picks the card's colours and icon.
enum Sky { clear, partly, cloudy, fog, rain, storm, hot, night }

/// WMO weather codes, as Open-Meteo sends them.
Sky skyOf(int code, {bool isDay = true, double temp = 20}) {
  if (code >= 95) return Sky.storm;
  if (code >= 51) return Sky.rain;
  if (code == 45 || code == 48) return Sky.fog;
  if (!isDay) return Sky.night;
  if (temp >= 38 && code <= 2) return Sky.hot;
  if (code == 0 || code == 1) return Sky.clear;
  if (code == 2) return Sky.partly;
  return Sky.cloudy;
}

/// Short condition key for the strings table.
String conditionKey(int code, {bool isDay = true, double temp = 20}) {
  if (code >= 95) return 'wx_storm';
  if (code >= 80) return 'wx_showers';
  if (code >= 71 && code <= 77) return 'wx_snow';
  if (code >= 61) return 'wx_rain';
  if (code >= 51) return 'wx_drizzle';
  if (code == 45 || code == 48) return 'wx_fog';
  if (code == 3) return 'wx_cloudy';
  if (code == 2) return 'wx_partly';
  if (!isDay) return 'wx_clear_night';
  if (temp >= 38) return 'wx_very_hot';
  return code == 1 ? 'wx_mostly_sunny' : 'wx_clear';
}

/// Good or not for cricket, worked out from rain, heat, wind and light.
enum Verdict { great, good, hot, rainRisk, rain, windy, poorLight, tomorrow }

Verdict cricketVerdict(Weather w, DateTime now) {
  final rainNow = w.code >= 51;
  if (rainNow && w.code >= 61) return Verdict.rain;
  final later = w.rainLater(now);
  if (rainNow || later >= 50) return Verdict.rainRisk;
  if (!w.isDay) return Verdict.tomorrow;
  if (w.code == 45 || w.code == 48 || (w.visibility != null && w.visibility! < 1500)) return Verdict.poorLight;
  if (w.temp >= 38 || w.feelsLike >= 40) return Verdict.hot;
  if (w.wind >= 35) return Verdict.windy;
  if (later >= 30 || w.code == 3) return Verdict.good;
  return Verdict.great;
}

/// What the weather means for one match, in one short chip on its card.
enum CueKind { rainNow, rain, hot, dew, good, played, rainedOff }

class CricketCue {
  final CueKind kind;
  final double temp;
  final int rain; // chance, %
  final DateTime? at; // when the rain or dew comes
  const CricketCue(this.kind, {this.temp = 0, this.rain = 0, this.at});
}

/// About how long a match of [overs] a side lasts, with the break.
Duration matchLength(int overs) =>
    Duration(minutes: (overs <= 0 ? 20 : overs) * 2 * 4 + 20);

/// The one thing about the weather that matters most for a match starting
/// at [start] and lasting [length]: rain first, then heat, then evening
/// dew, else a good day. A [finished] match gets a quiet note on how it
/// was. Null when the forecast doesn't reach that far.
CricketCue? cricketCue(Weather w, DateTime start, Duration length, {DateTime? now, bool finished = false, bool noResult = false}) {
  final at = now ?? DateTime.now();
  if (finished) {
    final h = w.hourAt(start);
    if (h == null) return null;
    final end = start.add(length);
    final wet = w.hours.any((x) => !x.time.isBefore(start) && x.time.isBefore(end) && x.code >= 51);
    if (noResult && (wet || h.code >= 51)) return const CricketCue(CueKind.rainedOff);
    return CricketCue(CueKind.played, temp: h.temp);
  }
  // From the start (or the next hour, once play is on) to the close.
  final from = start.isAfter(at) ? start : at;
  final hourFrom = DateTime(from.year, from.month, from.day, from.hour);
  final end = start.add(length);
  final hrs = [for (final h in w.hours) if (!h.time.isBefore(hourFrom) && h.time.isBefore(end)) h];
  if (hrs.isEmpty) return null;
  if (!start.isAfter(at) && hrs.first.code >= 61) return CricketCue(CueKind.rainNow, temp: hrs.first.temp);
  HourWx? wet;
  for (final h in hrs) {
    if (h.rain >= 40 && (wet == null || h.rain > wet.rain)) wet = h;
  }
  if (wet != null) return CricketCue(CueKind.rain, rain: wet.rain, at: wet.time, temp: wet.temp);
  final hot = hrs.reduce((a, b) => b.temp > a.temp ? b : a);
  if (hot.temp >= 35) return CricketCue(CueKind.hot, temp: hot.temp);
  for (final h in hrs) {
    if (!h.isDay && (h.humidity ?? 0) >= 75) return CricketCue(CueKind.dew, at: h.time, temp: h.temp);
  }
  return CricketCue(CueKind.good, temp: hrs.first.temp);
}

/// Loads the forecast for a place and keeps it for 30 minutes.
class WeatherStore extends ChangeNotifier {
  WeatherStore._();
  static final instance = WeatherStore._();

  /// Tests swap this to return a forecast without the network.
  static Future<Weather?> Function(String place)? fetcher;

  Weather? weather;
  bool loading = false;
  bool failed = false;
  String? _place;

  static const _fresh = Duration(minutes: 30);
  static const _key = 'weather_cache';

  bool get stale => weather != null && DateTime.now().difference(weather!.fetchedAt) > const Duration(hours: 1);

  /// Starts a load for [place] when nothing fresh is kept for it.
  Future<void> load(String place, {bool force = false}) async {
    place = place.trim();
    if (place.isEmpty) return;
    if (_place == place && loading) return;
    if (_place != place) {
      _place = place;
      weather = null;
      failed = false;
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(_key);
      if (raw != null) {
        try {
          final w = Weather.fromJson(jsonDecode(raw) as Map<String, dynamic>);
          if (w.place.toLowerCase() == place.toLowerCase()) weather = w;
        } catch (_) {}
      }
      notifyListeners();
    }
    final w = weather;
    if (!force && w != null && DateTime.now().difference(w.fetchedAt) < _fresh) return;
    loading = true;
    notifyListeners();
    try {
      final f = fetcher ?? (_inTest ? null : _fetch);
      final fresh = f == null ? null : await f(place);
      if (_place != place) return;
      if (fresh != null) {
        weather = fresh;
        failed = false;
        final p = await SharedPreferences.getInstance();
        await p.setString(_key, jsonEncode(fresh.toJson()));
      } else {
        failed = true;
      }
    } catch (_) {
      failed = true;
    } finally {
      if (_place == place) {
        loading = false;
        notifyListeners();
      }
    }
  }

  /// Forgets everything (tests and sign out).
  @visibleForTesting
  void reset() {
    weather = null;
    loading = false;
    failed = false;
    _place = null;
  }

  static bool get _inTest => !kIsWeb && Platform.environment.containsKey('FLUTTER_TEST');

  static Future<Weather?> _fetch(String place) async {
    final geo = await http
        .get(Uri.https('geocoding-api.open-meteo.com', '/v1/search', {'name': place, 'count': '1', 'format': 'json'}))
        .timeout(const Duration(seconds: 12));
    if (geo.statusCode != 200) return null;
    final results = (jsonDecode(geo.body) as Map<String, dynamic>)['results'] as List?;
    if (results == null || results.isEmpty) return null;
    final r = results.first as Map<String, dynamic>;
    final res = await http.get(Uri.https('api.open-meteo.com', '/v1/forecast', {
      'latitude': '${r['latitude']}',
      'longitude': '${r['longitude']}',
      'current': 'temperature_2m,apparent_temperature,relative_humidity_2m,is_day,weather_code,wind_speed_10m,visibility,uv_index',
      'hourly': 'temperature_2m,precipitation_probability,weather_code,is_day,relative_humidity_2m',
      'daily': 'weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max,sunrise,sunset,uv_index_max',
      'timezone': 'auto',
      'forecast_days': '7',
    })).timeout(const Duration(seconds: 12));
    if (res.statusCode != 200) return null;
    return Weather.fromOpenMeteo(place, jsonDecode(res.body) as Map<String, dynamic>, DateTime.now());
  }
}
