import 'package:cricket_club/live/overlay.dart';
import 'package:cricket_club/models/models.dart';
import 'package:cricket_club/scoring/engine.dart';
import 'package:flutter_test/flutter_test.dart';

MatchRecord match() {
  final a = [for (var i = 0; i < 11; i++) Player('a$i', 'Lion $i')];
  final b = [for (var i = 0; i < 11; i++) Player('b$i', 'Eagle $i')];
  return MatchRecord(
    id: '1a2b3c4d-0000-0000-0000-000000000000',
    teamA: 'Lions',
    teamB: 'Eagles Gulberg',
    format: 'T20',
    overs: 20,
    ground: 'Model Town ground',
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

/// Innings 1 of [m] with a0 and a1 batting and b5 bowling.
Innings start(MatchRecord m) {
  final i = Innings(m.rulesFor(0));
  m.innings = [i.events];
  i.add(const NewBatter('a0'));
  i.add(const NewBatter('a1', striker: false));
  i.add(const NewBowler('b5'));
  return i;
}

/// Bowls [b] with a0 kept on strike, changing bowlers between overs.
void toA0(Innings i, Ball b) {
  if (i.needsBowler) i.add(NewBowler(i.lastOverBowler == 'b5' ? 'b6' : 'b5'));
  if (i.striker != 'a0') i.add(const SwapStrike());
  i.add(b);
}

void main() {
  test('before the first ball the stream shows the starting soon card', () {
    final m = match();
    start(m);
    final d = OverlayData.fromMatch(m, 0, event: 'Sunday league', link: 'https://example.org/m/1a2b3c4d');
    final p = d.pre!;
    expect(p.head, 'Lions vs Eagles Gulberg');
    expect(p.sub, 'T20 · Model Town ground · Sunday league');
    expect(p.toss, 'Toss: Lions won and chose to bat');
    expect(p.a.players.first, 'Lion 0 (c)');
    expect(p.a.players[2], 'Lion 2 (wk)');
    expect(p.b.players.first, 'Eagle 0 (c, wk)');
    expect(p.a.players.length, 11);

    final j = d.toJson()['pre'] as Map<String, dynamic>;
    expect(j['startsAt'], DateTime(2026, 12, 13, 14, 30).millisecondsSinceEpoch);
    expect((j['teams'] as List).length, 2);
    final qr = j['qr'] as List<String>;
    expect(qr, isNotEmpty);
    expect(qr.every((r) => r.length == qr.length && RegExp(r'^[01]+$').hasMatch(r)), isTrue, reason: 'square QR');

    // Not public: no link and no QR code.
    expect(OverlayData.fromMatch(m, 0).pre!.qr, isEmpty);
  });

  test('the starting soon card goes once the first ball is bowled', () {
    final m = match();
    final i = start(m);
    i.add(const Ball(runs: 1));
    expect(OverlayData.fromMatch(m, 0).pre, isNull);
  });

  test('a fifty shows with the balls, fours and sixes', () {
    final m = match();
    final i = start(m);
    // a0: 12 fours = 48, then a six to 54.
    for (var k = 0; k < 12; k++) {
      toA0(i, const Ball(runs: 4, boundary: true));
      expect(OverlayMoment.forLastBall(m, i).where((x) => x.word == 'FIFTY'), isEmpty);
    }
    toA0(i, const Ball(runs: 6, boundary: true));
    final ms = OverlayMoment.forLastBall(m, i);
    final fifty = ms.firstWhere((x) => x.word == 'FIFTY');
    expect(fifty.kind, MomentKind.bat);
    expect(fifty.badge, '50');
    expect(fifty.title, 'Lion 0');
    expect(fifty.sub, '54 off 13 balls · 12 fours, 1 six');
    // a0 and a1 have put on 54 together as well.
    expect(ms.map((x) => x.word), contains('50 PARTNERSHIP'));
    expect(ms.firstWhere((x) => x.kind == MomentKind.pair).sub, '54 runs off 13 balls for the 1st wicket');
  });

  test('three wickets in three balls is a hat-trick, not also 3 wickets', () {
    final m = match();
    final i = start(m);
    i.add(const Ball(wicket: Dismissal.bowled));
    i.add(const NewBatter('a2'));
    i.add(const Ball(wicket: Dismissal.lbw));
    expect(OverlayMoment.forLastBall(m, i), isEmpty);
    i.add(const NewBatter('a3'));
    i.add(const Ball(extra: Extra.wide)); // a wide in between doesn't break it
    i.add(const Ball(wicket: Dismissal.caught, fielder: 'b1'));
    final ms = OverlayMoment.forLastBall(m, i);
    expect(ms.map((x) => x.word), ['HAT-TRICK']);
    expect(ms.single.title, 'Eagle 5');
    expect(ms.single.sub, 'Three wickets in three balls: Lion 0, Lion 2 and Lion 3');
  });

  test('3 wickets shows when they are not in a row, and a run out is not the bowler\'s', () {
    final m = match();
    final i = start(m);
    i.add(const Ball(wicket: Dismissal.bowled));
    i.add(const NewBatter('a2'));
    i.add(const Ball(runs: 1));
    i.add(const Ball(wicket: Dismissal.runOut));
    i.add(const NewBatter('a3'));
    i.add(const Ball(wicket: Dismissal.lbw));
    expect(OverlayMoment.forLastBall(m, i), isEmpty, reason: '2 wickets for the bowler');
    i.add(const NewBatter('a4'));
    i.add(const Ball(wicket: Dismissal.stumped, fielder: 'b0'));
    final ms = OverlayMoment.forLastBall(m, i);
    expect(ms.map((x) => x.word), ['3 WICKETS']);
    expect(ms.single.sub, '3 for 1 in 0.5 overs');
  });

  test('the end of an over is summed up, but not the last over of the innings', () {
    final m = match();
    final i = start(m);
    for (final b in const [
      Ball(runs: 1),
      Ball(runs: 1),
      Ball(runs: 4, boundary: true),
      Ball(extra: Extra.wide),
      Ball(),
      Ball(runs: 6, boundary: true),
    ]) {
      i.add(b);
      if (i.legalBalls < 6) expect(OverlayOverSummary.forLastBall(m, i, 0), isNull);
    }
    i.add(const Ball(runs: 2));
    final o = OverlayOverSummary.forLastBall(m, i, 0)!;
    expect(o.over, 1);
    expect(o.runs, '15 runs');
    expect(o.balls, ['1', '1', '4', '1wd', '0', '6', '2']);
    expect(o.line, 'Lions 15/0 after 1 · Eagle 5 1-0-15-0');
    expect(o.toJson(), {'over': 1, 'runs': '15 runs', 'balls': o.balls, 'line': o.line});

    i.add(const NewBowler('b6'));
    expect(OverlayOverSummary.forLastBall(m, i, 0), isNull, reason: 'the last event is a new bowler');
    // A maiden.
    for (var k = 0; k < 6; k++) {
      i.add(const Ball());
    }
    final maiden = OverlayOverSummary.forLastBall(m, i, 0)!;
    expect(maiden.runs, 'Maiden');
    expect(maiden.line, 'Lions 15/0 after 2 · Eagle 6 1-1-0-0');
  });

  test('no over summary when the over ends the innings', () {
    final m = match()..overs = 1;
    final i = start(m);
    for (var k = 0; k < 6; k++) {
      i.add(const Ball(runs: 1));
    }
    expect(i.isComplete, isTrue);
    expect(OverlayOverSummary.forLastBall(m, i, 0), isNull);
  });

  test('banners go to the camera page in the JSON', () {
    final m = match();
    final i = start(m);
    i.add(const Ball(runs: 1));
    final d = OverlayData.fromMatch(m, 0,
        moment: const OverlayMoment(MomentKind.bowl, '3 WICKETS', '3W', 'Eagle 5', '3 for 12 in 2.4 overs'),
        overSummary: const OverlayOverSummary(13, '14 runs', ['1', '4'], 'Lions 134/2 after 13'));
    final j = d.toJson();
    expect(j['pre'], isNull);
    expect(j['moment'], {'kind': 'bowl', 'word': '3 WICKETS', 'badge': '3W', 'title': 'Eagle 5', 'sub': '3 for 12 in 2.4 overs'});
    expect((j['overSummary'] as Map)['over'], 13);
    final plain = d.withBanners().toJson();
    expect(plain['moment'], isNull);
    expect(plain['overSummary'], isNull);
    expect(plain['score'], 1);
  });
  test('the openers come out together, then each new bowler and batsman is introduced', () {
    final m = match();
    final i = Innings(m.rulesFor(0));
    m.innings = [i.events];
    i.add(const NewBatter('a0'));
    expect(OverlayMoment.forLastEvent(m, i, 0), isEmpty, reason: 'wait for the second opener');
    i.add(const NewBatter('a1', striker: false));
    final openers = OverlayMoment.forLastEvent(m, i, 0).single;
    expect(openers.kind, MomentKind.intro);
    expect(openers.word, 'OPENERS');
    expect(openers.badge, 'LI');
    expect(openers.title, 'Lion 0 and Lion 1');
    expect(openers.sub, 'open the batting for Lions');

    i.add(const NewBowler('b5'));
    final opening = OverlayMoment.forLastEvent(m, i, 0).single;
    expect(opening.word, 'NEW BOWLER');
    expect(opening.badge, '1');
    expect(opening.title, 'Eagle 5');
    expect(opening.sub, 'Opens the bowling');

    i.add(const Ball(runs: 2));
    i.add(const Ball(wicket: Dismissal.bowled));
    i.add(const NewBatter('a2'));
    final batter = OverlayMoment.forLastEvent(m, i, 0).single;
    expect(batter.word, 'NEW BATSMAN');
    expect(batter.badge, '3');
    expect(batter.title, 'Lion 2');
    expect(batter.sub, 'In at No. 3 · Lions 2/1');

    for (var k = 0; k < 4; k++) {
      i.add(const Ball());
    }
    i.add(const NewBowler('b6'));
    final second = OverlayMoment.forLastEvent(m, i, 0).single;
    expect(second.sub, 'Into the attack for over 2');

    for (var k = 0; k < 6; k++) {
      i.add(const Ball());
    }
    i.add(const NewBowler('b5'));
    expect(OverlayMoment.forLastEvent(m, i, 0), isEmpty, reason: 'b5 has bowled already');
  });

  test('the last over of a chase says what is needed', () {
    final m = match()..overs = 2;
    final first = Innings(m.rulesFor(0));
    first.add(const NewBatter('a0'));
    first.add(const NewBatter('a1', striker: false));
    first.add(const NewBowler('b5'));
    for (var k = 0; k < 6; k++) {
      first.add(const Ball(runs: 2));
    }
    first.add(const NewBowler('b6'));
    for (var k = 0; k < 6; k++) {
      first.add(const Ball(runs: 1));
    }
    expect(first.isComplete, isTrue);
    m.innings = [first.events];
    final i = Innings(m.rulesFor(1));
    m.innings = [first.events, i.events];
    i.add(const NewBatter('b0'));
    i.add(const NewBatter('b1', striker: false));
    i.add(const NewBowler('a5'));
    for (var k = 0; k < 6; k++) {
      i.add(const Ball(runs: 1));
    }
    i.add(const NewBowler('a6'));
    final last = OverlayMoment.forLastEvent(m, i, 1).single;
    expect(last.kind, MomentKind.alert);
    expect(last.word, 'LAST OVER');
    expect(last.badge, '2');
    expect(last.title, 'Lion 6');
    expect(last.sub, 'Eagles Gulberg need 13 off 6');
  });

  test('a no ball brings a free hit, and the side\'s 50 is up', () {
    final m = match();
    final i = start(m);
    i.add(const Ball(extra: Extra.noBall));
    final fh = OverlayMoment.forLastBall(m, i).single;
    expect(fh.kind, MomentKind.alert);
    expect(fh.word, 'FREE HIT');
    expect(fh.sub, 'No ball from Eagle 5 · the batsman can only be run out');
    i.add(const Ball(runs: 1));
    expect(OverlayMoment.forLastBall(m, i), isEmpty, reason: 'the free hit has been bowled');

    // 2 so far, then 8 sixes to 50.
    for (var k = 0; k < 8; k++) {
      toA0(i, const Ball(runs: 6, boundary: true));
    }
    final up = OverlayMoment.forLastBall(m, i).firstWhere((x) => x.kind == MomentKind.team);
    expect(up.word, '50 UP');
    expect(up.title, 'Lions');
    expect(up.sub, startsWith('in 1.'));
    expect(OverlayData.fromMatch(m, 0, moment: up).toJson()['moment']['kind'], 'team');
  });
}
