import 'package:cricket_club/data/local_repository.dart';
import 'package:cricket_club/data/seed.dart';
import 'package:cricket_club/models/models.dart';
import 'package:cricket_club/screens/more/pro_screen.dart';
import 'package:cricket_club/screens/more/subscription_screen.dart';
import 'package:cricket_club/widgets/pro_gate.dart';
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

  group('codes and history from the server', () {
    test('a quote with an invite discount', () {
      final q = ProQuote.fromJson({
        'period': 'year',
        'list': 5000,
        'discount': 500,
        'amount': 4500,
        'code': 'LIONS7KQ',
        'kind': 'referral',
        'days': 0,
        'label': '10% off · invited by Lions',
      });
      expect(q.hasDiscount, isTrue);
      expect(q.freeDays, isFalse);
      expect(q.amount, 4500);
    });

    test('a free-days code is not a discount', () {
      final q = ProQuote.fromJson(
          {'period': 'month', 'list': 500, 'discount': 500, 'amount': 0, 'kind': 'promo', 'promo_kind': 'days', 'days': 30});
      expect(q.freeDays, isTrue);
      expect(q.hasDiscount, isFalse);
      expect(q.days, 30);
    });

    test('payments keep the code and the price before it', () {
      final p = PaymentRequest.fromJson({
        'id': 'p',
        'period': 'year',
        'status': 'approved',
        'amount_pkr': 4000,
        'list_price_pkr': 5000,
        'discount_pkr': 1000,
        'code': 'WINTER20',
        'created_at': '2026-12-01T10:00:00Z',
      });
      expect(p.listPrice, 5000);
      expect(p.discount, 1000);
      expect(p.code, 'WINTER20');
      // Older rows have no list price: it is the amount.
      expect(PaymentRequest.fromJson({'amount_pkr': 999}).listPrice, 999);
    });

    test('invite info', () {
      final r = ReferralInfo.fromJson({
        'code': 'LIONS7KQ',
        'on': true,
        'reward_days': 30,
        'discount_pct': 10,
        'days_earned': 30,
        'invited': [
          {'name': 'Eagles', 'at': '2026-12-10T10:00:00Z', 'paid': true, 'days': 30},
          {'name': 'Hawks', 'at': '2026-12-11T10:00:00Z', 'paid': false, 'days': 0},
        ],
      });
      expect(r.invited.where((x) => x.paid).length, 1);
      expect(r.daysEarned, 30);
    });
  });

  testWidgets('Free club: Why Pro offers the trial, the plans come one step at a time', (t) async {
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
    // No prices or accounts on the first screen.
    expect(find.text('PKR 12,000'), findsNothing);

    await t.tap(find.text('Skip trial, choose a plan'));
    await t.pumpAndSettle();
    expect(find.text('Choose your plan'), findsOneWidget);
    expect(find.textContaining('PKR 12,000', findRichText: true), findsWidgets);
    expect(find.textContaining('PKR 1,200 ', findRichText: true), findsOneWidget);
    expect(find.text('BEST VALUE · SAVE 17%'), findsOneWidget);
    // Demo mode: paying needs the server.
    expect(find.text('Paying works when the club is connected to the server.'), findsOneWidget);
    await t.tap(find.text('Monthly'));
    await t.pumpAndSettle();
    expect(find.text('Pro · Monthly'), findsOneWidget);

    await t.tap(find.byType(BackButton));
    await t.pumpAndSettle();
    await t.tap(find.text('Start 7-day free trial'));
    await t.pumpAndSettle();
    expect(s.isPro, isTrue);
    expect(s.can('live_stream'), isTrue);
  });

  testWidgets('a Pro lock opens a sheet about that feature, with the trial', (t) async {
    final s = await boot(t);
    s.data.club
      ..trialEndsAt = null
      ..trialStartedAt = null;
    final ctx = t.element(find.byType(Scaffold).first);
    final ok = requirePro(ctx, 'live_stream');
    await t.pumpAndSettle();
    expect(find.byType(ProFeatureSheet), findsOneWidget);
    expect(find.text('Go live on Facebook'), findsOneWidget);
    await t.tap(find.text('Start 7-day free trial'));
    await t.pumpAndSettle();
    expect(await ok, isTrue);
    expect(find.byType(ProFeatureSheet), findsNothing);
  });

  testWidgets('Subscription & billing lists the trial and every payment', (t) async {
    final s = await boot(t);
    final now = DateTime.now();
    s.data.club
      ..trialStartedAt = now.subtract(const Duration(days: 20))
      ..trialEndsAt = now.subtract(const Duration(days: 13));
    s.payments = [
      PaymentRequest(
          id: 'b', period: 'year', status: 'rejected', amount: 9999, createdAt: now.subtract(const Duration(days: 2)),
          rejectReason: 'Amount did not match'),
      PaymentRequest(
          id: 'a', period: 'month', status: 'approved', amount: 999, createdAt: now.subtract(const Duration(days: 10)),
          proUntil: now.add(const Duration(days: 20)), code: 'WINTER20', discount: 200),
    ];
    final pays = s.payments;
    Navigator.of(t.element(find.byType(Scaffold).first))
        .push(MaterialPageRoute(builder: (_) => const SubscriptionScreen()));
    await t.pumpAndSettle();
    // The demo has no server: put the payments back after the screen's refresh.
    s.payments = pays;
    s.notifyListeners();
    await t.pumpAndSettle();
    expect(find.text('Rejected'), findsOneWidget);
    expect(find.text('Approved'), findsOneWidget);
    expect(find.text('Amount did not match'), findsOneWidget);
    expect(find.text('Code WINTER20 · saved PKR 200'), findsOneWidget);
    await t.scrollUntilVisible(find.text('Free trial'), 200);
    expect(find.text('Free trial'), findsOneWidget);
    await t.tap(find.text('Payments'));
    await t.pumpAndSettle();
    expect(find.text('Free trial'), findsNothing);
  });
}
