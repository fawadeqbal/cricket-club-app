// How wides, no balls, byes, leg byes and penalty runs are counted, checked
// against the MCC Laws and the standard (ICC) scorecard:
//
// * A no ball is a ball faced by the striker (runs hit off it are theirs) but
//   not a ball of the over and not in the bowler's overs. It costs the bowler
//   1 run plus any runs hit off it; byes or leg byes off it go to extras.
// * A wide is not a ball faced and not a ball of the over. It costs the
//   bowler 1 run plus any runs taken off it, all scored as wides.
// * Byes and leg byes are balls faced and balls of the over, but the runs are
//   neither the batter's nor the bowler's.
import 'package:cricket_club/live/overlay.dart';
import 'package:cricket_club/models/models.dart';
import 'package:cricket_club/scoring/commentary.dart';
import 'package:cricket_club/scoring/engine.dart';
import 'package:cricket_club/stats/stats.dart';
import 'package:flutter_test/flutter_test.dart';

Innings start({int overs = 2, bool freeHit = true}) {
  final i = Innings(InningsRules(overs: overs, freeHit: freeHit));
  i.add(const NewBatter('a'));
  i.add(const NewBatter('b', striker: false));
  i.add(const NewBowler('x'));
  return i;
}

CommentaryBuilder builder() => CommentaryBuilder(
      matchId: 'm1',
      lang: 'en',
      name: (id) => id,
      leftHanded: (_) => false,
      teamName: 'Lions',
    );

MatchRecord match() {
  final a = [for (var i = 0; i < 11; i++) Player('a$i', 'Lion $i')];
  final b = [for (var i = 0; i < 11; i++) Player('b$i', 'Eagle $i')];
  return MatchRecord(
    id: '1a2b3c4d-0000-0000-0000-000000000000',
    teamA: 'Lions',
    teamB: 'Eagles',
    format: 'T20',
    overs: 20,
    ground: 'Ground',
    startsAt: DateTime(2026, 12, 13, 14, 30),
    squadA: a,
    squadB: b,
    captainA: 'a0',
    keeperA: 'a2',
    captainB: 'b0',
    keeperB: 'b0',
    tossWinner: 'A',
    tossDecision: 'bat',
    battingFirst: 'A',
  );
}

void main() {
  group('no ball', () {
    test('a ball faced, but not a ball of the over or the bowler', () {
      final i = start();
      i.add(const Ball(extra: Extra.noBall));
      expect(i.batters['a']!.balls, 1, reason: 'a no ball is a ball faced');
      expect(i.legalBalls, 0, reason: 'not a ball of the over');
      expect(i.oversText, '0');
      expect(i.bowlers['x']!.legalBalls, 0);
      expect(i.bowlers['x']!.overs(6), '0');
      expect(i.bowlers['x']!.runs, 1);
      expect(i.bowlers['x']!.noBalls, 1);
      expect(i.extras.noBalls, 1);
      expect(i.score, 1);
      expect(i.thisOver, hasLength(1));
      expect(i.ballsLeft, 12, reason: 'the ball is bowled again');
    });

    test('an over with no balls still needs six legal balls', () {
      final i = start();
      i.add(const Ball(extra: Extra.noBall));
      i.add(const Ball(extra: Extra.noBall, runs: 4, boundary: true));
      for (var k = 0; k < 5; k++) {
        i.add(const Ball());
      }
      expect(i.needsBowler, isFalse, reason: 'five legal balls is not an over');
      expect(i.oversText, '0.5');
      i.add(const Ball());
      expect(i.oversText, '1');
      expect(i.needsBowler, isTrue);
      expect(i.overs.single, hasLength(8));
      expect(i.bowlers['x']!.legalBalls, 6);
      expect(i.bowlers['x']!.overs(6), '1');
      expect(i.bowlers['x']!.runs, 6);
      expect(i.bowlers['x']!.maidens, 0, reason: 'no balls cost the bowler');
      expect(i.batters['a']!.balls, 8);
    });

    test('runs hit off a no ball are the batter\'s and the bowler\'s', () {
      final i = start();
      i.add(const Ball(extra: Extra.noBall, runs: 6, boundary: true));
      final a = i.batters['a']!;
      expect(a.runs, 6);
      expect(a.sixes, 1);
      expect(a.balls, 1);
      expect(a.strikeRate, 600);
      expect(i.score, 7);
      expect(i.extras.total, 1, reason: 'only the no ball penalty is an extra');
      expect(i.bowlers['x']!.runs, 7);
      expect(i.currentPartnership!.runs, 7);
      expect(i.currentPartnership!.balls, 1);
    });

    test('byes and leg byes off a no ball are extras, not the bowler\'s', () {
      final i = start();
      i.add(const Ball(extra: Extra.noBall, runs: 1, nbRunsAs: Extra.bye));
      expect(i.batters['a']!.runs, 0);
      expect(i.batters['a']!.balls, 1);
      expect(i.extras.byes, 1);
      expect(i.extras.noBalls, 1);
      expect(i.bowlers['x']!.runs, 1);
      expect(i.striker, 'b', reason: 'one run taken: ends change');
      i.add(const Ball(extra: Extra.noBall, runs: 4, nbRunsAs: Extra.legBye, boundary: true));
      expect(i.extras.legByes, 4);
      expect(i.bowlers['x']!.runs, 2);
      expect(i.striker, 'b', reason: 'a boundary does not change ends');
      expect(i.score, 1 + 1 + 1 + 4);
    });

    test('free hit follows, and carries over a wide; only run out on it', () {
      final i = start();
      i.add(const Ball(extra: Extra.noBall));
      expect(i.freeHitNext, isTrue);
      i.add(const Ball(extra: Extra.wide));
      expect(i.freeHitNext, isTrue);
      expect(() => i.add(const Ball(wicket: Dismissal.bowled)), throwsStateError);
      expect(() => i.add(const Ball(wicket: Dismissal.caught)), throwsStateError);
      i.add(const Ball());
      expect(i.freeHitNext, isFalse);
    });

    test('no free hit when the match plays without them', () {
      final i = start(freeHit: false);
      i.add(const Ball(extra: Extra.noBall));
      expect(i.freeHitNext, isFalse);
      final l = builder().build(i, 0).last;
      expect(l.body, isNot(contains('Free hit')));
    });

    test('only run out, obstructing or hit twice off a no ball', () {
      final i = start();
      for (final d in [Dismissal.bowled, Dismissal.caught, Dismissal.lbw, Dismissal.stumped, Dismissal.hitWicket]) {
        expect(() => i.add(Ball(extra: Extra.noBall, wicket: d)), throwsStateError, reason: d.name);
      }
      i.add(const Ball(extra: Extra.noBall, runs: 1, wicket: Dismissal.runOut, outPlayer: 'b'));
      expect(i.wickets, 1);
      expect(i.bowlers['x']!.wickets, 0, reason: 'run out is not the bowler\'s');
      expect(i.batters['a']!.balls, 1);
      expect(i.batters['a']!.runs, 1);
      expect(i.legalBalls, 0);
    });
  });

  group('wide', () {
    test('not a ball faced, not a ball of the over', () {
      final i = start();
      i.add(const Ball(extra: Extra.wide));
      expect(i.batters['a']!.balls, 0);
      expect(i.legalBalls, 0);
      expect(i.bowlers['x']!.legalBalls, 0);
      expect(i.bowlers['x']!.runs, 1);
      expect(i.currentPartnership!.balls, 0);
      expect(i.currentPartnership!.runs, 1);
    });

    test('runs off a wide are all wides, against the bowler', () {
      final i = start();
      i.add(const Ball(extra: Extra.wide, runs: 1));
      expect(i.extras.wides, 2);
      expect(i.bowlers['x']!.runs, 2);
      expect(i.bowlers['x']!.wides, 2);
      expect(i.batters['a']!.runs, 0);
      expect(i.striker, 'b', reason: 'one run taken: ends change');
      i.add(const Ball(extra: Extra.wide, runs: 4, boundary: true));
      expect(i.extras.wides, 7);
      expect(i.striker, 'b');
      expect(i.batters['b']!.fours, 0);
    });

    test('stumped or hit wicket off a wide is the bowler\'s wicket', () {
      final i = start();
      expect(() => i.add(const Ball(extra: Extra.wide, wicket: Dismissal.bowled)), throwsStateError);
      expect(() => i.add(const Ball(extra: Extra.wide, wicket: Dismissal.lbw)), throwsStateError);
      expect(() => i.add(const Ball(extra: Extra.wide, wicket: Dismissal.caught)), throwsStateError);
      i.add(const Ball(extra: Extra.wide, wicket: Dismissal.stumped, fielder: 'k'));
      expect(i.bowlers['x']!.wickets, 1);
      expect(i.batters['a']!.balls, 0);
      expect(i.legalBalls, 0);
      expect(i.score, 1);
      i.add(const NewBatter('c'));
      i.add(const Ball(extra: Extra.wide, wicket: Dismissal.hitWicket));
      expect(i.bowlers['x']!.wickets, 2);
    });

    test('stumped off a wide is allowed on a free hit', () {
      final i = start();
      i.add(const Ball(extra: Extra.noBall));
      i.add(const Ball(extra: Extra.wide, wicket: Dismissal.stumped, fielder: 'k'));
      expect(i.wickets, 1);
    });
  });

  group('byes and leg byes', () {
    test('a ball faced and of the over, runs to nobody', () {
      final i = start();
      i.add(const Ball(extra: Extra.bye, runs: 4, boundary: true));
      i.add(const Ball(extra: Extra.legBye, runs: 1));
      final a = i.batters['a']!;
      expect(a.balls, 2);
      expect(a.runs, 0);
      expect(a.fours, 0, reason: 'four byes are not the batter\'s four');
      expect(i.legalBalls, 2);
      expect(i.bowlers['x']!.legalBalls, 2);
      expect(i.bowlers['x']!.runs, 0);
      expect(i.extras.byes, 4);
      expect(i.extras.legByes, 1);
      expect(i.striker, 'b');
    });

    test('a maiden can have byes and leg byes in it', () {
      final i = start();
      i.add(const Ball(extra: Extra.bye, runs: 1));
      i.add(const Ball(extra: Extra.legBye, runs: 1));
      for (var k = 0; k < 4; k++) {
        i.add(const Ball());
      }
      expect(i.bowlers['x']!.maidens, 1);
    });

    test('not a maiden with a wide or no ball in it', () {
      final i = start();
      i.add(const Ball(extra: Extra.wide));
      for (var k = 0; k < 6; k++) {
        i.add(const Ball());
      }
      expect(i.bowlers['x']!.maidens, 0);
    });
  });

  test('penalty runs are extras, not the bowler\'s, not a ball', () {
    final i = start();
    i.add(const PenaltyRuns(5));
    expect(i.score, 5);
    expect(i.extras.penalties, 5);
    expect(i.bowlers['x']!.runs, 0);
    expect(i.legalBalls, 0);
    expect(i.batters['a']!.balls, 0);
  });

  test('economy and run rate use legal balls only', () {
    final i = start();
    i.add(const Ball(extra: Extra.noBall, runs: 4, boundary: true)); // 5
    i.add(const Ball(extra: Extra.wide)); // 1
    for (var k = 0; k < 6; k++) {
      i.add(const Ball());
    }
    expect(i.bowlers['x']!.economy(6), 6.0);
    expect(i.runRate, 6.0);
  });

  test('Ball helpers: off the bat, boundary, faced', () {
    expect(const Ball(runs: 4, boundary: true).offBat, 4);
    expect(const Ball(extra: Extra.noBall, runs: 6, boundary: true).offBat, 6);
    expect(const Ball(extra: Extra.noBall, runs: 6, boundary: true).batBoundary, isTrue);
    expect(const Ball(extra: Extra.noBall, runs: 4, boundary: true, nbRunsAs: Extra.bye).offBat, 0);
    expect(const Ball(extra: Extra.bye, runs: 4, boundary: true).batBoundary, isFalse);
    expect(const Ball(extra: Extra.legBye, runs: 2).offBat, 0);
    expect(const Ball(extra: Extra.wide, runs: 4, boundary: true).offBat, 0);
    expect(const Ball(extra: Extra.noBall).faced, isTrue);
    expect(const Ball(extra: Extra.bye, runs: 1).faced, isTrue);
    expect(const Ball(extra: Extra.wide).faced, isFalse);
  });

  test('player stats count balls faced the same way as the scorecard', () {
    final m = match();
    final i = Innings(m.rulesFor(0));
    m.innings = [i.events];
    i.add(const NewBatter('a0'));
    i.add(const NewBatter('a1', striker: false));
    i.add(const NewBowler('b5'));
    i.add(const Ball(extra: Extra.noBall, runs: 4, boundary: true));
    i.add(const Ball(extra: Extra.wide));
    i.add(const Ball(extra: Extra.bye, runs: 2));
    i.add(const Ball(runs: 2));
    final lines = {for (final l in matchLines(m)) l.playerId: l};
    expect(lines['a0']!.balls, i.batters['a0']!.balls);
    expect(lines['a0']!.balls, 3);
    expect(lines['a0']!.runs, 6);
    expect(lines['b5']!.bowlBalls, 2);
    expect(lines['b5']!.bowlRuns, 5 + 1 + 2);
  });

  group('live overlay', () {
    test('a six off a no ball pops up as a six', () {
      final m = match();
      final i = Innings(m.rulesFor(0));
      m.innings = [i.events];
      i.add(const NewBatter('a0'));
      i.add(const NewBatter('a1', striker: false));
      i.add(const NewBowler('b5'));
      const b = Ball(extra: Extra.noBall, runs: 6, boundary: true);
      i.add(b);
      final p = OverlayPopup.forBall(m, i, b, 'a0');
      expect(p?.kind, PopupKind.six);
    });

    test('four byes do not pop up as a four', () {
      final m = match();
      final i = Innings(m.rulesFor(0));
      m.innings = [i.events];
      i.add(const NewBatter('a0'));
      i.add(const NewBatter('a1', striker: false));
      i.add(const NewBowler('b5'));
      const b = Ball(extra: Extra.bye, runs: 4, boundary: true);
      i.add(b);
      expect(OverlayPopup.forBall(m, i, b, 'a0'), isNull);
    });
  });

  group('commentary', () {
    test('team milestone at the end of an over reads in whole overs', () {
      final i = start(overs: 20);
      for (var k = 0; k < 5; k++) {
        i.add(const Ball(runs: 6, boundary: true));
      }
      i.add(const Ball(runs: 4, boundary: true)); // 34 after 1 over
      i.add(const NewBowler('y'));
      i.add(const Ball());
      i.add(const Ball());
      for (var k = 0; k < 4; k++) {
        i.add(const Ball(runs: 4, boundary: true));
      } // 50 up on the last ball of the 2nd over
      final ms = builder().build(i, 0).expand((l) => l.milestones).toList();
      expect(ms, contains('50 up for Lions, in 2 overs'));
    });

    test('a boundary of wides says how many', () {
      final i = start();
      i.add(const Ball(extra: Extra.wide, runs: 4, boundary: true));
      final l = builder().build(i, 0).last;
      expect(l.head, contains('5 wides'));
    });
  });
}
