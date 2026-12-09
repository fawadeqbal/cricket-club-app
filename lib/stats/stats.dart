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
    for (final b in inn.log) {
      final w = b.ball.wicket;
      if (w == null) continue;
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
  return lines.values.toList();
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
