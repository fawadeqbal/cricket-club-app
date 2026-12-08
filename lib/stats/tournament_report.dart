import '../models/models.dart';
import '../tournament/bracket.dart';
import 'stats.dart';

/// A team innings in a tournament, from the fixture list.
class TeamInnings {
  final String teamId, oppId;
  final int runs, wkts, balls;
  final Fixture fixture;
  const TeamInnings(this.teamId, this.oppId, this.runs, this.wkts, this.balls, this.fixture);
  String get overs => '${balls ~/ 6}${balls % 6 == 0 ? '' : '.${balls % 6}'}';
  String get score => '$runs/$wkts';
}

/// Numbers for one team across the tournament.
class TeamRecord {
  final String teamId;
  int played = 0, won = 0, lost = 0, tied = 0, noResult = 0;
  int runsFor = 0, runsAgainst = 0;
  TeamInnings? highest;
  TeamRecord(this.teamId);
}

/// Everything the tournament report shows, worked out once.
class TournamentReport {
  final Tournament t;
  final Map<String, PlayerStats> stats;
  final String Function(String id) playerName;
  final String Function(String id) teamOf;

  TournamentReport(this.t, this.stats, {required this.playerName, required this.teamOf}) {
    for (final f in t.fixtures.where((f) => f.status == 'done')) {
      done.add(f);
      if (f.winner == 'nr' && f.aBalls == 0 && f.bBalls == 0) continue;
      if (f.aBalls > 0 || f.aRuns > 0) innings.add(TeamInnings(f.teamA, f.teamB, f.aRuns, f.aWkts, f.aBalls, f));
      if (f.bBalls > 0 || f.bRuns > 0) innings.add(TeamInnings(f.teamB, f.teamA, f.bRuns, f.bWkts, f.bBalls, f));
    }
    for (final tm in t.teams) {
      teams[tm.id] = TeamRecord(tm.id);
    }
    for (final f in done) {
      final a = teams[f.teamA], b = teams[f.teamB];
      if (a == null || b == null) continue;
      a.played++;
      b.played++;
      if (f.winner == 'nr') {
        a.noResult++;
        b.noResult++;
      } else if (f.winner == 'tie') {
        a.tied++;
        b.tied++;
      } else if (f.winner == f.teamA) {
        a.won++;
        b.lost++;
      } else if (f.winner == f.teamB) {
        b.won++;
        a.lost++;
      }
      a
        ..runsFor += f.aRuns
        ..runsAgainst += f.bRuns;
      b
        ..runsFor += f.bRuns
        ..runsAgainst += f.aRuns;
    }
    for (final i in innings) {
      final r = teams[i.teamId];
      if (r != null && (r.highest == null || i.runs > r.highest!.runs)) r.highest = i;
    }
  }

  final List<Fixture> done = [];
  final List<TeamInnings> innings = [];
  final Map<String, TeamRecord> teams = {};

  int get matchesTotal => t.fixtures.length;
  int get matchesPlayed => done.length;
  int get totalRuns => innings.fold(0, (s, i) => s + i.runs);
  int get totalWickets => innings.fold(0, (s, i) => s + i.wkts);
  int get totalFours => stats.values.fold(0, (s, p) => s + p.fours);
  int get totalSixes => stats.values.fold(0, (s, p) => s + p.sixes);
  int get fifties => stats.values.fold(0, (s, p) => s + p.fifties);
  int get hundreds => stats.values.fold(0, (s, p) => s + p.hundreds);
  bool get hasPlayerStats => stats.isNotEmpty;

  String? get championId => champion(t);
  String? get runnerUpId => runnerUp(t);

  TeamInnings? get highestTotal =>
      innings.isEmpty ? null : innings.reduce((a, b) => b.runs > a.runs ? b : a);

  /// Lowest total by a side that was bowled out or batted its overs.
  TeamInnings? get lowestTotal {
    final l = innings.where((i) => i.wkts >= 10 || i.balls >= t.overs * 6 || i.fixture.aAllOut || i.fixture.bAllOut).toList();
    final pool = l.isEmpty ? innings : l;
    return pool.isEmpty ? null : pool.reduce((a, b) => b.runs < a.runs ? b : a);
  }

  /// Best single innings by a batter.
  PlayerMatch? get highestScore {
    PlayerMatch? best;
    for (final p in stats.values) {
      for (final l in p.lines.where((l) => l.batted)) {
        if (best == null || l.runs > best.runs || (l.runs == best.runs && l.balls < best.balls)) best = l;
      }
    }
    return best;
  }

  /// Best bowling figures in one match.
  PlayerMatch? get bestFigures {
    PlayerMatch? best;
    for (final p in stats.values) {
      final b = p.bestSpell;
      if (b == null || b.wickets == 0) continue;
      if (best == null || b.wickets > best.wickets || (b.wickets == best.wickets && b.bowlRuns < best.bowlRuns)) best = b;
    }
    return best;
  }

  TournamentAwardPicks get awards => tournamentAwards(stats);

  /// Award winner for [key], honouring the organiser's picks.
  String? awardPlayer(String key) => t.awards[key] ?? switch (key) {
        'pot' => awards.playerOfTournament?.playerId,
        'top_runs' => awards.topRuns?.playerId,
        'top_wickets' => awards.topWickets?.playerId,
        'best_bowling' => awards.bestBowling?.playerId,
        'most_sixes' => awards.mostSixes?.playerId,
        _ => null,
      };

  List<PlayerStats> get batting => stats.values.where((p) => p.innings > 0).toList()
    ..sort((a, b) {
      final c = b.runs.compareTo(a.runs);
      return c != 0 ? c : b.strikeRate.compareTo(a.strikeRate);
    });

  List<PlayerStats> get bowling => stats.values.where((p) => p.bowlBalls > 0).toList()
    ..sort((a, b) {
      final c = b.wickets.compareTo(a.wickets);
      return c != 0 ? c : (a.economy ?? 99).compareTo(b.economy ?? 99);
    });

  List<PlayerStats> get fielding =>
      stats.values.where((p) => p.catches + p.stumpings + p.runOuts > 0).toList()
        ..sort((a, b) => (b.catches + b.stumpings + b.runOuts).compareTo(a.catches + a.stumpings + a.runOuts));

  /// "Lions beat Eagles by 24 runs"-style result line for a fixture.
  String resultLine(Fixture f) {
    final a = t.teamName(f.teamA), b = t.teamName(f.teamB);
    final sc = '$a ${f.aRuns}/${f.aWkts} v $b ${f.bRuns}/${f.bWkts}';
    final w = f.winner;
    if (w == 'nr') return '$a v $b: no result';
    if (w == 'tie') return '$sc: tied';
    if (w == null || w.isEmpty) return sc;
    final level = f.aRuns == f.bRuns;
    return '$sc: ${t.teamName(w)} won${level ? ' (after a tie)' : ''}';
  }

  /// Short text for WhatsApp.
  String whatsappText() {
    final b = StringBuffer('*${t.name}*\n');
    b.writeln('${t.teams.length} teams · ${t.overs} overs · $matchesPlayed of $matchesTotal matches played');
    final ch = championId, ru = runnerUpId;
    if (ch != null) b.writeln('🏆 Champions: ${t.teamName(ch)}');
    if (ru != null) b.writeln('Runners-up: ${t.teamName(ru)}');
    b.writeln();
    b.writeln('Runs $totalRuns · Wickets $totalWickets${hasPlayerStats ? ' · 4s $totalFours · 6s $totalSixes' : ''}');
    final hs = highestTotal;
    if (hs != null) b.writeln('Highest total: ${t.teamName(hs.teamId)} ${hs.score} v ${t.teamName(hs.oppId)}');
    final hi = highestScore;
    if (hi != null) b.writeln('Highest score: ${playerName(hi.playerId)} ${hi.battingLine}');
    final bf = bestFigures;
    if (bf != null) b.writeln('Best bowling: ${playerName(bf.playerId)} ${bf.wickets}/${bf.bowlRuns}');
    if (batting.isNotEmpty) {
      b.writeln('\n*Top run scorers*');
      for (final (i, p) in batting.take(5).indexed) {
        b.writeln('${i + 1}. ${playerName(p.playerId)} ${p.runs} (avg ${fmt1(p.average)}, SR ${p.strikeRate.toStringAsFixed(1)})');
      }
    }
    if (bowling.any((p) => p.wickets > 0)) {
      b.writeln('\n*Top wicket takers*');
      for (final (i, p) in bowling.where((p) => p.wickets > 0).take(5).indexed) {
        b.writeln('${i + 1}. ${playerName(p.playerId)} ${p.wickets} wkts (econ ${fmt2(p.economy)}, best ${p.bestBowling})');
      }
    }
    final pot = awardPlayer('pot');
    if (pot != null && t.awardsPublished) b.writeln('\nPlayer of the tournament: ${playerName(pot)}');
    return b.toString().trim();
  }
}

/// One player's tournament: totals plus a line per match.
class PlayerTournamentReport {
  final Tournament t;
  final PlayerStats p;
  final String name, team;
  PlayerTournamentReport(this.t, this.p, {required this.name, required this.team});

  List<PlayerMatch> get matches => p.lines.toList()..sort((a, b) => a.match.startsAt.compareTo(b.match.startsAt));

  String whatsappText() {
    final b = StringBuffer('*$name* · ${t.name}\n');
    if (team.isNotEmpty) b.writeln(team);
    b.writeln('${p.matches} matches');
    if (p.innings > 0) {
      b.writeln('Batting: ${p.runs} runs, HS ${p.best}, avg ${fmt1(p.average)}, SR ${p.strikeRate.toStringAsFixed(1)}, '
          '4s ${p.fours}, 6s ${p.sixes}');
    }
    if (p.bowlBalls > 0) {
      b.writeln('Bowling: ${p.wickets} wkts, ${p.oversText} ov, best ${p.bestBowling}, econ ${fmt2(p.economy)}');
    }
    if (p.catches + p.stumpings + p.runOuts > 0) {
      b.writeln('Fielding: ${p.catches} ct, ${p.stumpings} st, ${p.runOuts} run outs');
    }
    b.writeln();
    for (final l in matches) {
      b.writeln('v ${l.match.team(l.match.other(l.side))}: ${l.summary}');
    }
    return b.toString().trim();
  }
}
