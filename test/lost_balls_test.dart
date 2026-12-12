// Matches whose saved balls have gaps (an older app lost balls scored
// while it was sending): the score still adds up and Home still draws.
import 'package:cricket_club/data/app_state.dart';
import 'package:cricket_club/main.dart';
import 'package:cricket_club/models/models.dart';
import 'package:cricket_club/screens/home/home_widgets.dart';
import 'package:cricket_club/scoring/engine.dart';
import 'package:cricket_club/services/weather.dart';
import 'package:cricket_club/stats/stats.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_weather.dart';

/// The second innings as it came back from the server: the openers, then
/// balls with no bowler (the bowler was lost), then a bowler.
List<ScoreEvent> lostBowler() => [
      const NewBatter('h1'),
      const NewBatter('h2', striker: false),
      const Ball(runs: 6, boundary: true),
      const Ball(runs: 6, boundary: true),
      const Ball(runs: 2),
      const Ball(runs: 4, boundary: true),
      const NewBowler('s1'),
      const Ball(runs: 2),
    ];

MatchRecord lostBallsMatch(AppState s) {
  final own = s.ownTeam!;
  final a = [for (final p in s.squadOf(own.id).take(4)) Player(p.id, p.name)];
  final m = MatchRecord(
    id: 'f00df00d-0000-0000-0000-000000000001',
    teamA: own.name,
    teamB: 'Fawad XI',
    overs: 3,
    startsAt: DateTime.now().subtract(const Duration(hours: 2)),
    status: MatchStatus.completed,
    squadA: a,
    squadB: [Player('h1', 'Hamid'), Player('h2', 'Test'), Player('s1', 'Shariq')],
    battingFirst: 'A',
    teamAId: own.id,
    result: 'Fawad XI won by 10 wickets',
  );
  m.innings
    ..add([NewBatter(a[0].id), NewBatter(a[1].id, striker: false), const NewBowler('h1'), const Ball(runs: 1)])
    ..add(lostBowler());
  return m;
}

void main() {
  test('balls with no bowler still count in the score, for nobody', () {
    final inn = Innings(const InningsRules(overs: 3), lostBowler());
    expect(inn.score, 20);
    expect(inn.legalBalls, 5);
    expect(inn.bowlers.keys, containsAll([Innings.unknown, 's1']));
    expect(inn.bowlers['s1']!.runs, 2);
  });

  testWidgets('Home draws a club with such a match', (t) async {
    WeatherStore.instance.reset();
    WeatherStore.fetcher = (place) async => fakeWeather(DateTime.now(), place: place);
    addTearDown(() => WeatherStore.fetcher = null);
    SharedPreferences.setMockInitialValues({'demo': true, 'lang': 'en'});
    final s = AppState();
    await t.runAsync(() => s.init());
    s.data.matches
      ..clear()
      ..add(lostBallsMatch(s));
    final lines = matchLines(s.data.matches.first);
    expect(lines.map((l) => l.playerId), isNot(contains(Innings.unknown)));

    t.view.physicalSize = const Size(1080, 4000);
    t.view.devicePixelRatio = 2.75;
    addTearDown(t.view.reset);
    await t.pumpWidget(ChangeNotifierProvider.value(value: s, child: const CricketApp()));
    await t.pumpAndSettle();
    await t.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.byType(ClubFormCard), findsOneWidget);
    expect(find.textContaining('Fawad XI', findRichText: true), findsWidgets);
  });
}
