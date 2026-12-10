import '../models/models.dart';

/// The headline numbers of one innings, worked out from the match alone (no
/// network), so the app's innings summary, the PDF scorecard and the public
/// page all show the same thing.
class InningsFacts {
  /// "Mahtab 40* (9)", or null before the first ball.
  final String? topScore;

  /// "Shariq 2-0 (0.2)", or null before the first ball.
  final String? bestBowling;
  final int fours, sixes, extras;

  const InningsFacts({this.topScore, this.bestBowling, this.fours = 0, this.sixes = 0, this.extras = 0});

  factory InningsFacts.of(MatchRecord m, int n) {
    final i = m.inningsAt(n);
    final bpo = i.rules.ballsPerOver;
    String? top, best;
    if (i.batters.isNotEmpty) {
      final c = i.batters.values.reduce((a, b) => b.runs > a.runs || (b.runs == a.runs && b.balls < a.balls) ? b : a);
      top = '${m.playerName(c.id)} ${c.runs}${c.isOut ? '' : '*'} (${c.balls})';
    }
    if (i.bowlers.isNotEmpty) {
      final b = i.bowlers.values.reduce(
        (a, b) => b.wickets > a.wickets || (b.wickets == a.wickets && b.runs < a.runs) ? b : a,
      );
      best = '${m.playerName(b.id)} ${b.wickets}-${b.runs} (${b.overs(bpo)})';
    }
    return InningsFacts(
      topScore: top,
      bestBowling: best,
      fours: i.batters.values.fold<int>(0, (a, b) => a + b.fours),
      sixes: i.batters.values.fold<int>(0, (a, b) => a + b.sixes),
      extras: i.extras.total,
    );
  }
}

enum InningsLineKind {
  /// First of a pair, over: [runs] is the target, [balls] the chase length.
  target,

  /// A chase in progress: [runs] still needed from [balls], at [rate].
  need,

  /// The pair that decided the match: [text] is the result.
  result,

  /// A pair that ended level (a Super Over followed, or it ended tied).
  level,

  /// An earlier pair won outright: [team] won by [runs] runs or [wickets].
  won,
}

/// What to say under the score of innings [n], or null when there is nothing
/// yet (the first innings still going, a chase not started).
class InningsLine {
  final InningsLineKind kind;
  final String team;
  final int runs;
  final int? balls;
  final int? wickets;
  final double? rate;
  final String text;
  final bool superOver;

  const InningsLine(
    this.kind, {
    this.team = '',
    this.runs = 0,
    this.balls,
    this.wickets,
    this.rate,
    this.text = '',
    this.superOver = false,
  });

  static InningsLine? of(MatchRecord m, int n) {
    final i = m.inningsAt(n);
    final so = MatchRecord.isSuperOver(n);
    if (n.isEven) {
      if (!i.isComplete || i.events.isEmpty) return null;
      final next = m.rulesFor(n + 1);
      final balls = so ? next.ballsPerOver : next.overs * next.ballsPerOver;
      return InningsLine(
        InningsLineKind.target,
        team: m.team(m.battingSide(n + 1)),
        runs: i.score + 1,
        balls: balls > 0 ? balls : null,
        superOver: so,
      );
    }
    if (i.events.isEmpty) return null;
    if (!i.isComplete) {
      return InningsLine(
        InningsLineKind.need,
        team: m.team(m.battingSide(n)),
        runs: i.runsNeeded ?? 0,
        balls: i.ballsLeft,
        rate: i.requiredRate,
        superOver: so,
      );
    }
    final last = n == m.innings.length - 1;
    if (last && m.result.isNotEmpty) return InningsLine(InningsLineKind.result, text: m.result, superOver: so);
    final first = m.inningsAt(n - 1);
    if (first.score == i.score) return InningsLine(InningsLineKind.level, superOver: so);
    final chased = i.score > first.score;
    return InningsLine(
      InningsLineKind.won,
      team: m.team(chased ? m.battingSide(n) : m.battingSide(n - 1)),
      runs: chased ? 0 : first.score - i.score,
      wickets: chased ? i.wicketLimit - i.wickets : null,
      superOver: so,
    );
  }

  /// English, for the PDF.
  (String, String?) get english => switch (kind) {
    InningsLineKind.target => ('Target $runs', balls == null ? null : '$team to chase in $balls balls'),
    InningsLineKind.need => (
      '$team need $runs to win',
      balls != null && rate != null ? 'from $balls balls · required rate ${rate!.toStringAsFixed(2)}' : null,
    ),
    InningsLineKind.result => (text, null),
    InningsLineKind.level => (superOver ? 'Super Over tied' : 'Match tied', null),
    InningsLineKind.won => (
      wickets != null
          ? '$team won by $wickets wicket${wickets == 1 ? '' : 's'}'
          : '$team won by $runs run${runs == 1 ? '' : 's'}',
      null,
    ),
  };
}
