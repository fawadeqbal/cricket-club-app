// Renders the shared green tab strip in each state to PNG files in
// test/shots/. Run: flutter test test/tabs_shots_test.dart --update-goldens
@Tags(['screenshots'])
library;

import 'dart:io';

import 'package:cricket_club/data/app_state.dart';
import 'package:cricket_club/main.dart';
import 'package:cricket_club/services/weather.dart';
import 'package:cricket_club/theme/tokens.dart';
import 'package:cricket_club/widgets/ds.dart';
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

class _Bar extends StatefulWidget {
  final List<String> tabs;
  final String title;
  final double offset;
  final bool rtl;
  const _Bar(this.title, this.tabs, {super.key, this.offset = 0, this.rtl = false});
  @override
  State<_Bar> createState() => _BarState();
}

class _BarState extends State<_Bar> with SingleTickerProviderStateMixin {
  late final c = TabController(length: widget.tabs.length, vsync: this);
  @override
  void initState() {
    super.initState();
    if (widget.offset != 0) c.offset = widget.offset;
  }

  @override
  Widget build(BuildContext context) => Directionality(
        textDirection: widget.rtl ? TextDirection.rtl : TextDirection.ltr,
        child: SizedBox(
          height: 116,
          child: AppBar(
            backgroundColor: C.g700,
            foregroundColor: Colors.white,
            title: Text(widget.title, style: const TextStyle(fontFamily: 'Inter', fontFamilyFallback: ['NotoNastaliqUrdu'], fontWeight: FontWeight.w600)),
            bottom: GreenTabs(widget.tabs, controller: c),
          ),
        ),
      );
}

void main() {
  setUpAll(() async {
    await _font('Inter', 'assets/fonts/Inter.ttf');
    await _font('NotoNastaliqUrdu', 'assets/fonts/NotoNastaliqUrdu.ttf');
    await _font('SpaceGrotesk', 'assets/fonts/SpaceGrotesk.ttf');
    final sdk = Platform.environment['FLUTTER_ROOT'] ?? '/opt/sdk/flutter';
    await _font('MaterialIcons', '$sdk/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  });
  setUp(() {
    WeatherStore.instance.reset();
    WeatherStore.fetcher = (place) async => fakeWeather(DateTime.now(), place: place, rainFrom: 5);
  });
  tearDown(() => WeatherStore.fetcher = null);

  for (final lang in ['en', 'ur']) {
    testWidgets('matches screen $lang', (t) async {
      SharedPreferences.setMockInitialValues({'demo': true, 'lang': lang});
      final app = AppState();
      await t.runAsync(() => app.init());
      t.view.physicalSize = const Size(1080, 2340);
      t.view.devicePixelRatio = 2.75;
      addTearDown(t.view.reset);
      await t.pumpWidget(ChangeNotifierProvider.value(value: app, child: const CricketApp()));
      await t.pumpAndSettle();
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
      await t.pumpAndSettle();
      final nav = find.byType(NavigationBar);
      await t.tap(find.descendant(of: nav, matching: find.byType(NavigationDestination)).at(2));
      await t.pumpAndSettle();
      await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/tabs_matches_$lang.png'));
    });
  }

  Widget label(String s) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 18, 16, 8),
        child: Text(s, style: const TextStyle(fontFamily: 'Inter', fontSize: 13, fontWeight: FontWeight.w700, color: Color(0xFF5B6B64))),
      );

  testWidgets('tap transition frames', (t) async {
    t.view.physicalSize = const Size(1080, 330);
    t.view.devicePixelRatio = 2.75;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(fontFamily: 'Inter'),
      home: const Scaffold(body: _Bar('Matches', ['LIVE', 'UPCOMING', 'COMPLETED'])),
    ));
    await t.pumpAndSettle();
    await t.tap(find.text('COMPLETED').first);
    for (var f = 0; f <= 6; f++) {
      await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/tabs_frame_$f.png'));
      await t.pump(const Duration(milliseconds: 60));
    }
    await t.pumpAndSettle();
  });

  testWidgets('tab states', (t) async {
    t.view.physicalSize = const Size(1080, 2700);
    t.view.devicePixelRatio = 2.75;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(fontFamily: 'Inter'),
      home: Scaffold(
        backgroundColor: const Color(0xFFF4F6F5),
        body: ListView(padding: const EdgeInsets.only(top: 8), children: [
          label('1. Selected (Matches)'),
          const _Bar('Matches', ['LIVE', 'UPCOMING', 'COMPLETED']),
          label('2. Mid-switch, halfway to Upcoming'),
          const _Bar('Matches', ['LIVE', 'UPCOMING', 'COMPLETED'], offset: .5),
          label('3. Pressed (finger on Completed)'),
          const _Bar('Matches', ['LIVE', 'UPCOMING', 'COMPLETED'], key: ValueKey('press')),
          label('4. Four tabs (player profile)'),
          const _Bar('Haroon', ['OVERVIEW', 'BATTING', 'BOWLING', 'MATCHES']),
          label('5. Long names scroll (scorecard)'),
          const _Bar('Scorecard', ['GHAZAN STAR', 'HAROON 11', 'SUPER OVER', 'COMMENTARY']),
          label('6. Urdu, right to left'),
          const _Bar('میچز', ['لائیو', 'آنے والے', 'مکمل'], rtl: true),
        ]),
      ),
    ));
    await t.pumpAndSettle();
    final pressBar = find.byKey(const ValueKey('press'));
    final target = find.descendant(of: pressBar, matching: find.text('COMPLETED')).first;
    final g = await t.startGesture(t.getCenter(target));
    await t.pump(const Duration(milliseconds: 220));
    await t.pump(const Duration(milliseconds: 200));
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/tabs_states.png'));
    await g.cancel();
  });
}
