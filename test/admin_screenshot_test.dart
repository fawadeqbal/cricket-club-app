// Renders the admin panel with real fonts to PNG files in test/shots/.
// Run: flutter test test/admin_screenshot_test.dart --update-goldens
@Tags(['screenshots'])
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'admin_test.dart' show bootAdmin;

Future<void> _font(String family, String path) async {
  final l = FontLoader(family)..addFont(Future.value(ByteData.sublistView(File(path).readAsBytesSync())));
  await l.load();
}

void main() {
  setUpAll(() async {
    await _font('Inter', 'assets/fonts/Inter.ttf');
    await _font('SpaceGrotesk', 'assets/fonts/SpaceGrotesk.ttf');
    final sdk = Platform.environment['FLUTTER_ROOT'] ?? '/opt/sdk/flutter';
    await _font('MaterialIcons', '$sdk/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  });

  Future<void> shot(WidgetTester t, String name, String page, {bool openFirstClub = false}) async {
    final s = await bootAdmin(t, const Size(1440, 900));
    await t.tap(find.text(page).first);
    await t.pumpAndSettle();
    if (openFirstClub) {
      await t.tap(find.text(s.clubs.first.name).first);
      await t.pumpAndSettle();
    }
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/$name.png'));
    addTearDown(t.view.reset);
  }

  testWidgets('admin_dashboard', (t) => shot(t, 'admin_dashboard', 'Dashboard'));
  testWidgets('admin_clubs', (t) => shot(t, 'admin_clubs', 'Clubs'));
  testWidgets('admin_club_panel', (t) => shot(t, 'admin_club_panel', 'Clubs', openFirstClub: true));
  testWidgets('admin_billing', (t) => shot(t, 'admin_billing', 'Billing'));
  testWidgets('admin_plans', (t) => shot(t, 'admin_plans', 'Plans'));
  testWidgets('admin_payments', (t) => shot(t, 'admin_payments', 'Payments'));
}
