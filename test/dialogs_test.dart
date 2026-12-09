// Every dialog in the app uses one design (AppDialog). Renders the kinds
// the app shows, at a common phone size, to test/shots/dialog_*.png.
// Run: flutter test test/dialogs_test.dart --update-goldens
@Tags(['screenshots'])
library;

import 'dart:io';

import 'package:cricket_club/data/app_state.dart';
import 'package:cricket_club/main.dart';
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

void main() {
  setUpAll(() async {
    await _font('Inter', 'assets/fonts/Inter.ttf');
    await _font('SpaceGrotesk', 'assets/fonts/SpaceGrotesk.ttf');
    final sdk = Platform.environment['FLUTTER_ROOT'] ?? '/opt/sdk/flutter';
    await _font('MaterialIcons', '$sdk/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  });

  Future<void> dialog(WidgetTester t, String name, void Function(BuildContext c) open) async {
    SharedPreferences.setMockInitialValues({'demo': true, 'lang': 'en'});
    final s = AppState();
    await t.runAsync(() => s.init());
    t.view.physicalSize = const Size(1080, 2400);
    t.view.devicePixelRatio = 2.625;
    t.platformDispatcher.textScaleFactorTestValue = 1.15;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await t.pumpWidget(ChangeNotifierProvider.value(value: s, child: const CricketApp()));
    await t.pumpAndSettle();
    open(t.element(find.byType(Scaffold).first));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/dialog_$name.png'));
  }

  testWidgets('tied', (t) => dialog(t, 'tied', (c) => showAppDialog<String>(c,
          icon: Icons.balance,
          title: 'Match tied',
          body: 'Scores level on 199. Play a Super Over to decide it? One over each, two wickets end an innings, '
              'and Eagles Gulberg bat first.',
          actions: const [
            DialogAction('Play Super Over', value: 'so'),
            DialogAction('Finish as a tie', value: 'finish', kind: DialogButton.secondary),
            DialogAction('Undo the last ball', value: 'undo', kind: DialogButton.quiet),
          ])));
  testWidgets('end innings', (t) => dialog(t, 'end_innings', (c) => confirmDialog(c,
      icon: Icons.flag_outlined,
      danger: true,
      title: 'End this innings?',
      body: 'The innings closes at 136/2 after 13.2 overs. You can undo it from the summary.',
      yes: 'End innings')));
  testWidgets('void with reason', (t) => dialog(t, 'void', (c) => confirmDialog(c,
      icon: Icons.block,
      danger: true,
      title: 'Void this entry?',
      body: 'It stays in the records, struck out, so the books still add up.',
      content: const TextField(decoration: InputDecoration(hintText: 'Reason (optional)')),
      yes: 'Void')));
  testWidgets('penalty', (t) => dialog(t, 'penalty', (c) => showAppDialog<bool>(c,
          icon: Icons.gavel,
          title: 'Penalty runs',
          actions: const [
            DialogAction('To the batting side (Lions)', value: true, kind: DialogButton.secondary),
            DialogAction('To the fielding side (Eagles Gulberg)', value: false, kind: DialogButton.secondary),
            DialogAction('Cancel', kind: DialogButton.quiet),
          ])));
  testWidgets('info', (t) => dialog(t, 'info', (c) => showAppDialog<void>(c,
          icon: Icons.check_circle_outline,
          title: 'Saved',
          body: 'Close and reopen the app to apply.',
          actions: const [DialogAction('Close')])));
}
