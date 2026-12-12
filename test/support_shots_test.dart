// Renders Help and support: the More row, the ticket list, a new ticket,
// a conversation, a closed ticket and the list in Urdu, to PNG files.
// Run: flutter test test/support_shots_test.dart --update-goldens
@Tags(['screenshots'])
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:cricket_club/data/app_state.dart';
import 'package:cricket_club/main.dart';
import 'package:cricket_club/screens/more/support_chat_screen.dart';
import 'package:cricket_club/screens/more/support_screens.dart';
import 'package:cricket_club/services/support.dart';
import 'package:cricket_club/services/weather.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_weather.dart';

Future<void> _font(String family, String path) async {
  final l = FontLoader(family)..addFont(Future.value(ByteData.sublistView(File(path).readAsBytesSync())));
  await l.load();
}

/// A made-up phone screenshot (a score screen), drawn here so nothing
/// comes from the network.
Future<Uint8List> _screenshot() async {
  const w = 540.0, h = 960.0;
  final rec = ui.PictureRecorder();
  final c = Canvas(rec);
  c.drawRect(const Rect.fromLTWH(0, 0, w, h), Paint()..color = const Color(0xFFF4F6F5));
  c.drawRect(const Rect.fromLTWH(0, 0, w, 150), Paint()..color = const Color(0xFF0F5C46));
  c.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(30, 40, 260, 34), const Radius.circular(8)),
      Paint()..color = Colors.white.withValues(alpha: .9));
  c.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(30, 90, 160, 22), const Radius.circular(6)),
      Paint()..color = Colors.white.withValues(alpha: .5));
  // The "video" with a frozen frame and a red error band.
  final video = const Rect.fromLTWH(30, 180, w - 60, 300);
  c.drawRRect(
      RRect.fromRectAndRadius(video, const Radius.circular(14)),
      Paint()
        ..shader = ui.Gradient.linear(video.topLeft, video.bottomRight, const [Color(0xFF2E7D32), Color(0xFF0B3D2E)]));
  c.drawCircle(video.center, 44, Paint()..color = Colors.white.withValues(alpha: .25));
  c.drawRect(Rect.fromLTWH(video.left, video.bottom - 56, video.width, 56), Paint()..color = const Color(0xFFC62828));
  for (var i = 0; i < 5; i++) {
    final top = 520.0 + i * 80;
    c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(30, top, w - 60, 64), const Radius.circular(10)),
        Paint()..color = Colors.white);
    c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(50, top + 16, 180 - i * 12.0, 14), const Radius.circular(4)),
        Paint()..color = const Color(0xFF13201B));
    c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(50, top + 38, 120, 10), const Radius.circular(4)),
        Paint()..color = const Color(0xFFB9C6C0));
  }
  final img = await rec.endRecording().toImage(w.toInt(), h.toInt());
  final data = await img.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

void main() {
  late Uint8List shot;
  setUpAll(() async {
    await _font('Inter', 'assets/fonts/Inter.ttf');
    await _font('SpaceGrotesk', 'assets/fonts/SpaceGrotesk.ttf');
    await _font('NotoNastaliqUrdu', 'assets/fonts/NotoNastaliqUrdu.ttf');
    final sdk = Platform.environment['FLUTTER_ROOT'] ?? '/opt/sdk/flutter';
    await _font('MaterialIcons', '$sdk/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
    shot = await _screenshot();
  });
  setUp(() {
    WeatherStore.instance.reset();
    WeatherStore.fetcher = (place) async => fakeWeather(DateTime.now(), place: place, rainFrom: 5);
  });
  tearDown(() => WeatherStore.fetcher = null);

  Future<AppState> open(WidgetTester t, {String lang = 'en', double height = 2340}) async {
    SharedPreferences.setMockInitialValues({'demo': true, 'lang': lang});
    final s = AppState();
    await t.runAsync(() => s.init());
    t.view.physicalSize = Size(1080, height);
    t.view.devicePixelRatio = 2.75;
    addTearDown(t.view.reset);
    await t.pumpWidget(ChangeNotifierProvider.value(value: s, child: const CricketApp()));
    await t.pumpAndSettle();
    await t.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
    SupportCenter.instance.debugSet(demoSupport(lang: lang),
        unread: {'demo-1042': 1}, files: {'t/demo-1042/a-stream.png': shot});
    await t.pumpAndSettle();
    return s;
  }

  Future<void> push(WidgetTester t, Widget w) async {
    t.state<NavigatorState>(find.byType(Navigator).first).push(MaterialPageRoute<void>(builder: (_) => w));
    await t.pumpAndSettle();
  }

  /// Decodes the pictures on screen, so the golden shows them.
  Future<void> images(WidgetTester t) async {
    await t.runAsync(() async {
      for (final e in find.byType(Image).evaluate()) {
        await precacheImage((e.widget as Image).image, e);
      }
    });
    await t.pumpAndSettle();
  }

  Future<void> golden(String name) =>
      expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/$name.png'));

  testWidgets('support_more', (t) async {
    await open(t, height: 5600);
    await t.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('More')));
    await t.pumpAndSettle();
    await golden('support_more');
  });

  testWidgets('support_list', (t) async {
    await open(t);
    await push(t, const SupportScreen());
    await golden('support_list');
  });

  testWidgets('support_new', (t) async {
    await open(t);
    await push(
        t,
        NewTicketScreen(
            files: [SupportUpload(name: 'scorecard.png', bytes: shot, type: 'image/png')], category: 'scoring'));
    await t.enterText(find.byKey(const ValueKey('hs-subject')), 'Wides not added to the total');
    await t.enterText(find.byKey(const ValueKey('hs-message')),
        'In the 4th over I scored two wides but the total stayed at 31/2. The extras line shows them. Screenshot attached.');
    FocusManager.instance.primaryFocus?.unfocus();
    await t.pumpAndSettle();
    await images(t);
    await golden('support_new');
  });

  testWidgets('support_chat', (t) async {
    await open(t, height: 2600);
    await push(t, const SupportChatScreen(ticketId: 'demo-1042'));
    await images(t);
    await golden('support_chat');
  });

  testWidgets('support_resolved', (t) async {
    await open(t);
    await push(t, const SupportChatScreen(ticketId: 'demo-1037'));
    await golden('support_resolved');
  });

  testWidgets('support_closed', (t) async {
    await open(t);
    await push(t, const SupportChatScreen(ticketId: 'demo-1029'));
    await golden('support_closed');
  });

  testWidgets('support_list_ur', (t) async {
    await open(t, lang: 'ur');
    await push(t, const SupportScreen());
    await golden('support_list_ur');
  });
}
