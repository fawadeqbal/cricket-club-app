// Sheets with a text field must stay above the on-screen keyboard. The
// keyboard is faked with a bottom view inset, the way Android reports it.
// Opens real sheets from a real screen, the way the app does, and checks
// that the focused field and the Save button are above the keys.
// Pictures (only written, never compared): flutter test test/keyboard_sheets_test.dart --update-goldens
import 'dart:io';

import 'package:cricket_club/data/app_state.dart';
import 'package:cricket_club/main.dart';
import 'package:cricket_club/screens/players/player_screens.dart';
import 'package:cricket_club/screens/teams/teams_screens.dart';
import 'package:cricket_club/screens/tournaments/tournaments_screen.dart';
import 'package:cricket_club/widgets/ds.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _font(String family, String path) async {
  final l = FontLoader(family)..addFont(Future.value(ByteData.sublistView(File(path).readAsBytesSync())));
  await l.load();
}

const _dpr = 2.625;
const _keyboard = 330.0; // logical pixels, a typical phone keyboard

void main() {
  setUpAll(() async {
    await _font('Inter', 'assets/fonts/Inter.ttf');
    await _font('SpaceGrotesk', 'assets/fonts/SpaceGrotesk.ttf');
    final sdk = Platform.environment['FLUTTER_ROOT'] ?? '/opt/sdk/flutter';
    final icons = File('$sdk/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
    if (icons.existsSync()) await _font('MaterialIcons', icons.path);
  });

  Future<AppState> app(WidgetTester t) async {
    SharedPreferences.setMockInitialValues({'demo': true, 'lang': 'en'});
    final s = AppState();
    await t.runAsync(() => s.init());
    t.view.physicalSize = const Size(1080, 2400);
    t.view.devicePixelRatio = _dpr;
    addTearDown(t.view.reset);
    await t.pumpWidget(ChangeNotifierProvider.value(
      value: s,
      // A grey block where the keyboard would be, so the shots show it.
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Stack(children: [
          const CricketApp(),
          Builder(builder: (c) {
            final kb = MediaQuery.viewInsetsOf(c).bottom;
            return Positioned(left: 0, right: 0, bottom: 0, height: kb, child: const ColoredBox(color: Color(0xFFD5D9E0)));
          }),
        ]),
      ),
    ));
    await t.pumpAndSettle();
    return s;
  }

  /// Opens [open] from the screen's context (as the app does), raises the
  /// keyboard and checks the field and the [button] are above it.
  Future<void> check(WidgetTester t, String name, String button, void Function(BuildContext c, AppState s) open) async {
    final s = await app(t);
    open(t.element(find.byType(Scaffold).first), s);
    await t.pumpAndSettle();
    t.view.viewInsets = const FakeViewPadding(bottom: _keyboard * _dpr);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    final keysTop = t.view.physicalSize.height / _dpr - _keyboard;
    final field = find.byType(TextField).first;
    expect(t.getRect(field).bottom, lessThanOrEqualTo(keysTop), reason: '$name: field is behind the keyboard');
    final btn = find.widgetWithText(FilledButton, button).last;
    expect(t.getRect(btn).bottom, lessThanOrEqualTo(keysTop), reason: '$name: $button is behind the keyboard');
    // Not lifted twice: the sheet's bottom sits right on the keys.
    final sheet = t.getRect(find.descendant(of: find.byType(KeyboardSafe), matching: find.byType(MediaQuery)).first);
    expect(sheet.bottom, closeTo(keysTop, 1), reason: '$name: sheet floats above the keyboard');
    // Pictures only when asked for, so CI doesn't compare pixels.
    if (autoUpdateGoldenFiles) await expectLater(find.byType(Stack).first, matchesGoldenFile('shots/keyboard_$name.png'));
  }

  testWidgets('rename tournament', (t) => check(t, 'rename_tournament', 'Save',
      (c, s) => renameTournament(c, s.data.tournaments.first)));

  testWidgets('edit team', (t) => check(t, 'edit_team', 'Save', (c, s) => editTeamSheet(c, s.teams.first)));

  testWidgets('edit player', (t) => check(t, 'edit_player', 'Save',
      (c, s) => showAppSheet(c, EditPlayerSheet(player: s.data.players.first))));
}
