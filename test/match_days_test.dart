import 'package:cricket_club/data/seed.dart';
import 'package:cricket_club/models/models.dart';
import 'package:cricket_club/tournament/bracket.dart';
import 'package:cricket_club/tournament/schedule.dart';
import 'package:flutter_test/flutter_test.dart';

/// 2026-12-14 is a Monday.
final monday = DateTime(2026, 12, 14);

Tournament plan(
  String format,
  int teams, {
  required MatchSchedule days,
  List<String> grounds = const [],
  int groups = 1,
  int qualify = 0,
}) {
  final t = Tournament(
    id: newId(),
    name: 'Cup',
    format: format,
    startsOn: monday,
    groupCount: groups,
    qualify: qualify,
    schedule: days,
    teams: [
      for (var i = 0; i < teams; i++)
        TournamentTeam(id: 'T$i', name: 'Team $i', group: String.fromCharCode(65 + i % groups)),
    ],
  );
  generateFixtures(t, monday, grounds, newId: newId);
  return t;
}

DateTime day(DateTime d) => DateTime(d.year, d.month, d.day);
int mins(DateTime d) => d.hour * 60 + d.minute;

Map<DateTime, List<Fixture>> byDay(Tournament t) {
  final out = <DateTime, List<Fixture>>{};
  for (final f in t.fixtures) {
    (out[day(f.startsAt)] ??= []).add(f);
  }
  return out;
}

void main() {
  group('default times', () {
    test('one match at 2 PM, two at 10 AM and 2 PM, and so on', () {
      expect(MatchSchedule.defaultTimes(1), [14 * 60]);
      expect(MatchSchedule.defaultTimes(2), [10 * 60, 14 * 60]);
      expect(MatchSchedule.defaultTimes(3), [9 * 60, 12 * 60 + 30, 16 * 60]);
      for (var n = 1; n <= MatchSchedule.most; n++) {
        final ts = MatchSchedule.defaultTimes(n);
        expect(ts, hasLength(n));
        expect([...ts]..sort(), ts, reason: 'earliest first');
        expect(ts.last, lessThan(21 * 60), reason: 'last match starts by 9 PM');
      }
    });

    test('saves as HH:mm and reads back; junk reads as none', () {
      final s = MatchSchedule([600, 870], rest: {5});
      expect(s.toJson(), {
        'times': ['10:00', '14:30'],
        'rest': [5],
      });
      expect(MatchSchedule.fromJson(s.toJson()), s);
      expect(MatchSchedule.fromJson(null), isNull);
      expect(MatchSchedule.fromJson({'times': []}), isNull);
      expect(
        MatchSchedule.fromJson({
          'times': ['25:00', '9:15'],
        })!.times,
        [9 * 60 + 15],
      );
      final t = Tournament(id: 'x', name: 'C', startsOn: monday, schedule: s);
      expect(Tournament.fromJson(t.toJson()).schedule, s);
      expect(Tournament.fromJson({...t.toJson(), 'schedule': null}).schedule, isNull);
    });
  });

  group('planning', () {
    test('a league fills each day with the chosen times, day after day', () {
      // 6 teams: 15 matches, 3 a day -> 5 days.
      final t = plan('league', 6, days: MatchSchedule.standard(3));
      expect(t.fixtures, hasLength(15));
      final days = byDay(t);
      expect(days.keys.toList()..sort(), [for (var i = 0; i < 5; i++) DateTime(2026, 12, 14 + i)]);
      for (final fs in days.values) {
        expect(fs.map((f) => mins(f.startsAt)).toList()..sort(), MatchSchedule.defaultTimes(3));
      }
    });

    test('one match a day at the one time', () {
      final t = plan('league', 4, days: MatchSchedule([15 * 60 + 30]));
      expect(byDay(t).length, 6);
      expect(t.fixtures.every((f) => f.startsAt.hour == 15 && f.startsAt.minute == 30), isTrue);
    });

    test('days off are skipped', () {
      // Friday 18 Dec and Saturday 19 Dec off.
      final t = plan('league', 6, days: MatchSchedule.standard(2, rest: {5, 6}));
      final days = byDay(t).keys.toList()..sort();
      expect(days.any((d) => d.weekday == 5 || d.weekday == 6), isFalse);
      expect(days.first, monday);
      expect(days.length, 8); // 15 matches, 2 a day
    });

    test('each time runs on every ground', () {
      final t = plan('league', 8, days: MatchSchedule.standard(2), grounds: ['North', 'South']);
      // 28 matches, 4 a day.
      expect(byDay(t).length, 7);
      final slots = {for (final f in t.fixtures) '${f.startsAt}|${f.ground}'};
      expect(slots.length, t.fixtures.length, reason: 'no two matches share a ground and time');
    });

    test('with teams enough, nobody plays twice in a day', () {
      final t = plan('league', 8, days: MatchSchedule.standard(2));
      for (final fs in byDay(t).values) {
        final ids = [
          for (final f in fs) ...[f.teamA, f.teamB],
        ];
        expect(ids.toSet().length, ids.length);
      }
    });

    test('knockouts come the day after the matches they wait for', () {
      final t = plan('groups_knockout', 8, groups: 2, qualify: 2, days: MatchSchedule.standard(4), grounds: ['G1']);
      final lastGroup = t.fixtures
          .where((f) => f.stage == 'group')
          .map((f) => day(f.startsAt))
          .reduce((a, b) => a.isAfter(b) ? a : b);
      final semis = t.fixtures.where((f) => f.stage == 'semi').toList();
      final fin = t.fixtures.singleWhere((f) => f.stage == 'final');
      expect(semis, hasLength(2));
      for (final sf in semis) {
        expect(day(sf.startsAt).isAfter(lastGroup), isTrue);
      }
      expect(day(fin.startsAt).isAfter(day(semis.first.startsAt)), isTrue);
      // Both semis share a day: the slots are there.
      expect(day(semis[0].startsAt), day(semis[1].startsAt));
    });

    test('a knockout bracket plays round after round, even with many slots', () {
      final t = plan('knockout', 8, days: MatchSchedule.standard(6));
      DateTime first(String stage) =>
          t.fixtures.where((f) => f.stage == stage).map((f) => day(f.startsAt)).reduce((a, b) => a.isBefore(b) ? a : b);
      DateTime last(String stage) =>
          t.fixtures.where((f) => f.stage == stage).map((f) => day(f.startsAt)).reduce((a, b) => a.isAfter(b) ? a : b);
      expect(first('semi').isAfter(last('quarter')), isTrue);
      expect(first('final').isAfter(last('semi')), isTrue);
    });

    test('IPL playoffs and double knockouts keep their order', () {
      final ipl = plan('ipl', 6, days: MatchSchedule.standard(2));
      Fixture r(String n) => ipl.fixtures.singleWhere((f) => f.round == n);
      expect(day(r('Qualifier 2').startsAt).isAfter(day(r('Eliminator').startsAt)), isTrue);
      expect(day(r('Qualifier 2').startsAt).isAfter(day(r('Qualifier 1').startsAt)), isTrue);
      expect(day(r('Final').startsAt).isAfter(day(r('Qualifier 2').startsAt)), isTrue);

      final dk = plan('double_knockout', 8, days: MatchSchedule.standard(4));
      for (final f in dk.fixtures) {
        for (final src in [f.srcA, f.srcB]) {
          if (!src.startsWith('W:') && !src.startsWith('L:')) continue;
          final o = dk.fixtures.singleWhere((x) => x.id == src.substring(2));
          expect(day(f.startsAt).isAfter(day(o.startsAt)), isTrue, reason: '${f.round} after ${o.round}');
        }
      }
    });

    test('no schedule keeps the old times', () {
      final t = Tournament(
        id: 'x',
        name: 'C',
        format: 'league',
        startsOn: monday,
        groupCount: 1,
        qualify: 0,
        teams: [for (var i = 0; i < 4; i++) TournamentTeam(id: 'T$i', name: 'T$i')],
      );
      generateFixtures(t, monday, const [], newId: newId);
      expect({for (final f in t.fixtures) mins(f.startsAt)}, {9 * 60, 13 * 60 + 30});
    });
  });

  group('re-planning and swapping', () {
    test('re-plan moves only matches not played, from the day given', () {
      final t = plan('league', 6, days: MatchSchedule.standard(2));
      final played = t.fixtures.first
        ..status = 'done'
        ..winner = t.fixtures.first.teamA;
      final playedAt = played.startsAt;
      final postponed = t.fixtures[1]..noDate = true;
      final from = DateTime(2027, 1, 4);
      final moved = planMatchDays(t, MatchSchedule.standard(1, rest: {7}), from: from);
      expect(moved, 13);
      expect(played.startsAt, playedAt);
      expect(postponed.noDate, isTrue);
      final rest = t.fixtures.where((f) => f != played && f != postponed).toList();
      expect(rest.every((f) => !f.startsAt.isBefore(from) && f.startsAt.hour == 14 && f.startsAt.weekday != 7), isTrue);
      expect(byDay(Tournament(id: 'y', name: 'y', startsOn: from, fixtures: rest)).length, 13);
    });

    test('re-plan does not double-book a slot a played match holds', () {
      final t = plan('league', 4, days: MatchSchedule.standard(1));
      final kept = t.fixtures.last
        ..status = 'done'
        ..startsAt = DateTime(2026, 12, 14, 14);
      planMatchDays(t, MatchSchedule.standard(1), from: monday);
      final at = t.fixtures.where((f) => f != kept).map((f) => f.startsAt);
      expect(at.contains(kept.startsAt), isFalse);
    });

    test('swapping trades date, time and ground; again puts them back', () {
      final t = plan('league', 4, days: MatchSchedule.standard(2), grounds: ['North', 'South']);
      final a = t.fixtures.first, b = t.fixtures.last;
      final aAt = a.startsAt, aG = a.ground, bAt = b.startsAt, bG = b.ground;
      swapSlots(a, b);
      expect((a.startsAt, a.ground, b.startsAt, b.ground), (bAt, bG, aAt, aG));
      swapSlots(a, b);
      expect((a.startsAt, a.ground), (aAt, aG));
    });

    test('a match swaps with matches not played, by date', () {
      final t = plan('league', 4, days: MatchSchedule.standard(2));
      t.fixtures[2].status = 'done';
      t.fixtures[3].status = 'live';
      final c = swapCandidates(t, t.fixtures.first);
      expect(c.map((f) => f.id), isNot(contains(t.fixtures.first.id)));
      expect(c, hasLength(3));
      for (var i = 1; i < c.length; i++) {
        expect(c[i].startsAt.isBefore(c[i - 1].startsAt), isFalse);
      }
    });
  });
}
