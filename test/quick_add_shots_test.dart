// Add players to a team: renders the add screen and, for comparison, the
// scoring "pick a player" sheet that has the same name field and Add button.
// Run: flutter test test/quick_add_shots_test.dart --update-goldens
@Tags(['screenshots'])
library;

import 'dart:io';

import 'package:cricket_club/data/app_state.dart';
import 'package:cricket_club/screens/teams/teams_screens.dart';
import 'package:cricket_club/theme/app_theme.dart';
import 'package:cricket_club/widgets/player_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _font(String family, String path) async {
  final l = FontLoader(family)..addFont(Future.value(ByteData.sublistView(File(path).readAsBytesSync())));
  await l.load();
}

void main() {
  setUpAll(() async {
    await initializeDateFormatting();
    await _font('Inter', 'assets/fonts/Inter.ttf');
    await _font('SpaceGrotesk', 'assets/fonts/SpaceGrotesk.ttf');
    final sdk = Platform.environment['FLUTTER_ROOT'] ?? '/opt/sdk/flutter';
    await _font('MaterialIcons', '$sdk/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  });

  Future<AppState> open(WidgetTester t, Widget screen) async {
    SharedPreferences.setMockInitialValues({'demo': true, 'lang': 'en'});
    final s = AppState();
    await t.runAsync(() => s.init());
    t.view.physicalSize = const Size(1080, 2000);
    t.view.devicePixelRatio = 2.625;
    addTearDown(t.view.reset);
    await t.pumpWidget(ChangeNotifierProvider.value(
      value: s,
      child: MaterialApp(debugShowCheckedModeBanner: false, theme: AppTheme.light(), home: screen),
    ));
    await t.pumpAndSettle();
    return s;
  }

  testWidgets('quick add, empty', (t) async {
    await open(t, const QuickAddPlayersScreen(teamId: 'team_lions'));
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/quick_add_empty.png'));
  });

  testWidgets('quick add, typing after two added', (t) async {
    await open(t, const QuickAddPlayersScreen(teamId: 'team_lions'));
    for (final n in ['Idrees Khan', 'Bilal Ahmed']) {
      await t.enterText(find.byType(TextField), n);
      await t.testTextInput.receiveAction(TextInputAction.next);
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await t.pumpAndSettle();
    }
    await t.enterText(find.byType(TextField), 'Usman');
    await t.pumpAndSettle();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/quick_add_typing.png'));
  });

  testWidgets('scoring picker for reference', (t) async {
    await open(
      t,
      Builder(
        builder: (c) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => showPlayerPicker(c, title: 'Next batter', options: const [
                PickOption('a', 'Ali'),
                PickOption('b', 'Bilal Ahmed'),
                PickOption('c', 'Hamza'),
              ]),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), 'Usman');
    await t.pumpAndSettle();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/quick_add_ref_picker.png'));
  });
}
