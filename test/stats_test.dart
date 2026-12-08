import 'dart:convert';

import 'package:cricket_club/data/repository.dart';
import 'package:cricket_club/data/seed.dart';
import 'package:cricket_club/models/models.dart';
import 'package:cricket_club/stats/stats.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('pasted WhatsApp list: numbers removed, captain and keeper found, repeats once', () {
    final r = parsePlayerList('1. Usman Tariq (c)\n2. Waqar Ali\n3) Hamza Butt wk\n4 - Saad Javed\n5. Zeeshan\n6. Usman Tariq\n');
    expect(r.players.map((p) => p.name), ['Usman Tariq', 'Waqar Ali', 'Hamza Butt', 'Saad Javed', 'Zeeshan']);
    expect(r.players[0].captain, isTrue);
    expect(r.players[2].keeper, isTrue);
    expect(r.players[1].captain || r.players[1].keeper, isFalse);
    expect(r.repeats, ['Usman Tariq']);
  });

  test('duplicate name check', () {
    expect(namesLookSame('Ali', 'Ali Khan'), isTrue);
    expect(namesLookSame('ali khan', 'Ali  Khan'), isTrue);
    expect(namesLookSame('Ali Khan', 'Ali Raza'), isFalse);
    expect(namesLookSame('Imran', 'Usman'), isFalse);
  });

  test('short names', () {
    expect(shortNameOf('Eagles Gulberg'), 'EG');
    expect(shortNameOf('Lions'), 'LIO');
  });

  test('demo matches have results, stats and a player of the match', () {
    final snap = demoSnapshot();
    final done = snap.matches.where((m) => m.status == MatchStatus.completed).toList();
    expect(done.length, 4);
    for (final m in done) {
      expect(m.result, isNotEmpty, reason: m.id);
      expect(pomRanking(m), isNotEmpty);
    }
    final stats = playerStats(snap.matches);
    final total = done.fold<int>(0, (s, m) => s + m.inningsAt(0).score + m.inningsAt(1).score);
    final extras = done.fold<int>(0, (s, m) => s + m.inningsAt(0).extras.total + m.inningsAt(1).extras.total);
    expect(stats.values.fold<int>(0, (s, p) => s + p.runs), total - extras);
    final wk = done.fold<int>(0, (s, m) {
      var w = 0;
      for (var n = 0; n < 2; n++) {
        w += m.inningsAt(n).bowlers.values.fold<int>(0, (a, b) => a + b.wickets);
      }
      return s + w;
    });
    expect(stats.values.fold<int>(0, (s, p) => s + p.wickets), wk);
    final friendlies = playerStats(snap.matches, scope: const StatsScope.friendlies());
    final cup = playerStats(snap.matches, scope: const StatsScope.tournament('tour1'));
    expect(cup.values.every((s) => s.matches == 1), isTrue);
    expect(friendlies.values.any((s) => s.matches == 3), isTrue);
    final a = tournamentAwards(cup);
    expect(a.playerOfTournament, isNotNull);
    expect(a.topRuns, isNotNull);
  });

  test('merged players add up', () {
    final snap = demoSnapshot();
    final ids = ['a_m1', 'a_m2'];
    final separate = playerStats(snap.matches);
    final merged = playerStats(snap.matches, resolve: (id) => id == ids[1] ? ids[0] : id);
    expect(merged[ids[0]]!.runs, separate[ids[0]]!.runs + separate[ids[1]]!.runs);
    expect(merged.containsKey(ids[1]), isFalse);
  });

  test('teams and players round-trip through json', () {
    final snap = demoSnapshot();
    final back = Snapshot.fromJson(jsonDecode(jsonEncode(snap.toJson())));
    expect(back.teams.length, snap.teams.length);
    expect(back.players.length, snap.players.length);
    expect(back.teams.where((t) => t.isOwn).length, 1);
    final m = back.matches.firstWhere((m) => m.id == 'match_live');
    expect(m.teamAId, 'team_lions');
    expect(m.captainA, isNotNull);
  });
}
