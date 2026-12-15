import '../models/models.dart';
import 'bracket.dart' show isTableMatch;

/// Match days for a tournament: how many matches a day, the start time of
/// each, and the days of the week with no cricket (Friday, say).
///
/// Every time runs on every ground, so 2 times and 2 grounds make 4
/// matches a day.
class MatchSchedule {
  /// Start times, minutes after midnight, earliest first. Its length is the
  /// number of matches a day.
  final List<int> times;

  /// Days with no matches ([DateTime.monday] .. [DateTime.sunday]).
  final Set<int> rest;

  MatchSchedule(List<int> times, {Set<int> rest = const {}})
    : times = (times.isEmpty ? defaultTimes(2) : [...times])..sort(),
      rest = rest.length >= 7 ? <int>{} : {...rest};

  /// [n] matches a day at the usual times.
  factory MatchSchedule.standard(int n, {Set<int> rest = const {}}) => MatchSchedule(defaultTimes(n), rest: rest);

  static const most = 8;

  int get perDay => times.length;

  /// The same days off with [n] matches a day at the usual times for [n].
  MatchSchedule withPerDay(int n) => MatchSchedule(defaultTimes(n), rest: rest);

  /// Slot [i] starts at [minutes] instead.
  MatchSchedule withTime(int i, int minutes) => MatchSchedule([...times]..[i] = minutes, rest: rest);

  MatchSchedule withRest(Set<int> days) => MatchSchedule(times, rest: days);

  bool isRestDay(DateTime d) => rest.contains(d.weekday);

  /// Sensible starts for [n] matches a day: one at 2 PM; 10 AM and 2 PM;
  /// then earlier and later as the day fills, about 3 hours apart for a
  /// T20 and closer for more (shorter) matches.
  static List<int> defaultTimes(int n) {
    const h = 60;
    switch (n.clamp(1, most)) {
      case 1:
        return const [14 * h];
      case 2:
        return const [10 * h, 14 * h];
      case 3:
        return const [9 * h, 12 * h + 30, 16 * h];
      case 4:
        return const [8 * h, 11 * h, 14 * h, 17 * h];
      case 5:
        return const [8 * h, 11 * h, 14 * h, 17 * h, 20 * h];
      default:
        // 7 AM to about 7:30 PM, in steps of a quarter hour.
        final k = n.clamp(1, most);
        final step = ((13 * h) / (k - 1) / 15).round() * 15;
        return [for (var i = 0; i < k; i++) 7 * h + i * step];
    }
  }

  /// "10:00", "14:00": what the server keeps.
  static String hhmm(int m) => '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';

  static int? _minutes(Object? s) {
    final p = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch('$s');
    if (p == null) return null;
    final hh = int.parse(p[1]!), mm = int.parse(p[2]!);
    return hh < 24 && mm < 60 ? hh * 60 + mm : null;
  }

  Map<String, dynamic> toJson() => {
    'times': [for (final t in times) hhmm(t)],
    'rest': [...(rest.toList()..sort())],
  };

  /// Null for anything that isn't a schedule (older tournaments have none).
  static MatchSchedule? fromJson(Object? j) {
    if (j is! Map) return null;
    final ts = [for (final x in (j['times'] as List? ?? const [])) ?_minutes(x)];
    if (ts.isEmpty) return null;
    final rest = {
      for (final x in (j['rest'] as List? ?? const []))
        if (x is num && x >= 1 && x <= 7) x.toInt(),
    };
    return MatchSchedule(ts.take(most).toList(), rest: rest);
  }

  @override
  bool operator ==(Object other) =>
      other is MatchSchedule &&
      other.times.join(',') == times.join(',') &&
      other.rest.length == rest.length &&
      other.rest.containsAll(rest);

  @override
  int get hashCode => Object.hash(times.join(','), (rest.toList()..sort()).join(','));
}

/// True for a match whose time is settled: played, being played, set up
/// as a match already, or with no date yet. Re-planning leaves these alone.
bool fixedInPlace(Fixture f) => f.status != 'scheduled' || f.matchId != null || f.noDate;

/// The grounds the matches of [t] use, in the order they first appear.
List<String> groundsOf(Tournament t) {
  final out = <String>[];
  final sorted = [...t.fixtures]..sort((a, b) => a.startsAt.compareTo(b.startsAt));
  for (final f in sorted) {
    if (f.ground.isNotEmpty && !out.contains(f.ground)) out.add(f.ground);
  }
  return out;
}

DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

/// Puts the matches of [t] into the schedule's slots, day by day from
/// [from], skipping days off. Returns how many matches moved.
///
/// - Matches keep their order (round one before round two), and a match
///   that waits for others (a semi-final, the final, a knockout slot for a
///   group's top team) goes on a day after the matches it waits for.
/// - With enough teams to fill a day without anyone playing twice, no team
///   plays twice in a day; otherwise every slot is used.
/// - Matches already played, being played, set up or with no date keep
///   their time and their slot. With [only] set, only those matches move.
/// - [grounds] (or the grounds the matches already use) share each time:
///   one match per ground per time.
int planMatchDays(Tournament t, MatchSchedule sch, {required DateTime from, List<String>? grounds, Set<String>? only}) {
  final gs = grounds == null || grounds.isEmpty ? groundsOf(t) : grounds;
  final g = gs.isEmpty ? 1 : gs.length;
  final start = _day(from);
  bool moves(Fixture f) => !fixedInPlace(f) && (only == null || only.contains(f.id));

  final order = <Fixture>[...t.fixtures]
    ..sort((a, b) {
      final c = a.startsAt.compareTo(b.startsAt);
      return c != 0 ? c : t.fixtures.indexOf(a).compareTo(t.fixtures.indexOf(b));
    });
  final pending = order.where(moves).toList();
  if (pending.isEmpty) return 0;

  // Slots already used by matches that stay where they are.
  final taken = <String>{};
  String key(DateTime at, String ground) => '${at.toIso8601String()}|$ground';
  final dayOf = <String, DateTime>{};
  final teamsOn = <DateTime, Set<String>>{};
  Set<String> teamsOf(Fixture f) => {
    for (final x in [f.teamA, f.teamB, f.srcA, f.srcB])
      if (x.startsWith('T:')) x.substring(2) else if (x.isNotEmpty && !x.contains(':')) x,
  };
  void place(Fixture f) {
    final d = _day(f.startsAt);
    dayOf[f.id] = d;
    taken.add(key(f.startsAt, gs.isEmpty ? '' : f.ground));
    (teamsOn[d] ??= <String>{}).addAll(teamsOf(f));
  }

  for (final f in order) {
    if (!moves(f) && !f.noDate) place(f);
  }

  // One team only once a day, when the teams are enough to fill every slot.
  final oncePerDay = t.teams.length >= 2 * sch.perDay * g;

  /// The first day [f] can be played: after every match it waits for.
  DateTime? earliest(Fixture f) {
    var d = start;
    for (final src in [f.srcA, f.srcB]) {
      if (src.startsWith('W:') || src.startsWith('L:')) {
        final id = src.substring(2);
        if (pending.any((p) => p.id == id)) {
          final on = dayOf[id];
          if (on == null) return null; // not placed yet
          final next = on.add(const Duration(days: 1));
          if (next.isAfter(d)) d = DateTime(next.year, next.month, next.day);
        } else {
          final o = t.fixtures.where((x) => x.id == id && !x.noDate).firstOrNull;
          if (o != null) {
            final next = DateTime(o.startsAt.year, o.startsAt.month, o.startsAt.day + 1);
            if (next.isAfter(d)) d = next;
          }
        }
      } else if (src.startsWith('G:')) {
        final grp = src.split(':').length == 3 ? src.split(':')[1] : '';
        for (final o in t.fixtures) {
          if (o.id == f.id || o.group != grp || !isTableMatch(o) || o.noDate) continue;
          if (pending.contains(o) && dayOf[o.id] == null) return null;
          final on = dayOf[o.id] ?? _day(o.startsAt);
          final next = DateTime(on.year, on.month, on.day + 1);
          if (next.isAfter(d)) d = next;
        }
      }
    }
    return d;
  }

  var moved = 0;
  final left = [...pending];
  while (left.isNotEmpty) {
    // The first match (in order) whose earlier matches have their days.
    var i = left.indexWhere((f) => earliest(f) != null);
    if (i < 0) i = 0; // a loop in the sources: just go in order
    final f = left.removeAt(i);
    final from0 = earliest(f) ?? start;
    final teams = teamsOf(f);
    ({DateTime at, String ground})? slot;
    for (var day = from0, n = 0; slot == null && n < 3660; n++, day = DateTime(day.year, day.month, day.day + 1)) {
      if (sch.isRestDay(day)) continue;
      if (oncePerDay && teams.isNotEmpty && (teamsOn[day]?.any(teams.contains) ?? false)) continue;
      for (final m in sch.times) {
        final at = DateTime(day.year, day.month, day.day, m ~/ 60, m % 60);
        for (var k = 0; k < g && slot == null; k++) {
          final ground = gs.isEmpty ? '' : gs[k];
          if (!taken.contains(key(at, ground))) slot = (at: at, ground: ground);
        }
        if (slot != null) break;
      }
    }
    slot ??= (at: f.startsAt, ground: f.ground);
    if (f.startsAt != slot.at || (gs.isNotEmpty && f.ground != slot.ground)) moved++;
    f.startsAt = slot.at;
    if (gs.isNotEmpty) f.ground = slot.ground;
    place(f);
  }
  return moved;
}

/// The last day with a match, or null with none dated.
DateTime? lastMatchDay(Tournament t) {
  DateTime? d;
  for (final f in t.fixtures) {
    if (f.noDate) continue;
    if (d == null || f.startsAt.isAfter(d)) d = f.startsAt;
  }
  return d == null ? null : _day(d);
}

/// Days with at least one match.
int matchDayCount(Tournament t) => {
  for (final f in t.fixtures)
    if (!f.noDate) _day(f.startsAt),
}.length;

/// Matches that can still be re-planned, and the first day among them
/// (today at the earliest).
({int count, DateTime from}) replannable(Tournament t, DateTime today) {
  final fs = t.fixtures.where((f) => !fixedInPlace(f)).toList();
  var from = _day(today);
  if (fs.isNotEmpty) {
    final first = fs.map((f) => f.startsAt).reduce((a, b) => a.isBefore(b) ? a : b);
    if (first.isAfter(from)) from = _day(first);
  }
  return (count: fs.length, from: from);
}

/// Swaps the slots (date, time, ground) of two matches.
void swapSlots(Fixture a, Fixture b) {
  final at = a.startsAt, ground = a.ground, noDate = a.noDate;
  a
    ..startsAt = b.startsAt
    ..ground = b.ground
    ..noDate = b.noDate;
  b
    ..startsAt = at
    ..ground = ground
    ..noDate = noDate;
}

/// Matches [f] can swap slots with: the others not played or being played.
List<Fixture> swapCandidates(Tournament t, Fixture f) {
  final out = t.fixtures.where((o) => o.id != f.id && o.status == 'scheduled').toList()
    ..sort((a, b) {
      if (a.noDate != b.noDate) return a.noDate ? 1 : -1;
      return a.startsAt.compareTo(b.startsAt);
    });
  return out;
}
