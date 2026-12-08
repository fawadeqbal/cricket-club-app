import 'dart:convert';
import 'dart:io';

import 'package:cricket_club/data/seed.dart';
import 'package:cricket_club/models/models.dart';
import 'package:cricket_club/public/public_card.dart';
import 'package:cricket_club/stats/stats.dart';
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
}
