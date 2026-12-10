import 'package:cricket_club/data/local_repository.dart';
import 'package:cricket_club/data/seed.dart';
import 'package:cricket_club/models/models.dart';
import 'package:cricket_club/screens/more/pro_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_test.dart' show boot;

void main() {
  final now = DateTime.now();

  group('club plan', () {
    test('paid Pro counts only until it expires', () {
      final c = Club(id: 'c', name: 'Lions', plan: Plan.pro, planExpiresAt: now.add(const Duration(days: 3)));
      expect(c.isPro, isTrue);
      expect(c.paidPro, isTrue);
      c.planExpiresAt = now.subtract(const Duration(minutes: 1));
      expect(c.isPro, isFalse, reason: 'expired Pro is Free again');
    });

    test('Pro with no end date stays Pro', () {
      expect(Club(id: 'c', name: 'Lions', plan: Plan.pro).isPro, isTrue);
    });

    test('trial counts while running, then is used up', () {
      final c = Club(id: 'c', name: 'Lions', trialStartedAt: now, trialEndsAt: now.add(const Duration(days: 7)));
      expect(c.inTrial, isTrue);
      expect(c.isPro, isTrue);
      c.trialEndsAt = now.subtract(const Duration(seconds: 1));
      expect(c.isPro, isFalse);
      expect(c.trialUsed, isTrue);
    });

    test('a new club has no trial yet', () {
      final c = Club(id: 'c', name: 'Lions');
      expect(c.isPro, isFalse);
      expect(c.trialUsed, isFalse);
    });

    test('plan fields survive json', () {
      final c = Club(
          id: 'c',
          name: 'Lions',
          plan: Plan.pro,
          planExpiresAt: DateTime.utc(2027, 1, 10),
          trialStartedAt: DateTime.utc(2026, 12, 1),
          trialEndsAt: DateTime.utc(2026, 12, 8));
      final back = Club.fromJson(c.toJson());
      expect(back.planExpiresAt, c.planExpiresAt);
      expect(back.trialStartedAt, c.trialStartedAt);
      expect(back.trialEndsAt, c.trialEndsAt);
    });
  });

  group('plan limits', () {
    test('reads the admin plan row, nulls are unlimited', () {
      final p = PlanLimits.fromJson({
        'id': 'pro',
        'price_month_pkr': 1499,
        'price_year_pkr': 14999,
        'trial_days': 10,
        'max_members': null,
        'live_stream': true,
        'brackets': false,
      });
      expect(p.priceMonth, 1499);
      expect(p.trialDays, 10);
      expect(p.maxMembers, isNull);
      expect(p.has('live_stream'), isTrue);
      expect(p.has('brackets'), isFalse);
      expect(PlanLimits.fromJson(p.toJson()).priceYear, 14999);
    });

    test('Free has no live streaming by default', () {
      expect(PlanLimits.free.has('live_stream'), isFalse);
      expect(PlanLimits.pro.has('live_stream'), isTrue);
      expect(PlanLimits.free.maxMembers, 25);
    });

    test('payment accounts from app settings', () {
      final info = PayInfo.fromJson({
        'pay_methods': [
          {'kind': 'easypaisa', 'title': 'Easypaisa', 'account_name': 'Fawad', 'account_number': '0300 0000000'}
        ],
        'pay_note': 'Use the club name',
        'pay_whatsapp': '03000000000',
      });
      expect(info.methods.single.accountNumber, '0300 0000000');
      expect(PayInfo.fromJson(info.toJson()).note, 'Use the club name');
    });
  });

  group('trial on the phone (demo)', () {
    test('one trial per club', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues({});
      final repo = LocalRepository(key: 'pro_test');
      final snap = demoSnapshot();
      snap.club
        ..trialEndsAt = null
        ..trialStartedAt = null;
      await repo.load();
      await repo.saveClub(snap.club);
      final c = await repo.startTrial(7);
      expect(c!.inTrial, isTrue);
      expect(c.trialEndsAt!.difference(DateTime.now()).inDays, 6);
      c.trialEndsAt = DateTime.now().subtract(const Duration(days: 1));
      final again = await repo.startTrial(7);
      expect(again!.isPro, isFalse, reason: 'a used trial does not start again');
    });
  });

  testWidgets('Free club: Pro screen offers the trial and shows prices', (t) async {
    final s = await boot(t);
    s.data.club
      ..trialEndsAt = null
      ..trialStartedAt = null;
    s.plans = {
      'free': PlanLimits.free,
      'pro': const PlanLimits(id: 'pro', priceMonth: 1200, priceYear: 12000, trialDays: 7, liveStream: true),
    };
    expect(s.can('live_stream'), isFalse);
    Navigator.of(t.element(find.byType(Scaffold).first)).push(MaterialPageRoute(builder: (_) => const ProScreen()));
    await t.pumpAndSettle();
    expect(find.text('Start 7-day free trial'), findsOneWidget);
    await t.scrollUntilVisible(find.text('PKR 12,000 a year'), 300);
    expect(find.text('PKR 1,200 a month'), findsOneWidget);
    // Demo mode: paying needs the server.
    expect(find.text('Paying works when the club is connected to the server.'), findsOneWidget);
    await t.scrollUntilVisible(find.text('Start 7-day free trial'), -300);
    await t.tap(find.text('Start 7-day free trial'));
    await t.pumpAndSettle();
    expect(s.isPro, isTrue);
    expect(s.can('live_stream'), isTrue);
  });
}
