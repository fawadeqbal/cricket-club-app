import 'dart:convert';

import 'package:cricket_club/data/seed.dart';
import 'package:cricket_club/models/models.dart';
import 'package:cricket_club/services/export_service.dart';
import 'package:cricket_club/stats/stats.dart';
import 'package:cricket_club/stats/tournament_report.dart';
import 'package:cricket_club/tournament/bracket.dart';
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
}
