// Swipe a row right to edit it, left to delete it: the same on every list.
import 'package:cricket_club/data/app_state.dart';
import 'package:cricket_club/data/repository.dart';
import 'package:cricket_club/screens/money/ledger_screen.dart';
import 'package:cricket_club/screens/teams/teams_screens.dart';
import 'package:cricket_club/widgets/swipe_row.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUpAll(() => initializeDateFormatting());

  Future<AppState> open(WidgetTester t, Widget screen, {String lang = 'en'}) async {
    SharedPreferences.setMockInitialValues({'demo': true, 'lang': lang});
    final s = AppState();
    await t.runAsync(() => s.init());
    t.view.physicalSize = const Size(1080, 2400);
    t.view.devicePixelRatio = 2.625;
    addTearDown(t.view.reset);
    await t.pumpWidget(ChangeNotifierProvider.value(
      value: s,
      child: MaterialApp(
        home: Directionality(textDirection: lang == 'ur' ? TextDirection.rtl : TextDirection.ltr, child: screen),
      ),
    ));
    await t.pumpAndSettle();
    return s;
  }

  Finder row(String name) => find.ancestor(of: find.text(name), matching: find.byType(SwipeRow)).first;

  testWidgets('swipe left on a team, then Delete asks first and removes it', (t) async {
    final s = await open(t, const TeamsScreen());
    expect(s.team('team_tigers'), isNotNull);
    await t.drag(row('Tigers'), const Offset(-120, 0));
    await t.pumpAndSettle();
    expect(find.text('Delete'), findsOneWidget);
    expect(find.text('Edit'), findsNothing);
    await t.tap(find.text('Delete'));
    await t.pumpAndSettle();
    expect(find.text('Delete this team?'), findsOneWidget);
    await t.tap(find.text('Delete').last);
    await t.pumpAndSettle();
    expect(s.team('team_tigers'), isNull);
    expect(find.text('Tigers'), findsNothing);
    // Its players stay, without a team, for old scorecards.
    expect(s.data.players.where((p) => p.id.startsWith('ti')).every((p) => p.teamId != 'team_tigers'), isTrue);
  });

  testWidgets('the club\'s own team can be edited but not deleted', (t) async {
    await open(t, const TeamsScreen());
    await t.drag(row('Lions'), const Offset(-120, 0));
    await t.pumpAndSettle();
    expect(find.text('Delete'), findsNothing);
    await t.drag(row('Lions'), const Offset(120, 0));
    await t.pumpAndSettle();
    expect(find.text('Edit'), findsOneWidget);
    await t.tap(find.text('Edit'));
    await t.pumpAndSettle();
    expect(find.text('Edit team'), findsOneWidget);
  });

  testWidgets('a guest player is deleted at once, and Undo brings them back', (t) async {
    final s = await open(t, const TeamSquadScreen(teamId: 'team_lions'));
    await t.drag(row('Ali'), const Offset(-150, 0));
    await t.pumpAndSettle();
    await t.tap(find.text('Delete'));
    await t.pump();
    expect(s.clubPlayer('a_guest_ali'), isNull);
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('Ali deleted'), findsOneWidget);
    await t.tap(find.text('UNDO'));
    await t.pumpAndSettle();
    expect(s.clubPlayer('a_guest_ali'), isNotNull);
    expect(find.text('Ali'), findsOneWidget);
  });

  testWidgets('without Undo the delete is saved when the message goes', (t) async {
    final s = await open(t, const TeamSquadScreen(teamId: 'team_lions'));
    await t.drag(row('Ali'), const Offset(-150, 0));
    await t.pumpAndSettle();
    await t.tap(find.text('Delete'));
    await t.pump();
    for (var i = 0; i < 8; i++) {
      await t.pump(const Duration(seconds: 1));
    }
    await t.pumpAndSettle();
    expect(find.text('Ali deleted'), findsNothing);
    expect(s.clubPlayer('a_guest_ali'), isNull);
    final saved = await t.runAsync(() => s.repo!.load());
    expect(saved!.players.any((p) => p.id == 'a_guest_ali'), isFalse);
  });

  testWidgets('a long swipe runs the outer button', (t) async {
    final s = await open(t, const TeamSquadScreen(teamId: 'team_lions'));
    await t.drag(row('Ali'), const Offset(-800, 0));
    await t.pump();
    expect(s.clubPlayer('a_guest_ali'), isNull);
  });

  testWidgets('money entries are voided, not deleted', (t) async {
    final s = await open(t, const LedgerScreen());
    final e = s.data.entries.firstWhere((e) => !e.voided);
    await t.drag(row(e.partyName), const Offset(-120, 0));
    await t.pumpAndSettle();
    expect(find.text('Delete'), findsNothing);
    expect(find.text('Void'), findsWidgets);
  });

  testWidgets('in Urdu the sides swap: swiping left shows Edit', (t) async {
    await open(t, const TeamsScreen(), lang: 'ur');
    await t.drag(row('Tigers'), const Offset(-120, 0));
    await t.pumpAndSettle();
    expect(find.byIcon(Icons.edit_outlined), findsOneWidget);
    expect(find.byIcon(Icons.delete_outline), findsNothing);
  });

  test('a member is deleted only by the owner; scorers cannot delete teams', () {
    final s = AppState()..roleForTest = 'treasurer';
    expect(s.canDelete(DeleteKind.member), isFalse);
    s.roleForTest = 'scorer';
    expect(s.canDelete(DeleteKind.team), isFalse);
    s.roleForTest = 'owner';
    expect(s.canDelete(DeleteKind.member), isTrue);
    expect(s.canDelete(DeleteKind.team), isTrue);
  });

  test('a deleted tournament leaves its played matches as friendlies', () async {
    SharedPreferences.setMockInitialValues({'demo': true, 'lang': 'en'});
    final s = AppState();
    await s.init();
    final t = s.data.tournaments.first;
    final played = s.data.matches.where((m) => m.tournamentId == t.id).toList();
    await s.commitDelete(DeleteKind.tournament, t.id);
    expect(s.tournament(t.id), isNull);
    expect(played.every((m) => m.tournamentId == null && s.data.matches.contains(m)), isTrue);
  });
}
