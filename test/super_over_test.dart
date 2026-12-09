import 'package:cricket_club/live/overlay.dart';
import 'package:cricket_club/models/models.dart';
import 'package:cricket_club/scoring/engine.dart';
import 'package:cricket_club/stats/stats.dart';
import 'package:flutter_test/flutter_test.dart';

MatchRecord match() {
  final a = [for (var i = 0; i < 11; i++) Player('a$i', 'Lion $i')];
  final b = [for (var i = 0; i < 11; i++) Player('b$i', 'Eagle $i')];
  return MatchRecord(
    id: '1a2b3c4d-0000-0000-0000-000000000000',
    teamA: 'Lions',
    teamB: 'Eagles',
    format: 'T10',
    overs: 1,
    ground: 'Model Town',
    startsAt: DateTime(2026, 12, 13, 14, 30),
    squadA: a,
    squadB: b,
    tossWinner: 'A',
    tossDecision: 'bat',
    battingFirst: 'A',
  );
}

/// Plays the next innings of [m]: [bat] open, [bowl] bowls, then [balls].
Innings play(MatchRecord m, List<String> bat, String bowl, List<Ball> balls, {List<String> next = const []}) {
  final n = m.innings.length;
  final i = Innings(m.rulesFor(n));
  m.innings.add(i.events);
  i.add(NewBatter(bat[0]));
  i.add(NewBatter(bat[1], striker: false));
  i.add(NewBowler(bowl));
  var k = 0;
  for (final b in balls) {
    if (i.isComplete) break;
    i.add(b);
    if (i.needsBatter && k < next.length) i.add(NewBatter(next[k++]));
  }
  return i;
}

/// A one-over match tied on 6.
MatchRecord tied() {
  final m = match();
  play(m, ['a0', 'a1'], 'b9', List.filled(6, const Ball(runs: 1)));
  play(m, ['b0', 'b1'], 'a9', List.filled(6, const Ball(runs: 1)));
  return m;
}

void main() {
  test('a tie leaves the result open for a Super Over', () {
    final m = tied();
    expect(m.winnerSide, 'tie');
    expect(m.scoresLevel, isTrue);
    expect(m.computeResult(), 'Match tied');
    expect(m.superOvers, 0);
  });

  test('the side that batted second bats first, one over and two wickets', () {
    final m = tied();
    expect(m.battingSide(2), 'B');
    expect(m.battingSide(3), 'A');
    final r = m.rulesFor(2);
    expect(r.overs, 1);
    expect(r.target, isNull);
    final so = play(m, ['b2', 'b3'], 'a8', const [Ball(wicket: Dismissal.bowled), Ball(runs: 4, boundary: true), Ball(wicket: Dismissal.lbw)],
        next: ['b4']);
    expect(so.wickets, 2);
    expect(so.isComplete, isTrue, reason: 'two wickets end a Super Over innings');
    expect(so.legalBalls, 3);
    expect(m.superOvers, 1);
    expect(m.winnerSide, isNull, reason: 'the chase has not started');
    expect(m.rulesFor(3).target, 5);
  });

  test('the Super Over decides the result, and its runs stay out of the figures', () {
    final m = tied();
    play(m, ['b2', 'b3'], 'a8', List.filled(6, const Ball(runs: 2))); // 12
    expect(m.computeResult(), '', reason: 'no result until the chase ends');
    final chase = play(m, ['a2', 'a3'], 'b8', const [Ball(runs: 6, boundary: true), Ball(runs: 6, boundary: true), Ball(runs: 1)]);
    expect(chase.isComplete, isTrue);
    expect(m.winnerSide, 'A');
    expect(m.computeResult(), 'Match tied (Lions won the Super Over)');

    final lines = matchLines(m);
    PlayerMatch line(String id) => lines.firstWhere((l) => l.playerId == id);
    expect(line('a2').batted, isFalse, reason: 'Super Over runs do not count');
    expect(line('a0').runs, 3);
    expect(line('b8').bowled, isFalse);
  });

  test('a tied Super Over can be followed by another, with the ICC limits', () {
    final m = tied();
    play(m, ['b2', 'b3'], 'a8', const [Ball(wicket: Dismissal.bowled), Ball(runs: 1), Ball(), Ball(), Ball(), Ball()],
        next: ['b4']); // 1/1, b2 out
    play(m, ['a2', 'a3'], 'b8', const [Ball(runs: 1), Ball(), Ball(), Ball(), Ball(), Ball()]); // 1/0
    expect(m.winnerSide, 'tie');
    expect(m.computeResult(), 'Match tied (Super Over tied)');

    // Super Over 2: the side that batted second in the last one bats first.
    expect(m.battingSide(4), 'A');
    expect(m.battingSide(5), 'B');
    expect(m.superOverBarredBatters(2), {'b2'}, reason: 'out in an earlier Super Over');
    expect(m.superOverBarredBowlers(2), {'a8', 'b8'}, reason: 'bowled the last Super Over');
    expect(m.superOverBarredBowlers(1), isEmpty);

    play(m, ['a0', 'a2'], 'b7', List.filled(6, const Ball(runs: 1))); // 6
    play(m, ['b3', 'b4'], 'a7', List.filled(6, const Ball())); // 0
    expect(m.superOvers, 2);
    expect(m.winnerSide, 'A');
    expect(m.computeResult(), 'Match tied (Lions won the 2nd Super Over)');
    expect(m.superOverBarredBowlers(3), {'b7', 'a7'});
  });

  test('the stream announces the Super Over and shows its equation', () {
    final m = tied();
    m.innings.add([]);
    final moment = OverlayMoment.superOver(m, 2);
    expect(moment.word, 'SUPER OVER');
    expect(moment.title, 'Eagles bat first');
    expect(moment.sub, 'Scores level on 6 · one over each, two wickets');

    m.innings.removeLast();
    play(m, ['b2', 'b3'], 'a8', List.filled(6, const Ball(runs: 2))); // 12
    expect(OverlayData.fromMatch(m, 2).card?.head, 'Eagles · Super Over');
    final i = Innings(m.rulesFor(3));
    m.innings.add(i.events);
    i.add(const NewBatter('a2'));
    i.add(const NewBatter('a3', striker: false));
    i.add(const NewBowler('b8'));
    expect(OverlayMoment.forLastEvent(m, i, 3).single.sub, 'to bowl · Lions need 13 off 6');
    i.add(const Ball(runs: 4, boundary: true));
    final d = OverlayData.fromMatch(m, 3);
    expect(d.equation, 'Need 9 off 5');
    expect(d.rates, 'SUPER OVER · Target 13');
    expect(d.ticker, startsWith('Scores level on 6 · EAGLES 12/0 in the Super Over · Target 13'));
  });

  test('the club\'s score card counts only the match innings', () {
    final m = tied();
    play(m, ['b2', 'b3'], 'a8', List.filled(6, const Ball(runs: 2)));
    play(m, ['a2', 'a3'], 'b8', List.filled(6, const Ball()));
    expect(m.mainInnings, 2);
    expect(m.winnerSide, 'B');
    final card = OverlayCard.result(m..result = m.computeResult());
    expect(card.head, 'MATCH TIED (EAGLES WON THE SUPER OVER)');
    expect(card.left.map((r) => r.$1), ['Lions', 'Eagles', 'Super Over']);
    expect(card.left.last.$2, '12/0 v 0/0');
  });
}
