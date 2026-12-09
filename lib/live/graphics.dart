import 'dart:math' as math;

import '../models/models.dart';
import '../scoring/engine.dart';

/// Full-size graphics the scorer can put on the live stream on demand, like
/// a TV broadcast: scorecards, the end-of-over card, projections, the chase
/// tracker and the win predictor. The score strip stays on under them.
///
/// Each graphic is plain data ([OverlayGraphic.toJson]) drawn by the camera
/// page (web_public/pub/strip.js).
enum GraphicKind { batting, bowling, over, projected, chase, predictor, summary }

class OverlayGraphic {
  final GraphicKind kind;
  final Map<String, dynamic> data;
  const OverlayGraphic(this.kind, this.data);

  Map<String, dynamic> toJson() => {'kind': kind.name, ...data};

  /// Whether [kind] has something to show for innings [n] of [m] now.
  static bool available(GraphicKind kind, MatchRecord m, int n) {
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
      GraphicKind.summary => m.innings.isNotEmpty && m.inningsAt(0).log.isNotEmpty,
    };
  }

  /// Builds [kind] for innings [n] of [m], or null when there is nothing to show.
  static OverlayGraphic? build(GraphicKind kind, MatchRecord m, int n) {
    if (!available(kind, m, n)) return null;
    return switch (kind) {
      GraphicKind.batting => batting(m, n),
      GraphicKind.bowling => bowling(m, n),
      GraphicKind.over => over(m, n),
      GraphicKind.projected => projected(m, n),
      GraphicKind.chase => chase(m, n),
      GraphicKind.predictor => predictor(m, n),
      GraphicKind.summary => summary(m),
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
    final (foot, footSub) = _footFor(m, n, inn);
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
      'footSub': footSub,
    });
  }

  static OverlayGraphic bowling(MatchRecord m, int n) {
    final inn = m.inningsAt(n);
    final bat = m.battingSide(n), bowl = m.other(bat);
    final bpo = inn.rules.ballsPerOver;
    final dots = <String, int>{};
    for (final l in inn.log) {
      final b = l.ball;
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
            'top': c == best && c.wickets > 0,
            'on': c.id == inn.bowler,
          }
      ],
      'perOver': perOver,
      'wkOvers': w.wicketOvers,
      'facts': [
        if (best != null) ['Best spell', '${_first(m.playerName(best.id))} ${best.wickets}-${best.runs}'],
        if (mostDots != null && mostDots.value > 0) ['Most dots', '${_first(m.playerName(mostDots.key))} ${mostDots.value}'],
        if (big >= 0) ['Biggest over', '${perOver[big]} runs (${_nth(big + 1)})'],
      ],
      'foot': 'Dot balls $totalDots · Extras ${inn.extras.total}',
      'footSub': 'Red dot = wicket in that over',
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
      'foot': 'Solid line is the real innings. Dashed lines show where it ends at each run rate.',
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
      'foot': 'Grey is the $setter innings, blue is the chase. Blue dashes: where the chase ends at its current rate. Red dashes: the target.',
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
      'foot': 'Estimate from runs needed, balls left and wickets in hand. Red dots are wickets.',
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
    final pom = m.awards['pom'];
    final done = m.status == MatchStatus.completed && m.result.isNotEmpty;
    return OverlayGraphic(GraphicKind.summary, {
      'tag': done ? 'RESULT' : 'MATCH SUMMARY',
      'title': done ? m.result : '${m.teamA} v ${m.teamB}',
      'sub': m.format,
      'innings': rows,
      'pom': pom == null ? '' : m.playerName(pom),
      'foot': done ? 'Thanks for watching' : 'Live',
    });
  }

  // ------------------------------------------------------------ helpers

  static (String, String) _footFor(MatchRecord m, int n, Innings inn) {
    if (n.isEven && inn.isComplete && m.status != MatchStatus.completed) {
      final target = inn.score + 1;
      final balls = inn.rules.overs * inn.rules.ballsPerOver;
      final chaser = m.team(m.other(m.battingSide(n)));
      return (
        balls > 0 ? '$chaser need $target from $balls balls' : '$chaser need $target to win',
        balls > 0 ? 'Required rate ${(target * inn.rules.ballsPerOver / balls).toStringAsFixed(2)}' : '',
      );
    }
    if (inn.runsNeeded != null && !inn.isComplete) {
      return (
        'Need ${inn.runsNeeded} from ${inn.ballsLeft ?? '-'} balls',
        inn.requiredRate == null ? '' : 'Required rate ${inn.requiredRate!.toStringAsFixed(2)}',
      );
    }
    final p = inn.currentPartnership;
    return (p == null || inn.isComplete ? '' : 'Partnership ${p.runs} (${p.balls})', 'Run rate ${inn.runRate.toStringAsFixed(2)}');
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
