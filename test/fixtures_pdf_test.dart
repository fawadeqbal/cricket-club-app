import 'dart:io';

import 'package:cricket_club/data/seed.dart';
import 'package:cricket_club/models/models.dart';
import 'package:cricket_club/services/fixtures_pdf.dart';
import 'package:cricket_club/tournament/bracket.dart';
import 'package:cricket_club/tournament/stages.dart';
import 'package:flutter_test/flutter_test.dart';

/// Set FIXTURES_PDF_DIR to keep the PDFs for a look.
Future<void> keep(String name, List<int> bytes) async {
  final dir = Platform.environment['FIXTURES_PDF_DIR'];
  if (dir == null) return;
  await File('$dir/$name.pdf').writeAsBytes(bytes);
}

void main() {
  test('the fixtures PDF builds for the demo tournament', () async {
    final t = demoSnapshot().tournaments.firstWhere((x) => x.id == 'tour1');
    // As the app does on opening it: knockout slots get their sources.
    upgradeBracket(t, newId: newId);
    resolveBracket(t);
    final pdf = await buildFixturesPdf(t, organiser: 'Model Town CC', now: DateTime(2026, 12, 10));
    expect(pdf.length, greaterThan(2000));
    expect(String.fromCharCodes(pdf.take(5)), '%PDF-');
    await keep('fixtures_demo', pdf);
  });

  test('a double knockout prints its "Winner of Round 1, match 2" places', () async {
    final t = Tournament(
      id: newId(),
      name: 'Double Trouble Cup',
      format: 'double_knockout',
      startsOn: DateTime(2026, 12, 10),
      teams: [for (final (i, n) in ['Lions', 'Eagles', 'Falcons', 'Tigers'].indexed) TournamentTeam(id: 'd$i', name: n)],
    );
    generateFixtures(t, t.startsOn, ['Model Town ground'], newId: newId);
    final pdf = await buildFixturesPdf(t, organiser: 'Model Town CC', now: DateTime(2026, 12, 10));
    expect(String.fromCharCodes(pdf.take(5)), '%PDF-');
    await keep('fixtures_double', pdf);
  });

  test('a custom tournament with undated matches, a typed-in result and non-Latin names still prints', () async {
    final t = Tournament(
      id: newId(),
      name: 'Friday Night Bash',
      format: 'custom',
      startsOn: DateTime(2026, 12, 10),
      teams: [
        TournamentTeam(id: 'L', name: 'Lions'),
        TournamentTeam(id: 'E', name: 'Eagles'),
        TournamentTeam(id: 'S', name: 'شاہین'),
        TournamentTeam(id: 'F', name: 'Falcons'),
      ],
    )..open = true;
    assignGroups(t, 1);
    final played = fixtureForNewStage('Pre semi', at: DateTime(2026, 12, 10, 19), newId: newId)
      ..teamA = 'L'
      ..teamB = 'E'
      ..status = 'done'
      ..aRuns = 96
      ..aWkts = 5
      ..aBalls = 48
      ..bRuns = 81
      ..bWkts = 9
      ..bBalls = 48
      ..winner = 'L';
    final later = fixtureForNewStage('Pre semi', at: DateTime(2026, 12, 10, 20, 30), newId: newId)
      ..teamA = 'S'
      ..teamB = 'F'
      ..ground = 'Model Town ground';
    final fin = fixtureForNewStage('Final', at: DateTime(2026, 12, 12), newId: newId)
      ..srcA = 'W:${played.id}'
      ..srcB = 'W:${later.id}'
      ..noDate = true;
    t.fixtures.addAll([played, later, fin]);
    resolveBracket(t);
    expect(pdfSafe('شاہین – “Lions”'), '????? - "Lions"');
    final pdf = await buildFixturesPdf(t, organiser: 'Model Town CC', now: DateTime(2026, 12, 10));
    expect(pdf.length, greaterThan(2000));
    await keep('fixtures_custom', pdf);
  });
}
