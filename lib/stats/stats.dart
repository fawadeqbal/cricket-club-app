import 'dart:math' as math;

import '../models/models.dart';
import '../scoring/engine.dart';

/// One player's numbers in one match, worked out from the ball log.
class PlayerMatch {
  final MatchRecord match;
  final String side; // 'A' | 'B'
  final String playerId;
  bool batted = false, out = false;
  Dismissal? how;
  int runs = 0, balls = 0, fours = 0, sixes = 0;
  int bowlBalls = 0, bowlRuns = 0, wickets = 0, maidens = 0;
  int catches = 0, stumpings = 0, runOuts = 0;
  int bpo = 6;

  // From the ball log. Batting: balls faced by run value, and by phase
  // (powerplay, middle, death). Bowling: what each delivery went for.
  int dots = 0, ones = 0, twos = 0, threes = 0;
  final List<int> phaseRuns = [0, 0, 0], phaseBalls = [0, 0, 0];
  int bowlDots = 0, bowlBoundaries = 0, bowlExtras = 0, bowlSingles = 0;
  final List<int> bowlPhaseRuns = [0, 0, 0], bowlPhaseBalls = [0, 0, 0];
  final Map<Dismissal, int> wicketKinds = {};
  /// Scoring shots with a recorded direction: (degrees, runs off the bat,
  /// distance in percent of the way to the rope, when tapped).
  final List<(int, int, int?)> shots = [];
  PlayerMatch(this.match, this.side, this.playerId);

  bool get bowled => bowlBalls > 0 || bowlRuns > 0;
  double get strikeRate => balls == 0 ? 0 : runs * 100 / balls;
  double get economy => bowlBalls == 0 ? 0 : bowlRuns * bpo / bowlBalls;
  String get oversText => '${bowlBalls ~/ bpo}${bowlBalls % bpo == 0 ? '' : '.${bowlBalls % bpo}'}';
  bool get won => match.winnerSide == side;

  /// "54 (38)", "41* (28)" or "did not bat".
  String get battingLine => batted ? '$runs${out ? '' : '*'} ($balls)' : 'did not bat';

  /// "4-0-31-2" (overs-maidens-runs-wickets).
  String get bowlingLine => '$oversText-$maidens-$bowlRuns-$wickets';

  /// Short summary for award lists: "54 (38) · 1 catch".
  String get summary {
    final parts = <String>[];
    if (batted) parts.add(battingLine);
    if (bowled) parts.add(bowlingLine);
    if (catches > 0) parts.add('$catches catch${catches == 1 ? '' : 'es'}');
    if (stumpings > 0) parts.add('$stumpings stumping${stumpings == 1 ? '' : 's'}');
    if (runOuts > 0) parts.add('$runOuts run out${runOuts == 1 ? '' : 's'}');
    return parts.isEmpty ? 'played' : parts.join(' · ');
  }

  /// Player of the match points: 1 per run, +2 per four, +4 per six,
  /// 25 per wicket, 10 per catch or stumping, 5 per run out, a strike-rate
  /// bonus (from 10 balls) and an economy bonus (from 2 overs).
  /// The winning side gets a 10% boost.
  int get points {
    var p = runs + 2 * fours + 4 * sixes + 25 * wickets + 10 * (catches + stumpings) + 5 * runOuts;
    if (balls >= 10) p += ((strikeRate - 100) / 5).clamp(0, 20).round();
    if (bowlBalls >= 2 * bpo) p += ((8 - economy) * 3).clamp(0, 15).round() + 5 * maidens;
    return (won ? p * 1.1 : p).round();
  }
}

/// Lines for every player in a match (batting, bowling and fielding).
List<PlayerMatch> matchLines(MatchRecord m) {
  final lines = <String, PlayerMatch>{};
  PlayerMatch line(String id) {
    final side = m.sideOf(id) ?? 'A';
    return lines.putIfAbsent(id, () => PlayerMatch(m, side, id)..bpo = m.ballsPerOver);
  }

  for (final p in [...m.squadA, ...m.squadB]) {
    line(p.id);
  }
  // A Super Over decides the result but doesn't count in players' figures.
  for (var n = 0; n < m.mainInnings; n++) {
    final inn = m.inningsAt(n);
    inn.batters.forEach((id, c) {
      final l = line(id);
      l.batted = true;
      l.runs += c.runs;
      l.balls += c.balls;
      l.fours += c.fours;
      l.sixes += c.sixes;
      l.out = c.isOut;
      l.how = c.how;
    });
    inn.bowlers.forEach((id, c) {
      final l = line(id);
      l.bowlBalls += c.legalBalls;
      l.bowlRuns += c.runs;
      l.wickets += c.wickets;
      l.maidens += c.maidens;
    });
    final bpo = inn.rules.ballsPerOver;
    for (final b in inn.log) {
      final ball = b.ball;
      final ph = phaseOf(b.legalBallsBefore ~/ bpo, inn.rules.overs);
      // Batting: every delivery but a wide is a ball faced.
      if (ball.extra != Extra.wide) {
        final bat = line(b.striker);
        final offBat = ball.extra == Extra.none || (ball.extra == Extra.noBall && ball.nbRunsAs == Extra.none)
            ? ball.runs
            : 0;
        if (offBat == 0) {
          bat.dots++;
        } else if (!ball.boundary) {
          if (offBat == 1) bat.ones++;
          if (offBat == 2) bat.twos++;
          if (offBat >= 3) bat.threes++;
        }
        if (offBat > 0 && ball.dir != null) bat.shots.add((ball.dir!, offBat, offBat >= 4 ? null : ball.dist));
        if (ph != null) {
          bat.phaseRuns[ph] += offBat;
          bat.phaseBalls[ph]++;
        }
      }
      // Bowling: runs that count against the bowler.
      final bw = line(b.bowler);
      final toBowler = switch (ball.extra) {
        Extra.none => ball.runs,
        Extra.wide => 1 + ball.runs,
        Extra.noBall => 1 + (ball.nbRunsAs == Extra.none ? ball.runs : 0),
        _ => 0,
      };
      if (ball.legal && toBowler == 0) bw.bowlDots++;
      if (ball.boundary && (ball.extra == Extra.none || ball.extra == Extra.noBall)) bw.bowlBoundaries++;
      if (!ball.legal) bw.bowlExtras++;
      if (ball.legal && toBowler > 0 && !ball.boundary) bw.bowlSingles++;
      if (ph != null) {
        bw.bowlPhaseRuns[ph] += toBowler;
        if (ball.legal) bw.bowlPhaseBalls[ph]++;
      }
      final w = ball.wicket;
      if (w == null) continue;
      if (w.bowlerCredit) bw.wicketKinds[w] = (bw.wicketKinds[w] ?? 0) + 1;
      switch (w) {
        case Dismissal.caught:
          line(b.ball.fielder ?? b.bowler).catches++;
        case Dismissal.stumped:
          if (b.ball.fielder != null) line(b.ball.fielder!).stumpings++;
        case Dismissal.runOut:
          if (b.ball.fielder != null) line(b.ball.fielder!).runOuts++;
        default:
          break;
      }
    }
  }
  // Balls saved without a bowler or batter count in the score, not for anyone.
  lines.remove(Innings.unknown);
  return lines.values.toList();
}

/// Which part of an innings over [over] (from 0) is in: 0 powerplay,
/// 1 middle, 2 death. Powerplay is the first 30% of the overs (6 of 20),
/// death the last 20% (4 of 20). Null for unlimited overs.
int? phaseOf(int over, int overs) {
  if (overs <= 0) return null;
  final pp = math.max(1, (overs * 0.3).round());
  final death = math.max(1, (overs * 0.2).round());
  if (over < pp) return 0;
  if (over >= overs - death) return 2;
  return 1;
}

/// Players ranked for player of the match, best first.
List<PlayerMatch> pomRanking(MatchRecord m) {
  final l = matchLines(m).where((x) => x.batted || x.bowled || x.catches + x.stumpings + x.runOuts > 0).toList()
    ..sort((a, b) => b.points.compareTo(a.points));
  return l;
}

/// Which matches to count.
class StatsScope {
  final String kind; // all | friendlies | tournaments | tournament
  final String? tournamentId;
  final int? year;
  const StatsScope.all({this.year})
      : kind = 'all',
        tournamentId = null;
  const StatsScope.friendlies({this.year})
      : kind = 'friendlies',
        tournamentId = null;
  const StatsScope.tournaments({this.year})
      : kind = 'tournaments',
        tournamentId = null;
  const StatsScope.tournament(String id)
      : kind = 'tournament',
        tournamentId = id,
        year = null;

  bool includes(MatchRecord m) {
    if (year != null && m.startsAt.year != year) return false;
    return switch (kind) {
      'friendlies' => m.tournamentId == null,
      'tournaments' => m.tournamentId != null,
      'tournament' => m.tournamentId == tournamentId,
      _ => true,
    };
  }

  @override
  bool operator ==(Object other) =>
      other is StatsScope && other.kind == kind && other.tournamentId == tournamentId && other.year == year;
  @override
  int get hashCode => Object.hash(kind, tournamentId, year);
}

/// Career numbers for one player.
class PlayerStats {
  final String playerId;
  final List<PlayerMatch> lines = [];
  PlayerStats(this.playerId);

  int get matches => lines.map((l) => l.match.id).toSet().length;
  Iterable<PlayerMatch> get _bat => lines.where((l) => l.batted);
  Iterable<PlayerMatch> get _bowl => lines.where((l) => l.bowled);

  int get innings => _bat.length;
  int get notOuts => _bat.where((l) => !l.out).length;
  int get runs => _bat.fold(0, (s, l) => s + l.runs);
  int get balls => _bat.fold(0, (s, l) => s + l.balls);
  int get fours => _bat.fold(0, (s, l) => s + l.fours);
  int get sixes => _bat.fold(0, (s, l) => s + l.sixes);
  int get fifties => _bat.where((l) => l.runs >= 50 && l.runs < 100).length;
  int get hundreds => _bat.where((l) => l.runs >= 100).length;
  double? get average => innings - notOuts == 0 ? null : runs / (innings - notOuts);
  double get strikeRate => balls == 0 ? 0 : runs * 100 / balls;
  String get best {
    if (_bat.isEmpty) return '-';
    final b = _bat.reduce((a, c) => c.runs > a.runs || (c.runs == a.runs && !c.out && a.out) ? c : a);
    return '${b.runs}${b.out ? '' : '*'}';
  }

  int get bowlInnings => _bowl.length;
  int get bowlBalls => _bowl.fold(0, (s, l) => s + l.bowlBalls);
  int get bowlRuns => _bowl.fold(0, (s, l) => s + l.bowlRuns);
  int get wickets => _bowl.fold(0, (s, l) => s + l.wickets);
  int get maidens => _bowl.fold(0, (s, l) => s + l.maidens);
  int get bpo => lines.isEmpty ? 6 : lines.first.bpo;
  String get oversText => '${bowlBalls ~/ bpo}${bowlBalls % bpo == 0 ? '' : '.${bowlBalls % bpo}'}';
  double? get economy => bowlBalls == 0 ? null : bowlRuns * bpo / bowlBalls;
  double? get bowlAverage => wickets == 0 ? null : bowlRuns / wickets;
  double? get bowlStrikeRate => wickets == 0 ? null : bowlBalls / wickets;
  PlayerMatch? get bestSpell => _bowl.isEmpty
      ? null
      : _bowl.reduce((a, c) => c.wickets > a.wickets || (c.wickets == a.wickets && c.bowlRuns < a.bowlRuns) ? c : a);
  String get bestBowling => bestSpell == null ? '-' : '${bestSpell!.wickets}/${bestSpell!.bowlRuns}';

  int _sum(int Function(PlayerMatch) f, [Iterable<PlayerMatch>? of]) => (of ?? lines).fold(0, (s, l) => s + f(l));
  int get dots => _sum((l) => l.dots, _bat);
  int get ones => _sum((l) => l.ones, _bat);
  int get twos => _sum((l) => l.twos, _bat);
  int get threes => _sum((l) => l.threes, _bat);
  int get thirties => _bat.where((l) => l.runs >= 30).length;
  int get twenties => _bat.where((l) => l.runs >= 20).length;
  /// Every scoring shot with a recorded direction, for the wagon wheel.
  List<(int, int, int?)> get shots => [for (final l in _bat) ...l.shots];
  List<int> get phaseRuns => [for (var i = 0; i < 3; i++) _sum((l) => l.phaseRuns[i], _bat)];
  List<int> get phaseBalls => [for (var i = 0; i < 3; i++) _sum((l) => l.phaseBalls[i], _bat)];
  int get bowlDots => _sum((l) => l.bowlDots, _bowl);
  int get bowlBoundaries => _sum((l) => l.bowlBoundaries, _bowl);
  int get bowlExtras => _sum((l) => l.bowlExtras, _bowl);
  int get bowlSingles => _sum((l) => l.bowlSingles, _bowl);
  List<int> get bowlPhaseRuns => [for (var i = 0; i < 3; i++) _sum((l) => l.bowlPhaseRuns[i], _bowl)];
  List<int> get bowlPhaseBalls => [for (var i = 0; i < 3; i++) _sum((l) => l.bowlPhaseBalls[i], _bowl)];

  /// How the player got out, most common first.
  Map<Dismissal, int> get outs {
    final m = <Dismissal, int>{};
    for (final l in _bat) {
      if (l.out && l.how != null) m[l.how!] = (m[l.how!] ?? 0) + 1;
    }
    return m;
  }

  /// How the player took wickets (bowler's credit only).
  Map<Dismissal, int> get wicketKinds {
    final m = <Dismissal, int>{};
    for (final l in _bowl) {
      l.wicketKinds.forEach((k, v) => m[k] = (m[k] ?? 0) + v);
    }
    return m;
  }

  /// Wins in matches played, as a share (0 to 1); null before any result.
  double? get winRate {
    final decided = {for (final l in lines) if (l.match.winnerSide != null) l.match.id: l.won};
    if (decided.isEmpty) return null;
    return decided.values.where((w) => w).length / decided.length;
  }

  int get catches => lines.fold(0, (s, l) => s + l.catches);
  int get stumpings => lines.fold(0, (s, l) => s + l.stumpings);
  int get runOuts => lines.fold(0, (s, l) => s + l.runOuts);
  int get points => lines.fold(0, (s, l) => s + l.points);
}

/// Works out stats for every player across completed matches.
/// [resolve] maps a merged player id to the player it was merged into.
Map<String, PlayerStats> playerStats(
  Iterable<MatchRecord> matches, {
  StatsScope scope = const StatsScope.all(),
  String Function(String id)? resolve,
}) {
  final out = <String, PlayerStats>{};
  for (final m in matches) {
    if (m.status != MatchStatus.completed || m.innings.isEmpty || !scope.includes(m)) continue;
    for (final l in matchLines(m)) {
      final id = resolve == null ? l.playerId : resolve(l.playerId);
      out.putIfAbsent(id, () => PlayerStats(id)).lines.add(l);
    }
  }
  return out;
}

String fmt1(double? v) => v == null ? '-' : v.toStringAsFixed(1);
String fmt2(double? v) => v == null ? '-' : v.toStringAsFixed(2);

/// Leaderboard categories.
enum Board { runs, wickets, strikeRate, economy, sixes }

List<PlayerStats> leaderboard(Map<String, PlayerStats> stats, Board b, {Iterable<String>? only}) {
  var l = stats.values.where((s) => only == null || only.contains(s.playerId)).toList();
  switch (b) {
    case Board.runs:
      l = l.where((s) => s.innings > 0).toList()..sort((a, c) => c.runs.compareTo(a.runs));
    case Board.wickets:
      l = l.where((s) => s.bowlBalls > 0).toList()
        ..sort((a, c) {
          final w = c.wickets.compareTo(a.wickets);
          return w != 0 ? w : (a.economy ?? 99).compareTo(c.economy ?? 99);
        });
    case Board.strikeRate:
      l = l.where((s) => s.balls >= 20).toList()..sort((a, c) => c.strikeRate.compareTo(a.strikeRate));
    case Board.economy:
      l = l.where((s) => s.bowlBalls >= 12).toList()..sort((a, c) => a.economy!.compareTo(c.economy!));
    case Board.sixes:
      l = l.where((s) => s.sixes > 0).toList()..sort((a, c) => c.sixes.compareTo(a.sixes));
  }
  return l;
}

/// Tournament awards worked out from its scored matches.
class TournamentAwardPicks {
  final PlayerStats? playerOfTournament, topRuns, topWickets, mostSixes;
  final PlayerMatch? bestBowling;
  const TournamentAwardPicks({this.playerOfTournament, this.topRuns, this.topWickets, this.mostSixes, this.bestBowling});
}

TournamentAwardPicks tournamentAwards(Map<String, PlayerStats> stats) {
  if (stats.isEmpty) return const TournamentAwardPicks();
  final all = stats.values.toList();
  PlayerStats? top(int Function(PlayerStats) f) {
    final l = all.where((s) => f(s) > 0).toList()..sort((a, b) => f(b).compareTo(f(a)));
    return l.isEmpty ? null : l.first;
  }

  final wk = leaderboard(stats, Board.wickets).where((s) => s.wickets > 0);
  PlayerMatch? best;
  for (final s in all) {
    final b = s.bestSpell;
    if (b == null || b.wickets == 0) continue;
    if (best == null || b.wickets > best.wickets || (b.wickets == best.wickets && b.bowlRuns < best.bowlRuns)) {
      best = b;
    }
  }
  return TournamentAwardPicks(
    playerOfTournament: top((s) => s.points),
    topRuns: top((s) => s.runs),
    topWickets: wk.isEmpty ? null : wk.first,
    mostSixes: top((s) => s.sixes),
    bestBowling: best,
  );
}

/// The most recent [n] items, newest first.
List<PlayerMatch> recent(PlayerStats s, int n, {bool bowling = false}) {
  final l = s.lines.where((x) => bowling ? x.bowled : true).toList()
    ..sort((a, b) => b.match.startsAt.compareTo(a.match.startsAt));
  return l.sublist(0, math.min(n, l.length));
}

/// Six 0-to-1 scores for the player profile radar: where the player ranks
/// among everyone in [all] who has played (0.5 is the middle of the club).
///   batting      runs per innings
///   bowling      wickets per over bowled, less for a high economy
///   fielding     catches, stumpings and run outs per match
///   consistency  share of innings of 20 or more
///   power        strike rate and boundaries per ball
///   experience   matches played
class PlayerRatings {
  final double batting, bowling, fielding, consistency, power, experience;
  const PlayerRatings(this.batting, this.bowling, this.fielding, this.consistency, this.power, this.experience);
  List<double> get values => [batting, bowling, fielding, consistency, power, experience];
}

PlayerRatings ratingsFor(PlayerStats p, Iterable<PlayerStats> all) {
  final pool = all.where((s) => s.matches > 0).toList();
  if (pool.isEmpty || p.matches == 0) return const PlayerRatings(0, 0, 0, 0, 0, 0);
  double bat(PlayerStats s) => s.innings == 0 ? 0 : s.runs / s.innings;
  double bowl(PlayerStats s) {
    if (s.bowlBalls == 0) return 0;
    final wpo = s.wickets * s.bpo / s.bowlBalls;
    return wpo * 10 + (12 - (s.economy ?? 12)).clamp(0, 12);
  }

  double field(PlayerStats s) => (s.catches + s.stumpings + s.runOuts) / s.matches;
  double cons(PlayerStats s) => s.innings == 0 ? 0 : s.twenties / s.innings;
  double pow(PlayerStats s) => s.balls == 0 ? 0 : s.strikeRate + (s.fours + 2 * s.sixes) * 100 / s.balls;
  double exp(PlayerStats s) => s.matches.toDouble();
  // Share of players this one is ahead of (ties count half).
  double rank(double Function(PlayerStats) f) {
    final v = f(p);
    if (v == 0) return 0;
    var below = 0.0;
    for (final s in pool) {
      final o = f(s);
      if (o < v) below += 1;
      if (o == v) below += 0.5;
    }
    return (below / pool.length).clamp(0.05, 1.0);
  }

  return PlayerRatings(rank(bat), rank(bowl), rank(field), rank(cons), rank(pow), rank(exp));
}

/// A team's record over completed matches it played in [scope].
class TeamStats {
  final String teamId;
  final List<(MatchRecord, String)> games = []; // match, the team's side
  TeamStats(this.teamId);

  int get played => games.length;
  int get won => games.where((g) => g.$1.winnerSide == g.$2).length;
  int get lost => games.where((g) => g.$1.winnerSide != null && g.$1.winnerSide != g.$2).length;
  int get other => played - won - lost;
  double? get winRate => played == 0 ? null : won / played;

  /// Results newest first: 'W', 'L' or '-'.
  List<String> get form {
    final l = [...games]..sort((a, b) => b.$1.startsAt.compareTo(a.$1.startsAt));
    return [
      for (final g in l) g.$1.winnerSide == null ? '-' : (g.$1.winnerSide == g.$2 ? 'W' : 'L'),
    ];
  }

  /// (won, played) when batting first, and when chasing.
  (int, int) _split(bool first) {
    var w = 0, p = 0;
    for (final (m, side) in games) {
      if (m.innings.isEmpty) continue;
      if ((m.battingSide(0) == side) != first) continue;
      p++;
      if (m.winnerSide == side) w++;
    }
    return (w, p);
  }

  (int, int) get battingFirst => _split(true);
  (int, int) get chasing => _split(false);

  /// Runs the team scored in each match (oldest first), with the result.
  List<(MatchRecord, int, bool)> get totals {
    final l = [...games]..sort((a, b) => a.$1.startsAt.compareTo(b.$1.startsAt));
    return [
      for (final (m, side) in l)
        if (m.innings.isNotEmpty)
          (m, [for (var n = 0; n < m.mainInnings; n++) if (m.battingSide(n) == side) m.inningsAt(n).score].fold(0, (a, b) => a + b), m.winnerSide == side),
    ];
  }

  /// Highest and lowest completed totals: (score text, opponent).
  (String, String)? best(bool highest) {
    (int, int, String)? pick;
    for (final (m, side) in games) {
      for (var n = 0; n < m.mainInnings; n++) {
        if (m.battingSide(n) != side) continue;
        final inn = m.inningsAt(n);
        final v = (inn.score, inn.wickets, m.team(m.other(side)));
        if (pick == null || (highest ? v.$1 > pick.$1 : v.$1 < pick.$1)) pick = v;
      }
    }
    if (pick == null) return null;
    return ('${pick.$1}${pick.$2 >= 10 ? '' : '/${pick.$2}'}', pick.$3);
  }

  /// Biggest win by runs, or null.
  int? get biggestWinByRuns {
    int? best;
    for (final (m, side) in games) {
      if (m.winnerSide != side || m.innings.length < 2) continue;
      if (m.battingSide(0) != side) continue;
      final margin = m.inningsAt(0).score - m.inningsAt(1).score;
      if (best == null || margin > best) best = margin;
    }
    return best;
  }
}

/// Team record for [teamId] (matched by the team's name on each side).
TeamStats teamStats(Iterable<MatchRecord> matches, String teamId, String teamName,
    {StatsScope scope = const StatsScope.all()}) {
  final t = TeamStats(teamId);
  for (final m in matches) {
    if (m.status != MatchStatus.completed || m.innings.isEmpty || !scope.includes(m)) continue;
    final side = m.teamAId == teamId || m.teamA == teamName
        ? 'A'
        : m.teamBId == teamId || m.teamB == teamName
            ? 'B'
            : null;
    if (side != null) t.games.add((m, side));
  }
  return t;
}
