import 'package:cricket_club/admin/admin_main.dart';
import 'package:cricket_club/data/app_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<AdminState> bootAdmin(WidgetTester t, Size size) async {
  SharedPreferences.setMockInitialValues({});
  final s = AdminState();
  await t.runAsync(() => s.init());
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  await t.pumpWidget(MultiProvider(providers: [
    ChangeNotifierProvider(create: (_) => AppState()),
    ChangeNotifierProvider.value(value: s),
  ], child: const AdminApp()));
  await t.pumpAndSettle();
  return s;
}

const pages = ['Clubs', 'Billing', 'Plans', 'Announcements', 'Audit log', 'Settings', 'Dashboard'];

void main() {
  testWidgets('admin pages render on desktop', (t) async {
    final s = await bootAdmin(t, const Size(1440, 900));
    expect(s.stage, AdminStage.ready);
    expect(s.clubs.length, greaterThan(10));
    for (final p in pages) {
      await t.tap(find.text(p).first);
      await t.pumpAndSettle();
      { final e = t.takeException(); if (e != null) fail('$p: $e'); }
    }
    // open a club's detail panel
    await t.tap(find.text('Clubs').first);
    await t.pumpAndSettle();
    await t.tap(find.text(s.clubs.first.name).first);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    addTearDown(t.view.reset);
  });

  testWidgets('admin pages render on a phone', (t) async {
    await bootAdmin(t, const Size(400, 860));
    for (final p in pages) {
      await t.tap(find.byTooltip('Open navigation menu'));
      await t.pumpAndSettle();
      await t.tap(find.descendant(of: find.byType(Drawer), matching: find.text(p)));
      await t.pumpAndSettle();
      { final e = t.takeException(); if (e != null) fail('$p: $e'); }
    }
    addTearDown(t.view.reset);
  });
}
