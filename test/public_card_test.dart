import 'dart:convert';
import 'dart:io';

import 'package:cricket_club/data/seed.dart';
import 'package:cricket_club/models/models.dart';
import 'package:cricket_club/public/public_card.dart';
import 'package:cricket_club/stats/stats.dart';
import 'package:cricket_club/tournament/stages.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final snap = demoSnapshot();
  Team? team(String? id) => snap.teams.where((t) => t.id == id).firstOrNull;
  Tournament? tour(String? id) => snap.tournaments.where((t) => t.id == id).firstOrNull;
  // Set DUMP_CARDS=/some/dir to write the cards out for the web page.
  final dump = Platform.environment['DUMP_CARDS'];

  test('every demo match builds a public card with names only', () {
    expect(snap.matches, isNotEmpty);
    final phones = snap.members.map((m) => m.phone).where((p) => p.length > 5).toSet();
    for (final m in snap.matches) {
      final card = buildMatchCard(m,
          clubName: snap.club.name,
          teamA: team(m.teamAId),
          teamB: team(m.teamBId),
          tournament: tour(m.tournamentId),
          history: snap.matches);
      final text = jsonEncode(card);
      expect(card['code'], shortCode(m.id));
      expect(card['status'], m.status.name);
      expect((card['summary'] as Map)['a'], isNotNull);
      for (final p in phones) {
        expect(text.contains(p), isFalse, reason: 'phone number in card for ${m.teamA} v ${m.teamB}');
      }
      expect(text.contains('member_id'), isFalse);
      if (m.status != MatchStatus.upcoming) expect(card['innings'], isNotEmpty);
      // ignore: avoid_print
      print('${m.status.name.padRight(9)} ${m.teamA} v ${m.teamB}: ${(text.length / 1024).toStringAsFixed(1)} KB');
      if (dump != null) File('$dump/m_${card['code']}.json').writeAsStringSync(const JsonEncoder.withIndent(' ').convert(card));
    }
  });

  test('a chase in progress has a need line', () {
    final done = snap.matches.firstWhere((m) => m.status == MatchStatus.completed && m.innings.length == 2);
    final m = MatchRecord.fromJson(jsonDecode(jsonEncode(done.toJson())) as Map<String, dynamic>);
    m.innings[1] = m.innings[1].take(m.innings[1].length ~/ 2).toList();
    m.status = MatchStatus.live;
    m.result = '';
    final card = buildMatchCard(m, clubName: snap.club.name, tournament: tour(m.tournamentId), history: snap.matches);
    final live = card['live'] as Map<String, dynamic>;
    expect(live['need'], contains(' need '));
    expect(live['rrr'], isNotNull);
    if (dump != null) File('$dump/m_chase.json').writeAsStringSync(const JsonEncoder.withIndent(' ').convert(card));
  });

  test('hidden sections are left out', () {
    final m = snap.matches.firstWhere((m) => m.status != MatchStatus.upcoming);
    m.publicHide = ['commentary', 'squads'];
    final card = buildMatchCard(m, clubName: snap.club.name);
    expect(card.containsKey('commentary'), isFalse);
    expect(card.containsKey('squads'), isFalse);
    m.publicHide = [];
  });

  test('tournament card', () {
    for (final t in snap.tournaments) {
      final card = buildTournamentCard(t,
          clubName: snap.club.name,
          matches: snap.matches,
          stats: playerStats(snap.matches, scope: StatsScope.tournament(t.id)),
          playerName: (id) => snap.matches.map((m) => m.player(id)?.name).whereType<String>().firstOrNull ?? id,
          teamOf: (id) => '');
      expect((card['fixtures'] as List).length, t.fixtures.length);
      if (dump != null) File('$dump/t_${card['code']}.json').writeAsStringSync(const JsonEncoder.withIndent(' ').convert(card));
    }
  });
  void save(String name, Map<String, dynamic> card) {
    if (dump != null) File('$dump/$name.json').writeAsStringSync(const JsonEncoder.withIndent(' ').convert(card));
  }

  test('a result typed in after the match shows both totals in batting order', () {
    final m = MatchRecord(
      id: 'manual-1',
      teamA: 'Lions',
      teamB: 'Tigers',
      overs: 10,
      startsAt: DateTime(2026, 12, 5, 14),
      status: MatchStatus.completed,
      battingFirst: 'B',
      scoredByUs: false,
      result: 'Lions won by 4 wickets',
      manualScore: {'a_runs': 121, 'a_wkts': 6, 'a_balls': 57, 'b_runs': 120, 'b_wkts': 7, 'b_balls': 60, 'first': 'B', 'winner': 'A'},
    );
    final card = buildMatchCard(m, clubName: snap.club.name);
    expect(card['manual'], isTrue);
    final inns = (card['innings'] as List).cast<Map<String, dynamic>>();
    expect([for (final i in inns) i['side']], ['B', 'A']);
    expect([for (final i in inns) '${i['score']}/${i['wkts']} (${i['overs']})'], ['120/7 (10)', '121/6 (9.3)']);
    expect(inns.every((i) => i['manual'] == true && (i['batting'] as List).isEmpty), isTrue);
    final sum = card['summary'] as Map<String, dynamic>;
    expect(sum['lead'], 'B');
    expect((sum['a'] as Map)['score'], '121/6');
    expect((sum['b'] as Map)['score'], '120/7');
    expect(card['result'], 'Lions won by 4 wickets');
    save('m_manual', card);

    // No result: no totals, still marked as typed in.
    m
      ..manualScore = {'a_runs': 0, 'a_wkts': 0, 'a_balls': 0, 'b_runs': 0, 'b_wkts': 0, 'b_balls': 0, 'first': 'A', 'winner': 'nr'}
      ..result = 'No result';
    final nr = buildMatchCard(m, clubName: snap.club.name);
    expect(nr['innings'], isEmpty);
    expect(nr['no_result'], isTrue);
    expect(nr['manual'], isTrue);
  });

  test('a scheduled match with no date or teams yet says so, with its details', () {
    final m = MatchRecord(
      id: 'sched-1',
      teamA: 'Lions',
      teamB: '',
      overs: 12,
      ballsPerOver: 8,
      ballType: 'hard',
      freeHit: false,
      ground: 'Model Town Ground',
      startsAt: DateTime(2026, 12, 20, 9),
      details: {'no_date': '1', 'report_at': '08:30', 'umpires': 'Asif, Kamran', 'scorer': 'Bilal', 'notes': 'Bring whites'},
    );
    final card = buildMatchCard(m, clubName: snap.club.name);
    expect(card['no_date'], isTrue);
    expect((card['teams'] as Map)['B']['name'], 'TBD');
    expect(card['details'], {'report_at': '08:30', 'umpires': 'Asif, Kamran', 'scorer': 'Bilal'});
    expect(jsonEncode(card).contains('Bring whites'), isFalse, reason: 'notes stay in the app');
    expect([card['overs'], card['bpo'], card['free_hit']], [12, 8, false]);
    expect(card.containsKey('ball'), isFalse, reason: 'ball type is no longer shown');
    expect((card['summary'] as Map)['no_date'], isTrue);
    save('m_undated', card);

    m.details.remove('no_date');
    expect(buildMatchCard(m, clubName: snap.club.name).containsKey('no_date'), isFalse);
  });

  test('a tournament built as it goes: named stages, undated matches last, champion and runner-up', () {
    final t = Tournament(
      id: 'tour-open',
      name: 'Winter Bash',
      format: 'custom',
      startsOn: DateTime(2026, 12, 1),
      open: true,
      isPublic: true,
      teams: [for (var i = 0; i < 4; i++) TournamentTeam(id: 'T$i', name: 'Team $i')],
    );
    Fixture played(String a, String b, DateTime at, {String stage = 'group', String round = ''}) => Fixture(
        id: newId(), teamA: a, teamB: b, startsAt: at, stage: stage, group: stage == 'group' ? 'A' : '', round: round)
      ..status = 'done'
      ..aRuns = 150
      ..aBalls = 120
      ..bRuns = 100
      ..bBalls = 120
      ..winner = a;
    t.fixtures.addAll([
      played('T0', 'T1', DateTime(2026, 12, 1, 9)),
      played('T2', 'T3', DateTime(2026, 12, 1, 13)),
      Fixture(id: 'later', teamA: '', teamB: '', startsAt: DateTime(2026, 12, 2), stage: 'ko', group: '', round: 'Pre semi', noDate: true),
      played('T0', 'T2', DateTime(2026, 12, 3, 9), stage: 'semi', round: 'Semi final'),
    ]);
    final card = buildTournamentCard(t,
        clubName: snap.club.name, matches: const [], stats: const {}, playerName: (id) => id, teamOf: (id) => '');
    final fx = (card['fixtures'] as List).cast<Map<String, dynamic>>();
    expect(fx.last['no_date'], isTrue);
    expect(fx.last['stage'], 'Pre semi'); // one match in the round: no number
    expect([for (final f in fx.take(3)) f['stage']], ['League', 'League', 'Semi final']);
    expect(((card['tables'] as List).first as Map)['name'], 'League');
    expect(card.containsKey('champion'), isFalse);

    // A final added and played: champion and runner-up.
    t.fixtures.add(played('T0', 'T3', DateTime(2026, 12, 5, 9), stage: 'final', round: 'Final'));
    final done = buildTournamentCard(t,
        clubName: snap.club.name, matches: const [], stats: const {}, playerName: (id) => id, teamOf: (id) => '');
    expect(done['champion'], 'Team 0');
    expect(done['runner_up'], 'Team 3');
    expect(done['dates'], '1 Dec – 5 Dec 2026');
    save('t_open', done);
    expect(tableTitle(t, 'A'), 'League');
  });
}
