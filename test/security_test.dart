// "Security & devices": the device list, signing devices out, the sign-in
// history and "Was this you?". With --update-goldens it also renders the
// screens to test/shots/security_*.png.
import 'dart:io';

import 'package:cricket_club/data/account_security.dart';
import 'package:cricket_club/data/app_state.dart';
import 'package:cricket_club/data/local_repository.dart';
import 'package:cricket_club/screens/more/security_screen.dart';
import 'package:cricket_club/theme/app_theme.dart';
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

class _Server extends LocalRepository {
  @override
  bool get isRemote => true;
}

final _now = DateTime.now();
DateTime _ago(Duration d) => _now.subtract(d);

DeviceSession _phone() => DeviceSession(
      id: 's1',
      current: true,
      deviceName: 'Samsung Galaxy A54',
      platform: 'android',
      os: 'Android 14',
      appVersion: '1.0.0',
      ip: '39.45.118.20',
      city: 'Lahore',
      region: 'Punjab',
      country: 'Pakistan',
      network: 'PTCL',
      createdAt: _ago(const Duration(days: 20)),
      lastSeenAt: _now,
    );

DeviceSession _chrome() => DeviceSession(
      id: 's2',
      deviceName: 'Chrome on Windows',
      platform: 'web',
      os: 'Windows',
      ip: '39.45.118.22',
      city: 'Karachi',
      region: 'Sindh',
      country: 'Pakistan',
      network: 'PTCL',
      createdAt: _ago(const Duration(hours: 2, minutes: 14)),
      lastSeenAt: _ago(const Duration(hours: 2)),
      isNewDevice: true,
      reviewed: false,
    );

DeviceSession _tecno() => DeviceSession(
      id: 's3',
      deviceName: 'Tecno Spark 20',
      platform: 'android',
      os: 'Android 13',
      appVersion: '1.0.0',
      ip: '119.160.4.9',
      city: 'Faisalabad',
      country: 'Pakistan',
      network: 'Jazz',
      createdAt: _ago(const Duration(days: 9)),
      lastSeenAt: _ago(const Duration(days: 3)),
    );

class FakeSecurity implements SecurityApi {
  List<DeviceSession> list = [_phone(), _chrome(), _tecno()];
  final ended = <String>[];
  final notMe = <String>[];
  final confirmed = <String>[];
  bool touchEnded = false;
  int signOuts = 0;

  @override
  Future<TouchResult> touch() async => touchEnded
      ? const TouchResult(ended: true)
      : TouchResult(alerts: list.where((d) => d.isNewDevice && !d.reviewed && !confirmed.contains(d.id)).toList());

  @override
  Future<List<DeviceSession>> sessions() async => list;

  @override
  Future<List<SignInEvent>> history() async => [
        SignInEvent(
            kind: SignInEventKind.signedIn,
            at: _now.subtract(const Duration(minutes: 1)),
            deviceName: 'Samsung Galaxy A54',
            city: 'Lahore',
            method: 'email',
            thisDevice: true),
        SignInEvent(
            kind: SignInEventKind.wrongCode,
            at: _now.subtract(const Duration(minutes: 30)),
            city: 'Multan',
            times: 2),
        SignInEvent(
            kind: SignInEventKind.signedIn,
            at: _ago(const Duration(hours: 2, minutes: 14)),
            deviceName: 'Chrome on Windows',
            city: 'Karachi',
            method: 'email',
            isNewDevice: true),
        SignInEvent(
            kind: SignInEventKind.codeSent,
            at: _ago(const Duration(hours: 2, minutes: 16)),
            deviceName: 'Chrome on Windows',
            city: 'Karachi'),
        SignInEvent(
            kind: SignInEventKind.signedOutRemote,
            at: _ago(const Duration(days: 1)),
            deviceName: 'Oppo A57',
            city: 'Lahore',
            byDevice: 'Samsung Galaxy A54'),
        SignInEvent(
            kind: SignInEventKind.signedIn,
            at: _ago(const Duration(days: 9)),
            deviceName: 'Tecno Spark 20',
            city: 'Faisalabad',
            method: 'email'),
      ];

  @override
  Future<bool> endSession(String id, {bool notMe = false}) async {
    (notMe ? this.notMe : ended).add(id);
    list = list.where((d) => d.id != id).toList();
    return true;
  }

  @override
  Future<int> endOtherSessions() async {
    final n = list.where((d) => !d.current).length;
    ended.addAll(list.where((d) => !d.current).map((d) => d.id));
    list = list.where((d) => d.current).toList();
    return n;
  }

  @override
  Future<void> confirm(String id) async => confirmed.add(id);

  @override
  Future<void> noteSignOut() async => signOuts++;
}

Future<(AppState, FakeSecurity)> _boot(WidgetTester t, Widget home,
    {String lang = 'en', double height = 2340, bool alerts = false}) async {
  SharedPreferences.setMockInitialValues({'demo': true, 'lang': lang});
  final s = AppState();
  await t.runAsync(() => s.init());
  final repo = _Server();
  await t.runAsync(() => repo.load());
  s.repo = repo;
  final fake = FakeSecurity();
  s.security = fake;
  if (alerts) s.signInAlerts = [_chrome()];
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
      home: home,
    ),
  ));
  await t.runAsync(() => Future.delayed(const Duration(milliseconds: 30)));
  await t.pumpAndSettle();
  return (s, fake);
}

final _shots = Platform.environment['SHOTS'] == '1' || autoUpdateGoldenFiles;

Future<void> _shot(String name) async {
  if (!_shots) return;
  await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/$name.png'));
}

void main() {
  setUpAll(() async {
    await _font('Inter', 'assets/fonts/Inter.ttf');
    await _font('SpaceGrotesk', 'assets/fonts/SpaceGrotesk.ttf');
    await _font('NotoNastaliqUrdu', 'assets/fonts/NotoNastaliqUrdu.ttf');
    final sdk = Platform.environment['FLUTTER_ROOT'] ?? '/opt/sdk/flutter';
    final icons = File('$sdk/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
    if (icons.existsSync()) await _font('MaterialIcons', icons.path);
  });

  test('device names', () {
    expect(ThisDevice.phoneName('samsung', 'SM-A546E'), 'Samsung SM-A546E');
    expect(ThisDevice.phoneName('Xiaomi', 'Xiaomi 13T'), 'Xiaomi 13T');
    expect(ThisDevice.osFromUserAgent('Mozilla/5.0 (Windows NT 10.0; Win64; x64) Chrome/131'), 'Windows');
    expect(ThisDevice.osFromUserAgent('Mozilla/5.0 (Linux; Android 14; SM-A546E)'), 'Android');
  });

  testWidgets('lists this device first, then the others', (t) async {
    await _boot(t, const SecurityScreen());
    expect(find.text('Signed in on 3 devices'), findsOneWidget);
    expect(find.text('Samsung Galaxy A54'), findsOneWidget);
    expect(find.text('Chrome on Windows'), findsOneWidget);
    expect(find.text('NEW'), findsOneWidget);
    expect(
        t.getTopLeft(find.text('Samsung Galaxy A54')).dy < t.getTopLeft(find.text('Chrome on Windows')).dy, isTrue);
    await _shot('security_devices');
  });

  testWidgets('signs out every other device after asking', (t) async {
    final (_, fake) = await _boot(t, const SecurityScreen());
    await t.tap(find.text('Sign out all other devices'));
    await t.pumpAndSettle();
    expect(find.text('Sign out 2 other devices?'), findsOneWidget);
    expect(find.textContaining('Chrome on Windows, Tecno Spark 20'), findsOneWidget);
    await _shot('security_confirm_all');
    await t.tap(find.text('Sign out').last);
    await t.runAsync(() => Future.delayed(const Duration(milliseconds: 20)));
    await t.pumpAndSettle();
    expect(fake.ended, ['s2', 's3']);
    expect(find.text('Only this device is signed in'), findsOneWidget);
    expect(find.text('Signed out 2 devices'), findsOneWidget);
  });

  testWidgets('a device opens its details and can be signed out', (t) async {
    final (_, fake) = await _boot(t, const SecurityScreen());
    await t.tap(find.text('Chrome on Windows'));
    await t.pumpAndSettle();
    expect(find.text('39.45.118.22'), findsOneWidget);
    expect(find.text('Near Karachi, Sindh'), findsOneWidget);
    await _shot('security_device_sheet');
    await t.tap(find.text('Sign out this device'));
    await t.pumpAndSettle();
    await t.tap(find.text('Sign out').last);
    await t.runAsync(() => Future.delayed(const Duration(milliseconds: 20)));
    await t.pumpAndSettle();
    expect(fake.ended, ['s2']);
    expect(find.text('Chrome on Windows'), findsNothing);
  });

  testWidgets('history lists sign-ins and filters failed tries', (t) async {
    await _boot(t, const SignInHistoryScreen());
    expect(find.text('2 wrong codes'), findsOneWidget);
    expect(find.text('NEW DEVICE'), findsOneWidget);
    expect(find.text('Signed out from Samsung Galaxy A54'), findsOneWidget);
    await _shot('security_history');
    await t.tap(find.text('Failed'));
    await t.pumpAndSettle();
    expect(find.text('2 wrong codes'), findsOneWidget);
    expect(find.text('Code sent'), findsNothing);
  });

  testWidgets('"No, sign it out" ends the new device', (t) async {
    final (s, fake) = await _boot(t, const Scaffold(body: SizedBox()), alerts: true);
    final ctx = t.element(find.byType(Scaffold));
    askWasThisYou(ctx, _chrome());
    await t.pumpAndSettle();
    expect(find.text('Was this you?'), findsOneWidget);
    await _shot('security_was_this_you');
    await t.tap(find.text('No, sign it out'));
    await t.runAsync(() => Future.delayed(const Duration(milliseconds: 20)));
    await t.pumpAndSettle();
    expect(fake.notMe, ['s2']);
    expect(s.signInAlerts, isEmpty);
  });

  testWidgets('Urdu', (t) async {
    await _boot(t, const SecurityScreen(), lang: 'ur');
    expect(find.text('سیکیورٹی اور ڈیوائسز'), findsOneWidget);
    await _shot('security_devices_urdu');
  });
}
