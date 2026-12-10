import 'package:cricket_club/data/seed.dart';
import 'package:cricket_club/models/models.dart';
import 'package:cricket_club/tournament/bracket.dart';
import 'package:cricket_club/tournament/stages.dart';
import 'package:flutter_test/flutter_test.dart';

Tournament make(String format, int teams, {int groups = 2, int qualify = 0, bool plan = true}) {
  final t = Tournament(
    id: newId(),
    name: 'Cup',
    format: format,
    startsOn: DateTime(2026, 12, 10),
    groupCount: groups,
    qualify: qualify,
    teams: [for (var i = 0; i < teams; i++) TournamentTeam(id: 'T$i', name: 'Team $i')],
  );
  if (plan) generateFixtures(t, t.startsOn, ['G1'], newId: newId);
  return t;
}

StagePreset preset(String id) => stagePresets.firstWhere((p) => p.id == id);

void playAll(Tournament t) {
  for (var guard = 0; guard < 30; guard++) {
    resolveBracket(t);
    final ready = t.fixtures.where((f) => f.status != 'done' && f.teamA.isNotEmpty && f.teamB.isNotEmpty).toList();
    if (ready.isEmpty) return;
    for (final f in ready) {
      final aWins = int.parse(f.teamA.substring(1)) < int.parse(f.teamB.substring(1));
      f
        ..status = 'done'
        ..aRuns = aWins ? 150 : 120
        ..aBalls = 120
        ..bRuns = aWins ? 120 : 150
        ..bBalls = 120
        ..winner = aWins ? f.teamA : f.teamB;
    }
  }
}

void main() {
  test('stages list the league first, then each knockout round in date order', () {
    final t = make('ipl', 6);
    final st = stagesOf(t);
    expect([for (final s in st) s.name], ['League', 'Qualifier 1', 'Eliminator', 'Qualifier 2', 'Final']);
    expect(st.first.table, isTrue);
    expect(st.first.fixtures.length, 15);
  });

  test('a custom tournament grows stage by stage: league, pre semi, semi, 3rd place, final', () {
    final t = make('custom', 8, plan: false);
    assignGroups(t, 1);
    expect(stagesOf(t), isEmpty);
    addStage(t, preset: preset('league'), name: 'League', matches: 0, from: DateTime(2026, 12, 10), newId: newId);
    expect(t.fixtures.length, 28);
    final pre = addStage(t, preset: preset('quarter'), name: 'Quarter final', matches: 4, from: DateTime(2026, 12, 20), newId: newId);
    expect({pre[0].srcA, pre[0].srcB}, {'G:A:1', 'G:A:8'});
    final semi = addStage(t, preset: preset('semi'), name: 'Semi final', matches: 2, from: DateTime(2026, 12, 22), newId: newId);
    expect(semi[0].srcA, 'W:${pre[0].id}');
    expect(semi[1].srcB, 'W:${pre[3].id}');
    final third = addStage(t, preset: preset('third'), name: '3rd place', matches: 1, from: DateTime(2026, 12, 23),
        after: stagesOf(t).firstWhere((s) => s.name == 'Semi final'), newId: newId);
    expect(third.single.srcA, 'L:${semi[0].id}');
    final fin = addStage(t, preset: preset('final'), name: 'Final', matches: 1, from: DateTime(2026, 12, 24),
        after: stagesOf(t).firstWhere((s) => s.name == 'Semi final'), newId: newId);
    expect(fin.single.stage, 'final');
    expect(fin.single.srcA, 'W:${semi[0].id}');
    playAll(t);
    expect(champion(t), 'T0');
    expect(runnerUp(t), 'T1');
    expect(thirdPlace(t), 'T2');
  });

  test('a round added in the middle lands before the later rounds and rewires them', () {
    // Groups, then semis and a final already planned.
    final t = make('groups_knockout', 8, qualify: 2);
    String? keyOf(String id) => defaultAfter(t, preset(id));
    expect([for (final s in stagesOf(t)) s.name], ['Group A', 'Group B', 'Semi-final', 'Final']);
    expect(keyOf('quarter'), 'group:B');
    expect(keyOf('pre_semi'), 'group:B');
    expect(keyOf('third'), stagesOf(t)[2].key, reason: '3rd place goes between the semis and the final');
    expect(keyOf('final'), stagesOf(t).last.key);
    expect(keyOf('qualifier'), stagesOf(t).last.key, reason: 'no usual place: at the end');

    // Quarter finals before the semis: they take the group places, the
    // semis take their winners.
    final groupB = stagesOf(t)[1];
    final qf = addStage(t, preset: preset('quarter'), name: 'Quarter final', matches: 4, from: DateTime(2026, 12, 19), after: groupB, newId: newId);
    expect({for (final f in qf) ...[f.srcA, f.srcB]}, {for (final g in ['A', 'B']) for (var p = 1; p <= 4; p++) 'G:$g:$p'});
    final semis = t.fixtures.where((f) => f.stage == 'semi').toList();
    expect({for (final f in semis) ...[f.srcA, f.srcB]}, {for (final f in qf) 'W:${f.id}'});
    playAll(t);
    expect(champion(t), isNotNull);
  });

  test('a round that would take teams already going elsewhere is left for the organiser', () {
    final t = make('groups_knockout', 8, qualify: 2);
    final pre = addStage(t, preset: preset('pre_semi'), name: 'Pre semi', matches: 2, from: DateTime(2026, 12, 19),
        after: stagesOf(t)[1], newId: newId);
    expect([for (final f in pre) ...[f.srcA, f.srcB]], everyElement(''));
    // The semis keep their group places.
    expect(t.fixtures.where((f) => f.stage == 'semi').map((f) => f.srcA), everyElement(startsWith('G:')));
    // At the start: nothing to take teams from.
    final first = addStage(t, preset: preset('match'), name: 'Opening match', matches: 1, from: DateTime(2026, 12, 9), atStart: true, newId: newId);
    expect([first.single.srcA, first.single.srcB], ['', '']);
    expect(stagesOf(t).first.name, 'Opening match');
  });

  test('IPL playoffs and a Super league can be added as stages', () {
    final t = make('league', 6);
    addStage(t, preset: preset('ipl'), name: 'IPL playoffs', matches: 4, from: DateTime(2026, 12, 30), newId: newId);
    expect([for (final s in stagesOf(t)) s.name], ['League', 'Qualifier 1', 'Eliminator', 'Qualifier 2', 'Final']);
    playAll(t);
    expect(champion(t), 'T0');

    final g = make('groups_knockout', 8);
    g.fixtures.removeWhere(isKnockout);
    addStage(g, preset: preset('super'), name: 'Super 4', matches: 4, from: DateTime(2026, 12, 30), newId: newId);
    expect(g.fixtures.where((f) => f.stage == 'super').length, 6);
    expect(tableGroups(g), ['A', 'B', 'S']);
    addStage(g, preset: preset('final'), name: 'Final', matches: 1, from: DateTime(2027, 1, 5), newId: newId);
    expect({g.fixtures.last.srcA, g.fixtures.last.srcB}, {'G:S:1', 'G:S:2'});
    playAll(g);
    expect(champion(g), isNotNull);
  });

  test('a stage with results cannot be deleted; an unplayed one can, and its slots go back to TBD', () {
    final t = make('league', 4, qualify: 2);
    final league = stagesOf(t).first;
    league.fixtures.first
      ..status = 'done'
      ..winner = league.fixtures.first.teamA;
    expect(deleteStage(t, league), isFalse);
    final fin = stagesOf(t).last;
    expect(fin.name, 'Final');
    final semi = addStage(t, preset: preset('third'), name: 'Playoff', matches: 1, from: DateTime(2027), after: fin, newId: newId);
    expect(semi.single.srcA, '', reason: 'nothing fits after a single final');
    semi.single.srcA = 'W:${fin.fixtures.first.id}';
    expect(deleteStage(t, fin), isTrue);
    expect(semi.single.srcA, '');
  });

  test('rename changes every match in the stage; groups keep their letter', () {
    final t = make('knockout', 8);
    final qf = stagesOf(t).first;
    renameStage(t, qf, 'Pre semi');
    expect(stagesOf(t).first.name, 'Pre semi');
    expect(fixtureTitle(t, qf.fixtures.first), 'Pre semi 1');
    expect(fixtureTitle(t, t.fixtures.firstWhere((f) => f.stage == 'final')), 'Final');
  });

  test('schedule checks: ground clash, team twice in a day, fed by a later match, same team', () {
    final t = make('knockout', 4);
    resolveBracket(t);
    final semis = t.fixtures.where((f) => f.stage == 'semi').toList();
    final fin = t.fixtures.firstWhere((f) => f.stage == 'final');
    expect(scheduleIssues(t, fin), isEmpty);
    fin.startsAt = semis[0].startsAt;
    fin.ground = semis[0].ground;
    final kinds = {for (final i in scheduleIssues(t, fin)) i.kind};
    expect(kinds, containsAll(['ground_clash', 'feeds_later']));
    final s0 = semis[0];
    s0.teamB = s0.teamA;
    expect(scheduleIssues(t, s0).map((i) => i.kind), contains('same_team'));
    final x = Fixture(id: 'x', teamA: semis[1].teamA, teamB: 'T9', startsAt: semis[1].startsAt.add(const Duration(hours: 3)));
    t.fixtures.add(x);
    expect(scheduleIssues(t, x).map((i) => i.kind), contains('team_twice'));
    x.noDate = true;
    expect(scheduleIssues(t, x).where((i) => i.kind == 'team_twice'), isEmpty);
  });

  test('replay and delete keep the bracket consistent', () {
    final t = make('knockout', 4);
    final sf = t.fixtures.firstWhere((f) => f.stage == 'semi');
    final r = replayOf(sf, newId: newId);
    expect(r.id, isNot(sf.id));
    expect(r.noDate, isTrue);
    expect(r.status, 'scheduled');
    final fin = t.fixtures.firstWhere((f) => f.stage == 'final');
    deleteFixture(t, sf);
    expect(fin.srcA == '' || fin.srcB == '', isTrue);
  });

  test('new matches go into the league for table formats, otherwise the latest knockout round', () {
    final t = make('league', 4);
    expect(newFixture(t, at: DateTime(2027), newId: newId).stage, 'group');
    final k = make('knockout', 8);
    final f = newFixture(k, at: DateTime(2027), newId: newId);
    expect(f.stage, 'semi');
    final c = make('custom', 4, plan: false);
    expect(newFixture(c, at: DateTime(2027), newId: newId).round, 'Match');
  });
  test('a name typed for a new stage picks the right kind of round', () {
    Fixture f(String name) => fixtureForNewStage(name, at: DateTime(2027), newId: newId);
    expect([f('Semi final').stage, f('semi-finals').stage, f('Quarter Final').stage, f('Final').stage, f('Grand final').stage],
        ['semi', 'semi', 'quarter', 'final', 'final']);
    expect([f('Pre semi').stage, f('Pre quarter').stage, f('Eliminator').stage, f('Runner up match').stage],
        ['ko', 'r16', 'ko', 'ko']);
    expect(f('  Qualifier 1 ').round, 'Qualifier 1');
    expect(f('Final').teamA, isEmpty);
  });

  test('a tournament started at once builds itself as matches are added', () {
    final t = make('league', 4, plan: false)..open = true;
    assignGroups(t, 1);
    // Nothing planned yet: an empty League to add matches to.
    expect([for (final s in stagesOf(t)) s.key], ['group:A']);
    expect(defaultStageKey(t), 'group:A');
    final first = newFixture(t, at: DateTime(2026, 12, 10, 14), newId: newId)
      ..teamA = 'T0'
      ..teamB = 'T1';
    t.fixtures.add(first);
    playAll(t);
    // Every match so far is played, but the organiser may add more.
    expect(t.status(DateTime(2026, 12, 11)), 'active');
    expect(champion(t), isNull);
    expect(upgradeBracket(t, newId: newId), isFalse);
    // A final added on the go ends it once played.
    final fin = fixtureForNewStage('Final', at: DateTime(2026, 12, 12), newId: newId)
      ..teamA = 'T0'
      ..teamB = 'T2'
      ..srcA = 'T:T0'
      ..srcB = 'T:T2';
    t.fixtures.add(fin);
    expect(defaultStageKey(t), 'round:Final');
    expect(t.status(DateTime(2026, 12, 12)), 'active');
    playAll(t);
    expect(t.status(DateTime(2026, 12, 13)), 'past');
    expect(champion(t), 'T0');
    expect(runnerUp(t), 'T2');
  });

  test('a league built as it goes has a champion only once the organiser finishes it', () {
    final t = make('league', 3, plan: false)..open = true;
    assignGroups(t, 1);
    for (final (a, b) in [('T0', 'T1'), ('T1', 'T2'), ('T0', 'T2')]) {
      t.fixtures.add(newFixture(t, at: DateTime(2026, 12, 10), newId: newId)
        ..teamA = a
        ..teamB = b);
    }
    playAll(t);
    expect(champion(t), isNull);
    expect(t.status(DateTime(2026, 12, 11)), 'active');
    t.open = false; // "Finish tournament"
    expect(champion(t), 'T0');
    expect(runnerUp(t), 'T1');
    expect(t.status(DateTime(2026, 12, 11)), 'past');
  });

  test('the open flag survives a save and load', () {
    final t = make('custom', 4, plan: false)..open = true;
    final back = Tournament.fromJson(t.toJson());
    expect(back.open, isTrue);
    expect(Tournament.fromJson(make('league', 4).toJson()).open, isFalse);
  });

  test('any format in groups lists its group tables, and a new match starts in a group', () {
    for (final f in ['double_knockout', 'custom', 'knockout']) {
      final t = Tournament(
        id: newId(),
        name: 'Cup',
        format: f,
        startsOn: DateTime(2026, 12, 10),
        open: true,
        teams: [for (var i = 0; i < 6; i++) TournamentTeam(id: 'T$i', name: 'Team $i', group: i.isEven ? 'A' : 'B')],
      );
      expect(hasTables(t), isTrue, reason: f);
      expect([for (final s in stagesOf(t)) s.name], ['Group A', 'Group B'], reason: f);
      expect(newFixture(t, at: DateTime(2026, 12, 11), newId: newId).group, 'A', reason: f);
    }
    final plain = make('double_knockout', 4, plan: false);
    expect(hasTables(plain), isFalse);
    expect(stagesOf(plain), isEmpty);
  });

  test('a custom tournament in groups: the League stage plays in each group', () {
    final t = make('custom', 8, plan: false);
    assignGroups(t, 2);
    final league = addStage(t, preset: preset('league'), name: 'League', matches: 0, from: DateTime(2026, 12, 10), newId: newId);
    expect(league.length, 12);
    expect(league.where((f) => f.group == 'A').length, 6);
    final semi = addStage(t, preset: preset('semi'), name: 'Semi final', matches: 2, from: DateTime(2026, 12, 20), newId: newId);
    expect(semi.every((f) => f.srcA.startsWith('G:') && f.srcB.startsWith('G:')), isTrue);
    addStage(t, preset: preset('final'), name: 'Final', matches: 1, from: DateTime(2026, 12, 22), newId: newId);
    playAll(t);
    expect(champion(t), 'T0');
  });

  test('IPL playoffs added after two groups take the winners and the runners-up', () {
    final t = make('custom', 8, plan: false);
    assignGroups(t, 2);
    addStage(t, preset: preset('league'), name: 'League', matches: 0, from: DateTime(2026, 12, 10), newId: newId);
    final po = addStage(t, preset: preset('ipl'), name: 'IPL playoffs', matches: 4, from: DateTime(2026, 12, 20), newId: newId);
    expect([po[0].srcA, po[0].srcB, po[1].srcA, po[1].srcB], ['G:A:1', 'G:B:1', 'G:A:2', 'G:B:2']);
  });
}
