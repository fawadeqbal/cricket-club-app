// Renders Pro (step by step: why Pro, plan, pay, proof, waiting, approved,
// rejected), Subscription & billing, Invite clubs and the Pro locks to PNG
// files in test/shots/. The
// admin panel's screenshots come from admin_web/scripts/tour.mjs.
// Run: flutter test test/pro_shots_test.dart --update-goldens
@Tags(['screenshots'])
library;

import 'dart:io';

import 'package:cricket_club/data/app_state.dart';
import 'package:cricket_club/data/local_repository.dart';
import 'package:cricket_club/theme/app_theme.dart';
import 'package:cricket_club/models/models.dart';
import 'package:cricket_club/screens/money/members_screen.dart';
import 'package:cricket_club/screens/more/invite_screen.dart';
import 'package:cricket_club/screens/more/pro_screen.dart';
import 'package:cricket_club/screens/more/subscription_screen.dart';
import 'package:cricket_club/widgets/pro_gate.dart';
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
  _Server(this.pays);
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
  @override
  Future<ReferralInfo?> loadReferrals() async => ReferralInfo(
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

enum _Club { free, trialUsed, inTrial, paid }

void main() {
  setUpAll(() async {
    await _font('Inter', 'assets/fonts/Inter.ttf');
    await _font('SpaceGrotesk', 'assets/fonts/SpaceGrotesk.ttf');
    await _font('NotoNastaliqUrdu', 'assets/fonts/NotoNastaliqUrdu.ttf');
    final sdk = Platform.environment['FLUTTER_ROOT'] ?? '/opt/sdk/flutter';
    await _font('MaterialIcons', '$sdk/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  });

  final now = DateTime.now();

  Future<void> shot(WidgetTester t, String name, Widget home,
      {String lang = 'en',
      _Club club = _Club.free,
      List<PaymentRequest> pays = const [],
      Future<void> Function()? act}) async {
    SharedPreferences.setMockInitialValues({'demo': true, 'lang': lang});
    final s = AppState();
    await t.runAsync(() => s.init());
    final repo = _Server(pays);
    await t.runAsync(() => repo.load());
    s.repo = repo;
    final c = s.data.club;
    c
      ..plan = Plan.free
      ..planExpiresAt = null
      ..trialStartedAt = null
      ..trialEndsAt = null;
    switch (club) {
      case _Club.free:
        break;
      case _Club.trialUsed:
        c
          ..trialStartedAt = now.subtract(const Duration(days: 9))
          ..trialEndsAt = now.subtract(const Duration(days: 2));
      case _Club.inTrial:
        c
          ..trialStartedAt = now.subtract(const Duration(days: 4))
          ..trialEndsAt = now.add(const Duration(days: 3));
      case _Club.paid:
        c
          ..trialStartedAt = now.subtract(const Duration(days: 30))
          ..trialEndsAt = now.subtract(const Duration(days: 23))
          ..plan = Plan.pro
          ..planExpiresAt = now.add(const Duration(days: 263));
    }
    s.plans = {'free': PlanLimits.free, 'pro': _proPlan};
    s.payInfo = _pay;
    s.payments = pays;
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
      for (var i = 0; i < 2; i++) {
        await t.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
        await t.pumpAndSettle();
      }
    }
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/$name.png'));
  }

  PaymentRequest pay(String status, {int days = 0, String reason = '', String code = ''}) => PaymentRequest(
        id: 'p_$status',
        period: 'year',
        status: status,
        amount: code.isEmpty ? 5000 : 4000,
        listPrice: 5000,
        discount: code.isEmpty ? 0 : 1000,
        code: code,
        createdAt: now.subtract(Duration(days: days, minutes: 3)),
        method: 'Easypaisa',
        payerName: 'Ali Raza',
        rejectReason: reason,
        proUntil: status == 'approved' ? now.add(const Duration(days: 263)) : null,
      );

  testWidgets('pro_1_why', (t) => shot(t, 'pro_1_why', const ProScreen()));
  testWidgets('pro_1_why_trial_used', (t) => shot(t, 'pro_1_why_trial_used', const ProScreen(), club: _Club.trialUsed));
  testWidgets('pro_2_plan', (t) => shot(t, 'pro_2_plan', const ProCheckoutScreen()));
  testWidgets('pro_2_plan_code', (t) => shot(t, 'pro_2_plan_code', const ProCheckoutScreen(code: 'WINTER20')));
  testWidgets('pro_3_pay', (t) => shot(t, 'pro_3_pay', const ProCheckoutScreen(code: 'WINTER20'), act: () async {
        await t.tap(find.text('Continue to payment'));
      }));
  testWidgets('pro_4_proof', (t) => shot(t, 'pro_4_proof', const ProCheckoutScreen(), act: () async {
        await t.tap(find.text('Continue to payment'));
        await t.pumpAndSettle();
        await t.tap(find.text("I've sent the money"));
      }));
  testWidgets('pro_5_waiting',
      (t) => shot(t, 'pro_5_waiting', const ProScreen(), club: _Club.inTrial, pays: [pay('pending')]));
  testWidgets('pro_6_on', (t) => shot(t, 'pro_6_on', const ProScreen(), club: _Club.paid, pays: [pay('approved')]));
  testWidgets('pro_6_rejected',
      (t) => shot(t, 'pro_6_rejected', const ProScreen(), club: _Club.trialUsed, pays: [
            pay('rejected', days: 2, reason: 'The receipt shows PKR 500, not PKR 5,000. Send the rest or choose Monthly.')
          ]));
  testWidgets('pro_7_billing', (t) => shot(t, 'pro_7_billing', const SubscriptionScreen(), club: _Club.paid, pays: [
        pay('approved', code: 'WINTER20'),
        pay('rejected', days: 2, reason: "Amount didn't match"),
      ]));
  testWidgets('pro_8_invite', (t) => shot(t, 'pro_8_invite', const InviteScreen(), club: _Club.paid));
  testWidgets('pro_9_lock_sheet', (t) => shot(t, 'pro_9_lock_sheet', const _LockHost(feature: 'live_stream')));
  testWidgets('pro_9_lock_sheet_limit',
      (t) => shot(t, 'pro_9_lock_sheet_limit', const _LockHost(limit: 'members'), club: _Club.trialUsed));
  testWidgets('pro_9_members_meter', (t) => shot(t, 'pro_9_members_meter', const MembersScreen(), club: _Club.trialUsed));
  testWidgets('pro_urdu_plan', (t) => shot(t, 'pro_urdu_plan', const ProCheckoutScreen(), lang: 'ur'));
}

/// A page that opens the lock sheet, as a tap on a locked feature does.
class _LockHost extends StatefulWidget {
  final String? feature, limit;
  const _LockHost({this.feature, this.limit});
  @override
  State<_LockHost> createState() => _LockHostState();
}

class _LockHostState extends State<_LockHost> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => requirePro(context, widget.feature, widget.limit));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Lions vs Tigers')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          ListTile(title: const Text('Go live on Facebook'), trailing: ProTag(feature: widget.feature)),
        ]),
      );
}
