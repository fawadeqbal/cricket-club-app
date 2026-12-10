// Renders Pro (trial and paying by hand) and the admin's Payments page to
// PNG files in test/shots/.
// Run: flutter test test/pro_shots_test.dart --update-goldens
@Tags(['screenshots'])
library;

import 'dart:io';

import 'package:cricket_club/data/app_state.dart';
import 'package:cricket_club/data/local_repository.dart';
import 'package:cricket_club/theme/app_theme.dart';
import 'package:cricket_club/models/models.dart';
import 'package:cricket_club/screens/more/pro_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'admin_test.dart' show bootAdmin;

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

/// The demo club, but answering like the server does.
class _Server extends LocalRepository {
  final List<PaymentRequest> pays;
  _Server(this.pays);
  @override
  bool get isRemote => true;
  @override
  Future<Map<String, PlanLimits>?> loadPlans() async => {'free': PlanLimits.free, 'pro': PlanLimits.pro};
  @override
  Future<PayInfo?> loadPayInfo() async => _pay;
  @override
  Future<List<PaymentRequest>> loadPayments() async => pays;
}

void main() {
  setUpAll(() async {
    await _font('Inter', 'assets/fonts/Inter.ttf');
    await _font('SpaceGrotesk', 'assets/fonts/SpaceGrotesk.ttf');
    await _font('NotoNastaliqUrdu', 'assets/fonts/NotoNastaliqUrdu.ttf');
    final sdk = Platform.environment['FLUTTER_ROOT'] ?? '/opt/sdk/flutter';
    await _font('MaterialIcons', '$sdk/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  });

  Future<void> pro(WidgetTester t, String name,
      {String lang = 'en', bool trialUsed = false, List<PaymentRequest> pays = const [], double height = 4600}) async {
    SharedPreferences.setMockInitialValues({'demo': true, 'lang': lang});
    final s = AppState();
    await t.runAsync(() => s.init());
    final repo = _Server(pays);
    await t.runAsync(() => repo.load());
    s.repo = repo;
    s.data.club
      ..trialStartedAt = trialUsed ? DateTime.now().subtract(const Duration(days: 9)) : null
      ..trialEndsAt = trialUsed ? DateTime.now().subtract(const Duration(days: 2)) : null;
    s.payInfo = _pay;
    s.payments = pays;
    t.view.physicalSize = Size(1080, height);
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
        home: const ProScreen(),
      ),
    ));
    await t.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
    await t.pumpAndSettle();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/$name.png'));
  }

  testWidgets('pro_trial_and_pay', (t) => pro(t, 'pro_trial_and_pay'));
  testWidgets('pro_trial_ended', (t) => pro(t, 'pro_trial_ended', trialUsed: true));
  testWidgets('pro_pay_pending', (t) => pro(t, 'pro_pay_pending', trialUsed: true, height: 3000, pays: [
        PaymentRequest(
            id: 'p1', period: 'year', status: 'pending', amount: 9999, createdAt: DateTime.now(), payerName: 'Fawad'),
      ]));
  testWidgets('pro_urdu', (t) => pro(t, 'pro_urdu', lang: 'ur'));

  testWidgets('admin_payments', (t) async {
    await bootAdmin(t, const Size(1440, 1400));
    await t.tap(find.text('Payments').first);
    await t.pumpAndSettle();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/admin_payments.png'));
    addTearDown(t.view.reset);
  });
}
