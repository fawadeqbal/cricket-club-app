import 'package:cricket_club/scoring/engine.dart';
import 'package:flutter_test/flutter_test.dart';

Innings start({int overs = 2, int players = 11, int? target}) {
  final i = Innings(InningsRules(overs: overs, players: players, target: target));
  i.add(const NewBatter('a'));
  i.add(const NewBatter('b', striker: false));
  i.add(const NewBowler('x'));
  return i;
}

void main() {
  test('runs, strike rotation and over end', () {
    final i = start();
    i.add(const Ball(runs: 1)); // b on strike
    expect(i.striker, 'b');
    i.add(const Ball(runs: 4, boundary: true));
    expect(i.striker, 'b');
    for (var k = 0; k < 4; k++) {
      i.add(const Ball());
    }
    // over done, ends change
    expect(i.oversText, '1');
    expect(i.striker, 'a');
    expect(i.needsBowler, isTrue);
    expect(() => i.add(const NewBowler('x')), throwsStateError);
    i.add(const NewBowler('y'));
    expect(i.batters['b']!.fours, 1);
    expect(i.score, 5);
  });

  test('wide and no ball are not legal, free hit follows a no ball', () {
    final i = start();
    i.add(const Ball(extra: Extra.wide));
    expect(i.legalBalls, 0);
    expect(i.score, 1);
    i.add(const Ball(extra: Extra.noBall, runs: 4, boundary: true));
    expect(i.score, 6);
    expect(i.batters['a']!.runs, 4);
    expect(i.batters['a']!.balls, 1);
    expect(i.freeHitNext, isTrue);
    expect(() => i.add(const Ball(wicket: Dismissal.bowled)), throwsStateError);
    i.add(const Ball(runs: 1));
    expect(i.freeHitNext, isFalse);
    expect(i.bowlers['x']!.runs, 7);
    expect(i.extras.total, 2);
  });

  test('byes are not charged to the bowler and a maiden can include byes', () {
    final i = start();
    i.add(const Ball(extra: Extra.bye, runs: 2));
    for (var k = 0; k < 5; k++) {
      i.add(const Ball());
    }
    expect(i.bowlers['x']!.runs, 0);
    expect(i.bowlers['x']!.maidens, 1);
    expect(i.extras.byes, 2);
  });

  test('wickets, fall of wickets and bowler credit', () {
    final i = start();
    i.add(const Ball(wicket: Dismissal.caught, fielder: 'f'));
    expect(i.wickets, 1);
    expect(i.bowlers['x']!.wickets, 1);
    expect(i.needsBatter, isTrue);
    i.add(const NewBatter('c'));
    expect(i.striker, 'c');
    i.add(const Ball(runs: 1, wicket: Dismissal.runOut, outPlayer: 'b', crossed: true));
    expect(i.wickets, 2);
    expect(i.bowlers['x']!.wickets, 1);
    expect(i.fow.length, 2);
    expect(i.score, 1);
  });

  test('stumped off a wide is allowed, lbw off a wide is not', () {
    final i = start();
    expect(() => i.add(const Ball(extra: Extra.wide, wicket: Dismissal.lbw)), throwsStateError);
    i.add(const Ball(extra: Extra.wide, wicket: Dismissal.stumped, fielder: 'k'));
    expect(i.wickets, 1);
    expect(i.legalBalls, 0);
  });

  test('chase ends when the target is reached and undo works', () {
    final i = start(target: 5);
    i.add(const Ball(runs: 6, boundary: true));
    expect(i.isComplete, isTrue);
    i.undo();
    expect(i.isComplete, isFalse);
    expect(i.score, 0);
  });

  test('all out at players minus one wickets', () {
    final i = start(players: 3);
    i.add(const Ball(wicket: Dismissal.bowled));
    i.add(const NewBatter('c'));
    i.add(const Ball(wicket: Dismissal.bowled));
    expect(i.isComplete, isTrue);
  });

  test('events round trip through json', () {
    final i = start();
    i.add(const Ball(extra: Extra.noBall, runs: 2, nbRunsAs: Extra.legBye));
    final j = i.events.map((e) => e.toJson()).toList();
    final back = Innings(i.rules, j.map(ScoreEvent.fromJson).toList());
    expect(back.score, 3);
    expect(back.extras.legByes, 2);
  });
}
