import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../data/app_state.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../services/weather.dart';
import '../../stats/stats.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';
import '../../widgets/pro_gate.dart';
import '../matches/availability_screen.dart';
import '../players/player_screens.dart';
import '../players/stats_views.dart';

// ------------------------------------------------------------------ weather

const _cityKey = 'weather_city';

/// The place the forecast is for: the city typed on this phone, else the
/// club's city.
Future<String> weatherPlace(AppState s) async {
  final p = await SharedPreferences.getInstance();
  final typed = p.getString(_cityKey)?.trim() ?? '';
  return typed.isNotEmpty ? typed : s.club.city.trim();
}

List<Color> skyColors(Sky sky) => switch (sky) {
      Sky.clear || Sky.partly => const [Color(0xFF2F8FD8), Color(0xFF4FA6E6), Color(0xFF86C6F0)],
      Sky.cloudy => const [Color(0xFF4F6E8E), Color(0xFF6F8BA8), Color(0xFF98AFC4)],
      Sky.rain || Sky.storm => const [Color(0xFF34465A), Color(0xFF4E6378), Color(0xFF718599)],
      Sky.hot => const [Color(0xFFD9561A), Color(0xFFEA8530), Color(0xFFF1AE52)],
      Sky.night => const [Color(0xFF0E1E3D), Color(0xFF24396A), Color(0xFF3E5590)],
      Sky.fog => const [Color(0xFF6C7980), Color(0xFF89959B), Color(0xFFA9B3B8)],
    };

String _deg(double t) => '${t.round()}';

String _verdictText(BuildContext context, Weather w, Verdict v) {
  String tomorrow() {
    final d = w.days.length > 1 ? w.days[1] : null;
    if (d == null) return context.tr('v_tomorrow', {'c': context.tr('v_tomorrow_ok')});
    final wet = d.rain >= 50 || d.code >= 61;
    final great = !wet && d.code <= 2 && d.max < 38;
    return context.tr('v_tomorrow', {'c': context.tr(wet ? 'v_tomorrow_wet' : great ? 'v_tomorrow_great' : 'v_tomorrow_ok')});
  }

  return switch (v) {
    Verdict.great => context.tr('v_great'),
    Verdict.good => context.tr('v_good'),
    Verdict.hot => context.tr('v_hot'),
    Verdict.rainRisk => context.tr('v_rain_risk'),
    Verdict.rain => context.tr('v_rain'),
    Verdict.windy => context.tr('v_windy'),
    Verdict.poorLight => context.tr('v_poor_light'),
    Verdict.tomorrow => tomorrow(),
  };
}

Color _verdictDot(Verdict v) => switch (v) {
      Verdict.great || Verdict.good => const Color(0xFF5BE38E),
      Verdict.hot => const Color(0xFFFFE15A),
      Verdict.tomorrow => const Color(0xFF9DB6FF),
      _ => const Color(0xFFFFB44D),
    };

String _ago(BuildContext context, DateTime t) {
  final d = DateTime.now().difference(t);
  final s = d.inMinutes < 60 ? '${math.max(1, d.inMinutes)}m' : d.inHours < 48 ? '${d.inHours}h' : '${d.inDays}d';
  return context.tr('wx_updated', {'t': s});
}

/// Big weather card at the top of Home. Tap for the week's forecast.
class WeatherCard extends StatefulWidget {
  /// Fixed clock for screenshots and tests.
  final DateTime? now;
  const WeatherCard({super.key, this.now});
  @override
  State<WeatherCard> createState() => _WeatherCardState();
}

class _WeatherCardState extends State<WeatherCard> {
  String? _place;
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  Future<void> _resolve({bool force = false}) async {
    final s = context.read<AppState>();
    final place = await weatherPlace(s);
    if (!mounted) return;
    setState(() {
      _place = place;
      _ready = true;
    });
    if (place.isNotEmpty) await WeatherStore.instance.load(place, force: force);
  }

  Future<void> _askCity() async {
    final s = context.read<AppState>();
    final c = TextEditingController(text: _place ?? '');
    final city = await showAppDialog<String>(
      context,
      icon: Icons.location_on_outlined,
      title: context.trr('wx_city'),
      content: TextField(
        controller: c,
        autofocus: true,
        textCapitalization: TextCapitalization.words,
        decoration: InputDecoration(hintText: context.trr('wx_city_hint')),
        onSubmitted: (v) => Navigator.pop(context, v),
      ),
      actions: [
        DialogAction(context.trr('save'), onPressed: () => Navigator.pop(context, c.text)),
        DialogAction(context.trr('cancel'), kind: DialogButton.secondary),
      ],
    );
    if (city == null) return;
    final p = await SharedPreferences.getInstance();
    final v = city.trim();
    if (v.isEmpty || v.toLowerCase() == s.club.city.trim().toLowerCase()) {
      await p.remove(_cityKey);
    } else {
      await p.setString(_cityKey, v);
    }
    await _resolve(force: true);
  }

  @override
  Widget build(BuildContext context) {
    context.watch<AppState>();
    if (!_ready) return const WeatherSkeleton();
    if ((_place ?? '').isEmpty) return _NoCity(onCity: _askCity);
    return ListenableBuilder(
      listenable: WeatherStore.instance,
      builder: (context, _) {
        final st = WeatherStore.instance;
        final w = st.weather;
        if (w == null) {
          if (st.failed) return _NoWeather(place: _place!, onRetry: () => _resolve(force: true), onCity: _askCity);
          return const WeatherSkeleton();
        }
        return WeatherHero(
          weather: w,
          now: widget.now ?? DateTime.now(),
          offline: st.failed,
          onTap: () => showForecastSheet(context, w, now: widget.now, onCity: _askCity),
        );
      },
    );
  }
}

/// The coloured weather card itself, drawn from a forecast.
class WeatherHero extends StatelessWidget {
  final Weather weather;
  final DateTime now;
  final bool offline;
  final VoidCallback? onTap;
  const WeatherHero({super.key, required this.weather, required this.now, this.offline = false, this.onTap});

  @override
  Widget build(BuildContext context) {
    final w = weather;
    final sky = skyOf(w.code, isDay: w.isDay, temp: w.temp);
    final v = cricketVerdict(w, now);
    final rainAt = w.code < 51 ? w.rainFrom(now) : null;
    final cond = rainAt != null
        ? context.tr('wx_rain_from', {'t': DateFormat.j(context.watch<AppState>().lang).format(rainAt)})
        : context.tr(conditionKey(w.code, isDay: w.isDay, temp: w.temp));
    final d = w.today;
    final tomorrow = w.days.length > 1 ? w.days[1] : null;
    final sub = !w.isDay && tomorrow != null
        ? context.tr('wx_tomorrow', {
            't': _deg(tomorrow.max),
            'c': context.tr(conditionKey(tomorrow.code, temp: tomorrow.max)).toLowerCase(),
          })
        : d == null
            ? ''
            : context.tr('wx_hl', {'h': _deg(d.max), 'l': _deg(d.min)});
    final hours = w.upcoming(now);
    final white = Colors.white;
    return Semantics(
      button: onTap != null,
      label: '${w.place}, ${_deg(w.temp)}°, $cond. ${_verdictText(context, w, v)}',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          child: Ink(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              gradient: LinearGradient(
                begin: AlignmentDirectional.topStart,
                end: AlignmentDirectional.bottomEnd,
                colors: offline ? skyColors(sky).map((c) => Color.lerp(c, const Color(0xFF8A99A3), .35)!).toList() : skyColors(sky),
              ),
            ),
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            child: ExcludeSemantics(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        Icon(Icons.location_on, size: 15, color: white.withValues(alpha: .92)),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(offline ? '${w.place} · ${_ago(context, w.fetchedAt)}' : w.place,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: T.inter(13, 600, white.withValues(alpha: .92))),
                        ),
                      ]),
                      const SizedBox(height: 6),
                      Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                        Text('${_deg(w.temp)}°',
                            textDirection: TextDirection.ltr,
                            style: T.grotesk(52, 600, white).copyWith(height: 1, letterSpacing: -2)),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(cond, maxLines: 1, overflow: TextOverflow.ellipsis, style: T.inter(15, 500, white)),
                              if (sub.isNotEmpty)
                                Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis,
                                    style: T.inter(13, 500, white.withValues(alpha: .88))),
                            ]),
                          ),
                        ),
                      ]),
                    ]),
                  ),
                  WxIcon(sky, size: MediaQuery.sizeOf(context).width < 360 ? 58 : 76),
                ]),
                const SizedBox(height: 12),
                _Glass(
                  radius: 20,
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    if (!offline) ...[
                      Container(width: 8, height: 8, decoration: BoxDecoration(color: _verdictDot(v), shape: BoxShape.circle)),
                      const SizedBox(width: 6),
                    ],
                    Flexible(
                      child: Text(offline ? context.tr('wx_offline') : _verdictText(context, w, v),
                          maxLines: 1, overflow: TextOverflow.ellipsis, style: T.inter(13, 600, white)),
                    ),
                  ]),
                ),
                if (hours.length >= 3 && !offline) ...[
                  const SizedBox(height: 10),
                  Row(children: [
                    for (final (i, h) in hours.indexed)
                      Expanded(child: _HourCell(h, now: i == 0, lang: context.watch<AppState>().lang)),
                  ]),
                ],
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

class _HourCell extends StatelessWidget {
  final HourWx h;
  final bool now;
  final String lang;
  const _HourCell(this.h, {required this.now, required this.lang});
  @override
  Widget build(BuildContext context) {
    final white = Colors.white;
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 2),
      padding: const EdgeInsets.symmetric(vertical: 6),
      decoration: now
          ? BoxDecoration(color: white.withValues(alpha: .22), borderRadius: BorderRadius.circular(10))
          : null,
      child: Column(children: [
        Text(now ? context.tr('wx_now') : DateFormat.j(lang).format(h.time),
            maxLines: 1, textDirection: now ? null : TextDirection.ltr, style: T.inter(12, 500, white.withValues(alpha: .95))),
        const SizedBox(height: 2),
        Text('${_deg(h.temp)}°', textDirection: TextDirection.ltr, style: T.grotesk(15, 600, white)),
        SizedBox(
          height: 14,
          child: h.rain >= 10
              ? Text('${h.rain}%', style: T.inter(10, 600, const Color(0xFFD6EEFF)))
              : null,
        ),
      ]),
    );
  }
}

class _Glass extends StatelessWidget {
  final Widget child;
  final double radius;
  final EdgeInsetsGeometry padding;
  const _Glass({required this.child, this.radius = 12, this.padding = EdgeInsets.zero});
  @override
  Widget build(BuildContext context) => Container(
        padding: padding,
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: .2),
          borderRadius: BorderRadius.circular(radius),
        ),
        child: child,
      );
}

/// Grey placeholder while the first forecast loads.
class WeatherSkeleton extends StatelessWidget {
  const WeatherSkeleton({super.key});
  @override
  Widget build(BuildContext context) {
    Widget bar(double w, double h, [double r = 6]) =>
        Container(width: w, height: h, decoration: BoxDecoration(color: C.skel, borderRadius: BorderRadius.circular(r)));
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: C.line),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        bar(120, 12),
        const SizedBox(height: 14),
        Row(children: [
          bar(84, 48, 10),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [bar(90, 12), const SizedBox(height: 8), bar(60, 10)]),
          ),
          bar(60, 60, 30),
        ]),
        const SizedBox(height: 14),
        bar(170, 26, 14),
      ]),
    );
  }
}

class _NoCity extends StatelessWidget {
  final VoidCallback onCity;
  const _NoCity({required this.onCity});
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: C.line),
          gradient: const LinearGradient(colors: [C.g50, Colors.white]),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const WxIcon(Sky.partly, size: 46),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(context.tr('wx_no_city_title'), style: T.title),
                Text(context.tr('wx_no_city_sub'), style: T.sub),
              ]),
            ),
          ]),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: onCity,
            icon: const Icon(Icons.location_on_outlined, size: 18),
            label: Text(context.tr('wx_type_city')),
          ),
        ]),
      );
}

class _NoWeather extends StatelessWidget {
  final String place;
  final VoidCallback onRetry, onCity;
  const _NoWeather({required this.place, required this.onRetry, required this.onCity});
  @override
  Widget build(BuildContext context) => AppCard(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
        child: Row(children: [
          const WxIcon(Sky.cloudy, size: 40, tint: Color(0xFFB9C6C0)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(context.tr('wx_cant_load'), style: T.title, maxLines: 2, overflow: TextOverflow.ellipsis),
              Text(place, style: T.sub, maxLines: 1, overflow: TextOverflow.ellipsis),
            ]),
          ),
          IconButton(
            tooltip: context.tr('wx_try_again'),
            onPressed: onRetry,
            icon: const Icon(Icons.refresh, color: C.g700),
          ),
          IconButton(
            tooltip: context.tr('wx_change_city'),
            onPressed: onCity,
            icon: const Icon(Icons.edit_location_alt_outlined, color: C.muted),
          ),
        ]),
      );
}

/// The week's forecast, and what it means for the next match.
Future<void> showForecastSheet(BuildContext context, Weather w, {DateTime? now, VoidCallback? onCity}) =>
    showAppSheet(context, ForecastSheet(weather: w, now: now, onCity: onCity));

class ForecastSheet extends StatelessWidget {
  final Weather weather;
  final DateTime? now;
  final VoidCallback? onCity;
  const ForecastSheet({super.key, required this.weather, this.now, this.onCity});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final w = weather;
    final at = now ?? DateTime.now();
    final sky = skyOf(w.code, isDay: w.isDay, temp: w.temp);
    final hours = w.upcoming(at, count: 6, step: 2);
    final lo = w.days.isEmpty ? 0.0 : w.days.map((d) => d.min).reduce(math.min);
    final hi = w.days.isEmpty ? 1.0 : w.days.map((d) => d.max).reduce(math.max);
    final next = nextMatch(s, at);
    final matchDay = next == null
        ? null
        : w.days.where((d) => DateUtils.isSameDay(d.date, next.startsAt)).firstOrNull;
    final white = Colors.white;
    final today = w.today;
    return SingleChildScrollView(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: AlignmentDirectional.topStart,
              end: AlignmentDirectional.bottomEnd,
              colors: skyColors(sky),
            ),
          ),
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Icon(Icons.location_on, size: 15, color: white),
                    const SizedBox(width: 4),
                    Flexible(child: Text(w.place, style: T.inter(13, 600, white), overflow: TextOverflow.ellipsis)),
                    if (onCity != null)
                      InkWell(
                        onTap: () {
                          Navigator.pop(context);
                          onCity!();
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                          child: Text(context.tr('wx_change_city'),
                              style: T.inter(12, 600, white).copyWith(decoration: TextDecoration.underline, decorationColor: white)),
                        ),
                      ),
                  ]),
                  const SizedBox(height: 6),
                  Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                    Text('${_deg(w.temp)}°',
                        textDirection: TextDirection.ltr,
                        style: T.grotesk(52, 600, white).copyWith(height: 1, letterSpacing: -2)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(context.tr(conditionKey(w.code, isDay: w.isDay, temp: w.temp)), style: T.inter(15, 500, white)),
                          Text(context.tr('wx_feels', {'t': _deg(w.feelsLike)}),
                              style: T.inter(13, 500, white.withValues(alpha: .88))),
                        ]),
                      ),
                    ),
                  ]),
                ]),
              ),
              WxIcon(sky, size: 80),
            ]),
            const SizedBox(height: 12),
            _Glass(
              padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
              child: Row(children: [
                _stat(context, '${today?.rain ?? 0}%', context.tr('wx_rain_label')),
                _stat(context, '${w.wind.round()} km/h', context.tr('wx_wind')),
                if (w.visibility != null && w.visibility! < 3000)
                  _stat(context, '${(w.visibility! / 1000).toStringAsFixed(1)} km', context.tr('wx_visibility'))
                else if ((today?.uv ?? 0) >= 8)
                  _stat(context, '${today!.uv!.round()}', context.tr('wx_uv'))
                else
                  _stat(context, '${w.humidity}%', context.tr('wx_humidity')),
                if (w.isDay && today?.sunset != null)
                  _stat(context, DateFormat.jm(s.lang).format(today!.sunset!).replaceAll(RegExp(r'\s?[AP]M'), ''), context.tr('wx_sunset'))
                else if (w.days.length > 1 && w.days[1].sunrise != null)
                  _stat(context, DateFormat.jm(s.lang).format(w.days[1].sunrise!).replaceAll(RegExp(r'\s?[AP]M'), ''), context.tr('wx_sunrise')),
              ]),
            ),
            if (hours.length >= 3) ...[
              const SizedBox(height: 10),
              Row(children: [
                for (final (i, h) in hours.indexed) Expanded(child: _HourCell(h, now: i == 0, lang: s.lang)),
              ]),
            ],
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SectionLabel(context.tr('wx_next_days')),
            const SizedBox(height: 4),
            for (final (i, d) in w.days.indexed)
              _DayRow(
                d,
                label: i == 0 ? context.tr('wx_today') : DateFormat.E(s.lang).format(d.date),
                lo: lo,
                hi: hi,
                match: next != null && DateUtils.isSameDay(d.date, next.startsAt),
              ),
            if (next != null && matchDay != null) ...[
              const SizedBox(height: 12),
              _MatchAdvice(match: next, weather: w, day: matchDay),
            ],
          ]),
        ),
      ]),
    );
  }

  Widget _stat(BuildContext context, String v, String k) => Expanded(
        child: Column(children: [
          Text(v, maxLines: 1, textDirection: TextDirection.ltr, style: T.grotesk(15, 600, Colors.white)),
          const SizedBox(height: 2),
          Text(k, maxLines: 1, style: T.inter(11, 500, Colors.white.withValues(alpha: .85))),
        ]),
      );
}

class _DayRow extends StatelessWidget {
  final DayWx d;
  final String label;
  final double lo, hi;
  final bool match;
  const _DayRow(this.d, {required this.label, required this.lo, required this.hi, required this.match});
  @override
  Widget build(BuildContext context) {
    final span = math.max(1.0, hi - lo);
    final row = Row(children: [
      SizedBox(
        width: 64,
        child: Row(children: [
          Flexible(child: Text(label, maxLines: 1, style: T.inter(14, 600, match ? C.g700 : C.ink))),
          if (match) ...[const SizedBox(width: 4), const Icon(Icons.sports_cricket, size: 14, color: C.g700)],
        ]),
      ),
      WxIcon(skyOf(d.code, temp: d.max), size: 26),
      const SizedBox(width: 8),
      SizedBox(
        width: 38,
        child: Text('${d.rain}%',
            style: d.rain >= 40 ? T.inter(13, 600, C.four) : T.sub, textDirection: TextDirection.ltr),
      ),
      SizedBox(width: 30, child: Text('${_deg(d.min)}°', style: T.sub, textDirection: TextDirection.ltr)),
      Expanded(
        child: LayoutBuilder(builder: (context, c) {
          final a = (d.min - lo) / span * c.maxWidth, b = (d.max - lo) / span * c.maxWidth;
          return Container(
            height: 6,
            decoration: BoxDecoration(color: C.g100, borderRadius: BorderRadius.circular(3)),
            child: Stack(children: [
              PositionedDirectional(
                start: a,
                width: math.max(8, b - a),
                top: 0,
                bottom: 0,
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(3),
                    gradient: LinearGradient(colors: [
                      const Color(0xFF62B6EE),
                      d.max >= 35 ? const Color(0xFFE2641C) : const Color(0xFFF2B33A),
                    ]),
                  ),
                ),
              ),
            ]),
          );
        }),
      ),
      const SizedBox(width: 10),
      SizedBox(
        width: 32,
        child: Text('${_deg(d.max)}°', textAlign: TextAlign.end, style: T.num, textDirection: TextDirection.ltr),
      ),
    ]);
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 1),
      padding: EdgeInsets.symmetric(horizontal: match ? 10 : 0, vertical: 8),
      decoration: match ? BoxDecoration(color: C.g50, borderRadius: BorderRadius.circular(10)) : null,
      child: row,
    );
  }
}

class _MatchAdvice extends StatelessWidget {
  final MatchRecord match;
  final Weather weather;
  final DayWx day;
  const _MatchAdvice({required this.match, required this.weather, required this.day});
  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final h = weather.hourAt(match.startsAt);
    final lines = <String>[];
    if (h != null) {
      lines.add(context.tr('wx_match_line', {
        'c': context.tr(conditionKey(h.code, isDay: h.isDay, temp: h.temp)),
        't': _deg(h.temp),
        'r': h.rain,
      }));
    }
    if (day.rain >= 40) {
      lines.add(context.tr('wx_match_rain'));
    } else if ((h?.temp ?? day.max) >= 36) {
      lines.add(context.tr('wx_match_hot'));
    } else if (day.max - day.min >= 12 && day.max < 30) {
      lines.add(context.tr('wx_dew'));
    } else {
      lines.add(context.tr('wx_match_ok'));
    }
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: C.g50, borderRadius: BorderRadius.circular(12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(
            context.tr('wx_match_day', {
              'd': DateFormat('EEE d MMM', s.lang).format(match.startsAt),
              't': match.teamB,
            }),
            style: T.inter(15, 600, C.g700)),
        const SizedBox(height: 4),
        Text(lines.join(s.isUrdu ? '۔ ' : '. '), style: T.sub),
      ]),
    );
  }
}

/// A drawn weather icon: sun, cloud, rain, storm, moon or fog.
class WxIcon extends StatelessWidget {
  final Sky sky;
  final double size;
  final Color? tint;
  const WxIcon(this.sky, {super.key, this.size = 48, this.tint});
  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.square(size), painter: _WxPainter(sky, tint));
}

class _WxPainter extends CustomPainter {
  final Sky sky;
  final Color? tint;
  _WxPainter(this.sky, this.tint);

  static const _sun = Color(0xFFFFD84D), _ray = Color(0xFFFFE68A);

  void _sunAt(Canvas c, Offset o, double r) {
    final ray = Paint()
      ..color = _ray
      ..strokeWidth = r * .3
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < 8; i++) {
      final a = i * math.pi / 4;
      final d = Offset(math.cos(a), math.sin(a));
      c.drawLine(o + d * (r * 1.45), o + d * (r * 1.95), ray);
    }
    c.drawCircle(o, r, Paint()..color = _sun);
  }

  void _cloud(Canvas c, Rect b, Color col) {
    final p = Paint()..color = col;
    final h = b.height;
    c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(b.left, b.top + h * .45, b.width, h * .55), Radius.circular(h * .3)), p);
    c.drawCircle(Offset(b.left + b.width * .36, b.top + h * .5), h * .32, p);
    c.drawCircle(Offset(b.left + b.width * .62, b.top + h * .4), h * .4, p);
  }

  @override
  void paint(Canvas c, Size s) {
    final w = s.width;
    switch (sky) {
      case Sky.clear:
      case Sky.hot:
        _sunAt(c, Offset(w / 2, w / 2), w * .2);
      case Sky.partly:
        _sunAt(c, Offset(w * .38, w * .38), w * .16);
        _cloud(c, Rect.fromLTWH(w * .3, w * .42, w * .66, w * .44), tint ?? Colors.white);
      case Sky.cloudy:
        _cloud(c, Rect.fromLTWH(w * .1, w * .18, w * .55, w * .36), (tint ?? Colors.white).withValues(alpha: .75));
        _cloud(c, Rect.fromLTWH(w * .26, w * .34, w * .7, w * .46), tint ?? Colors.white);
      case Sky.fog:
        _cloud(c, Rect.fromLTWH(w * .16, w * .16, w * .7, w * .44), tint ?? Colors.white);
        final p = Paint()
          ..color = (tint ?? Colors.white).withValues(alpha: .85)
          ..strokeWidth = w * .06
          ..strokeCap = StrokeCap.round;
        c.drawLine(Offset(w * .12, w * .72), Offset(w * .74, w * .72), p);
        c.drawLine(Offset(w * .28, w * .86), Offset(w * .9, w * .86), p);
      case Sky.rain:
      case Sky.storm:
        _cloud(c, Rect.fromLTWH(w * .14, w * .14, w * .74, w * .46), tint ?? const Color(0xFFE6EDF3));
        if (sky == Sky.storm) {
          final bolt = Path()
            ..moveTo(w * .52, w * .58)
            ..lineTo(w * .4, w * .78)
            ..lineTo(w * .5, w * .78)
            ..lineTo(w * .44, w * .96)
            ..lineTo(w * .64, w * .72)
            ..lineTo(w * .54, w * .72)
            ..lineTo(w * .62, w * .58)
            ..close();
          c.drawPath(bolt, Paint()..color = const Color(0xFFFFD84D));
        } else {
          final p = Paint()
            ..color = const Color(0xFF9FD3FF)
            ..strokeWidth = w * .055
            ..strokeCap = StrokeCap.round;
          for (final x in [.34, .52, .7]) {
            c.drawLine(Offset(w * x, w * .7), Offset(w * (x - .05), w * .86), p);
          }
        }
      case Sky.night:
        final moon = Path()
          ..addOval(Rect.fromCircle(center: Offset(w * .48, w * .52), radius: w * .3));
        final bite = Path()
          ..addOval(Rect.fromCircle(center: Offset(w * .64, w * .4), radius: w * .26));
        c.drawPath(Path.combine(PathOperation.difference, moon, bite), Paint()..color = const Color(0xFFF5E9B8));
        final st = Paint()..color = Colors.white;
        c.drawCircle(Offset(w * .2, w * .18), w * .025, st);
        c.drawCircle(Offset(w * .86, w * .22), w * .02, st);
        c.drawCircle(Offset(w * .82, w * .8), w * .02, st);
    }
  }

  @override
  bool shouldRepaint(_WxPainter o) => o.sky != sky || o.tint != tint;
}

// ------------------------------------------------------------- next match

/// The next match or practice that hasn't started long ago.
MatchRecord? nextMatch(AppState s, DateTime now) {
  final l = s.data.matches
      .where((m) =>
          m.status == MatchStatus.upcoming &&
          m.details['no_date'] != '1' &&
          m.startsAt.isAfter(now.subtract(const Duration(hours: 6))))
      .toList()
    ..sort((a, b) => a.startsAt.compareTo(b.startsAt));
  return l.firstOrNull;
}

/// Next match with a countdown, the forecast for its start and "I'm in".
class NextMatchCard extends StatelessWidget {
  final MatchRecord match;
  final DateTime? now;
  const NextMatchCard({super.key, required this.match, this.now});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final at = now ?? DateTime.now();
    final yes = match.availability.values.where((v) => v == 'yes').length;
    final active = s.data.members.where((m) => m.active).length;
    final me = s.data.members.isEmpty ? null : s.data.members.first;
    final mine = me == null ? null : match.availability[me.id];
    final d = DateFormat('EEE d MMM', s.lang).format(match.startsAt);
    final t = clockText(s.lang, match.startsAt);
    final left = match.startsAt.difference(at);
    final kind = match.kind == 'practice' ? context.tr('practice') : match.format;
    final where = match.ground.isEmpty ? '' : ' · ${match.ground.replaceAll(RegExp(r'\s+ground$', caseSensitive: false), '')}';
    return AppCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => AvailabilityScreen(matchId: match.id))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: SectionLabel(context.tr('next_match'))),
          Text(d, style: T.inter(13, 600, C.g700)),
        ]),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(
                  match.teamA.isNotEmpty && match.teamB.isNotEmpty && s.ownTeam != null && match.teamA != s.ownTeam!.name
                      ? '${match.teamA} ${context.tr('vs')} ${match.teamB}'
                      : '${context.tr('vs')} ${match.teamB.isEmpty ? context.tr('tbd') : match.teamB}',
                  style: T.inter(17, 600, C.ink),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis),
              Text('$kind · $t$where', style: T.sub, maxLines: 2, overflow: TextOverflow.ellipsis),
            ]),
          ),
          const SizedBox(width: 8),
          _Countdown(left),
        ]),
        ListenableBuilder(
          listenable: WeatherStore.instance,
          builder: (context, _) {
            final w = WeatherStore.instance.weather;
            final h = w?.hourAt(match.startsAt);
            if (w == null || h == null) return const SizedBox();
            final sky = skyOf(h.code, isDay: h.isDay, temp: h.temp);
            return Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Material(
                color: C.g50,
                borderRadius: BorderRadius.circular(10),
                child: InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => showForecastSheet(context, w, now: now),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    child: Row(children: [
                      WxIcon(sky, size: 28, tint: sky == Sky.cloudy || sky == Sky.fog ? const Color(0xFFB9C6C0) : null),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          context.tr('wx_match_line', {
                            'c': context.tr(conditionKey(h.code, isDay: h.isDay, temp: h.temp)),
                            't': _deg(h.temp),
                            'r': h.rain,
                          }),
                          style: T.inter(13, 500, C.ink),
                        ),
                      ),
                    ]),
                  ),
                ),
              ),
            );
          },
        ),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
            child: Text.rich(TextSpan(children: [
              TextSpan(text: '$yes ${context.tr('of')} $active ', style: T.inter(13, 700, C.ink)),
              TextSpan(text: context.tr('coming'), style: T.sub),
            ])),
          ),
          AppChip(
            label: context.tr('im_in'),
            selected: mine == 'yes',
            onTap: me == null
                ? null
                : () {
                    match.availability[me.id] = mine == 'yes' ? 'no' : 'yes';
                    s.saveMatch(match);
                  },
          ),
        ]),
      ]),
    );
  }
}

class _Countdown extends StatelessWidget {
  final Duration left;
  const _Countdown(this.left);
  @override
  Widget build(BuildContext context) {
    if (left.inMinutes <= 0) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(color: C.g700, borderRadius: BorderRadius.circular(8)),
        child: Text(context.tr('starting_soon'), style: T.inter(13, 700, Colors.white)),
      );
    }
    final parts = left.inDays > 0
        ? [(left.inDays, 'days'), (left.inHours % 24, 'hrs')]
        : [(left.inHours, 'hrs'), (left.inMinutes % 60, 'mins')];
    return Row(mainAxisSize: MainAxisSize.min, children: [
      for (final (i, (n, k)) in parts.indexed) ...[
        if (i > 0) const SizedBox(width: 6),
        Container(
          constraints: const BoxConstraints(minWidth: 46),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
          decoration: BoxDecoration(color: C.g700, borderRadius: BorderRadius.circular(8)),
          child: Column(children: [
            Text('$n', style: T.grotesk(18, 700, Colors.white).copyWith(height: 1.1)),
            Text(context.tr(k), style: T.inter(10, 500, Colors.white.withValues(alpha: .8))),
          ]),
        ),
      ],
    ]);
  }
}

// ------------------------------------------------------------- club form

/// Last five results of the club's own team, with a win streak.
class ClubFormCard extends StatelessWidget {
  const ClubFormCard({super.key});
  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final own = s.ownTeam;
    if (own == null) return const SizedBox();
    final ts = teamStats(s.data.matches, own.id, own.name);
    final form = ts.form; // newest first
    if (form.isEmpty) return const SizedBox();
    final last5 = form.take(5).toList().reversed.toList();
    var streak = 0;
    for (final r in form) {
      if (r != 'W') break;
      streak++;
    }
    final ten = form.take(10);
    final w = ten.where((r) => r == 'W').length, l = ten.where((r) => r == 'L').length;
    final games = [...ts.games]..sort((a, b) => b.$1.startsAt.compareTo(a.$1.startsAt));
    final lastM = games.first.$1;
    final lastResult = lastM.result.isNotEmpty ? lastM.result : lastM.computeResult();
    final opp = games.first.$2 == 'A' ? lastM.teamB : lastM.teamA;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: AppCard(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        onTap: () async {
          if (!await requirePro(context, 'player_stats') || !context.mounted) return;
          Navigator.push(context, MaterialPageRoute(builder: (_) => TeamStatsScreen(teamId: own.id)));
        },
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: SectionLabel(context.tr('club_form'))),
            if (streak >= 2) ...[
              const Icon(Icons.local_fire_department, size: 16, color: Color(0xFFE2641C)),
              const SizedBox(width: 2),
              Text(context.tr('wins_row', {'n': streak}), style: T.inter(12, 600, const Color(0xFFE2641C))),
            ],
          ]),
          const SizedBox(height: 10),
          Row(children: [
            for (final (i, r) in last5.indexed) ...[
              if (i > 0) const SizedBox(width: 6),
              _FormChip(r, latest: i == last5.length - 1),
            ],
            const Spacer(),
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text('$w–$l', textDirection: TextDirection.ltr, style: T.grotesk(20, 700, C.ink)),
              Text(context.tr('last_n', {'n': ten.length}), style: T.sub),
            ]),
          ]),
          if (lastResult.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text.rich(
              TextSpan(children: [
                TextSpan(text: context.tr('last_result'), style: T.sub),
                TextSpan(text: lastResult, style: T.inter(13, 600, C.ink)),
                TextSpan(text: ' · ${context.tr('vs')} $opp', style: T.sub),
              ]),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ]),
      ),
    );
  }
}

class _FormChip extends StatelessWidget {
  final String r;
  final bool latest;
  const _FormChip(this.r, {this.latest = false});
  @override
  Widget build(BuildContext context) {
    final bg = switch (r) { 'W' => C.success, 'L' => C.danger, _ => const Color(0xFF8A96A0) };
    final key = switch (r) { 'W' => 'form_w', 'L' => 'form_l', _ => 'form_t' };
    final chip = Container(
      width: 30,
      height: 30,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(8)),
      child: Text(context.tr(key), style: T.grotesk(13, 700, Colors.white).copyWith(height: 1.2)),
    );
    if (!latest) return chip;
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(border: Border.all(color: bg, width: 2), borderRadius: BorderRadius.circular(10)),
      child: chip,
    );
  }
}

// ------------------------------------------------------------ stars

/// Top run scorer and wicket taker of the month (or the year early on).
class StarsCard extends StatelessWidget {
  final DateTime? now;
  const StarsCard({super.key, this.now});
  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final at = now ?? DateTime.now();
    final own = s.ownTeam;
    final mine = own == null ? null : s.squadOf(own.id, includeInactive: true).map((p) => p.id).toSet();
    Map<String, PlayerStats> forRange(bool Function(MatchRecord m) keep) =>
        playerStats(s.data.matches.where(keep), resolve: s.resolve);
    var title = context.tr('stars_of', {'m': DateFormat.MMMM(s.lang).format(at)});
    var st = forRange((m) => m.startsAt.year == at.year && m.startsAt.month == at.month);
    var bat = leaderboard(st, Board.runs, only: mine).firstOrNull;
    var ball = leaderboard(st, Board.wickets, only: mine).where((p) => p.wickets > 0).firstOrNull;
    if (bat == null && ball == null) {
      title = context.tr('stars_of', {'m': '${at.year}'});
      st = forRange((m) => m.startsAt.year == at.year);
      bat = leaderboard(st, Board.runs, only: mine).firstOrNull;
      ball = leaderboard(st, Board.wickets, only: mine).where((p) => p.wickets > 0).firstOrNull;
    }
    if (bat == null && ball == null) return const SizedBox();
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: AppCard(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: SectionLabel(title)),
            InkWell(
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const LeaderboardsScreen())),
              child: Text('${context.tr('all_stats')} ›', style: T.inter(13, 600, C.g700)),
            ),
          ]),
          const SizedBox(height: 10),
          IntrinsicHeight(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Expanded(
                child: bat == null
                    ? const SizedBox()
                    : _Star(
                        id: bat.playerId,
                        role: context.tr('top_bat'),
                        big: '${bat.runs}',
                        unit: context.tr('runs_u'),
                        line: context.tr('sr_line', {'sr': bat.strikeRate.round(), 'hs': bat.best}),
                        color: C.g700,
                      ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: ball == null
                    ? const SizedBox()
                    : _Star(
                        id: ball.playerId,
                        role: context.tr('top_ball'),
                        big: '${ball.wickets}',
                        unit: context.tr('wkts_u'),
                        line: context.tr('econ_line', {'e': fmt1(ball.economy), 'b': ball.bestBowling}),
                        color: C.four,
                      ),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _Star extends StatelessWidget {
  final String id, role, big, unit, line;
  final Color color;
  const _Star({required this.id, required this.role, required this.big, required this.unit, required this.line, required this.color});
  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final name = s.playerName(id);
    return Material(
      color: C.g50,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => PlayerProfileScreen(playerId: id))),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Avatar(initialsOf(name), bg: color, fg: Colors.white, size: 32),
              const SizedBox(width: 8),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: T.inter(14, 600, C.ink)),
                  Text(role, maxLines: 1, overflow: TextOverflow.ellipsis, style: T.inter(12, 400, C.muted)),
                ]),
              ),
            ]),
            const SizedBox(height: 8),
            Text.rich(TextSpan(children: [
              TextSpan(text: big, style: T.grotesk(24, 700, C.ink)),
              TextSpan(text: ' $unit', style: T.sub),
            ])),
            Text(line, maxLines: 1, overflow: TextOverflow.ellipsis, style: T.inter(12, 400, C.muted)),
          ]),
        ),
      ),
    );
  }
}

// ------------------------------------------------------------ milestone

class Milestone {
  final String playerId;
  final String kind; // runs | wickets | matches
  final int have, target;
  Milestone(this.playerId, this.kind, this.have, this.target);
  int get gap => target - have;
}

const _runMarks = [100, 250, 500, 750, 1000, 1500, 2000, 2500, 3000, 4000, 5000, 7500, 10000];
const _wktMarks = [10, 25, 50, 75, 100, 150, 200, 300];
const _matchMarks = [10, 25, 50, 75, 100, 150, 200];

/// The club player closest to a round number of runs, wickets or matches.
Milestone? nearestMilestone(AppState s) {
  final own = s.ownTeam;
  final mine = own == null ? null : s.squadOf(own.id).map((p) => p.id).toSet();
  Milestone? best;
  double bestScore = double.infinity;
  for (final p in s.stats().values) {
    if (mine != null && !mine.contains(p.playerId)) continue;
    void consider(String kind, int have, List<int> marks, bool Function(int gap, int target) close) {
      final t = marks.where((m) => m > have).firstOrNull;
      if (t == null) return;
      final g = t - have;
      if (!close(g, t)) return;
      final score = g / t;
      if (score < bestScore) {
        bestScore = score;
        best = Milestone(p.playerId, kind, have, t);
      }
    }

    consider('runs', p.runs, _runMarks, (g, t) => g <= math.max(30, t * .08));
    consider('wickets', p.wickets, _wktMarks, (g, t) => g <= 3);
    consider('matches', p.matches, _matchMarks, (g, t) => g == 1);
  }
  return best;
}

class MilestoneCard extends StatelessWidget {
  final DateTime? now;
  const MilestoneCard({super.key, this.now});
  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final m = nearestMilestone(s);
    if (m == null) return const SizedBox();
    final name = s.playerName(m.playerId).split(' ').first;
    final fmt = NumberFormat.decimalPattern('en');
    final title = switch (m.kind) {
      'runs' => context.tr('ms_runs', {'p': name, 'n': m.gap, 'm': fmt.format(m.target)}),
      'wickets' => m.gap == 1
          ? context.tr('ms_wkt1', {'p': name, 'm': m.target})
          : context.tr('ms_wkts', {'p': name, 'n': m.gap, 'm': m.target}),
      _ => context.tr('ms_matches', {'p': name, 'm': m.target}),
    };
    final next = nextMatch(s, now ?? DateTime.now());
    final sub = next == null || next.kind == 'practice'
        ? context.tr('ms_keep')
        : context.tr('ms_next', {'d': DateFormat.EEEE(s.lang).format(next.startsAt), 't': next.teamB});
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(R.card),
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => PlayerProfileScreen(playerId: m.playerId))),
          child: Ink(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(R.card),
              border: Border.all(color: C.dueCardLine),
              gradient: const LinearGradient(colors: [C.dueCardBg, C.dueBg]),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                const Icon(Icons.star_rounded, color: C.gold, size: 34),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(title, style: T.title),
                    Text(sub, style: T.sub),
                  ]),
                ),
              ]),
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: LinearProgressIndicator(
                  value: m.have / m.target,
                  minHeight: 6,
                  backgroundColor: const Color(0xFFF6E3B5),
                  color: const Color(0xFFE0A21B),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

// ------------------------------------------------------------ streak

/// Weeks in a row (up to this week or last) with at least one game.
(int weeks, int games, int? avgPlayers) playingStreak(AppState s, DateTime now) {
  DateTime weekOf(DateTime d) {
    final day = DateTime(d.year, d.month, d.day);
    return day.subtract(Duration(days: day.weekday - 1));
  }

  final played = s.data.matches
      .where((m) => m.startsAt.isBefore(now) && (m.status == MatchStatus.completed || m.status == MatchStatus.live))
      .toList();
  final weeks = {for (final m in played) weekOf(m.startsAt)};
  var w = weekOf(now);
  if (!weeks.contains(w)) w = w.subtract(const Duration(days: 7));
  var n = 0;
  final inStreak = <MatchRecord>[];
  while (weeks.contains(w)) {
    n++;
    inStreak.addAll(played.where((m) => weekOf(m.startsAt) == w));
    w = DateTime(w.year, w.month, w.day - 7);
  }
  final counts = [
    for (final m in inStreak)
      if (m.availability.isNotEmpty) m.availability.values.where((v) => v == 'yes').length,
  ].where((c) => c > 0).toList();
  final avg = counts.isEmpty ? null : (counts.reduce((a, b) => a + b) / counts.length).round();
  return (n, inStreak.length, avg);
}

class StreakCard extends StatelessWidget {
  final DateTime? now;
  const StreakCard({super.key, this.now});
  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final (weeks, games, avg) = playingStreak(s, now ?? DateTime.now());
    if (weeks < 2) return const SizedBox();
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: AppCard(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Row(children: [
          const IconCircle(Icons.local_fire_department_outlined, bg: Color(0xFFFDE8D9), fg: Color(0xFFE2641C)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(context.tr('streak_title', {'n': weeks}), style: T.title),
              Text(
                  avg == null
                      ? context.tr('streak_sub', {'g': games})
                      : context.tr('streak_sub_avg', {'g': games, 'a': avg}),
                  style: T.sub),
            ]),
          ),
        ]),
      ),
    );
  }
}
