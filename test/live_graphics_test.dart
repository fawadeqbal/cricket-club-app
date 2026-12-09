import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:cricket_club/live/overlay.dart';
import 'package:cricket_club/models/models.dart';
import 'package:cricket_club/scoring/engine.dart';
import 'package:flutter_test/flutter_test.dart';

MatchRecord match() {
  final a = [for (final n in ['Bilal Ahmed', 'Imran Shah', 'Hamza Zafar', 'Usman Tariq', 'Ali Khan', 'Saad Malik', 'Faizan Raza', 'Waqar Hussain', 'Junaid Akram', 'Raza Ali', 'Asad Khan']) Player('a${n.hashCode}', n)];
  final b = [for (final n in ['Kamran Iqbal', 'Arif Ali', 'Zain Abbas', 'Faraz Ali', 'Hamza Butt', 'Adnan Mir', 'Nabeel Shah', 'Omer Riaz', 'Tariq Jamil', 'Sohail Akbar', 'Danish Ali']) Player('b${n.hashCode}', n)];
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
    tossWinner: 'A',
    tossDecision: 'bat',
    battingFirst: 'A',
  );
}

/// Plays innings [n] of [m] ball by ball with a seeded dice, for [balls]
/// legal deliveries or until it ends.
Innings play(MatchRecord m, int n, int balls, {int seed = 1}) {
  final rnd = math.Random(seed);
  final bat = n.isEven ? m.squadA : m.squadB, bowl = n.isEven ? m.squadB : m.squadA;
  final i = Innings(m.rulesFor(n));
  if (m.innings.length <= n) m.innings.add(i.events);
  m.innings[n] = i.events;
  var next = 2;
  i.add(NewBatter(bat[0].id));
  i.add(NewBatter(bat[1].id, striker: false));
  final bowlers = [for (final p in bowl.skip(4).take(5)) p.id];
  var k = 0;
  while (!i.isComplete && i.legalBalls < balls) {
    if (i.needsBowler) i.add(NewBowler(bowlers[k++ % bowlers.length]));
    if (i.needsBatter) {
      i.add(NewBatter(bat[next++].id, striker: i.striker == null));
      continue;
    }
    final r = rnd.nextDouble();
    // Shots go more to the leg side and straight, like most club batting.
    int dir() => (rnd.nextDouble() < .55 ? 200 + rnd.nextInt(140) : 20 + rnd.nextInt(150)) % 360;
    i.add(switch (r) {
      < 0.30 => const Ball(),
      < 0.62 => Ball(runs: 1, dir: dir()),
      < 0.72 => Ball(runs: 2, dir: dir()),
      < 0.84 => Ball(runs: 4, boundary: true, dir: dir()),
      < 0.90 => Ball(runs: 6, boundary: true, dir: dir()),
      < 0.93 => const Ball(extra: Extra.wide),
      < 0.95 => const Ball(extra: Extra.legBye, runs: 1),
      _ => Ball(wicket: rnd.nextBool() ? Dismissal.bowled : Dismissal.caught, fielder: rnd.nextBool() ? bowl[1].id : null),
    });
  }
  return i;
}

void main() {
  test('graphics are built for both innings and carried in the stream data', () {
    final m = match();
    play(m, 0, 72);
    expect(OverlayGraphic.available(GraphicKind.chase, m, 0), isFalse);
    expect(OverlayGraphic.available(GraphicKind.projected, m, 0), isTrue);

    final proj = OverlayGraphic.build(GraphicKind.projected, m, 0)!.toJson();
    expect(proj['kind'], 'projected');
    expect((proj['cum'] as List).length, 13); // 0 and 12 overs
    final ps = proj['projections'] as List;
    expect(ps.first['main'], isTrue);
    expect(ps.length, greaterThanOrEqualTo(3));

    final bat = OverlayGraphic.build(GraphicKind.batting, m, 0)!.toJson();
    final rows = bat['rows'] as List;
    expect(rows.fold<int>(0, (a, r) => a + (r['r'] as int)) + (bat['extras'] as int), m.inningsAt(0).score);

    final d = OverlayData.fromMatch(m, 0, graphic: OverlayGraphic.build(GraphicKind.bowling, m, 0));
    final j = jsonDecode(jsonEncode(d.toJson())) as Map<String, dynamic>;
    expect(j['graphic']['kind'], 'bowling');
    expect((j['graphic']['perOver'] as List).length, 12);
    // Banners leave the graphic alone.
    expect(d.withBanners().graphic?.kind, GraphicKind.bowling);
  });

  test('the chase tracker and win predictor follow the second innings', () {
    final m = match();
    play(m, 0, 120);
    final first = m.inningsAt(0);
    expect(OverlayGraphic.available(GraphicKind.batting, m, 0), isTrue);
    // At the break a graphic shows in place of the innings break card.
    final brk = OverlayData.fromMatch(m, 0);
    expect(brk.card, isNotNull);
    final withG = OverlayData.fromMatch(m, 0, graphic: OverlayGraphic.build(GraphicKind.batting, m, 0));
    expect(withG.card, isNull);
    expect(withG.graphic!.data['tag'], 'INNINGS BREAK');

    play(m, 1, 60, seed: 7);
    final inn = m.inningsAt(1);
    expect(inn.rules.target, first.score + 1);
    final c = OverlayGraphic.build(GraphicKind.chase, m, 1)!.toJson();
    expect(c['target'], first.score + 1);
    expect(((c['first'] as Map)['cum'] as List).length, 21);
    final p = OverlayGraphic.build(GraphicKind.predictor, m, 1)!.toJson();
    expect(p['pct'], inInclusiveRange(1, 99));
    expect((p['worm'] as List).length, 11); // start and 10 overs
    expect(OverlayGraphic.available(GraphicKind.projected, m, 1), isFalse);
  });

  test('the win chance moves the right way', () {
    final m = match();
    play(m, 0, 120);
    final target = m.inningsAt(0).score + 1;
    m.innings.add(<ScoreEvent>[]);
    final rules = m.rulesFor(1);
    final inn = Innings(rules);
    expect(rules.target, target);
    // Fewer wickets in hand: lower chance.
    int at(int score, int wkts, int balls) => OverlayGraphic.chanceFor(inn, target: target, score: score, wickets: wkts, balls: balls, parPerBall: m.inningsAt(0).runRate / 6);
    // Wickets, runs and balls left all move it.
    expect(at(target - 60, 2, 72), greaterThan(at(target - 60, 7, 72)));
    expect(at(target - 50, 3, 72), greaterThan(at(target - 70, 3, 72)));
    expect(at(target - 60, 3, 72), greaterThan(at(target - 60, 3, 96)));
    expect(at(target, 3, 90), 100);
    expect(at(10, 3, 120), 0);
    expect(at(10, 10, 60), 0);
  });

  test('player cards: partnership shares, batter innings with shots, wicket', () {
    final m = match();
    play(m, 0, 60);
    final inn = m.inningsAt(0);
    final p = OverlayGraphic.build(GraphicKind.partnership, m, 0)!.toJson();
    final cur = p['current'] as Map;
    expect((cur['a'] as Map)['runs'] + (cur['b'] as Map)['runs'], lessThanOrEqualTo(cur['runs'] as int));
    expect((p['list'] as List).length, inn.partnerships.length);

    final b = OverlayGraphic.build(GraphicKind.batter, m, 0, playerId: inn.striker)!.toJson();
    expect(b['name'], m.playerName(inn.striker!));
    final c = inn.batters[inn.striker]!;
    expect(b['runs'], c.runs);
    expect((b['byBall'] as List).length, c.balls);
    final shots = b['shots'] as List;
    expect(shots.fold<int>(0, (a, s) => a + (s[1] as int)), c.runs);
    expect(b['career'], isNull);

    if (inn.fow.isNotEmpty) {
      final w = OverlayGraphic.build(GraphicKind.wicket, m, 0)!.toJson();
      expect(w['name'], m.playerName(inn.fow.last.player));
      expect(w['fow'], startsWith('${inn.fow.last.wicket}-'));
    }
  });

  test('shot direction is saved with the ball', () {
    final b = Ball.fromJson(const Ball(runs: 4, boundary: true, dir: 135).toJson());
    expect(b.dir, 135);
    expect(Ball.fromJson(const Ball(runs: 1).toJson()).dir, isNull);
  });

  test('summary has both innings and the player of the match', () {
    final m = match();
    play(m, 0, 120);
    play(m, 1, 120, seed: 3);
    m.status = MatchStatus.completed;
    m.result = m.computeResult();
    m.awards = {'pom': m.squadA.first.id};
    final s = OverlayGraphic.build(GraphicKind.summary, m, 1)!.toJson();
    expect((s['innings'] as List).length, 2);
    expect(s['pom'], 'Bilal Ahmed');
    expect(s['tag'], 'RESULT');
  });

  // Writes sample data for the camera page's renderer check
  // (tool/graphics_preview.mjs): GRAPHICS_OUT=build/graphics flutter test ...
  test('sample data for the renderer', () {
    final out = Platform.environment['GRAPHICS_OUT'];
    if (out == null) return;
    Directory(out).createSync(recursive: true);
    void save(String name, MatchRecord m, int n, GraphicKind k) {
      final d = OverlayData.fromMatch(m, n, club: 'Lions Cricket Club', graphic: OverlayGraphic.build(k, m, n));
      File('$out/$name.json').writeAsStringSync(jsonEncode(d.toJson()));
    }

    final m = match();
    play(m, 0, 72);
    save('projected', m, 0, GraphicKind.projected);
    save('over1', m, 0, GraphicKind.over);
    play(m, 0, 120);
    save('batting', m, 0, GraphicKind.batting);
    save('bowling', m, 0, GraphicKind.bowling);
    play(m, 1, 84, seed: 7);
    save('chase', m, 1, GraphicKind.chase);
    save('partnership', m, 1, GraphicKind.partnership);
    save('wicket', m, 1, GraphicKind.wicket);
    final d = OverlayData.fromMatch(m, 1,
        club: 'Lions Cricket Club',
        graphic: OverlayGraphic.build(GraphicKind.batter, m, 1,
            career: (_) => OverlayGraphic.careerFigures(
                matches: 14, innings: 13, runs: 412, average: '34.3', strikeRate: '138.2', best: '78', fifties: 3, hundreds: 0)));
    File('$out/batter.json').writeAsStringSync(jsonEncode(d.toJson()));
    save('predictor', m, 1, GraphicKind.predictor);
    save('over2', m, 1, GraphicKind.over);
    play(m, 1, 120, seed: 7);
    m.status = MatchStatus.completed;
    m.result = m.computeResult();
    m.awards = {'pom': m.squadA.first.id};
    save('summary', m, 1, GraphicKind.summary);
  });
}
