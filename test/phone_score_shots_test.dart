// Screenshots of This phone's live with the camera on (with Camera off on
// the picture) and off (the relay sends the score screen).
//
// flutter test --tags screenshots --update-goldens test/phone_score_shots_test.dart
@Tags(['screenshots'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:cricket_club/data/app_state.dart';
import 'package:cricket_club/live/live_plan.dart';
import 'package:cricket_club/live/live_stream.dart';
import 'package:cricket_club/main.dart';
import 'package:cricket_club/models/models.dart';
import 'package:cricket_club/screens/matches/scoring_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'phone_live_test.dart' show PhoneDb, lions;

Future<void> _font(String family, String path) async {
  final l = FontLoader(family)..addFont(Future.value(ByteData.sublistView(File(path).readAsBytesSync())));
  await l.load();
}

void main() {
  setUpAll(() async {
    await _font('Inter', 'assets/fonts/Inter.ttf');
    await _font('SpaceGrotesk', 'assets/fonts/SpaceGrotesk.ttf');
    await _font('NotoNastaliqUrdu', 'assets/fonts/NotoNastaliqUrdu.ttf');
    final sdk = Platform.environment['FLUTTER_ROOT'] ?? '/opt/sdk/flutter';
    await _font('MaterialIcons', '$sdk/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  });

  setUp(() {
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    m.setMockMethodCallHandler(const MethodChannel('cricket_club/live'),
        (c) async => switch (c.method) { 'open' => 7, 'permissions' => true, _ => null });
    m.setMockStreamHandler(const EventChannel('cricket_club/live/events'), MockStreamHandler.inline(onListen: (_, _) {}));
  });

  Future<void> shot(WidgetTester t, String name,
      {bool landscape = false, bool cameraOff = false, String lang = 'en'}) async {
    SharedPreferences.setMockInitialValues({
      'demo': true,
      'lang': lang,
      'live.dests': jsonEncode([
        {'id': lions, 'name': 'Lions CC', 'kind': 'page', 'fbPageId': '1047', 'accountId': '1001', 'accountName': 'Bilal Ahmed'},
      ]),
    });
    final s = AppState();
    await t.runAsync(() => s.init());
    final db = PhoneDb()..studio = true;
    await t.runAsync(() => db.load());
    s.repo = db;
    s.club.plan = Plan.pro;
    t.view.physicalSize = landscape ? const Size(2340, 1080) : const Size(1080, 2340);
    t.view.devicePixelRatio = 2.75;
    addTearDown(t.view.reset);
    await t.pumpWidget(ChangeNotifierProvider.value(value: s, child: const CricketApp()));
    await t.pumpAndSettle();
    final start = LiveStart(cameraOff ? LiveCam.score : LiveCam.phone, lions, 'Lions vs Eagles', '');
    t
        .state<NavigatorState>(find.byType(Navigator).first)
        .push(MaterialPageRoute(builder: (_) => ScoringScreen(matchId: 'match_live', start: start)));
    for (var i = 0; i < 8; i++) {
      await t.pump(const Duration(milliseconds: 250));
    }
    if (cameraOff) {
      // The relay says the score screen is on air.
      db.standIn = 'sending';
      await t.pump(const Duration(seconds: 8));
    } else {
      // On air, sending well.
      LiveStream.instance
        ..state = LiveState.live
        ..liveSince = DateTime.now().subtract(const Duration(minutes: 12, seconds: 40))
        ..bitrate = 4000000
        ..qHeight = 1080
        ..qTopHeight = 1080
        ..qTarget = 4000000
        ..qMax = 4000000;
    }
    for (var i = 0; i < 8; i++) {
      await t.pump(const Duration(milliseconds: 250));
    }
    // The toasts have gone.
    await t.pump(const Duration(seconds: 5));
    await t.pump(const Duration(milliseconds: 500));
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/$name.png'));
    await t.pumpWidget(const SizedBox());
    LiveStream.instance
      ..textureId = null
      ..matchId = null
      ..state = LiveState.off
      ..liveSince = null
      ..bitrate = 0
      ..qHeight = 0
      ..qTopHeight = 0
      ..qTarget = 0
      ..qMax = 0;
  }

  testWidgets('phone_live_camera_off_button', (t) => shot(t, 'phone_live_camera_off_button'));
  testWidgets('phone_live_camera_off_button_sideways',
      (t) => shot(t, 'phone_live_camera_off_button_sideways', landscape: true));
  testWidgets('phone_live_score_screen', (t) => shot(t, 'phone_live_score_screen', cameraOff: true));
  testWidgets('phone_live_score_screen_sideways',
      (t) => shot(t, 'phone_live_score_screen_sideways', cameraOff: true, landscape: true));
  testWidgets('phone_live_score_screen_urdu', (t) => shot(t, 'phone_live_score_screen_urdu', cameraOff: true, lang: 'ur'));
}
