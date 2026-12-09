import 'dart:async';
import 'dart:convert';

import 'package:cricket_club/data/app_state.dart';
import 'package:cricket_club/data/local_repository.dart';
import 'package:cricket_club/data/repository.dart';
import 'package:cricket_club/data/seed.dart';
import 'package:cricket_club/main.dart';
import 'package:cricket_club/models/models.dart';
import 'package:cricket_club/screens/matches/scoring_screen.dart';
import 'package:cricket_club/screens/money/add_entry_screen.dart';
import 'package:cricket_club/screens/money/statement_screen.dart';
import 'package:cricket_club/screens/money/dues_screen.dart';
import 'package:cricket_club/screens/matches/scorecard_screen.dart';
import 'package:cricket_club/screens/tournaments/tournament_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<AppState> boot(WidgetTester t, {String lang = 'en'}) async {
  SharedPreferences.setMockInitialValues({'demo': true, 'lang': lang});
  final s = AppState();
  await t.runAsync(() => s.init());
  t.view.physicalSize = const Size(1080, 2340);
  t.view.devicePixelRatio = 2.75;
  await t.pumpWidget(ChangeNotifierProvider.value(value: s, child: const CricketApp()));
  await t.pumpAndSettle();
  return s;
}

void main() {
  test('demo data round-trips through json', () {
    final snap = demoSnapshot();
    final back = Snapshot.fromJson(jsonDecode(jsonEncode(snap.toJson())));
    expect(back.members.length, snap.members.length);
    final live = back.matches.firstWhere((m) => m.status == MatchStatus.live);
    expect(live.inningsAt(0).legalBalls, 80);
  });

  testWidgets('all five tabs render in English and Urdu', (t) async {
    for (final lang in ['en', 'ur']) {
      await boot(t, lang: lang);
      for (final icon in [
        Icons.account_balance_wallet_outlined,
        Icons.sports_cricket_outlined,
        Icons.emoji_events_outlined,
        Icons.menu,
        Icons.home_outlined,
      ]) {
        await t.tap(find.byIcon(icon).last);
        await t.pumpAndSettle();
        final e = t.takeException();
        if (e != null) fail('$lang $icon: ${e is FlutterError ? e.toStringDeep() : e}');
      }
    }
  });

  testWidgets('scoring keypad records balls and opens sheets', (t) async {
    final s = await boot(t);
    final nav = t.state<NavigatorState>(find.byType(Navigator).first);
    nav.push(MaterialPageRoute(builder: (_) => const ScoringScreen(matchId: 'match_live')));
    await t.pumpAndSettle();
    final before = s.data.matches.firstWhere((m) => m.id == 'match_live').inningsAt(0).score;
    await t.tap(find.text('4').last);
    await t.pumpAndSettle();
    await t.tap(find.text('1').last);
    await t.pumpAndSettle();
    final after = s.data.matches.firstWhere((m) => m.id == 'match_live').inningsAt(0).score;
    expect(after, before + 5);
    await t.tap(find.text('NB'));
    await t.pumpAndSettle();
    expect(find.textContaining('free hit'), findsWidgets);
    await t.tapAt(const Offset(10, 10));
    await t.pumpAndSettle();
    await t.tap(find.text('W'));
    await t.pumpAndSettle();
    expect(find.text('Confirm wicket'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('tapping Save twice while it is slow saves one entry', (t) async {
    final s = await boot(t);
    final slow = _SlowRepo();
    await t.runAsync(() => slow.load());
    s.repo = slow;
    final member = s.data.members.firstWhere((m) => m.active);
    final before = s.data.entries.length;
    final nav = t.state<NavigatorState>(find.byType(Navigator).first);
    nav.push(MaterialPageRoute(builder: (_) => AddEntryScreen(memberId: member.id, amount: 750)));
    await t.pumpAndSettle();
    final save = find.text('Save entry');
    await t.scrollUntilVisible(save, 300,
        scrollable: find.descendant(of: find.byType(AddEntryScreen), matching: find.byType(Scrollable)).first);
    await t.pumpAndSettle();
    await t.tap(save);
    await t.pump();
    await t.tap(save);
    await t.pump();
    slow.gate.complete();
    await t.pumpAndSettle();
    expect(s.data.entries.length, before + 1);
    expect(find.byType(AddEntryScreen), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('money, scorecard and tournament screens render', (t) async {
    await boot(t);
    final nav = t.state<NavigatorState>(find.byType(Navigator).first);
    for (final w in <Widget>[
      const StatementScreen(),
      const DuesScreen(),
      const ScorecardScreen(matchId: 'match_live'),
      const TournamentScreen(tournamentId: 'tour1'),
    ]) {
      nav.push(MaterialPageRoute(builder: (_) => w));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      nav.pop();
      await t.pumpAndSettle();
    }
  });
}

/// Storage that holds every money entry until [gate] opens, like a slow
/// network used to.
class _SlowRepo extends LocalRepository {
  final gate = Completer<void>();
  @override
  Future<void> saveEntry(MoneyEntry e) async {
    await gate.future;
    await super.saveEntry(e);
  }
}
