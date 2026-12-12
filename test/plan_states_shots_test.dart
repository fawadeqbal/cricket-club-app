// Renders the plan card in every state (free, trial ending, active, ending
// soon, grace days, kept while a renewal is checked, ended), Manage plan,
// the Home banner and the invite code on Create a new club to PNG files in
// test/shots/.
// Run: flutter test test/plan_states_shots_test.dart --update-goldens
@Tags(['screenshots'])
library;

import 'dart:io';

import 'package:cricket_club/data/app_state.dart';
import 'package:cricket_club/data/local_repository.dart';
import 'package:cricket_club/theme/app_theme.dart';
import 'package:cricket_club/models/models.dart';
import 'package:cricket_club/screens/auth/auth_screens.dart';
import 'package:cricket_club/screens/more/subscription_screen.dart';
import 'package:cricket_club/widgets/ds.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _font(String family, String path) async {
  final l = FontLoader(family)..addFont(Future.value(ByteData.sublistView(File(path).readAsBytesSync())));
  await l.load();
}

const _pay = PayInfo(
  methods: [
    PayMethod(kind: 'easypaisa', title: 'Easypaisa', accountName: 'Cricket Club Manager', accountNumber: '0300 1234567'),
    PayMethod(kind: 'bank', title: 'Meezan Bank', accountName: 'Cricket Club Manager', accountNumber: 'PK36 MEZN 0001 2345 6789 0123'),
  ],
  note: 'Use your club name as the payment reference.',
  whatsapp: '03001234567',
);

const _proPlan = PlanLimits(
    id: 'pro',
    priceMonth: 500,
    priceYear: 5000,
    trialDays: 7,
    liveStream: true,
    exports: true,
    fundGoals: true,
    autoReminders: true,
    playerStats: true,
    brackets: true);

/// The demo club, but answering like the server does.
class _Server extends LocalRepository {
  final List<PaymentRequest> pays;
  _Server(this.pays, [this.ref]);
  @override
  bool get isRemote => true;
  @override
  Future<Map<String, PlanLimits>?> loadPlans() async => {'free': PlanLimits.free, 'pro': _proPlan};
  @override
  Future<PayInfo?> loadPayInfo() async => _pay;
  @override
  Future<List<PaymentRequest>> loadPayments() async => pays;
  @override
  Future<ProQuote> quotePro(String period, String code, PlanLimits pro) async {
    final list = period == 'year' ? 5000 : 500;
    if (code.trim().toUpperCase() == 'WINTER20') {
      return ProQuote(period: period, list: list, discount: list ~/ 5, code: 'WINTER20', kind: 'promo', promoKind: 'percent', label: '20% off');
    }
    if (code.trim().isNotEmpty) throw UnsupportedError("That code doesn't exist. Check the spelling.");
    return ProQuote(period: period, list: list);
  }
  @override
  Future<List<BillingEvent>> loadBillingHistory() async => [
        BillingEvent(kind: 'trial_started', at: DateTime.now().subtract(const Duration(days: 30)), note: '7 days'),
        BillingEvent(
            kind: 'referral_reward',
            at: DateTime.now().subtract(const Duration(days: 3)),
            note: '30 days free · invited Islamabad Eagles'),
      ];
  final ReferralInfo? ref;
  @override
  Future<ReferralInfo?> loadReferrals() async => ref ?? ReferralInfo(
        code: 'LAHOR7KQ',
        rewardDays: 30,
        discountPct: 10,
        daysEarned: 30,
        invited: [
          InvitedClub(name: 'Islamabad Eagles', at: DateTime.now().subtract(const Duration(days: 3)), paid: true, days: 30),
          InvitedClub(name: 'Multan Sultans XI', at: DateTime.now().subtract(const Duration(hours: 5))),
        ],
      );
}

enum _St { free, trialEnding, active, ending, grace, kept, ended }

void main() {
  setUpAll(() async {
    await _font('Inter', 'assets/fonts/Inter.ttf');
    await _font('SpaceGrotesk', 'assets/fonts/SpaceGrotesk.ttf');
    await _font('NotoNastaliqUrdu', 'assets/fonts/NotoNastaliqUrdu.ttf');
    final sdk = Platform.environment['FLUTTER_ROOT'] ?? '/opt/sdk/flutter';
    await _font('MaterialIcons', '$sdk/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  });

  final now = DateTime.now();

  PaymentRequest pay(String status, {String period = 'year'}) => PaymentRequest(
        id: 'p_$status',
        period: period,
        status: status,
        amount: 4500,
        listPrice: 5000,
        discount: 500,
        code: 'LAHOR7KQ',
        createdAt: now.subtract(const Duration(days: 20)),
        method: 'JazzCash',
        payerName: 'Ali Raza',
        proUntil: status == 'approved' ? now.add(const Duration(days: 300)) : null,
      );

  Future<void> shot(WidgetTester t, String name, Widget home,
      {String lang = 'en', _St st = _St.free, ReferralInfo? ref, Future<void> Function()? act}) async {
    SharedPreferences.setMockInitialValues({'demo': true, 'lang': lang});
    final s = AppState();
    await t.runAsync(() => s.init());
    final pays = switch (st) {
      _St.active || _St.grace || _St.ended => [pay('approved')],
      _St.ending => [pay('approved', period: 'month')],
      _St.kept => [pay('pending'), pay('approved')],
      _ => <PaymentRequest>[],
    };
    final repo = _Server(pays, ref);
    await t.runAsync(() => repo.load());
    s.repo = repo;
    final c = s.data.club
      ..plan = Plan.free
      ..planExpiresAt = null
      ..trialStartedAt = null
      ..trialEndsAt = null;
    void used() => c
      ..trialStartedAt = now.subtract(const Duration(days: 60))
      ..trialEndsAt = now.subtract(const Duration(days: 53));
    switch (st) {
      case _St.free:
        break;
      case _St.trialEnding:
        c
          ..trialStartedAt = now.subtract(const Duration(days: 5, hours: 2))
          ..trialEndsAt = now.add(const Duration(days: 1, hours: 22));
      case _St.active:
        used();
        c
          ..plan = Plan.pro
          ..planExpiresAt = now.add(const Duration(days: 300));
      case _St.ending:
        used();
        c
          ..plan = Plan.pro
          ..planExpiresAt = now.add(const Duration(days: 6, hours: 20));
      case _St.grace:
        used();
        c
          ..plan = Plan.pro
          ..planExpiresAt = now.subtract(const Duration(days: 1));
      case _St.kept:
        used();
        c
          ..plan = Plan.pro
          ..planExpiresAt = now.subtract(const Duration(days: 5));
      case _St.ended:
        used();
        c
          ..plan = Plan.pro
          ..planExpiresAt = now.subtract(const Duration(days: 6));
    }
    s.plans = {'free': PlanLimits.free, 'pro': _proPlan};
    s.payInfo = _pay;
    s.payments = pays;
    s.roleForTest = 'owner';
    await t.runAsync(() => s.refreshBilling());
    t.view.physicalSize = const Size(1080, 2340);
    t.view.devicePixelRatio = 2.75;
    addTearDown(t.view.reset);
    await t.pumpWidget(ChangeNotifierProvider.value(
      value: s,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light(urdu: s.isUrdu),
        locale: Locale(s.lang),
        supportedLocales: const [Locale('en'), Locale('ur')],
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: home,
      ),
    ));
    for (var i = 0; i < 3; i++) {
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
      await t.pumpAndSettle();
    }
    if (act != null) {
      await act();
      for (var i = 0; i < 3; i++) {
        await t.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
        await t.pumpAndSettle();
      }
    }
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/$name.png'));
  }

  const invited = ReferralInfo(
      code: 'GULBE4XRT', invitedBy: 'Lahore Lions', inviteDiscount: true, discountPct: 10, rewardsLeft: 12);
  const canAdd = ReferralInfo(code: 'GULBE4XRT', canAddInvite: true, discountPct: 10, rewardsLeft: 12);

  testWidgets('plan_1_free', (t) => shot(t, 'plan_1_free', const SubscriptionScreen(), ref: canAdd));
  testWidgets('plan_1_free_invited', (t) => shot(t, 'plan_1_free_invited', const SubscriptionScreen(), ref: invited));
  testWidgets('plan_2_trial_ending',
      (t) => shot(t, 'plan_2_trial_ending', const SubscriptionScreen(), st: _St.trialEnding, ref: invited));
  testWidgets('plan_3_active', (t) => shot(t, 'plan_3_active', const SubscriptionScreen(), st: _St.active));
  testWidgets('plan_4_ending', (t) => shot(t, 'plan_4_ending', const SubscriptionScreen(), st: _St.ending));
  testWidgets('plan_5_grace', (t) => shot(t, 'plan_5_grace', const SubscriptionScreen(), st: _St.grace));
  testWidgets('plan_6_ended', (t) => shot(t, 'plan_6_ended', const SubscriptionScreen(), st: _St.ended));
  testWidgets('plan_7_kept', (t) => shot(t, 'plan_7_kept', const SubscriptionScreen(), st: _St.kept));
  testWidgets('plan_8_manage', (t) => shot(t, 'plan_8_manage', const SubscriptionScreen(), st: _St.active, act: () async {
        await t.tap(find.text('Manage plan'));
      }));
  testWidgets('plan_9_home_banner', (t) => shot(t, 'plan_9_home_banner', const _BannerHost(), st: _St.grace));
  testWidgets('plan_urdu_grace', (t) => shot(t, 'plan_urdu_grace', const SubscriptionScreen(), st: _St.grace, lang: 'ur'));

  for (final (name, typed) in [
    ('signup_1_invite', 'LAHOR7KQM'),
    ('signup_2_promo', 'EID25'),
    ('signup_3_join', 'X7K2PQ9A'),
    ('signup_4_wrong', 'NOPE99'),
  ]) {
    testWidgets(name, (t) {
      AppState.signupCodeCheck = (c) async => switch (c) {
            'LAHOR7KQM' => const SignupCode(kind: 'referral', code: 'LAHOR7KQM', club: 'Lahore Lions', discountPct: 10),
            'EID25' => const SignupCode(kind: 'promo', code: 'EID25'),
            'X7K2PQ9A' => const SignupCode(kind: 'join', code: 'X7K2PQ9A', club: 'Model Town CC'),
            _ => throw const CodeError("That code doesn't exist. Check the spelling."),
          };
      return shot(t, name, const _CreateHost(), act: () async {
        await t.tap(find.text('Create a new club'));
        await t.pumpAndSettle();
        await t.enterText(find.byType(TextField).at(1), 'Gulberg Tigers');
        await t.enterText(find.byType(TextField).at(2), 'Lahore');
        await t.enterText(find.byType(TextField).at(3), 'Fawad');
        await t.tap(find.text('Invited by another club? Add their code'));
        await t.pumpAndSettle();
        await t.enterText(find.byType(TextField).last, typed);
        await t.tap(find.text('Apply'));
      });
    });
  }
}

class _BannerHost extends StatelessWidget {
  const _BannerHost();
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Lahore Lions')),
        body: ListView(padding: const EdgeInsets.all(16), children: const [
          PlanAlertBanner(),
          AppCard(child: SizedBox(height: 120)),
        ]),
      );
}

/// Choose your club, as a signed-in person without a club sees it.
class _CreateHost extends StatelessWidget {
  const _CreateHost();
  @override
  Widget build(BuildContext context) => const ChooseClubScreen();
}
