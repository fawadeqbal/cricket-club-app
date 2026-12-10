import 'dart:convert';

import 'package:cricket_club/data/seed.dart';
import 'package:cricket_club/models/models.dart';
import 'package:cricket_club/services/export_service.dart';
import 'package:cricket_club/stats/stats.dart';
import 'package:cricket_club/stats/tournament_report.dart';
import 'package:cricket_club/tournament/bracket.dart';
import 'package:cricket_club/tournament/stages.dart';
import 'package:flutter_test/flutter_test.dart';

Tournament make(String format, int teams, {int groups = 2, int qualify = 2, int overs = 20}) {
  final t = Tournament(
    id: newId(),
    name: 'Cup',
    format: format,
    overs: overs,
    startsOn: DateTime(2026, 12, 10),
    groupCount: groups,
    qualify: qualify,
    teams: [for (var i = 0; i < teams; i++) TournamentTeam(id: 'T$i', name: 'Team $i')],
  );
  generateFixtures(t, t.startsOn, ['G1', 'G2'], newId: newId);
  return t;
}

/// Like the create screen: teams in [groups] groups down the list (A, B,
/// A, B), then the plan.
Tournament grouped(String format, int teams, {required int groups, int qualify = 2}) {
  final t = Tournament(
    id: newId(),
    name: 'Cup',
    format: format,
    startsOn: DateTime(2026, 12, 10),
    groupCount: groups,
    qualify: qualify,
    teams: [
      for (var i = 0; i < teams; i++) TournamentTeam(id: 'T$i', name: 'Team $i', group: String.fromCharCode(65 + i % groups))
    ],
  );
  generateFixtures(t, t.startsOn, ['G1', 'G2'], newId: newId);
  return t;
}

/// Plays every match that has both teams: the lower team number wins.
void playAll(Tournament t) {
  for (var guard = 0; guard < 20; guard++) {
    resolveBracket(t);
    final ready = t.fixtures.where((f) => f.status != 'done' && f.teamA.isNotEmpty && f.teamB.isNotEmpty).toList();
    if (ready.isEmpty) return;
    for (final f in ready) {
      final aWins = int.parse(f.teamA.substring(1)) < int.parse(f.teamB.substring(1));
      f
        ..status = 'done'
        ..aRuns = aWins ? 150 : 120
        ..aWkts = 5
        ..aBalls = 120
        ..bRuns = aWins ? 120 : 150
        ..bWkts = 6
        ..bBalls = 120
        ..winner = aWins ? f.teamA : f.teamB;
    }
  }
}

void main() {
  test('bracket order keeps seeds 1 and 2 apart until the final', () {
    expect(bracketOrder(4), [1, 4, 2, 3]);
    expect(bracketOrder(8), [1, 8, 4, 5, 2, 7, 3, 6]);
  });

  for (final n in [2, 3, 4, 5, 6, 7, 8, 9, 12, 16, 20]) {
    test('knockout with $n teams runs to one final and a champion', () {
      final t = make('knockout', n);
      expect(t.fixtures.where((f) => f.stage == 'final').length, 1);
      expect(t.fixtures.length, n - 1, reason: 'a knockout of n teams has n - 1 matches');
      playAll(t);
      expect(t.fixtures.every((f) => f.status == 'done'), isTrue);
      expect(champion(t), 'T0');
      expect(runnerUp(t), 'T1', reason: 'top two seeds only meet in the final');
    });
  }

  test('groups and knockouts: 8 teams, 2 groups, top 2 -> semis and final', () {
    final t = make('groups_knockout', 8);
    expect(t.groups, ['A', 'B']);
    expect(t.fixtures.where((f) => f.stage == 'group').length, 12);
    expect(t.fixtures.where((f) => f.stage == 'semi').length, 2);
    expect(t.fixtures.where((f) => f.stage == 'final').length, 1);
    final semis = t.fixtures.where((f) => f.stage == 'semi').toList();
    // Cross-over: A1 v B2 and B1 v A2.
    expect({semis[0].srcA, semis[0].srcB}, {'G:A:1', 'G:B:2'});
    expect({semis[1].srcA, semis[1].srcB}, {'G:B:1', 'G:A:2'});
    // Semis wait for the groups.
    resolveBracket(t);
    expect(semis.every((f) => f.teamA.isEmpty), isTrue);
    playAll(t);
    expect(champion(t), 'T0');
    // Knockouts come after the group stage.
    final lastGroup = t.fixtures.where((f) => f.stage == 'group').map((f) => f.startsAt).reduce((a, b) => a.isAfter(b) ? a : b);
    expect(semis.every((f) => f.startsAt.isAfter(lastGroup)), isTrue);
  });

  test('4 groups, top 2: quarter-finals never pair teams from one group', () {
    final t = make('groups_knockout', 16, groups: 4, qualify: 2);
    final qf = t.fixtures.where((f) => f.stage == 'quarter').toList();
    expect(qf.length, 4);
    for (final f in qf) {
      expect(f.srcA.split(':')[1], isNot(f.srcB.split(':')[1]));
    }
    expect(t.fixtures.where((f) => f.stage == 'semi').length, 2);
    playAll(t);
    expect(champion(t), isNotNull);
  });

  test('3 groups, top 2 (6 teams) -> byes for two group winners', () {
    final t = make('groups_knockout', 9, groups: 3, qualify: 2);
    expect(t.fixtures.where((f) => f.stage == 'quarter').length, 2);
    expect(t.fixtures.where((f) => f.stage == 'semi').length, 2);
    playAll(t);
    expect(t.fixtures.every((f) => f.status == 'done'), isTrue);
    expect(champion(t), isNotNull);
  });

  test('league with semis: top 4 play 1v4, 2v3, then the final', () {
    final t = make('league', 6, qualify: 4);
    final semis = t.fixtures.where((f) => f.stage == 'semi').toList();
    expect({semis[0].srcA, semis[0].srcB}, {'G:A:1', 'G:A:4'});
    expect({semis[1].srcA, semis[1].srcB}, {'G:A:2', 'G:A:3'});
    playAll(t);
    expect(champion(t), 'T0');
  });

  test('league with no knockouts: top of the table is champion', () {
    final t = make('league', 5, qualify: 0);
    expect(t.fixtures.every((f) => f.stage == 'group'), isTrue);
    playAll(t);
    expect(champion(t), 'T0');
    expect(runnerUp(t), 'T1');
  });

  test('a tied knockout waits for a decider before the winner moves on', () {
    final t = make('knockout', 4);
    resolveBracket(t);
    final sf = t.fixtures.where((f) => f.stage == 'semi').first;
    sf
      ..status = 'done'
      ..aRuns = 140
      ..bRuns = 140
      ..winner = 'tie';
    final fin = t.fixtures.firstWhere((f) => f.stage == 'final');
    resolveBracket(t);
    expect(needsDecider(sf), isTrue);
    expect(fin.teamA, '');
    sf.winner = sf.teamB;
    resolveBracket(t);
    expect(fin.teamA, sf.teamB);
  });

  test('a corrected result re-seeds a knockout match that has not started', () {
    final t = make('knockout', 4);
    resolveBracket(t);
    final sf = t.fixtures.where((f) => f.stage == 'semi').first;
    sf
      ..status = 'done'
      ..winner = sf.teamA;
    final fin = t.fixtures.firstWhere((f) => f.stage == 'final');
    resolveBracket(t);
    expect(fin.teamA, sf.teamA);
    sf.winner = sf.teamB;
    resolveBracket(t);
    expect(fin.teamA, sf.teamB);
  });

  test('old tournaments get sources and the rounds they were missing', () {
    // Old knockout: only first-round fixtures, 5 teams (one left out).
    final t = Tournament(id: 'x', name: 'Old', format: 'knockout', startsOn: DateTime(2026, 1, 1), teams: [
      for (var i = 0; i < 5; i++) TournamentTeam(id: 'T$i', name: 'Team $i'),
    ]);
    t.fixtures = [
      Fixture(id: 'f1', teamA: 'T0', teamB: 'T1', startsAt: DateTime(2026, 1, 1, 9), stage: 'quarter', group: ''),
      Fixture(id: 'f2', teamA: 'T2', teamB: 'T3', startsAt: DateTime(2026, 1, 1, 13), stage: 'quarter', group: ''),
    ];
    expect(upgradeBracket(t, newId: newId), isTrue);
    expect(t.fixtures.where((f) => f.stage == 'final').length, 1);
    playAll(t);
    expect(t.fixtures.every((f) => f.status == 'done'), isTrue);
    expect(champion(t), 'T0');

    // Old groups + knockout from the demo data: semis and final with no sources.
    final cup = demoSnapshot().tournaments.firstWhere((x) => x.format == 'groups_knockout');
    expect(upgradeBracket(cup, newId: newId), isTrue);
    final fin = cup.fixtures.firstWhere((f) => f.stage == 'final');
    expect(fin.srcA, startsWith('W:'));
    expect(upgradeBracket(cup, newId: newId), isFalse);
  });

  test('sources and new settings survive a save and load', () {
    final t = make('groups_knockout', 8, groups: 2, qualify: 2, overs: 12);
    final back = Tournament.fromJson(jsonDecode(jsonEncode(t.toJson())) as Map<String, dynamic>);
    expect(back.overs, 12);
    expect(back.groupCount, 2);
    expect(back.qualify, 2);
    final f = back.fixtures.firstWhere((f) => f.stage == 'final');
    expect(f.srcA, startsWith('W:'));
  });

  test('plan summary', () {
    expect(planSummary(format: 'knockout', teams: 6, groups: 0, qualify: 0),
        'Knockout: quarter-finals, semi-finals, final (2 byes for the top seeds). 5 matches.');
    expect(planSummary(format: 'league', teams: 6, groups: 1, qualify: 4),
        '15 league matches, then semi-finals, final. 18 matches in all.');
  });

  test('tournament report from fixtures alone', () {
    final t = make('league', 4, qualify: 2);
    playAll(t);
    final r = TournamentReport(t, const <String, PlayerStats>{}, playerName: (id) => id, teamOf: (_) => '');
    expect(r.matchesPlayed, 7);
    expect(r.totalRuns, 7 * 270);
    expect(r.championId, 'T0');
    expect(r.highestTotal!.runs, 150);
    expect(r.whatsappText(), contains('Champions: Team 0'));
  });

  test('tournament and player PDFs build from the demo tournament', () async {
    final snap = demoSnapshot();
    final t = snap.tournaments.firstWhere((x) => x.id == 'tour1');
    final stats = playerStats(snap.matches, scope: StatsScope.tournament(t.id));
    final r = TournamentReport(t, stats, playerName: (id) => id, teamOf: (_) => 'Lions');
    expect(r.hasPlayerStats, isTrue);
    expect((await ExportService.tournamentPdf(r)).length, greaterThan(1000));
    final p = stats.values.first;
    final pr = PlayerTournamentReport(t, p, name: 'X', team: 'Lions');
    expect((await ExportService.playerTournamentPdf(pr)).length, greaterThan(1000));
    expect(pr.whatsappText(), contains('matches'));
  });

  // ---------------------------------------------------------- new formats

  test('double league: everyone twice, sides swapped', () {
    final t = make('double_league', 4, qualify: 0);
    final g = t.fixtures.where((f) => f.stage == 'group').toList();
    expect(g.length, 12);
    for (final f in g.take(6)) {
      expect(g.skip(6).where((x) => x.teamA == f.teamB && x.teamB == f.teamA).length, 1);
    }
    playAll(t);
    expect(champion(t), 'T0');
  });

  test('IPL playoffs: Q1 1v2, Eliminator 3v4, Q2 loser Q1 v winner Elim, final', () {
    final t = make('ipl', 6);
    final ko = t.fixtures.where(isKnockout).toList();
    expect(t.fixtures.where((f) => f.stage == 'group').length, 15);
    expect([for (final f in ko) f.round], ['Qualifier 1', 'Eliminator', 'Qualifier 2', 'Final']);
    final q1 = ko[0], el = ko[1], q2 = ko[2], fin = ko[3];
    expect(q2.srcA, 'L:${q1.id}');
    expect(q2.srcB, 'W:${el.id}');
    expect({fin.srcA, fin.srcB}, {'W:${q1.id}', 'W:${q2.id}'});
    playAll(t);
    // Lower number always wins: table 0,1,2,3. Q1: 0 beats 1. Elim: 2 beats 3.
    // Q2: 1 beats 2. Final: 0 beats 1.
    expect(q2.teamA, 'T1');
    expect(q2.teamB, 'T2');
    expect(champion(t), 'T0');
    expect(runnerUp(t), 'T1');
    expect(thirdPlace(t), 'T2');
    expect(describeSource(t, q2.srcA), 'Loser of Qualifier 1');
  });

  test('places still to be decided read in cricket words', () {
    final g = grouped('groups_knockout', 8, groups: 2);
    final semis = g.fixtures.where((f) => f.stage == 'semi').toList();
    final fin = g.fixtures.firstWhere((f) => f.stage == 'final');
    expect([describeSource(g, semis[0].srcA), describeSource(g, semis[0].srcB)], ['Group A winner', 'Group B runner-up']);
    expect(describeSource(g, 'G:A:3'), 'Group A 3rd');
    expect([describeSource(g, fin.srcA), describeSource(g, fin.srcB)], ['Winner of Semi-final 1', 'Winner of Semi-final 2']);
    expect(describeSource(g, 'L:${semis[1].id}'), 'Loser of Semi-final 2');
    final l = grouped('league', 6, groups: 1, qualify: 4);
    expect(describeSource(l, l.fixtures.firstWhere((f) => f.stage == 'semi').srcB), '4th in League');
    final s = grouped('super', 8, groups: 2);
    final sf = s.fixtures.firstWhere((f) => f.stage == 'final');
    expect([describeSource(s, sf.srcA), describeSource(s, sf.srcB)], ['1st in Super 4', '2nd in Super 4']);
    expect(shortStage(s, s.fixtures.firstWhere((f) => f.stage == 'super')), 'Super 4');
    final d = make('double_knockout', 4);
    final r1 = d.fixtures.where((f) => f.round == 'Round 1').toList();
    expect([for (final f in r1) fixtureTitle(d, f)], ['Round 1, match\u00A01', 'Round 1, match\u00A02']);
    expect(describeSource(d, 'L:${r1[1].id}'), 'Loser of Round 1, match\u00A02');
    expect([describeSource(g, 'W:missing'), describeSource(g, 'G:A'), describeSource(g, 'X')], ['TBD', 'TBD', 'TBD']);
    expect([for (final n in [1, 2, 3, 4, 11, 12, 13, 21, 22, 23, 101, 111, 112]) ordinal(n)],
        ['1st', '2nd', '3rd', '4th', '11th', '12th', '13th', '21st', '22nd', '23rd', '101st', '111th', '112th']);
  });

  for (final n in [4, 8, 16]) {
    test('double knockout with $n teams: 2n-2 matches, everyone loses twice but the champion', () {
      final t = make('double_knockout', n);
      expect(t.fixtures.length, 2 * n - 2);
      expect(t.fixtures.where((f) => f.stage == 'final').single.round, 'Grand final');
      playAll(t);
      expect(t.fixtures.every((f) => f.status == 'done'), isTrue);
      expect(champion(t), 'T0');
      expect(runnerUp(t), 'T1');
      final losses = <String, int>{};
      for (final f in t.fixtures) {
        final l = f.winner == f.teamA ? f.teamB : f.teamA;
        losses[l] = (losses[l] ?? 0) + 1;
      }
      expect(losses['T0'], isNull);
      // Every other team is knocked out by its second loss (the grand
      // final loser has lost once in the winners bracket path or twice).
      expect(losses.values.every((v) => v <= 2), isTrue);
      expect(losses.length, n - 1);
    });
  }

  test('double knockout refuses team counts that do not fit', () {
    expect(make('double_knockout', 6).fixtures, isEmpty);
  });

  test('super league: groups, then a Super 4 table, then 1st v 2nd', () {
    final t = make('super', 8, groups: 2, qualify: 2);
    final sup = t.fixtures.where((f) => f.stage == 'super').toList();
    expect(sup.length, 6);
    expect(sup.first.round, 'Super 4');
    expect(tableGroups(t), ['A', 'B', 'S']);
    playAll(t);
    expect(standings(t, 'S').length, 4);
    expect(champion(t), 'T0');
    expect(t.fixtures.every((f) => f.status == 'done'), isTrue);
  });

  test('custom starts empty', () {
    expect(make('custom', 6).fixtures, isEmpty);
  });

  test('fixtures and matches keep their new fields through JSON', () {
    final f = Fixture(id: 'f', teamA: 'a', teamB: 'b', startsAt: DateTime(2026), round: 'Pre semi', noDate: true, stage: 'ko');
    final g = Fixture.fromJson(jsonDecode(jsonEncode(f.toJson())));
    expect(g.round, 'Pre semi');
    expect(g.noDate, isTrue);
    final m = MatchRecord(id: 'm', teamA: 'A', teamB: 'B', startsAt: DateTime(2026),
        manualScore: {'a_runs': 140, 'a_wkts': 6, 'a_balls': 120, 'b_runs': 120, 'b_wkts': 10, 'b_balls': 110, 'winner': 'A'},
        details: {'umpires': 'Ali, Raza'});
    final n = MatchRecord.fromJson(jsonDecode(jsonEncode(m.toJson())));
    expect(n.isManual, isTrue);
    expect(n.manualLine('A'), '140/6 (20)');
    expect(n.manualLine('B'), '120/10 (18.2)');
    expect(n.details['umpires'], 'Ali, Raza');
  });

  // Every format with groups or without.
  test('double knockout in groups: groups, then a double knockout for the top of each', () {
    final t = grouped('double_knockout', 8, groups: 2);
    expect(t.groups, ['A', 'B']);
    expect(t.fixtures.where((f) => f.stage == 'group').length, 12);
    final ko = t.fixtures.where(isKnockout).toList();
    expect(ko.length, 6, reason: 'a double knockout of 4 teams has 6 matches');
    expect(ko.where((f) => f.stage == 'final').single.round, 'Grand final');
    expect({ko.first.srcA, ko.first.srcB}.every((x) => x.startsWith('G:')), isTrue);
    expect(doubleKnockoutEntrants(t), 4);
    playAll(t);
    expect(t.fixtures.every((f) => f.status == 'done'), isTrue);
    expect(champion(t), 'T0');
  });

  test('double knockout in groups that send 6 through keeps the groups and plays no knockout', () {
    final t = grouped('double_knockout', 9, groups: 3);
    expect(t.groups, ['A', 'B', 'C']);
    expect(doubleKnockoutEntrants(t), 6);
    expect(t.fixtures.where(isKnockout), isEmpty);
    expect(t.fixtures.where((f) => f.stage == 'group').length, 9);
  });

  test('IPL style in two groups: winners play Qualifier 1, runners-up the Eliminator', () {
    final t = grouped('ipl', 8, groups: 2);
    expect(t.fixtures.where((f) => f.stage == 'group').length, 12);
    final ko = t.fixtures.where(isKnockout).toList();
    expect([for (final f in ko) f.round], ['Qualifier 1', 'Eliminator', 'Qualifier 2', 'Final']);
    expect([ko[0].srcA, ko[0].srcB], ['G:A:1', 'G:B:1']);
    expect([ko[1].srcA, ko[1].srcB], ['G:A:2', 'G:B:2']);
    playAll(t);
    // A is T0 T2 T4 T6 and B is T1 T3 T5 T7; the lower number wins.
    expect([ko[0].teamA, ko[0].teamB], ['T0', 'T1']);
    expect([ko[1].teamA, ko[1].teamB], ['T2', 'T3']);
    expect([ko[2].teamA, ko[2].teamB], ['T1', 'T2']);
    expect(champion(t), 'T0');
    expect(runnerUp(t), 'T1');
  });

  test('IPL style without groups stays one league', () {
    final t = make('ipl', 6, groups: 1);
    expect(t.groups, ['A']);
    expect(t.fixtures.where(isKnockout).first.srcB, 'G:A:2');
  });

  test('double league in groups: home and away in each group, then knockouts', () {
    final t = grouped('double_league', 8, groups: 2);
    final g = t.fixtures.where((f) => f.stage == 'group').toList();
    expect(g.length, 24);
    expect(g.where((f) => f.group == 'A').length, 12);
    expect(t.fixtures.where((f) => f.stage == 'semi').length, 2);
    expect(t.fixtures.where((f) => f.stage == 'final').length, 1);
    playAll(t);
    expect(champion(t), 'T0');
  });

  test('super league without groups: one league, then a Super 4 and the final', () {
    final t = make('super', 6, groups: 1, qualify: 4);
    expect(t.groups, ['A']);
    expect(t.fixtures.where((f) => f.stage == 'group').length, 15);
    final sup = t.fixtures.where((f) => f.stage == 'super').toList();
    expect(sup.length, 6);
    expect(sup.first.round, 'Super 4');
    expect(t.fixtures.where((f) => f.stage == 'final').length, 1);
    playAll(t);
    expect(champion(t), 'T0');
  });

  test('groups set by hand are kept when the plan is made; a wrong count is split again', () {
    final t = Tournament(
      id: newId(),
      name: 'Cup',
      format: 'groups_knockout',
      startsOn: DateTime(2026, 12, 10),
      groupCount: 2,
      qualify: 1,
      teams: [for (var i = 0; i < 6; i++) TournamentTeam(id: 'T$i', name: 'Team $i', group: i < 3 ? 'A' : 'B')],
    );
    generateFixtures(t, t.startsOn, const [], newId: newId);
    expect([for (final tm in t.teams) tm.group], ['A', 'A', 'A', 'B', 'B', 'B']);
    expect(t.fixtures.where((f) => f.stage == 'group').length, 6);
    expect(t.fixtures.where((f) => f.stage == 'final').single.srcA, 'G:A:1');
    final u = make('groups_knockout', 6, groups: 3, qualify: 1);
    expect(u.groups, ['A', 'B', 'C']);
  });

  test('a league or a knockout of one team or none makes no matches', () {
    for (final f in tournamentFormats) {
      expect(make(f, 1).fixtures, isEmpty, reason: f);
      expect(make(f, 0, groups: 1).fixtures, isEmpty, reason: f);
    }
  });

  test('summaries for formats with groups and without', () {
    expect(formatSummary(format: 'ipl', teams: 8, groups: 2, qualify: 2), contains('Qualifier 1 (the group winners)'));
    expect(formatSummary(format: 'ipl', teams: 6, groups: 1, qualify: 4), startsWith('15 league matches'));
    expect(formatSummary(format: 'double_knockout', teams: 8, groups: 2, qualify: 2),
        '2 groups (12 matches), then the top 2 of each play a double knockout. 18 matches in all.');
    expect(formatSummary(format: 'super', teams: 6, groups: 1, qualify: 4), startsWith('A league (15 matches), then a Super 4'));
    expect(formatSummary(format: 'double_league', teams: 8, groups: 2, qualify: 2), startsWith('2 groups, home and away (24 matches)'));
    expect(formatSummary(format: 'custom', teams: 8, groups: 2, qualify: 0), startsWith('2 groups. '));
  });
}
