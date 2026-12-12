// Renders the notification inbox, the bell and the settings to PNG files.
// Run: flutter test test/notifications_shots_test.dart --update-goldens
@Tags(['screenshots'])
library;

import 'dart:io';

import 'package:cricket_club/data/app_state.dart';
import 'package:cricket_club/main.dart';
import 'package:cricket_club/screens/more/notification_settings_screen.dart';
import 'package:cricket_club/screens/more/notifications_screen.dart';
import 'package:cricket_club/services/notifications.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _font(String family, String path) async {
  final l = FontLoader(family)..addFont(Future.value(ByteData.sublistView(File(path).readAsBytesSync())));
  await l.load();
}

List<AppNotice> _sample(DateTime now, {bool ur = false}) {
  final today = DateTime(now.year, now.month, now.day);
  AppNotice n(String id, String kind, String title, String body, DateTime at, {bool read = false, String link = ''}) =>
      AppNotice(id: id, kind: kind, title: title, body: body, at: at, read: read, link: link);
  if (ur) {
    return [
      n('1', 'match_reminder', 'Lions vs Tigers ایک گھنٹے میں شروع', '3:00 PM · Model Town Ground', now.subtract(const Duration(minutes: 8))),
      n('2', 'payment', 'Ali Khan نے Rs 1,000 جمع کروائے', 'ماہانہ فیس', today.add(const Duration(hours: 11, minutes: 20))),
      n('3', 'trial_ending', 'آپ کا Pro ٹرائل دو دن میں ختم', 'لائیو اسٹریمنگ، رپورٹس اور اعدادوشمار جاری رکھیں۔', today.add(const Duration(hours: 9))),
      n('4', 'pro_reward', '30 دن کا مفت Pro شامل', 'Karachi Kings نے آپ کے انوائٹ کوڈ سے Pro لیا۔', today.subtract(const Duration(hours: 5))),
      n('5', 'match_result', 'Lions won by 23 runs', 'Lions vs Tigers · اسکور کارڈ کے لیے ٹیپ کریں', today.subtract(const Duration(hours: 7)), read: true),
    ];
  }
  return [
    n('1', 'match_reminder', 'Lions vs Tigers starts in 1 hour', '3:00 PM at Model Town Ground', now.subtract(const Duration(minutes: 8)), link: 'match:x'),
    n('2', 'payment', 'Ali Khan paid Rs 1,000', 'Monthly fee', today.add(const Duration(hours: 11, minutes: 20)).isAfter(now) ? now.subtract(const Duration(minutes: 40)) : today.add(const Duration(hours: 11, minutes: 20))),
    n('3', 'trial_ending', 'Your Pro trial ends in 2 days', 'Keep live streaming, reports and stats.', today.isAfter(now.subtract(const Duration(hours: 1))) ? now.subtract(const Duration(minutes: 50)) : today.add(const Duration(minutes: 30))),
    n('4', 'pro_reward', '30 free days of Pro added', 'Karachi Kings joined Pro with your invite code.', today.subtract(const Duration(hours: 5))),
    n('5', 'match_result', 'Lions won by 23 runs', 'Lions vs Tigers · tap for the scorecard', today.subtract(const Duration(hours: 7)), read: true),
    n('6', 'match_live', 'Lions vs Eagles is live', 'Follow it ball by ball.', today.subtract(const Duration(hours: 9)), read: true),
    n('7', 'announcement', 'New: wagon wheel in scorecards', 'See where every run went, in every scorecard.', today.subtract(const Duration(days: 3)), read: true),
    n('8', 'member_joined', 'Usman Tariq joined Lahore Lions', 'Tap to see the members.', today.subtract(const Duration(days: 4)), read: true),
  ];
}

void main() {
  setUpAll(() async {
    await _font('Inter', 'assets/fonts/Inter.ttf');
    await _font('SpaceGrotesk', 'assets/fonts/SpaceGrotesk.ttf');
    await _font('NotoNastaliqUrdu', 'assets/fonts/NotoNastaliqUrdu.ttf');
    final sdk = Platform.environment['FLUTTER_ROOT'] ?? '/opt/sdk/flutter';
    await _font('MaterialIcons', '$sdk/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  });

  Future<AppState> open(WidgetTester t, {String lang = 'en', double height = 2340}) async {
    SharedPreferences.setMockInitialValues({'demo': true, 'lang': lang});
    final s = AppState();
    await t.runAsync(() => s.init());
    t.view.physicalSize = Size(1080, height);
    t.view.devicePixelRatio = 2.75;
    await t.pumpWidget(ChangeNotifierProvider.value(value: s, child: const CricketApp()));
    await t.pumpAndSettle();
    NotificationCenter.instance.debugSet(_sample(DateTime.now(), ur: lang == 'ur'), isDemo: false);
    await t.pumpAndSettle();
    return s;
  }

  testWidgets('notify_home_bell', (t) async {
    await open(t, height: 1400);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/notify_home_bell.png'));
  });

  testWidgets('notify_inbox', (t) async {
    await open(t, height: 3000);
    await t.tap(find.byType(HomeMenuButton));
    await t.pumpAndSettle();
    await t.tap(find.text('Notifications').last);
    await t.pumpAndSettle();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/notify_inbox.png'));
  });

  testWidgets('notify_inbox_money', (t) async {
    await open(t);
    await t.tap(find.byType(HomeMenuButton));
    await t.pumpAndSettle();
    await t.tap(find.text('Notifications').last);
    await t.pumpAndSettle();
    await t.tap(find.text('Money'));
    await t.pumpAndSettle();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/notify_inbox_money.png'));
  });

  testWidgets('notify_inbox_empty', (t) async {
    await open(t);
    NotificationCenter.instance.debugSet(const [], isDemo: false);
    await t.tap(find.byType(HomeMenuButton));
    await t.pumpAndSettle();
    await t.tap(find.text('Notifications').last);
    await t.pumpAndSettle();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/notify_inbox_empty.png'));
  });

  testWidgets('notify_inbox_urdu', (t) async {
    await open(t, lang: 'ur', height: 2600);
    await t.tap(find.byType(HomeMenuButton));
    await t.pumpAndSettle();
    await t.tap(find.text('Notifications').last);
    await t.pumpAndSettle();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/notify_inbox_urdu.png'));
  });

  testWidgets('notify_settings', (t) async {
    await open(t, height: 2600);
    NotificationCenter.instance.prefs = const NotifyPrefs(muted: {'news'});
    t.state<NavigatorState>(find.byType(Navigator).first)
        .push(MaterialPageRoute<void>(builder: (_) => const NotificationSettingsScreen()));
    await t.pumpAndSettle();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/notify_settings.png'));
  });
}
