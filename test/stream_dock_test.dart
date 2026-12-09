// The big stream panel over the keypad in every state, on a common phone
// (1080 × 2400 at 2.625, system font at 115%), to PNG files in test/shots/.
// Run: flutter test test/stream_dock_test.dart --update-goldens
@Tags(['screenshots'])
library;

import 'dart:io';

import 'package:cricket_club/data/app_state.dart';
import 'package:cricket_club/live/graphics.dart';
import 'package:cricket_club/main.dart';
import 'package:cricket_club/models/models.dart';
import 'package:cricket_club/scoring/engine.dart';
import 'package:cricket_club/screens/matches/scoring_screen.dart';
import 'package:cricket_club/screens/matches/stream_dock.dart';
import 'package:cricket_club/screens/matches/stream_graphics.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_camera_db.dart';
import 'scorer_states_test.dart' show play;

Future<void> _font(String family, String path) async {
  final l = FontLoader(family)..addFont(Future.value(ByteData.sublistView(File(path).readAsBytesSync())));
  await l.load();
}

void main() {
  setUpAll(() async {
    await _font('Inter', 'assets/fonts/Inter.ttf');
    await _font('SpaceGrotesk', 'assets/fonts/SpaceGrotesk.ttf');
    final sdk = Platform.environment['FLUTTER_ROOT'] ?? '/opt/sdk/flutter';
    await _font('MaterialIcons', '$sdk/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  });

  String ago(Duration d) => DateTime.now().toUtc().subtract(d).toIso8601String();
  Map<String, dynamic> cam({bool down = false}) => {
        'id': 'cam1',
        'token': '7KQ4M2ABXY',
        'match_id': 'match_live',
        'created_at': ago(const Duration(minutes: 45)),
        'stop_requested': false,
        'overlay_seq': 3,
        'state': down ? 'reconnecting' : 'live',
        'camera_seen_at': ago(Duration(seconds: down ? 8 : 1)),
        'live_since': ago(const Duration(minutes: 42, seconds: 18)),
        'camera': {'device': 'Android phone', 'height': 720, 'kbps': 2400, 'fps': 30, 'attempt': down ? 2 : 0},
        'relay': {'state': down ? 'retrying' : 'sending'},
      };

  GraphicsDirector dir(WidgetTester t) => t.widget<StreamDock>(find.byType(StreamDock)).director;

  Future<void> frames(WidgetTester t) async {
    for (var i = 0; i < 4; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> dock(WidgetTester t, String name, void Function(MatchRecord m) setup,
      {bool down = false, String lang = 'en', Size size = const Size(1080, 2400), double dpr = 2.625, double textScale = 1.15, Future<void> Function(WidgetTester t, MatchRecord m)? then}) async {
    SharedPreferences.setMockInitialValues({'demo': true, 'lang': lang});
    final s = AppState();
    await t.runAsync(() => s.init());
    final db = FakeCameraDb()..rows['cam1'] = cam(down: down);
    s.repo = db;
    final m = s.data.matches.firstWhere((x) => x.id == 'match_live');
    setup(m);
    t.view.physicalSize = size;
    t.view.devicePixelRatio = dpr;
    t.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await t.pumpWidget(ChangeNotifierProvider.value(value: s, child: const CricketApp()));
    await t.pumpAndSettle();
    t.state<NavigatorState>(find.byType(Navigator).first)
        .push(MaterialPageRoute(builder: (_) => const ScoringScreen(matchId: 'match_live')));
    await frames(t);
    await t.pump(const Duration(seconds: 1));
    await frames(t);
    if (then != null) {
      await then(t, m);
      await frames(t);
    }
    expect(find.byType(StreamDock), findsOneWidget);
    expect(t.takeException(), isNull); // no overflow
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/dock_$name.png'));
    await t.pumpWidget(const SizedBox());
  }

  int legal(Innings i) => i.legalBalls;
  void chase(MatchRecord m, int balls) {
    play(m, 0, (_) => false);
    play(m, 1, (i) => legal(i) >= balls && !i.needsBatter && !i.needsBowler);
  }

  // Redraws the scorer after the test changed the match behind its back.
  void redraw(WidgetTester t) => t.element(find.byType(ScoringScreen)).markNeedsBuild();

  Future<void> tapTile(WidgetTester t, String name) async {
    await t.tap(find.descendant(of: find.byType(StreamDock), matching: find.text(name)).first);
    await frames(t);
  }

  testWidgets('ready to show', (t) => dock(t, 'ready', (_) {}));
  testWidgets('up next after an over', (t) => dock(t, 'up_next_over', (m) => chase(m, 84), then: (t, m) async {
        final d = dir(t);
        d.settings.auto[GraphicKind.over] = AutoRule.everyOver;
        d.settings.auto[GraphicKind.chase] = AutoRule.manual;
        d.afterChange(m, 1);
      }));
  testWidgets('on stream', (t) => dock(t, 'on_stream', (_) {}, then: (t, m) => tapTile(t, 'Batting card')));
  testWidgets('kept on', (t) => dock(t, 'kept_on', (_) {}, then: (t, m) async {
        await tapTile(t, 'Batting card');
        await t.tap(find.text('Keep on'));
      }));
  testWidgets('wicket up next', (t) => dock(t, 'wicket', (m) {
        final i = m.inningsAt(0);
        i.add(const Ball(wicket: Dismissal.bowled));
        final used = i.batters.keys.toSet();
        i.add(NewBatter(m.squad(m.battingSide(0)).firstWhere((p) => !used.contains(p.id)).id, striker: true));
      }, then: (t, m) async => dir(t).afterChange(m, 0)));
  testWidgets('fifty up next', (t) => dock(t, 'fifty', (m) {
        m.inningsAt(0).add(const Ball(runs: 4, boundary: true)); // 47 -> 51
      }, then: (t, m) async => dir(t).afterChange(m, 0)));
  testWidgets('innings break', (t) => dock(t, 'innings_break', (m) {
        play(m, 0, (i) => legal(i) >= 119 && !i.needsBatter && !i.needsBowler);
      }, then: (t, m) async {
        // The last ball, without the summary screen, then the break cards.
        play(m, 0, (_) => false);
        redraw(t);
        final d = dir(t);
        d.afterChange(m, 0);
        d.show(d.suggested!);
      }));
  testWidgets('chase tiles', (t) => dock(t, 'chase', (m) => chase(m, 62)));
  testWidgets('camera reconnecting', (t) => dock(t, 'camera_down', (_) {}, down: true));
  testWidgets('card not ready', (t) => dock(t, 'not_ready', (_) {}, then: (t, m) => tapTile(t, 'Win predictor')));
  testWidgets('match over', (t) => dock(t, 'match_over', (m) {
        play(m, 0, (_) => false);
        play(m, 1, (i) => legal(i) >= 60 && !i.needsBatter && !i.needsBowler);
      }, then: (t, m) async {
        play(m, 1, (_) => false, ball: (_) => const Ball(runs: 6, boundary: true));
        redraw(t);
        if (m.result.isEmpty) m.result = 'Eagles won by 10 wickets';
        dir(t).afterChange(m, 1);
      }));
  testWidgets('auto show sheet', (t) => dock(t, 'auto_sheet', (_) {}, then: (t, m) async {
        await t.tap(find.text('Auto'));
        await t.pump();
        await t.pump(const Duration(milliseconds: 400));
      }));
  testWidgets('more cards', (t) => dock(t, 'more', (m) => chase(m, 62), then: (t, m) async {
        await tapTile(t, 'More');
        await t.pump(const Duration(milliseconds: 400));
      }));
  testWidgets('panel hidden', (t) => dock(t, 'hidden', (_) {}, then: (t, m) async {
        await t.tap(find.byIcon(Icons.keyboard_arrow_down));
        await frames(t);
      }));
  testWidgets('panel hidden, card on', (t) => dock(t, 'hidden_on', (_) {}, then: (t, m) async {
        await tapTile(t, 'Batting card');
        await t.tap(find.byIcon(Icons.keyboard_arrow_down));
        await frames(t);
      }));
  testWidgets('hidden: match at a glance', (t) => dock(t, 'glance_first', (_) {}, then: (t, m) async {
        await t.tap(find.byIcon(Icons.keyboard_arrow_down));
        await frames(t);
      }));
  testWidgets('hidden in a chase: match at a glance', (t) => dock(t, 'glance_chase', (m) => chase(m, 62), then: (t, m) async {
        await t.tap(find.byIcon(Icons.keyboard_arrow_down));
        await frames(t);
      }));
  testWidgets('iPhone SE', (t) => dock(t, 'iphone_se', (_) {}, size: const Size(750, 1334), dpr: 2));
  testWidgets('iPhone SE, card on', (t) => dock(t, 'iphone_se_on', (_) {}, size: const Size(750, 1334), dpr: 2,
      then: (t, m) async => dir(t).show(GraphicKind.batting)));
  testWidgets('big phone, big font', (t) => dock(t, 'big_font', (_) {}, size: const Size(1440, 3200), dpr: 3.5, textScale: 1.3,
      then: (t, m) async => dir(t).show(GraphicKind.batting)));
  testWidgets('tablet', (t) => dock(t, 'tablet', (_) {}, size: const Size(1600, 2560), dpr: 2));
  // Long team and player names, in English and Urdu, with a big font.
  void longNames(MatchRecord m) {
    m.teamA = 'Lahore Qalandars Gulberg Cricket Club';
    m.teamB = 'Karachi Kings Defence Housing Authority XI';
    for (final p in [...m.squadA, ...m.squadB]) {
      p.name = '${p.name} Abdul Rehman Khan';
    }
  }

  testWidgets('long names', (t) => dock(t, 'long_names', longNames, textScale: 1.3,
      then: (t, m) async => dir(t).show(GraphicKind.batter)));
  testWidgets('long names, chase up next', (t) => dock(t, 'long_names_chase', (m) {
        longNames(m);
        chase(m, 84);
      }, textScale: 1.3, then: (t, m) async => dir(t).afterChange(m, 1)));
  testWidgets('long names, hidden', (t) => dock(t, 'long_names_glance', (m) {
        longNames(m);
        chase(m, 62);
      }, size: const Size(1080, 2340), dpr: 2.75, then: (t, m) async {
        await t.tap(find.byIcon(Icons.keyboard_arrow_down));
      }));
  testWidgets('urdu', (t) => dock(t, 'urdu', (_) {}, lang: 'ur', then: (t, m) async => dir(t).show(GraphicKind.batting)));
  testWidgets('small phone', (t) => dock(t, 'small_phone', (_) {}, size: const Size(720, 1440), then: (t, m) async => dir(t).show(GraphicKind.batting)));
}
