// Every state the scorer can be in, rendered at a common phone size
// (411 × 914 at 2.625, system font at 115%) to PNG files in test/shots/.
// Run: flutter test test/scorer_states_test.dart --update-goldens
@Tags(['screenshots'])
library;

import 'dart:io';

import 'package:cricket_club/data/app_state.dart';
import 'package:cricket_club/main.dart';
import 'package:cricket_club/models/models.dart';
import 'package:cricket_club/scoring/engine.dart';
import 'package:cricket_club/screens/matches/scoring_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _font(String family, String path) async {
  final l = FontLoader(family)..addFont(Future.value(ByteData.sublistView(File(path).readAsBytesSync())));
  await l.load();
}

/// Bowls innings [n] of [m] until [stop] says so or it ends, choosing
/// batters and bowlers like a scorer would; [ball] gives each delivery.
void play(MatchRecord m, int n, bool Function(Innings i) stop, {Ball Function(int k)? ball}) {
  while (m.innings.length <= n) {
    m.innings.add([]);
  }
  final i = m.inningsAt(n);
  final bat = m.squad(m.battingSide(n)), bowl = m.squad(m.battingSide(n) == 'A' ? 'B' : 'A');
  var k = 0;
  const pattern = [1, 0, 4, 1, 2, 0, 1, 6, 0, 1, 2, 1];
  while (!i.isComplete && !stop(i)) {
    if (i.needsBatter) {
      final used = i.batters.keys.toSet();
      i.add(NewBatter(bat.firstWhere((p) => !used.contains(p.id)).id, striker: i.striker == null));
      continue;
    }
    if (i.needsBowler) {
      i.add(NewBowler(bowl.skip(3).firstWhere((p) => i.canBowl(p.id)).id));
      continue;
    }
    i.add(ball?.call(k) ?? Ball(runs: pattern[k % pattern.length], boundary: pattern[k % pattern.length] >= 4));
    k++;
  }
}

void main() {
  setUpAll(() async {
    await _font('Inter', 'assets/fonts/Inter.ttf');
    await _font('SpaceGrotesk', 'assets/fonts/SpaceGrotesk.ttf');
    final sdk = Platform.environment['FLUTTER_ROOT'] ?? '/opt/sdk/flutter';
    await _font('MaterialIcons', '$sdk/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  });

  Future<void> state(WidgetTester t, String name, void Function(MatchRecord m) setup,
      {bool landscape = false, Future<void> Function(WidgetTester t)? then}) async {
    SharedPreferences.setMockInitialValues({'demo': true, 'lang': 'en'});
    final s = AppState();
    await t.runAsync(() => s.init());
    setup(s.data.matches.firstWhere((x) => x.id == 'match_live'));
    t.view.physicalSize = landscape ? const Size(2400, 1080) : const Size(1080, 2400);
    t.view.devicePixelRatio = 2.625;
    t.platformDispatcher.textScaleFactorTestValue = 1.15;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await t.pumpWidget(ChangeNotifierProvider.value(value: s, child: const CricketApp()));
    await t.pumpAndSettle();
    t.state<NavigatorState>(find.byType(Navigator).first)
        .push(MaterialPageRoute(builder: (_) => const ScoringScreen(matchId: 'match_live')));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull); // no overflow
    if (then != null) await then(t);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/state_$name.png'));
    await t.pumpWidget(const SizedBox());
  }

  int legal(Innings i) => i.legalBalls;

  // First innings
  testWidgets('new match: pick openers', (t) => state(t, 'new_match', (m) => m.innings.clear()));
  testWidgets('first ball', (t) => state(t, 'first_ball', (m) {
        m.innings.clear();
        play(m, 0, (i) => !i.needsBatter && !i.needsBowler);
      }));
  testWidgets('over ends: pick bowler', (t) => state(t, 'pick_bowler', (m) {
        play(m, 0, (i) => i.thisOver.isEmpty && legal(i) > 80);
      }));
  testWidgets('wicket: pick batter', (t) => state(t, 'pick_batter', (m) {
        m.inningsAt(0).add(const Ball(wicket: Dismissal.bowled));
      }));
  testWidgets('free hit', (t) => state(t, 'free_hit', (m) => m.inningsAt(0).add(const Ball(extra: Extra.noBall))));
  testWidgets('innings break', (t) => state(t, 'innings_break', (m) => play(m, 0, (_) => false)));

  // The chase
  void chaseTo(MatchRecord m, int balls) {
    play(m, 0, (_) => false);
    play(m, 1, (i) => legal(i) >= balls && !i.needsBatter && !i.needsBowler);
  }

  testWidgets('chase', (t) => state(t, 'chase', (m) => chaseTo(m, 62)));
  testWidgets('chase last over', (t) => state(t, 'chase_last_over', (m) => chaseTo(m, 116)));
  testWidgets('chase landscape', (t) => state(t, 'chase_landscape', (m) => chaseTo(m, 62), landscape: true));
  testWidgets('match won', (t) => state(t, 'match_won', (m) {
        play(m, 0, (_) => false);
        play(m, 1, (_) => false, ball: (_) => const Ball(runs: 6, boundary: true));
      }));
  testWidgets('all out', (t) => state(t, 'all_out', (m) {
        play(m, 0, (_) => false);
        play(m, 1, (_) => false, ball: (k) => k.isEven ? const Ball(wicket: Dismissal.bowled) : const Ball(runs: 1));
      }));
  /// Plays the chase to the first innings' score exactly, then dots out.
  void tie(MatchRecord m) {
    final level = m.inningsAt(0).score;
    play(m, 1, (_) => false, ball: (_) {
      final i = m.inningsAt(1);
      final left = level - i.score;
      return left >= 6 ? const Ball(runs: 6, boundary: true) : left > 0 ? const Ball(runs: 1) : const Ball();
    });
  }

  testWidgets('tied', (t) => state(t, 'tied', (m) {
        play(m, 0, (_) => false);
        tie(m);
      }));
  testWidgets('super over', (t) => state(t, 'super_over', (m) {
        play(m, 0, (_) => false);
        tie(m);
        play(m, 2, (i) => legal(i) >= 3 && !i.needsBatter);
      }));

  // What a tap did shows as a pill under the app bar.
  Future<void> tapKey(WidgetTester t, String label) async {
    await t.tap(find.descendant(of: find.byType(InkWell), matching: find.text(label)).last);
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
  }

  testWidgets('cue: four', (t) => state(t, 'cue_four', (_) {}, then: (t) => tapKey(t, '4')));
  testWidgets('cue: six', (t) => state(t, 'cue_six', (_) {}, then: (t) => tapKey(t, '6')));
  testWidgets('cue: runs', (t) => state(t, 'cue_runs', (_) {}, then: (t) => tapKey(t, '2')));
  testWidgets('cue: fifty', (t) => state(t, 'cue_fifty', (_) {}, then: (t) async {
        await tapKey(t, '4'); // Bilal Ahmed 47 -> 51: FOUR, then the 50
        await t.pump(const Duration(milliseconds: 1500));
        await t.pump(const Duration(milliseconds: 300));
      }));
  testWidgets('cue: undo', (t) => state(t, 'cue_undo', (_) {}, then: (t) => tapKey(t, 'UNDO')));
  testWidgets('cue: strike change', (t) => state(t, 'cue_strike', (_) {}, then: (t) async {
        await t.tap(find.text('Hamza Zafar').first);
        await t.pump();
        await t.pump(const Duration(milliseconds: 300));
      }));
}
