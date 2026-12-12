import 'package:cricket_club/data/app_state.dart';
import 'package:cricket_club/main.dart';
import 'package:cricket_club/screens/more/notifications_screen.dart';
import 'package:cricket_club/services/deep_links.dart';
import 'package:cricket_club/services/notifications.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('links that open the app', () {
    test('public match and tournament pages', () {
      final m = targetOfUri(Uri.parse('https://cricket.fawadiqbal.dev/m/7a3f09c1'));
      expect(m, isA<MatchTarget>().having((x) => x.code, 'code', '7a3f09c1'));
      final t = targetOfUri(Uri.parse('https://cricket.fawadiqbal.dev/ur/t/ABCDEF12'));
      expect(t, isA<TournamentTarget>().having((x) => x.code, 'code', 'abcdef12'));
    });

    test('a club invite page, in either language', () {
      for (final u in ['https://cricket.fawadiqbal.dev/invite/?c=lahor7kqm', 'https://cricket.fawadiqbal.dev/ur/invite/?c=LAHOR7KQM']) {
        expect(targetOfUri(Uri.parse(u)), isA<InviteTarget>().having((x) => x.code, 'code', 'LAHOR7KQM'));
      }
      expect(targetOfUri(Uri.parse('https://cricket.fawadiqbal.dev/invite/')), isNull);
    });

    test('other sites and odd paths open nothing', () {
      expect(targetOfUri(Uri.parse('https://evil.example/m/7a3f09c1')), isNull);
      expect(targetOfUri(Uri.parse('https://cricket.fawadiqbal.dev/m/<script>')), isNull);
      expect(targetOfUri(Uri.parse('https://cricket.fawadiqbal.dev/pricing/')), isNull);
    });

    test('the app scheme', () {
      expect(targetOfUri(Uri.parse('cricketclub://match/abc')), isA<MatchTarget>().having((x) => x.id, 'id', 'abc'));
      expect(targetOfUri(Uri.parse('cricketclub://pro')), isA<ScreenTarget>().having((x) => x.name, 'name', 'pro'));
    });

    test('notification links', () {
      expect(targetOfLink('match:1'), isA<MatchTarget>().having((x) => x.id, 'id', '1'));
      expect(targetOfLink('entry:2'), isA<EntryTarget>());
      expect(targetOfLink('member:3'), isA<MemberTarget>());
      expect(targetOfLink('pro'), isA<ScreenTarget>());
      expect(targetOfLink('invite'), isA<ScreenTarget>());
      expect(targetOfLink('url:https://cricket.fawadiqbal.dev/m/7a3f09c1'), isA<MatchTarget>());
      expect(targetOfLink('url:https://example.com/x'), isA<UrlTarget>());
      expect(targetOfLink('url:javascript:alert(1)'), isNull);
      expect(targetOfLink(''), isNull);
    });
  });

  test('each kind is filed under its settings group and chip', () {
    AppNotice n(String k) => AppNotice(id: k, kind: k, title: k, at: DateTime(2026));
    expect(n('match_reminder').group, 'reminders');
    expect(n('match_result').group, 'live');
    expect(n('payment').filter, NoticeFilter.money);
    expect(n('pro_reward').filter, NoticeFilter.pro);
    expect(n('announcement').group, 'news');
    expect(n('member_joined').filter, NoticeFilter.club);
    // What the admin panel does to a club, and its offers.
    for (final k in ['plan_changed', 'trial_extended', 'payment_approved', 'payment_rejected']) {
      expect(n(k).group, 'pro', reason: k);
    }
    expect(n('club_status').group, 'club');
    expect(n('offer').group, 'news');
  });

  testWidgets('the bell counts unread, the inbox marks read', (t) async {
    SharedPreferences.setMockInitialValues({'demo': true});
    final s = AppState();
    await t.runAsync(() => s.init());
    await t.pumpWidget(ChangeNotifierProvider.value(value: s, child: const CricketApp()));
    await t.pumpAndSettle();
    final now = DateTime.now();
    NotificationCenter.instance.debugSet([
      AppNotice(id: 'a', kind: 'payment', title: 'Ali Khan paid Rs 1,000', at: now),
      AppNotice(id: 'b', kind: 'match_result', title: 'Lions won by 23 runs', at: now, read: true),
      AppNotice(id: 'c', kind: 'member_joined', title: 'Usman joined', at: now.subtract(const Duration(days: 3))),
    ]);
    await t.pump();
    expect(find.descendant(of: find.byType(HomeMenuButton), matching: find.text('2')), findsOneWidget);

    await t.tap(find.byType(HomeMenuButton));
    await t.pumpAndSettle();
    expect(find.text('2 new'), findsOneWidget);
    await t.tap(find.text('Notifications').last);
    await t.pumpAndSettle();
    expect(find.text('Ali Khan paid Rs 1,000'), findsOneWidget);
    expect(find.text('TODAY'), findsOneWidget);
    expect(find.text('EARLIER'), findsOneWidget);

    await t.tap(find.byIcon(Icons.more_vert).last);
    await t.pumpAndSettle();
    await t.tap(find.text('Mark all read'));
    await t.pumpAndSettle();
    expect(NotificationCenter.instance.unread, 0);
    await t.tap(find.byIcon(Icons.more_vert).last);
    await t.pumpAndSettle();
    expect(find.text('Mark all read'), findsNothing);
    await t.tapAt(const Offset(5, 5));
    await t.pumpAndSettle();

    await t.tap(find.text('Money'));
    await t.pumpAndSettle();
    expect(find.text('Usman joined'), findsNothing);
    expect(find.text('Ali Khan paid Rs 1,000'), findsOneWidget);
  });
}
