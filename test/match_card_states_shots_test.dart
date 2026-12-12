// Renders every state of the standard match card to test/shots/, in
// English and Urdu, so a change to the shared card can be checked at once.
// Run: flutter test test/match_card_states_shots_test.dart --update-goldens
@Tags(['screenshots'])
library;

import 'dart:io';

import 'package:cricket_club/data/app_state.dart';
import 'package:cricket_club/services/weather.dart';
import 'package:cricket_club/theme/app_theme.dart';
import 'package:cricket_club/theme/tokens.dart';
import 'package:cricket_club/widgets/match_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_weather.dart';

Future<void> _font(String family, String path) async {
  final l = FontLoader(family)..addFont(Future.value(ByteData.sublistView(File(path).readAsBytesSync())));
  await l.load();
}

const _a = Color(0xFF7B3FA0), _b = Color(0xFF1F6FB2);

List<(String, MatchCardData, Widget?)> _cards(DateTime now) {
  MatchSideView side(String n, String sh, Color c,
          {String score = '', String overs = '', String note = '', bool batting = false, bool won = false, bool dim = false, bool unknown = false}) =>
      MatchSideView(
          name: n, short: sh, color: c, score: score, overs: overs, note: note, batting: batting, won: won, dim: dim, unknown: unknown);
  final hawks = side('Hawks', 'HAW', _a), panthers = side('Panthers', 'PAN', _b);
  return [
    (
      'Upcoming, in 2 days',
      MatchCardData(
          phase: MatchPhase.upcoming,
          topLine: 'T20 · Winter Cup · Group B',
          sides: [side('Hawks', 'HAW', _a, note: '8 W · 2 L'), side('Panthers', 'PAN', _b, note: '5 W · 5 L')],
          startsAt: now.add(const Duration(days: 2, hours: 3)),
          ground: 'Model Town ground'),
      null
    ),
    (
      'Upcoming, today, with Start',
      MatchCardData(
          phase: MatchPhase.upcoming,
          topLine: 'Practice',
          sides: [hawks, panthers],
          startsAt: now.add(const Duration(hours: 4)),
          ground: 'Johar Town ground'),
      Row(children: [const Expanded(child: Text('6 coming')), MatchCardButton(label: 'Start', onPressed: () {})])
    ),
    (
      'Upcoming, starting soon, no top line',
      MatchCardData(
          phase: MatchPhase.upcoming, topLine: '', sides: [hawks, panthers], startsAt: now.add(const Duration(minutes: 10))),
      null
    ),
    (
      'Upcoming, no date, teams not decided, tag',
      MatchCardData(
          phase: MatchPhase.upcoming,
          topLine: 'Final',
          sides: [side('Not decided', '?', C.disabledBg, unknown: true), side('Not decided', '?', C.disabledBg, unknown: true)],
          startsAt: now,
          noDate: true,
          tags: const [MatchTag('Needs a date', Color(0xFFFFF3DC), Color(0xFFB26A00), icon: Icons.event_busy)]),
      null
    ),
    (
      'Upcoming, very long names',
      MatchCardData(
          phase: MatchPhase.upcoming,
          topLine: 'T20 · Lahore Winter Championship Cup 2026 · Quarter-final 2',
          sides: [
            side('Shaheen Cricket Club Gulberg Lahore Blues', 'SCC', _a),
            side('Model Town Gymkhana Strikers XI', 'MTG', _b)
          ],
          startsAt: now.add(const Duration(days: 9)),
          ground: 'Lahore Gymkhana main ground, Upper Mall Road'),
      null
    ),
    (
      'Live, first innings',
      MatchCardData(
          phase: MatchPhase.live,
          topLine: 'T20 · Winter Cup',
          sides: [
            side('Hawks', 'HAW', _a, score: '96/3', overs: '11.2 ov', batting: true),
            side('Panthers', 'PAN', _b, note: 'Yet to bat')
          ],
          status: 'First innings · CRR 8.47 · Ali 41* · Usman 12*',
          startsAt: now.subtract(const Duration(hours: 1)),
          ground: 'Model Town ground'),
      null
    ),
    (
      'Live, no ground, Open scorer (Home Live now)',
      MatchCardData(
          phase: MatchPhase.live,
          topLine: 'T10',
          sides: [
            side('Ghazan Star', 'GS', _a, score: '43/2', overs: '1.5 ov', batting: true),
            side('Fawad', 'FAW', _b, note: 'Yet to bat')
          ],
          status: '1st innings · CRR 23.45 · 3 0* · 1 13*',
          startsAt: now.subtract(const Duration(minutes: 20))),
      Row(children: [const Spacer(), MatchCardButton(label: 'Open scorer', onPressed: () {})])
    ),
    (
      'Live, with ground, Open scorer',
      MatchCardData(
          phase: MatchPhase.live,
          topLine: 'T20 · Winter Cup',
          sides: [
            side('Hawks', 'HAW', _a, score: '96/3', overs: '11.2 ov', batting: true),
            side('Panthers', 'PAN', _b, note: 'Yet to bat')
          ],
          status: 'First innings · CRR 8.47 · Ali 41* · Usman 12*',
          startsAt: now.subtract(const Duration(hours: 1)),
          ground: 'Model Town ground'),
      Row(children: [const Spacer(), MatchCardButton(label: 'Open scorer', onPressed: () {})])
    ),
    (
      'Live, chase',
      MatchCardData(
          phase: MatchPhase.live,
          topLine: 'T20 · Winter Cup',
          sides: [
            side('Hawks', 'HAW', _a, score: '170/5', overs: '20 ov', dim: true),
            side('Panthers', 'PAN', _b, score: '120/4', overs: '15.0 ov', batting: true)
          ],
          status: 'Panthers need 51 from 30 balls · RRR 10.2',
          startsAt: now.subtract(const Duration(hours: 2)),
          ground: 'Model Town ground'),
      null
    ),
    (
      'Innings break',
      MatchCardData(
          phase: MatchPhase.inningsBreak,
          topLine: 'T20',
          sides: [side('Hawks', 'HAW', _a, score: '170/5', overs: '20 ov'), side('Panthers', 'PAN', _b, note: 'Yet to bat', dim: true)],
          status: 'Panthers need 171 to win',
          startsAt: now.subtract(const Duration(hours: 1, minutes: 30)),
          ground: 'Model Town ground'),
      null
    ),
    (
      'Result, with player of the match',
      MatchCardData(
          phase: MatchPhase.result,
          topLine: 'T20 · Winter Cup · Group B',
          sides: [
            side('Hawks', 'HAW', _a, score: '170/5', overs: '20 ov', won: true),
            side('Panthers', 'PAN', _b, score: '150/8', overs: '20 ov', dim: true)
          ],
          status: 'Hawks won by 20 runs · Player of the match: Ali Raza',
          startsAt: now.subtract(const Duration(days: 1)),
          ground: 'Model Town ground'),
      null
    ),
    (
      'Result only (typed in), tie',
      MatchCardData(
          phase: MatchPhase.result,
          topLine: 'Friendly',
          sides: [side('Hawks', 'HAW', _a, score: '140/10', overs: '19.3 ov'), side('Panthers', 'PAN', _b, score: '140/9', overs: '20 ov')],
          status: 'Match tied',
          startsAt: now.subtract(const Duration(days: 3)),
          ground: 'Johar Town ground',
          tags: const [MatchTag('Result only', C.voidBg, C.muted)]),
      null
    ),
    (
      'Innings break, no ground, Open scorer',
      MatchCardData(
          phase: MatchPhase.inningsBreak,
          topLine: 'T10',
          sides: [side('Hawks', 'HAW', _a, score: '98/4', overs: '10 ov'), side('Panthers', 'PAN', _b, note: 'Yet to bat', dim: true)],
          status: 'Panthers need 99 to win',
          startsAt: now.subtract(const Duration(minutes: 50))),
      Row(children: [const Spacer(), MatchCardButton(label: 'Open scorer', onPressed: () {})])
    ),
    (
      'Result, no ground',
      MatchCardData(
          phase: MatchPhase.result,
          topLine: 'T10',
          sides: [
            side('Hawks', 'HAW', _a, score: '98/4', overs: '10 ov', dim: true),
            side('Panthers', 'PAN', _b, score: '99/0', overs: '7.1 ov', won: true)
          ],
          status: 'Panthers won by 10 wickets',
          startsAt: now.subtract(const Duration(days: 1)),
          noDate: true),
      null
    ),
    (
      'Abandoned',
      MatchCardData(
          phase: MatchPhase.abandoned,
          topLine: 'T20 · Winter Cup',
          sides: [side('Hawks', 'HAW', _a, note: 'Did not bat'), side('Panthers', 'PAN', _b, note: 'Did not bat')],
          status: 'No result',
          startsAt: now.subtract(const Duration(days: 2)),
          ground: 'Model Town ground'),
      null
    ),
  ];
}

void main() {
  setUpAll(() async {
    await _font('Inter', 'assets/fonts/Inter.ttf');
    await _font('SpaceGrotesk', 'assets/fonts/SpaceGrotesk.ttf');
    await _font('NotoNastaliqUrdu', 'assets/fonts/NotoNastaliqUrdu.ttf');
    final sdk = Platform.environment['FLUTTER_ROOT'] ?? '/opt/sdk/flutter';
    await _font('MaterialIcons', '$sdk/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  });

  for (final (lang, weather) in [('en', true), ('ur', true), ('en', false)]) {
    final tag = weather ? lang : '${lang}_no_weather';
    testWidgets('every state $tag', (t) async {
      final now = DateTime.now();
      WeatherStore.instance.reset();
      WeatherStore.fetcher = (place) async => fakeWeather(now, place: place, rainFrom: 5);
      addTearDown(() => WeatherStore.fetcher = null);
      if (!weather) WeatherStore.fetcher = (place) async => null;
      SharedPreferences.setMockInitialValues({'demo': true, 'lang': lang});
      final s = AppState();
      await t.runAsync(() => s.init());
      await t.runAsync(() => WeatherStore.instance.load('Lahore'));
      t.view.physicalSize = const Size(1080, 14400);
      t.view.devicePixelRatio = 2.75;
      addTearDown(t.view.reset);
      final cards = _cards(now);
      await t.pumpWidget(ChangeNotifierProvider.value(
        value: s,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light(urdu: lang == 'ur'),
          locale: Locale(lang),
          supportedLocales: const [Locale('en'), Locale('ur')],
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: Scaffold(
            backgroundColor: C.ground,
            body: ListView(padding: const EdgeInsets.all(16), children: [
              for (final (label, d, action) in cards) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 8, 4, 6),
                  child: Text(label, style: T.inter(12, 700, C.muted), textDirection: TextDirection.ltr),
                ),
                StandardMatchCard(data: d, action: action, onTap: () {}, now: now),
              ],
            ]),
          ),
        ),
      ));
      await t.pumpAndSettle();
      await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/match_card_states_$tag.png'));
    });
  }
}
