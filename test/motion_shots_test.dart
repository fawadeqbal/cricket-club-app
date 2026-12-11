// Renders the micro-interactions (shrinking + button, live pulse, ball
// refresh, saved tick, undo, I'm in tick, boundary moment, skeleton) to PNG
// files in test/shots/.
// Run: flutter test test/motion_shots_test.dart --update-goldens
@Tags(['screenshots'])
library;

import 'dart:io';

import 'package:cricket_club/data/app_state.dart';
import 'package:cricket_club/main.dart';
import 'package:cricket_club/models/models.dart';
import 'package:cricket_club/screens/matches/scoring_screen.dart';
import 'package:cricket_club/services/weather.dart';
import 'package:cricket_club/widgets/ds.dart';
import 'package:cricket_club/widgets/match_card.dart';
import 'package:cricket_club/widgets/motion.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_weather.dart';

Future<void> _font(String family, String path) async {
  final l = FontLoader(family)..addFont(Future.value(ByteData.sublistView(File(path).readAsBytesSync())));
  await l.load();
}

void main() {
  setUpAll(() async {
    await _font('Inter', 'assets/fonts/Inter.ttf');
    await _font('SpaceGrotesk', 'assets/fonts/SpaceGrotesk.ttf');
    await _font('NotoNastaliqUrdu', 'assets/fonts/NotoNastaliqUrdu.ttf');
    final sdk = Platform.environment['FLUTTER_ROOT'] ?? '/opt/sdk/flutter';
    await _font('MaterialIcons', '$sdk/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  });
  setUp(() {
    WeatherStore.instance.reset();
    WeatherStore.fetcher = (place) async => fakeWeather(DateTime.now(), place: place, rainFrom: 5);
  });
  tearDown(() => WeatherStore.fetcher = null);

  late AppState app;
  Future<void> open(WidgetTester t) async {
    SharedPreferences.setMockInitialValues({'demo': true, 'lang': 'en'});
    app = AppState();
    await t.runAsync(() => app.init());
    t.view.physicalSize = const Size(1080, 2340);
    t.view.devicePixelRatio = 2.75;
    addTearDown(t.view.reset);
    await t.pumpWidget(ChangeNotifierProvider.value(value: app, child: const CricketApp()));
    await t.pumpAndSettle();
    await t.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
    await t.pumpAndSettle();
  }

  Future<void> nav(WidgetTester t, String label) async {
    await t.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text(label)));
    await t.pumpAndSettle();
  }

  Future<void> shot(String name) => expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/motion_$name.png'));

  testWidgets('home: extended + and live pulse', (t) async {
    await open(t);
    await shot('home_top');
  });

  testWidgets('home scrolled: + shrinks', (t) async {
    await open(t);
    await t.drag(find.byType(Scrollable).first, const Offset(0, -500));
    await t.pumpAndSettle();
    expect(t.widget<FloatingActionButton>(find.byType(FloatingActionButton).first).isExtended, isFalse);
    await shot('home_scrolled');
  });

  testWidgets('pull to refresh ball', (t) async {
    await open(t);
    await nav(t, 'Matches');
    final g = await t.startGesture(t.getCenter(find.byType(StandardMatchCard).first));
    for (var i = 0; i < 12; i++) {
      await g.moveBy(const Offset(0, 25));
      await t.pump(const Duration(milliseconds: 16));
    }
    await t.pump(const Duration(milliseconds: 100));
    await shot('refresh');
    await g.up();
    await t.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 5));
  });

  testWidgets('saved tick', (t) async {
    await open(t);
    await t.tap(find.byType(FloatingActionButton).first);
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).first, '1000');
    await t.pumpAndSettle();
    await t.tap(find.text('Donor'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).at(1), 'Sheikh Traders');
    await t.pumpAndSettle();
    final save = find.text('Save entry');
    await t.scrollUntilVisible(save, 300,
        scrollable: find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).last);
    await t.pumpAndSettle();
    await t.tap(save);
    await t.pump();
    await t.pump(const Duration(milliseconds: 380));
    await shot('saved_tick');
    await t.pumpAndSettle();
  });

  testWidgets('undo after void', (t) async {
    await open(t);
    await nav(t, 'Money');
    await t.longPress(find.byType(ListRow).first);
    await t.pumpAndSettle();
    await t.tap(find.text('Void').last);
    await t.pumpAndSettle();
    await t.tap(find.descendant(of: find.byType(AppDialog<bool>), matching: find.text('Void')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 600));
    await shot('void_undo');
  });

  testWidgets("I'm in tick", (t) async {
    await open(t);
    await t.scrollUntilVisible(find.text('NEXT MATCH'), 300, scrollable: find.byType(Scrollable).first);
    await t.pumpAndSettle();
    final chip = find.widgetWithText(AppChip, "I'm in");
    await t.ensureVisible(chip);
    await t.pumpAndSettle();
    if (t.widget<AppChip>(chip).selected) {
      await t.tap(chip);
      await t.pumpAndSettle();
    }
    await t.tap(chip);
    await t.pumpAndSettle();
    await shot('im_in');
  });

  testWidgets('boundary moment', (t) async {
    await open(t);
    final live = app.data.matches.firstWhere((m) => m.status == MatchStatus.live);
    final nav0 = t.state<NavigatorState>(find.byType(Navigator).first);
    nav0.push(MaterialPageRoute(builder: (_) => ScoringScreen(matchId: live.id)));
    await t.pumpAndSettle();
    await t.tap(find.text('4').last);
    await t.pump();
    await t.pump(const Duration(milliseconds: 200));
    await shot('boundary');
    await t.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 5));
  });

  testWidgets('skeleton', (t) async {
    t.view.physicalSize = const Size(1080, 1200);
    t.view.devicePixelRatio = 2.75;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        backgroundColor: const Color(0xFFF4F7F5),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          Skeleton.card(),
          const SizedBox(height: 12),
          Skeleton.card(),
        ]),
      ),
    ));
    await t.pump();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/motion_skeleton.png'));
  });
}
