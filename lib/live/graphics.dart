import 'dart:math' as math;

import '../models/models.dart';
import '../scoring/engine.dart';
import 'sponsors.dart';

/// Full-size graphics the scorer can put on the live stream on demand, like
/// a TV broadcast: scorecards, the end-of-over card, projections, the chase
/// tracker, the win predictor and a sponsor's card. The score strip stays
/// on under them.
///
/// Each graphic is plain data ([OverlayGraphic.toJson]) drawn by the camera
/// page (web_public/pub/strip.js).
enum GraphicKind { batting, bowling, over, projected, chase, predictor, partnership, batter, wicket, summary, sponsor }

class OverlayGraphic {
  final GraphicKind kind;
  final Map<String, dynamic> data;
  const OverlayGraphic(this.kind, this.data);

  Map<String, dynamic> toJson() => {'kind': kind.name, ...data};

  /// Whether [kind] has something to show for innings [n] of [m] now.
  static bool available(GraphicKind kind, MatchRecord m, int n) {
    // A sponsor's card needs no score, only a sponsor (see [Sponsors]).
    if (kind == GraphicKind.sponsor) return Sponsors.instance.current != null;
    if (m.innings.isEmpty && kind != GraphicKind.summary) return false;
    final inn = m.inningsAt(n);
    final limited = inn.rules.overs > 0 && !MatchRecord.isSuperOver(n);
    return switch (kind) {
      GraphicKind.batting => inn.battingOrder.isNotEmpty,
      GraphicKind.bowling => inn.bowlers.values.any((b) => b.legalBalls > 0),
      GraphicKind.over => inn.overs.isNotEmpty,
      GraphicKind.projected => limited && inn.rules.target == null && inn.overs.isNotEmpty && !inn.isComplete,
      GraphicKind.chase => limited && inn.rules.target != null,
      GraphicKind.predictor => limited && inn.rules.target != null && !inn.isComplete,
      GraphicKind.partnership => inn.partnerships.isNotEmpty && inn.log.isNotEmpty,
      GraphicKind.batter => inn.batters.values.any((c) => c.balls > 0),
      GraphicKind.wicket => inn.fow.isNotEmpty,
      GraphicKind.summary => m.innings.isNotEmpty && m.inningsAt(0).log.isNotEmpty,
      GraphicKind.sponsor => true,
    };
  }

  /// Builds [kind] for innings [n] of [m], or null when there is nothing to
  /// show. [career] gives a player's club figures for the batter card, by
  /// player id ([careerFigures]).
  static OverlayGraphic? build(GraphicKind kind, MatchRecord m, int n,
      {String? playerId, Map<String, dynamic>? Function(String playerId)? career}) {
    if (!available(kind, m, n)) return null;
    return switch (kind) {
      GraphicKind.batting => batting(m, n),
      GraphicKind.bowling => bowling(m, n),
      GraphicKind.over => over(m, n),
      GraphicKind.projected => projected(m, n),
      GraphicKind.chase => chase(m, n),
      GraphicKind.predictor => predictor(m, n),
      GraphicKind.partnership => partnership(m, n),
      GraphicKind.batter => batter(m, n, playerId: playerId, career: career),
      GraphicKind.wicket => wicket(m, n),
      GraphicKind.summary => summary(m),
      GraphicKind.sponsor => switch (Sponsors.instance.card()) {
          final d? => OverlayGraphic(GraphicKind.sponsor, d),
          _ => null,
        },
    };
  }

  // ------------------------------------------------------------ scorecards

  static OverlayGraphic batting(MatchRecord m, int n) {
    final inn = m.inningsAt(n);
    final bat = m.battingSide(n);
    final bpo = inn.rules.ballsPerOver;
    final top = inn.batters.values.fold<BatterCard?>(null, (a, b) => a == null || b.runs > a.runs ? b : a);
    final rows = [
      for (final id in inn.battingOrder)
        if (inn.batters[id] case final c?)
          {
            'name': m.playerName(id),
            'how': c.how == null ? (c.balls > 0 || id == inn.striker || id == inn.nonStriker ? 'not out' : '') : dismissalText(c, m.playerName),
            'r': c.runs,
            'b': c.balls,
            '4s': c.fours,
            '6s': c.sixes,
            'sr': c.balls == 0 ? '-' : c.strikeRate.toStringAsFixed(1),
            'out': c.isOut,
            'top': c == top && c.runs > 0,
            'on': id == inn.striker || id == inn.nonStriker,
          }
    ];
    final played = inn.battingOrder.toSet();
    final dnb = [for (final p in m.eleven(bat)) if (!played.contains(p.id)) p.name];
    final x = inn.extras;
    final extras = [
      if (x.wides > 0) 'wd ${x.wides}',
      if (x.noBalls > 0) 'nb ${x.noBalls}',
      if (x.byes > 0) 'b ${x.byes}',
      if (x.legByes > 0) 'lb ${x.legByes}',
      if (x.penalties > 0) 'pen ${x.penalties}',
    ];
    final fow = [
      for (final f in inn.fow)
        '${f.wicket}-${f.score} (${_first(m.playerName(f.player))}, ${_overs(f.legalBalls, bpo)})'
    ];
    final foot = _footFor(m, n, inn);
    return OverlayGraphic(GraphicKind.batting, {
      'tag': inn.isComplete && n.isEven ? 'INNINGS BREAK' : 'BATTING',
      'title': '${m.team(bat)} · Batting',
      'score': '${inn.score}/${inn.wickets}',
      'scoreSub': '${inn.oversText} ov · RR ${inn.runRate.toStringAsFixed(2)}',
      'rows': rows,
      'dnb': dnb.join(', '),
      'extras': x.total,
      'extrasText': extras.join(', '),
      'fow': fow.join(' · '),
      'foot': foot,
      'footSub': '',
    });
  }

  static OverlayGraphic bowling(MatchRecord m, int n) {
    final inn = m.inningsAt(n);
    final bat = m.battingSide(n), bowl = m.other(bat);
    final bpo = inn.rules.ballsPerOver;
    final dots = <String, int>{}, fours = <String, int>{}, sixes = <String, int>{};
    for (final l in inn.log) {
      final b = l.ball;
      final off = _offBat(b);
      if (b.boundary && off == 4) fours[l.bowler] = (fours[l.bowler] ?? 0) + 1;
      if (b.boundary && off == 6) sixes[l.bowler] = (sixes[l.bowler] ?? 0) + 1;
      if (!b.legal) continue;
      if (b.extra != Extra.none || b.runs == 0) dots[l.bowler] = (dots[l.bowler] ?? 0) + 1;
    }
    final cards = inn.bowlingOrder.map((id) => inn.bowlers[id]).nonNulls.where((c) => c.legalBalls > 0).toList();
    final best = cards.fold<BowlerCard?>(
        null,
        (a, b) => a == null || b.wickets > a.wickets || (b.wickets == a.wickets && b.runs < a.runs) ? b : a);
    final w = _worm(inn);
    final perOver = w.perOver;
    var big = -1;
    for (var i = 0; i < perOver.length; i++) {
      if (big < 0 || perOver[i] > perOver[big]) big = i;
    }
    final mostDots = dots.entries.fold<MapEntry<String, int>?>(null, (a, b) => a == null || b.value > a.value ? b : a);
    final totalDots = dots.values.fold<int>(0, (a, b) => a + b);
    final eco = cards.where((c) => c.legalBalls >= bpo).fold<BowlerCard?>(
        null, (a, b) => a == null || b.economy(bpo) < a.economy(bpo) ? b : a);
    int sum(Map<String, int> v) => v.values.fold<int>(0, (a, b) => a + b);
    final x = inn.extras;
    return OverlayGraphic(GraphicKind.bowling, {
      'tag': 'BOWLING',
      'title': '${m.team(bowl)} bowling to ${m.team(bat)}',
      'score': '${inn.score}/${inn.wickets}',
      'scoreSub': '${inn.oversText} ov',
      'rows': [
        for (final c in cards)
          {
            'name': m.playerName(c.id),
            'o': c.overs(bpo),
            'm': c.maidens,
            'r': c.runs,
            'w': c.wickets,
            'econ': c.economy(bpo).toStringAsFixed(2),
            'dots': dots[c.id] ?? 0,
            '4s': fours[c.id] ?? 0,
            '6s': sixes[c.id] ?? 0,
            'wd': c.wides,
            'nb': c.noBalls,
            'top': c == best && c.wickets > 0,
            'on': c.id == inn.bowler,
          }
      ],
      'perOver': perOver,
      'wkOvers': w.wicketOvers,
      'facts': [
        if (best != null) ['Best spell', '${_first(m.playerName(best.id))} ${best.wickets}-${best.runs}'],
        if (mostDots != null && mostDots.value > 0) ['Most dots', '${_first(m.playerName(mostDots.key))} ${mostDots.value}'],
        if (eco != null && cards.length > 1) ['Best economy', '${_first(m.playerName(eco.id))} ${eco.economy(bpo).toStringAsFixed(2)}'],
        if (big >= 0) ['Biggest over', '${perOver[big]} runs (${_nth(big + 1)})'],
      ],
      'foot': [
        ['Dots', inn.legalBalls == 0 ? '$totalDots' : '$totalDots (${(totalDots * 100 / inn.legalBalls).round()}%)'],
        ['Maidens', '${cards.fold<int>(0, (a, c) => a + c.maidens)}'],
        ['4s / 6s', '${sum(fours)} / ${sum(sixes)}'],
        ['Extras', '${x.total}'],
        ['Wd / Nb', '${x.wides} / ${x.noBalls}'],
      ],
      'footSub': 'wicket',
    });
  }

  /// The end-of-over card: the balls, runs per over so far and the state of play.
  static OverlayGraphic over(MatchRecord m, int n) {
    final inn = m.inningsAt(n);
    final bpo = inn.rules.ballsPerOver;
    final w = _worm(inn);
    final balls = inn.overs.last;
    final runs = balls.fold<int>(0, (a, b) => a + b.total);
    // The bowler of the last completed over.
    String? bowlerId;
    for (final l in inn.log.reversed) {
      if (l.endOfOver) {
        bowlerId = l.bowler;
        break;
      }
    }
    final bw = bowlerId == null ? null : inn.bowlers[bowlerId];
    final p = inn.currentPartnership;
    final stats = <List<String>>[];
    if (inn.runsNeeded != null && inn.ballsLeft != null) {
      stats.add(['Need', '${inn.runsNeeded} from ${inn.ballsLeft}']);
      stats.add(['Req. rate', inn.requiredRate?.toStringAsFixed(2) ?? '-']);
      final pc = winChance(m, n);
      if (pc != null) {
        final chasing = m.team(m.battingSide(n));
        final other = m.team(m.other(m.battingSide(n)));
        stats.add(['Win chance', pc >= 50 ? '$chasing $pc%' : '$other ${100 - pc}%']);
      }
    } else {
      stats.add(['Run rate', inn.runRate.toStringAsFixed(2)]);
      if (inn.rules.overs > 0) stats.add(['Projected', '${projectAt(inn, inn.runRate)}']);
      stats.add(['Extras', '${inn.extras.total}']);
    }
    return OverlayGraphic(GraphicKind.over, {
      'tag': 'END OF OVER ${w.perOver.length}',
      'title': bw == null ? m.team(m.battingSide(n)) : '${m.playerName(bowlerId!)} ${bw.overs(bpo)}-${bw.maidens}-${bw.runs}-${bw.wickets}',
      'score': runs == 0 ? 'Maiden' : '$runs run${runs == 1 ? '' : 's'}',
      'balls': [for (final b in balls) b.label],
      'partnership': p == null ? '' : '${p.runs} (${p.balls})',
      'perOver': w.perOver,
      'wkOvers': w.wicketOvers,
      'stats': stats,
      'foot': [
        ['Score', '${inn.score}/${inn.wickets} (${inn.oversText})'],
        ['Dots', '${balls.where((b) => b.legal && b.total == 0).length}'],
        ['4s / 6s', '${balls.where((b) => b.boundary && _offBat(b) == 4).length} / ${balls.where((b) => b.boundary && _offBat(b) == 6).length}'],
        ['Extras', '${balls.fold<int>(0, (a, b) => a + b.total - _offBat(b))}'],
        ?_last5(inn),
      ],
    });
  }

  // ------------------------------------------------------------ projections

  /// Projected score after the first innings at a run rate of [rate] per over.
  static int projectAt(Innings inn, double rate) {
    final bpo = inn.rules.ballsPerOver;
    final left = math.max(0, inn.rules.overs * bpo - inn.legalBalls);
    return (inn.score + rate * left / bpo).round();
  }

  static OverlayGraphic projected(MatchRecord m, int n) {
    final inn = m.inningsAt(n);
    final w = _worm(inn);
    final crr = inn.runRate;
    final c = crr.round();
    final rates = <int>{
      for (final r in [c - 2, c + 2, c + 4]) math.max(3, r)
    }..remove(c);
    final proj = [
      {'label': 'at current rate', 'rate': double.parse(crr.toStringAsFixed(2)), 'runs': projectAt(inn, crr), 'main': true},
      for (final r in rates.toList()..sort((a, b) => b.compareTo(a)))
        {'label': 'at $r an over', 'rate': r, 'runs': projectAt(inn, r.toDouble()), 'main': false},
    ];
    return OverlayGraphic(GraphicKind.projected, {
      'tag': 'PROJECTED SCORE',
      'title': '${m.team(m.battingSide(n))} after ${inn.oversText} overs',
      'score': '${inn.score}/${inn.wickets}',
      'scoreSub': 'RR ${crr.toStringAsFixed(2)}',
      'overs': inn.rules.overs,
      'cum': w.cum,
      'wkOvers': w.wicketOvers,
      'powerplay': _powerplay(inn.rules.overs),
      'projections': proj,
      'foot': [
        ['CRR', crr.toStringAsFixed(2)],
        ['Wkts in hand', '${inn.wicketLimit - inn.wickets}'],
        ?_pp(inn),
        ?_last5(inn),
        _bound(inn),
        ?_stand(inn),
      ],
    });
  }

  static OverlayGraphic chase(MatchRecord m, int n) {
    final inn = m.inningsAt(n);
    final first = m.inningsAt(n - 1);
    final bpo = inn.rules.ballsPerOver;
    final target = inn.rules.target!;
    final w = _worm(inn), f = _worm(first);
    final done = inn.legalBalls ~/ bpo;
    final chasing = m.team(m.battingSide(n)), setter = m.team(m.battingSide(n - 1));
    final proj = inn.legalBalls == 0 ? target - 1 : projectAt(inn, inn.runRate);
    // The first innings at the same point (completed overs).
    final thenScore = done == 0 ? 0 : (done < f.cum.length ? f.cum[done] : f.cum.last);
    final thenWkts = first.log.where((l) => l.legalBallsBefore < done * bpo && l.ball.wicket?.countsAsWicket == true).length;
    final ahead = (done < w.cum.length ? w.cum[done] : inn.score) - thenScore;
    final pc = winChance(m, n);
    return OverlayGraphic(GraphicKind.chase, {
      'tag': 'CHASE TRACKER',
      'title': '$chasing after ${inn.oversText} overs',
      'score': '${inn.score}/${inn.wickets}',
      'scoreSub': inn.isComplete ? '' : 'need ${inn.runsNeeded} from ${inn.ballsLeft}',
      'overs': inn.rules.overs,
      'target': target,
      'chase': {'team': chasing, 'cum': w.cum, 'wkOvers': w.wicketOvers},
      'first': {'team': setter, 'cum': f.cum, 'score': first.score},
      'projection': proj,
      'side': [
        ['After $done overs', '${_first(chasing)} ${done < w.cum.length ? w.cum[done] : inn.score}/${_wktsAfter(inn, done * bpo)}', '${_first(setter)} were $thenScore/$thenWkts'],
        ['', ahead == 0 ? 'Level with ${_first(setter)}' : ahead > 0 ? '$ahead runs ahead' : '${-ahead} runs behind'],
        ['Required rate', inn.requiredRate?.toStringAsFixed(2) ?? '-', 'current ${inn.runRate.toStringAsFixed(2)}'],
        ['At this rate', '$proj', proj >= target ? 'wins with ${proj - target + 1} to spare' : 'short by ${target - proj}'],
        if (pc != null) ['Win chance', pc >= 50 ? '$chasing $pc%' : '$setter ${100 - pc}%'],
      ],
      'ahead': ahead,
      'reaches': proj >= target,
      'foot': [
        ['Target', '$target'],
        ['Wkts in hand', '${inn.wicketLimit - inn.wickets}'],
        ?_pp(inn),
        ?_last5(inn),
        _bound(inn),
        ?_stand(inn),
      ],
    });
  }

  static OverlayGraphic predictor(MatchRecord m, int n) {
    final inn = m.inningsAt(n);
    final chasing = m.team(m.battingSide(n)), setter = m.team(m.battingSide(n - 1));
    final first = m.inningsAt(n - 1);
    final bpo = inn.rules.ballsPerOver;
    final pc = winChance(m, n) ?? 50;
    // The chance after each over of the chase, starting from the first ball.
    final worm = <int>[];
    final wk = <int>[];
    var lastW = 0;
    worm.add(chanceFor(inn, target: inn.rules.target!, score: 0, wickets: 0, balls: 0, parPerBall: first.runRate / bpo));
    var fell = false;
    for (final l in inn.log) {
      if (l.wickets > lastW) fell = true;
      lastW = l.wickets;
      if (!l.endOfOver) continue;
      final balls = l.legalBallsBefore + 1;
      worm.add(chanceFor(inn, target: inn.rules.target!, score: l.score, wickets: l.wickets, balls: balls, parPerBall: first.runRate / bpo));
      if (fell) wk.add(worm.length - 1);
      fell = false;
    }
    if (inn.legalBalls % bpo != 0) {
      worm.add(pc);
      if (fell) wk.add(worm.length - 1);
    }
    return OverlayGraphic(GraphicKind.predictor, {
      'tag': 'WIN PREDICTOR',
      'title': 'After ${inn.oversText} overs',
      'score': '${_initials(chasing)} ${inn.score}/${inn.wickets}',
      'scoreSub': 'need ${inn.runsNeeded} from ${inn.ballsLeft}',
      'setter': setter,
      'chasing': chasing,
      'pct': pc,
      'worm': worm,
      'wkPoints': wk,
      'overs': inn.rules.overs,
      'stats': [
        ['Needs', '${inn.runsNeeded} from ${inn.ballsLeft}'],
        ['Required rate', inn.requiredRate?.toStringAsFixed(2) ?? '-'],
        ['Wickets left', '${inn.wicketLimit - inn.wickets}'],
        ['Current rate', inn.runRate.toStringAsFixed(2)],
      ],
      'foot': [
        ['Target', '${inn.rules.target}'],
        ['${_initials(setter)} at ${inn.oversText} ov', '${_scoreAt(first, inn.legalBalls)}/${_wktsAfter(first, inn.legalBalls)}'],
        ?_last5(inn),
        ?_stand(inn),
        _bound(inn),
      ],
    });
  }

  /// The chasing side's chance to win, in percent, in a chase with overs.
  static int? winChance(MatchRecord m, int n) {
    final inn = m.inningsAt(n);
    if (inn.rules.target == null || inn.rules.overs == 0) return null;
    final first = m.inningsAt(n - 1);
    return chanceFor(inn,
        target: inn.rules.target!,
        score: inn.score,
        wickets: inn.wickets,
        balls: inn.legalBalls,
        parPerBall: first.runRate / inn.rules.ballsPerOver);
  }

  /// A simple estimate: the runs the chase can expect from the balls left at
  /// the first innings' rate, scaled down for wickets lost, against what it
  /// needs, with the spread growing with the balls left.
  static int chanceFor(Innings inn,
      {required int target, required int score, required int wickets, required int balls, required double parPerBall}) {
    final need = target - score;
    if (need <= 0) return 100;
    final left = inn.rules.overs * inn.rules.ballsPerOver - balls;
    final limit = inn.wicketLimit;
    if (left <= 0 || wickets >= limit) return 0;
    // The pace to expect: the first innings', leaning more on the chase's
    // own as it goes on.
    var perBall = parPerBall > 0 ? parPerBall : 1.2;
    if (balls > 0) {
      final w = 0.6 * balls / (inn.rules.overs * inn.rules.ballsPerOver);
      perBall = perBall * (1 - w) + score / balls * w;
    }
    // Losing wickets slows a side down, more so near the end of the order.
    final lost = wickets / limit;
    final expect = perBall * left * (1 - 0.55 * lost * lost);
    final sd = 1.6 * math.sqrt(left) + 4;
    final z = (expect - need + 0.5) / sd;
    final p = 1 / (1 + math.exp(-1.7 * z));
    return (p * 100).round().clamp(1, 99);
  }

  // ------------------------------------------------------------ players

  /// Every partnership of the innings with what each batter made in it.
  static OverlayGraphic partnership(MatchRecord m, int n) {
    final inn = m.inningsAt(n);
    final parts = _partnerParts(inn);
    final cur = inn.partnerships.last;
    final curParts = parts.isEmpty ? (0, 0, 0, 0) : parts.last;
    final best = inn.partnerships.fold<Partnership?>(null, (a, b) => a == null || b.runs > a.runs ? b : a);
    final bpo = inn.rules.ballsPerOver;
    final tot = math.max(1, curParts.$1 + curParts.$3);
    String? sr(int r, int b) => b == 0 ? null : (r * 100 / b).toStringAsFixed(1);
    final (f4, f6) = _standBoundaries(inn, inn.partnerships.length - 1);
    final done = inn.partnerships.where((p) => p.balls > 0).toList();
    return OverlayGraphic(GraphicKind.partnership, {
      'tag': 'PARTNERSHIP',
      'title': '${m.team(m.battingSide(n))} · ${_nth(inn.partnerships.length)} wicket',
      'score': '${cur.runs}',
      'scoreSub': '(${cur.balls} balls)',
      'current': {
        'a': {'name': m.playerName(cur.a), 'runs': curParts.$1, 'balls': curParts.$2, 'sr': sr(curParts.$1, curParts.$2), 'pct': (curParts.$1 * 100 / tot).round()},
        'b': {'name': m.playerName(cur.b), 'runs': curParts.$3, 'balls': curParts.$4, 'sr': sr(curParts.$3, curParts.$4), 'pct': (curParts.$3 * 100 / tot).round()},
        'fours': f4,
        'sixes': f6,
        'runs': cur.runs,
        'balls': cur.balls,
        'rate': cur.balls == 0 ? '-' : (cur.runs * bpo / cur.balls).toStringAsFixed(2),
      },
      'list': [
        for (final (i, p) in inn.partnerships.indexed)
          {
            'wkt': _nth(i + 1),
            'names': '${_first(m.playerName(p.a))} & ${_first(m.playerName(p.b))}',
            'runs': p.runs,
            'balls': p.balls,
            'now': i == inn.partnerships.length - 1 && !inn.isComplete,
          }
      ],
      'foot': [
        if (best != null && best.runs > 0) ['Best', '${best.runs} (${best.balls}) ${_first(m.playerName(best.a))} & ${_first(m.playerName(best.b))}'],
        if (done.isNotEmpty) ['Avg stand', (done.fold<int>(0, (a, p) => a + p.runs) / done.length).toStringAsFixed(1)],
        ['50+ stands', '${inn.partnerships.where((p) => p.runs >= 50).length}'],
        ['Score', '${inn.score}/${inn.wickets} (${inn.oversText})'],
      ],
    });
  }

  /// The striker (or [playerId]) in this innings, with the club career when known.
  static OverlayGraphic batter(MatchRecord m, int n,
      {String? playerId, Map<String, dynamic>? Function(String playerId)? career}) {
    final inn = m.inningsAt(n);
    final id = playerId ??
        (inn.striker != null && inn.batters.containsKey(inn.striker)
            ? inn.striker!
            : inn.batters.values.where((c) => c.balls > 0).last.id);
    final c = inn.batters[id]!;
    final p = inn.currentPartnership;
    final byBall = (_innings(m, inn, id)['byBall'] as List).cast<int>();
    final last10 = byBall.length <= 10 ? null : byBall.sublist(byBall.length - 10).fold<int>(0, (a, b) => a + b);
    return OverlayGraphic(GraphicKind.batter, {
      'tag': 'BATTER',
      ..._innings(m, inn, id),
      'career': career?.call(id),
      'foot': [
        [_initials(m.team(m.battingSide(n))), '${inn.score}/${inn.wickets} (${inn.oversText})'],
        if (p != null && !inn.isComplete && (p.a == id || p.b == id)) ['P\'ship', '${p.runs} (${p.balls})'],
        ..._batterFacts(c, byBall),
        if (last10 != null) ['Last 10 balls', '$last10'],
      ],
    });
  }

  /// The batter who just got out: the innings, how, and the stand it broke.
  static OverlayGraphic wicket(MatchRecord m, int n) {
    final inn = m.inningsAt(n);
    final f = inn.fow.last;
    final bpo = inn.rules.ballsPerOver;
    final c = inn.batters[f.player];
    final broke = inn.partnerships.length >= f.wicket ? inn.partnerships[f.wicket - 1] : null;
    final bw = c?.bowler == null ? null : inn.bowlers[c!.bowler];
    return OverlayGraphic(GraphicKind.wicket, {
      'tag': 'WICKET',
      ..._innings(m, inn, f.player),
      'fow': '${f.wicket}-${f.score} (${_overs(f.legalBalls, bpo)} ov)',
      'bowler': bw == null ? '' : '${m.playerName(bw.id)} ${bw.wickets}-${bw.runs} (${bw.overs(bpo)})',
      'broke': broke == null ? '' : '${broke.runs} (${broke.balls}) with ${m.playerName(broke.a == f.player ? broke.b : broke.a)}',
      'teamScore': '${m.team(m.battingSide(n))} ${inn.score}/${inn.wickets}',
      'foot': [
        [_initials(m.team(m.battingSide(n))), '${inn.score}/${inn.wickets} (${inn.oversText})'],
        if (inn.runsNeeded != null && inn.ballsLeft != null)
          ['Need', '${inn.runsNeeded} off ${inn.ballsLeft}']
        else
          ['CRR', inn.runRate.toStringAsFixed(2)],
        ['Wkts left', '${inn.wicketLimit - inn.wickets}'],
        if (c != null) ..._batterFacts(c, (_innings(m, inn, f.player)['byBall'] as List).cast<int>()),
      ],
    });
  }

  /// One batter's innings: figures, how the runs came and the shots.
  static Map<String, dynamic> _innings(MatchRecord m, Innings inn, String id) {
    final c = inn.batters[id]!;
    var dots = 0, ones = 0, twos = 0, threes = 0;
    final shots = <List<int>>[];
    final byBall = <int>[]; // runs off each ball faced, for the innings strip
    for (final l in inn.log) {
      if (l.striker != id || l.ball.extra == Extra.wide) continue;
      final b = l.ball;
      final off = b.extra == Extra.none || (b.extra == Extra.noBall && b.nbRunsAs == Extra.none) ? b.runs : 0;
      byBall.add(off);
      if (off == 0) {
        dots++;
      } else if (!b.boundary) {
        if (off == 1) ones++;
        if (off == 2) twos++;
        if (off >= 3) threes++;
      }
      if (off > 0 && b.dir != null) shots.add([b.dir!, off]);
    }
    final notOut = !c.isOut;
    return {
      'title': m.playerName(id),
      'name': m.playerName(id),
      'team': m.team(m.sideOf(id) ?? m.battingSide(0)),
      'score': '${c.runs}${notOut ? '*' : ''}',
      'scoreSub': '(${c.balls} balls)',
      'runs': c.runs,
      'balls': c.balls,
      'fours': c.fours,
      'sixes': c.sixes,
      'sr': c.balls == 0 ? '-' : c.strikeRate.toStringAsFixed(1),
      'how': c.how == null ? 'not out' : dismissalText(c, m.playerName),
      'mix': [dots, ones, twos, threes, c.fours, c.sixes],
      'byBall': byBall,
      'shots': shots,
    };
  }

  /// What each batter made in each partnership: (a runs, a balls, b runs, b balls).
  static List<(int, int, int, int)> _partnerParts(Innings inn) {
    final out = [for (final _ in inn.partnerships) (0, 0, 0, 0)];
    var wk = 0;
    for (final l in inn.log) {
      final i = math.min(wk, inn.partnerships.length - 1);
      wk = l.wickets;
      if (i < 0 || l.ball.extra == Extra.wide) continue;
      final p = inn.partnerships[i];
      final b = l.ball;
      final off = b.extra == Extra.none || (b.extra == Extra.noBall && b.nbRunsAs == Extra.none) ? b.runs : 0;
      final o = out[i];
      if (l.striker == p.a) out[i] = (o.$1 + off, o.$2 + 1, o.$3, o.$4);
      if (l.striker == p.b) out[i] = (o.$1, o.$2, o.$3 + off, o.$4 + 1);
    }
    return out;
  }

  /// Club figures for the batter card, from a player's stats.
  static Map<String, dynamic> careerFigures(
      {required int matches, required int innings, required int runs, required String average, required String strikeRate, required String best, required int fifties, required int hundreds}) =>
      {
        'matches': matches,
        'innings': innings,
        'runs': runs,
        'avg': average,
        'sr': strikeRate,
        'best': best,
        'fifties': fifties,
        'hundreds': hundreds,
      };

  // ------------------------------------------------------------ summary

  static OverlayGraphic summary(MatchRecord m) {
    final rows = <Map<String, dynamic>>[];
    for (var i = 0; i < m.mainInnings; i++) {
      final inn = m.inningsAt(i);
      if (inn.log.isEmpty && i > 0) continue;
      final bpo = inn.rules.ballsPerOver;
      final bats = inn.batters.values.where((c) => c.balls > 0 || c.runs > 0).toList()
        ..sort((a, b) => b.runs.compareTo(a.runs));
      // Bowlers of the other side, who bowled in this innings.
      final bowls = inn.bowlers.values.where((b) => b.legalBalls > 0).toList()
        ..sort((a, b) => b.wickets != a.wickets ? b.wickets.compareTo(a.wickets) : a.runs.compareTo(b.runs));
      rows.add({
        'team': m.team(m.battingSide(i)),
        'score': '${inn.score}/${inn.wickets}',
        'overs': '${inn.oversText} ov',
        'bat': [for (final c in bats.take(2)) [m.playerName(c.id), '${c.runs}${c.isOut ? '' : '*'} (${c.balls})']],
        'bowl': [for (final c in bowls.take(2)) [m.playerName(c.id), '${c.wickets}-${c.runs}', c.overs(bpo)]],
      });
    }
    // Match-wide leaders, as on a TV result card.
    BatterCard? topBat;
    BowlerCard? topBowl;
    var fours = 0, sixes = 0, extras = 0;
    for (var i = 0; i < m.mainInnings; i++) {
      final inn = m.inningsAt(i);
      extras += inn.extras.total;
      for (final c in inn.batters.values) {
        fours += c.fours;
        sixes += c.sixes;
        if (topBat == null || c.runs > topBat.runs || (c.runs == topBat.runs && c.balls < topBat.balls)) topBat = c;
      }
      for (final b in inn.bowlers.values.where((b) => b.legalBalls > 0)) {
        if (topBowl == null || b.wickets > topBowl.wickets || (b.wickets == topBowl.wickets && b.runs < topBowl.runs)) topBowl = b;
      }
    }
    final pom = m.awards['pom'];
    final done = m.status == MatchStatus.completed && m.result.isNotEmpty;
    return OverlayGraphic(GraphicKind.summary, {
      'tag': done ? 'RESULT' : 'MATCH SUMMARY',
      'title': done ? m.result : '${m.teamA} v ${m.teamB}',
      'sub': m.format,
      'innings': rows,
      'pom': pom == null ? '' : m.playerName(pom),
      'foot': [
        if (!done) ['Status', 'In progress'],
        if (topBat != null && topBat.runs > 0) ['Top score', '${_first(m.playerName(topBat.id))} ${topBat.runs}${topBat.isOut ? '' : '*'} (${topBat.balls})'],
        if (topBowl != null && topBowl.wickets > 0) ['Best bowling', '${_first(m.playerName(topBowl.id))} ${topBowl.wickets}-${topBowl.runs}'],
        ['4s / 6s', '$fours / $sixes'],
        ['Extras', '$extras'],
      ],
    });
  }

  // ------------------------------------------------------------ helpers

  /// The fact strip under the batting card.
  static List<List<String>> _footFor(MatchRecord m, int n, Innings inn) {
    final bpo = inn.rules.ballsPerOver;
    final head = <List<String>>[];
    if (n.isEven && inn.isComplete && m.status != MatchStatus.completed) {
      final target = inn.score + 1;
      final balls = inn.rules.overs * bpo;
      head.add(['Target', '$target']);
      if (balls > 0) head.add(['RRR', (target * bpo / balls).toStringAsFixed(2)]);
    } else if (inn.runsNeeded != null && !inn.isComplete) {
      head.add(['Need', '${inn.runsNeeded} off ${inn.ballsLeft ?? '-'}']);
      if (inn.requiredRate != null) head.add(['RRR', inn.requiredRate!.toStringAsFixed(2)]);
      head.add(['CRR', inn.runRate.toStringAsFixed(2)]);
    } else {
      head.add([inn.isComplete ? 'RR' : 'CRR', inn.runRate.toStringAsFixed(2)]);
      if (!inn.isComplete && inn.rules.overs > 0 && inn.legalBalls > 0) head.add(['Proj', '${projectAt(inn, inn.runRate)}']);
      if (!inn.isComplete && _stand(inn) != null) head.add(_stand(inn)!);
    }
    return [
      ...head,
      ?_pp(inn),
      ?_last5(inn),
      _bound(inn),
      if (inn.legalBalls > 0) ['Dot %', '${(_dotBalls(inn) * 100 / inn.legalBalls).round()}%'],
    ];
  }

  /// Runs off the bat from one ball.
  static int _offBat(Ball b) => b.extra == Extra.none || (b.extra == Extra.noBall && b.nbRunsAs == Extra.none) ? b.runs : 0;

  /// The score after the first [legal] legal balls.
  static int _scoreAt(Innings inn, int legal) {
    var s = 0;
    for (final l in inn.log) {
      if (l.legalBallsBefore < legal) s = l.score;
    }
    return s;
  }

  static String _phase(Innings inn, int from, int to) =>
      '${_scoreAt(inn, to) - _scoreAt(inn, from)}/${_wktsAfter(inn, to) - _wktsAfter(inn, from)}';

  static List<String>? _pp(Innings inn) {
    final pp = _powerplay(inn.rules.overs) * inn.rules.ballsPerOver;
    if (pp == 0 || inn.legalBalls == 0) return null;
    return ['Powerplay', _phase(inn, 0, math.min(pp, inn.legalBalls))];
  }

  static List<String>? _last5(Innings inn) {
    final five = 5 * inn.rules.ballsPerOver;
    if (inn.legalBalls < five + inn.rules.ballsPerOver) return null;
    return ['Last 5 ov', _phase(inn, inn.legalBalls - five, inn.legalBalls)];
  }

  static List<String> _bound(Innings inn) {
    var f = 0, s = 0;
    for (final c in inn.batters.values) {
      f += c.fours;
      s += c.sixes;
    }
    return ['4s / 6s', '$f / $s'];
  }

  static List<String>? _stand(Innings inn) {
    final p = inn.currentPartnership;
    if (p == null || inn.isComplete) return null;
    return ["P'ship", '${p.runs} (${p.balls})'];
  }

  static int _dotBalls(Innings inn) => inn.log.where((l) => l.ball.legal && l.ball.total == 0).length;

  /// Boundary share and dot share of one batter's innings.
  static List<List<String>> _batterFacts(BatterCard c, List<int> byBall) => [
        if (c.runs > 0) ['Boundary %', '${((c.fours * 4 + c.sixes * 6) * 100 / c.runs).round()}%'],
        if (byBall.isNotEmpty) ['Dot %', '${(byBall.where((r) => r == 0).length * 100 / byBall.length).round()}%'],
      ];

  /// Fours and sixes hit in the [i]th partnership.
  static (int, int) _standBoundaries(Innings inn, int i) {
    var f = 0, s = 0, wk = 0;
    for (final l in inn.log) {
      final at = math.min(wk, inn.partnerships.length - 1);
      wk = l.wickets;
      if (at != i || !l.ball.boundary) continue;
      final off = _offBat(l.ball);
      if (off == 4) f++;
      if (off == 6) s++;
    }
    return (f, s);
  }

  static int _wktsAfter(Innings inn, int legal) =>
      inn.log.where((l) => l.legalBallsBefore < legal && l.ball.wicket?.countsAsWicket == true).length;

  static int _powerplay(int overs) => overs >= 20 ? 6 : overs >= 10 ? 3 : overs >= 6 ? 2 : 0;
}

/// Score after each completed over (cum[0] = 0), the runs in each over and
/// which overs had a wicket (0-based). A part over adds its score to [cum].
class _Worm {
  final List<int> cum, perOver, wicketOvers;
  _Worm(this.cum, this.perOver, this.wicketOvers);
}

_Worm _worm(Innings inn) {
  final cum = <int>[0], per = <int>[], wk = <int>[];
  var lastW = 0, overW = false;
  for (final l in inn.log) {
    if (l.wickets > lastW) overW = true;
    lastW = l.wickets;
    if (l.endOfOver) {
      per.add(l.score - cum.last);
      if (overW) wk.add(per.length - 1);
      cum.add(l.score);
      overW = false;
    }
  }
  return _Worm(cum, per, wk);
}

String _overs(int legal, int bpo) => '${legal ~/ bpo}${legal % bpo == 0 ? '' : '.${legal % bpo}'}';
String _first(String name) => name.trim().split(RegExp(r'\s+')).first;
String _initials(String name) {
  final w = name.trim().split(RegExp(r'\s+')).where((s) => s.isNotEmpty).toList();
  if (w.isEmpty) return '';
  if (w.length == 1) return w.first.substring(0, math.min(3, w.first.length)).toUpperCase();
  return w.take(3).map((s) => s[0]).join().toUpperCase();
}

String _nth(int n) {
  if (n % 100 >= 11 && n % 100 <= 13) return '${n}th';
  return switch (n % 10) { 1 => '${n}st', 2 => '${n}nd', 3 => '${n}rd', _ => '${n}th' };
}
