import 'package:cricket_club/data/app_state.dart';
import 'package:cricket_club/data/local_repository.dart';
import 'package:cricket_club/models/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final now = DateTime.now();

  Future<AppState> state() async {
    SharedPreferences.setMockInitialValues({'demo': true});
    final s = AppState();
    await s.init();
    final repo = LocalRepository();
    await repo.load();
    s.repo = repo;
    s.data.club
      ..plan = Plan.free
      ..planExpiresAt = null
      ..trialStartedAt = null
      ..trialEndsAt = null;
    s.plans = {'free': PlanLimits.free, 'pro': const PlanLimits(id: 'pro', graceDays: 3, liveStream: true)};
    return s;
  }

  PaymentRequest pending() =>
      PaymentRequest(id: 'p', period: 'year', status: 'pending', amount: 1, createdAt: now, payerName: 'A');

  test('grace days keep Pro on after it ends, then it is Free', () async {
    final s = await state();
    s.club
      ..plan = Plan.pro
      ..planExpiresAt = now.subtract(const Duration(days: 1));
    expect(s.club.paidPro, isFalse);
    expect(s.isPro, isTrue);
    expect(s.planAlert?.kind, PlanAlertKind.grace);
    expect(s.can('live_stream'), isTrue);
    s.club.planExpiresAt = now.subtract(const Duration(days: 4));
    expect(s.isPro, isFalse);
    expect(s.planAlert?.kind, PlanAlertKind.ended);
  });

  test('a renewal being checked keeps Pro on, for up to 14 days', () async {
    final s = await state();
    s.club
      ..plan = Plan.pro
      ..planExpiresAt = now.subtract(const Duration(days: 6));
    s.payments = [pending()];
    expect(s.isPro, isTrue);
    expect(s.planAlert, isNull, reason: 'nothing to do while it is checked');
    s.club.planExpiresAt = now.subtract(const Duration(days: 15));
    expect(s.isPro, isFalse);
  });

  test('Pro ending in a week and a trial ending in two days ask to renew', () async {
    final s = await state();
    s.club
      ..plan = Plan.pro
      ..planExpiresAt = now.add(const Duration(days: 6, hours: 2));
    expect(s.planAlert?.kind, PlanAlertKind.proEnding);
    expect(s.planAlert?.days, 7);
    s.club.planExpiresAt = now.add(const Duration(days: 30));
    expect(s.planAlert, isNull);
    s.club
      ..plan = Plan.free
      ..planExpiresAt = null
      ..trialStartedAt = now.subtract(const Duration(days: 5))
      ..trialEndsAt = now.add(const Duration(days: 1));
    expect(s.planAlert?.kind, PlanAlertKind.trialEnding);
  });

  test('a promo code typed at sign-up is kept for checkout', () async {
    final s = await state();
    await s.savePromo(' eid25 ');
    expect(s.savedPromo, 'EID25');
    final again = AppState();
    await again.init();
    expect(again.savedPromo, 'EID25');
    await s.savePromo('');
    expect(s.savedPromo, '');
  });

  test('sign-up codes and invite details read from the server', () {
    final c = SignupCode.fromJson({'kind': 'referral', 'code': 'LAHOR7KQM', 'club': 'Lahore Lions', 'discount_pct': 10});
    expect(c.referral, isTrue);
    expect(c.discountPct, 10);
    final r = ReferralInfo.fromJson({
      'code': 'X',
      'invited_by': 'Lahore Lions',
      'invite_discount': true,
      'can_add_invite': false,
      'rewards_left': 11,
    });
    expect(r.invitedBy, 'Lahore Lions');
    expect(r.inviteDiscount, isTrue);
    expect(r.rewardsLeft, 11);
    expect(PlanLimits.fromJson({'id': 'pro', 'grace_days': 5}).graceDays, 5);
    expect(PlanLimits.fromJson({'id': 'pro'}).graceDays, 3);
  });
}
