// Renders the shared innings summary (Scorecard tabs, Super Over tab, the
// innings break) and the PDF scorecard to files in test/shots/.
// Run: flutter test test/innings_summary_shots_test.dart --update-goldens
@Tags(['screenshots'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:cricket_club/data/app_state.dart';
import 'package:cricket_club/main.dart';
import 'package:cricket_club/models/models.dart';
import 'package:cricket_club/public/public_card.dart';
import 'package:cricket_club/scoring/engine.dart';
import 'package:cricket_club/scoring/innings_facts.dart';
import 'package:cricket_club/screens/matches/innings_summary_screen.dart';
import 'package:cricket_club/screens/matches/scorecard_screen.dart';
import 'package:cricket_club/services/export_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _font(String family, String path) async {
  final l = FontLoader(family)..addFont(Future.value(ByteData.sublistView(File(path).readAsBytesSync())));
  await l.load();
}

/// Ghazan Star v Mehtab Shah Star, two overs a side, level, then a Super Over.
MatchRecord superOverMatch() {
  final a = [
    for (final n in ['Shariq', 'Haroon', 'Fawad', 'Tauseef', 'Bilal', 'Usman']) Player('a$n', n),
  ];
  final names = ['Fawad', 'Mahtab', 'Testinf', 'Zain', 'Ali', 'Hamza'];
  final b = [for (var k = 0; k < names.length; k++) Player('bb$k', names[k])];
  final m = MatchRecord(
    id: 'match_so',
    teamA: 'Ghazan Star',
    teamB: 'Mehtab Shah Star',
    format: 'Custom',
    overs: 2,
    ground: 'Ghazan Star Stadium',
    startsAt: DateTime(2026, 12, 9, 14),
    status: MatchStatus.completed,
    squadA: a,
    squadB: b,
    tossWinner: 'A',
    tossDecision: 'bat',
    battingFirst: 'A',
  );
  void play(List<String> bat, List<String> bowl, List<Ball> balls, List<String> next) {
    final n = m.innings.length;
    final i = Innings(m.rulesFor(n));
    m.innings.add(i.events);
    i.add(NewBatter(bat[0]));
    i.add(NewBatter(bat[1], striker: false));
    var k = 0, w = 0;
    for (final ball in balls) {
      if (i.isComplete) break;
      if (i.needsBowler) i.add(NewBowler(bowl[w++ % bowl.length]));
      if (i.needsBatter && k < next.length) i.add(NewBatter(next[k++]));
      i.add(ball);
    }
  }

  const f = Ball(runs: 4, boundary: true), s = Ball(runs: 6, boundary: true), one = Ball(runs: 1);
  const wd = Ball(extra: Extra.wide), nb = Ball(extra: Extra.noBall);
  play(['aShariq', 'aHaroon'], ['bb0', 'bb1'], [
    f,
    s,
    f,
    one,
    f,
    f,
    wd,
    nb,
    f,
    wd,
    wd,
    one,
    f,
    const Ball(runs: 2),
    one,
    one,
    one,
  ], []);
  play(
    ['bb0', 'bb1'],
    ['aFawad', 'aTauseef'],
    [s, f, const Ball(wicket: Dismissal.bowled), s, f, f, one, f, wd, f, const Ball(runs: 2), one, const Ball(runs: 3)],
    ['bb2'],
  );
  // Super Over: Mehtab Shah Star bat first.
  play(
    ['bb0', 'bb1'],
    ['aShariq'],
    [const Ball(wicket: Dismissal.bowled), const Ball(wicket: Dismissal.caught, fielder: 'aHaroon')],
    ['bb2'],
  );
  return m;
}

void main() {
  setUpAll(() async {
    await _font('Inter', 'assets/fonts/Inter.ttf');
    await _font('SpaceGrotesk', 'assets/fonts/SpaceGrotesk.ttf');
    final sdk = Platform.environment['FLUTTER_ROOT'] ?? '/opt/sdk/flutter';
    await _font('MaterialIcons', '$sdk/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  });

  Future<AppState> open(WidgetTester t) async {
    SharedPreferences.setMockInitialValues({'demo': true, 'lang': 'en'});
    final s = AppState();
    await t.runAsync(() => s.init());
    t.view.physicalSize = const Size(1080, 2340);
    t.view.devicePixelRatio = 2.625;
    await t.pumpWidget(ChangeNotifierProvider.value(value: s, child: const CricketApp()));
    await t.pumpAndSettle();
    return s;
  }

  NavigatorState nav(WidgetTester t) => t.state<NavigatorState>(find.byType(Navigator).first);

  for (final (tab, name) in [(0, 'scorecard_innings1'), (1, 'scorecard_innings2'), (2, 'scorecard_super_over')]) {
    testWidgets(name, (t) async {
      final s = await open(t);
      final m = superOverMatch();
      m.result = m.computeResult();
      s.data.matches.add(m);
      nav(t).push(
        MaterialPageRoute(
          builder: (_) => ScorecardScreen(matchId: m.id, initialTab: tab),
        ),
      );
      await t.pumpAndSettle();
      await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/$name.png'));
    });
  }

  testWidgets('scorecard live', (t) async {
    await open(t);
    nav(t).push(MaterialPageRoute(builder: (_) => const ScorecardScreen(matchId: 'match_live')));
    await t.pumpAndSettle();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/scorecard_live.png'));
  });

  testWidgets('innings break', (t) async {
    final s = await open(t);
    final m = superOverMatch();
    s.data.matches.add(m);
    nav(t).push(
      MaterialPageRoute(
        builder: (_) => InningsSummaryScreen(
          match: m,
          innings: 2,
          title: 'Super Over',
          headline: 'Ghazan Star need 1 to win',
          subline: 'from 6 balls · required rate 1.00',
          go: 'Start the chase',
        ),
      ),
    );
    await t.pumpAndSettle();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/innings_break_shared.png'));
  });

  test('pdf scorecard', () async {
    final m = superOverMatch();
    m.result = m.computeResult();
    expect(InningsLine.of(m, 0)!.kind, InningsLineKind.target);
    final bytes = await ExportService.scorecardPdf(m);
    File('test/shots/scorecard.pdf').writeAsBytesSync(bytes);
    // The same match as the public page gets it, for tool/public_site checks.
    File('build/public_card_super_over.json').createSync(recursive: true);
    File('build/public_card_super_over.json')
        .writeAsStringSync(jsonEncode(buildMatchCard(m, clubName: 'Ghazan Star Club')));
  });
}
