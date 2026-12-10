// Renders the membership fee screens to PNG files in test/shots/.
// Run: flutter test test/fees_shots_test.dart --update-goldens
@Tags(['screenshots'])
library;

import 'dart:io';

import 'package:cricket_club/data/app_state.dart';
import 'package:cricket_club/data/fees.dart';
import 'package:cricket_club/main.dart';
import 'package:cricket_club/models/models.dart';
import 'package:cricket_club/screens/money/add_entry_screen.dart';
import 'package:cricket_club/screens/money/dues_screen.dart';
import 'package:cricket_club/screens/money/fees_screen.dart';
import 'package:cricket_club/screens/money/members_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

  Future<AppState> open(WidgetTester t, {String lang = 'en', double height = 2340}) async {
    SharedPreferences.setMockInitialValues({'demo': true, 'lang': lang});
    final s = AppState();
    await t.runAsync(() => s.init());
    t.view.physicalSize = Size(1080, height);
    t.view.devicePixelRatio = 2.75;
    await t.pumpWidget(ChangeNotifierProvider.value(value: s, child: const CricketApp()));
    await t.pumpAndSettle();
    return s;
  }

  Future<void> push(WidgetTester t, Widget w) async {
    t.state<NavigatorState>(find.byType(Navigator).first).push(MaterialPageRoute(builder: (_) => w));
    await t.pumpAndSettle();
  }

  Future<void> shot(String name) => expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/$name.png'));

  Member named(AppState s, String name) => s.data.members.firstWhere((m) => m.name == name);

  testWidgets('fees_page', (t) async {
    await open(t);
    await push(t, const FeesScreen());
    await shot('fees_page');
  });

  testWidgets('fees_page_treasurer', (t) async {
    final s = await open(t);
    s.roleForTest = 'treasurer';
    await push(t, const FeesScreen());
    await shot('fees_page_treasurer');
  });

  testWidgets('fees_move_dialog', (t) async {
    await open(t);
    await push(t, const FeesScreen());
    await t.enterText(find.byKey(const Key('club_monthly')), '1200');
    await t.tap(find.byKey(const Key('save_fees')));
    await t.pumpAndSettle();
    await shot('fees_move_dialog');
  });

  testWidgets('add_member_paid_now', (t) async {
    await open(t);
    await push(t, const MemberEditScreen());
    await t.enterText(find.byKey(const Key('member_name')), 'Ali Raza');
    await t.tap(find.text('Paid now'));
    await t.pumpAndSettle();
    await t.drag(find.byType(ListView).last, const Offset(0, -300));
    await t.pumpAndSettle();
    await shot('add_member_paid_now');
  });

  testWidgets('add_member_weekly_later', (t) async {
    await open(t);
    await push(t, const MemberEditScreen());
    await t.enterText(find.byKey(const Key('member_name')), 'Ali Raza');
    await t.tap(find.text('Weekly'));
    await t.pumpAndSettle();
    await t.drag(find.byType(ListView).last, const Offset(0, -300));
    await t.pumpAndSettle();
    await shot('add_member_weekly_later');
  });

  testWidgets('add_member_errors', (t) async {
    await open(t);
    await push(t, const MemberEditScreen());
    await t.tap(find.text('Weekly'));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('regular_fee')), '');
    await t.drag(find.byType(ListView).last, const Offset(0, -800));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('save_member')));
    await t.pumpAndSettle();
    await t.drag(find.byType(ListView).last, const Offset(0, 120));
    await t.pumpAndSettle();
    await shot('add_member_errors');
  });

  testWidgets('add_member_treasurer', (t) async {
    final s = await open(t);
    s.roleForTest = 'treasurer';
    await push(t, const MemberEditScreen());
    await t.drag(find.byType(ListView).last, const Offset(0, -300));
    await t.pumpAndSettle();
    await shot('add_member_treasurer');
  });

  testWidgets('members_list', (t) async {
    await open(t);
    await push(t, const MembersScreen());
    await shot('members_list');
  });

  testWidgets('profile_admission_due', (t) async {
    final s = await open(t);
    await push(t, MemberProfileScreen(memberId: named(s, 'Haris Nawaz').id));
    await shot('profile_admission_due');
  });

  testWidgets('profile_weekly_behind', (t) async {
    final s = await open(t);
    await push(t, MemberProfileScreen(memberId: named(s, 'Kamran Ali').id));
    await shot('profile_weekly_behind');
  });

  testWidgets('profile_weekly_paid', (t) async {
    final s = await open(t, height: 2900);
    await push(t, MemberProfileScreen(memberId: named(s, 'Hamza Zafar').id));
    await shot('profile_weekly_paid');
  });

  testWidgets('profile_monthly_change', (t) async {
    final s = await open(t);
    final m = named(s, 'Usman Mir');
    final st = s.feeStatusOf(m);
    await t.runAsync(() => s.changeFeePlan(
        m,
        FeePlan(FeePeriod.weekly, 300,
            from: defaultChangeStart(st, FeePeriod.weekly), setOn: DateTime.now())));
    await push(t, MemberProfileScreen(memberId: m.id));
    await shot('profile_monthly_change');
  });

  Future<void> sheet(WidgetTester t, String member) async {
    final s = t.state(find.byType(MaterialApp)).context.read<AppState>();
    await push(t, MemberProfileScreen(memberId: named(s, member).id));
    await t.tap(find.text('Change'));
    await t.pumpAndSettle();
  }

  testWidgets('change_sheet_weekly', (t) async {
    await open(t);
    await sheet(t, 'Usman Mir');
    await t.tap(find.text('Weekly').last);
    await t.pumpAndSettle();
    await shot('change_sheet_weekly');
  });

  testWidgets('change_sheet_today_warning', (t) async {
    await open(t);
    await sheet(t, 'Usman Mir');
    await t.tap(find.text('Weekly').last);
    await t.pumpAndSettle();
    await t.tap(find.text('Today').last);
    await t.pumpAndSettle();
    await shot('change_sheet_today_warning');
  });

  testWidgets('change_sheet_raise', (t) async {
    await open(t);
    await sheet(t, 'Bilal Ahmed');
    await t.enterText(find.byKey(const Key('fee_amount')), '1200');
    await t.pumpAndSettle();
    await shot('change_sheet_raise');
  });

  testWidgets('change_sheet_no_fee', (t) async {
    await open(t);
    await sheet(t, 'Kamran Ali');
    await t.tap(find.text('No fee').last);
    await t.pumpAndSettle();
    await shot('change_sheet_no_fee');
  });

  testWidgets('admission_sheet', (t) async {
    final s = await open(t);
    await push(t, MemberProfileScreen(memberId: named(s, 'Haris Nawaz').id));
    await t.tap(find.text('Not paid yet'));
    await t.pumpAndSettle();
    await shot('admission_sheet');
  });

  testWidgets('dues_all_kinds', (t) async {
    await open(t);
    await push(t, const DuesScreen());
    await shot('dues_all_kinds');
  });

  testWidgets('entry_weekly_covers', (t) async {
    final s = await open(t);
    final m = named(s, 'Kamran Ali');
    await push(t, AddEntryScreen(direction: Direction.inflow, memberId: m.id, category: kWeeklyFee, amount: 900));
    await shot('entry_weekly_covers');
  });

  testWidgets('entry_admission', (t) async {
    final s = await open(t);
    final m = named(s, 'Haris Nawaz');
    await push(t, AddEntryScreen(direction: Direction.inflow, memberId: m.id));
    await shot('entry_admission');
  });

  testWidgets('more_fees_row', (t) async {
    await open(t);
    await t.tap(find.byIcon(Icons.menu).last);
    await t.pumpAndSettle();
    await shot('more_fees_row');
  });

  testWidgets('profile_weekly_behind_urdu', (t) async {
    final s = await open(t, lang: 'ur');
    await push(t, MemberProfileScreen(memberId: named(s, 'Kamran Ali').id));
    await shot('profile_weekly_behind_urdu');
  });

  testWidgets('dues_urdu', (t) async {
    await open(t, lang: 'ur');
    await push(t, const DuesScreen());
    await shot('dues_urdu');
  });

  testWidgets('fees_page_urdu', (t) async {
    await open(t, lang: 'ur');
    await push(t, const FeesScreen());
    await shot('fees_page_urdu');
  });
}
