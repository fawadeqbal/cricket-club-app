import 'dart:io';

import 'package:cricket_club/data/app_state.dart';
import 'package:cricket_club/main.dart';
import 'package:cricket_club/models/models.dart';
import 'package:cricket_club/public/public_card.dart';
import 'package:cricket_club/public/share_sheet.dart';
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

final _rawKey = RegExp(r'^[a-z]+(_[a-z0-9]+)+( |$)');

void _check(WidgetTester t, String what) {
  final e = t.takeException();
  if (e != null) fail('$what: ${e is FlutterError ? e.toStringDeep() : e}');
  final raw = find
      .byType(Text)
      .evaluate()
      .map((el) => (el.widget as Text).data ?? '')
      .where(_rawKey.hasMatch)
      .toList();
  if (raw.isNotEmpty) fail('$what: untranslated $raw');
}

void main() {
  setUpAll(() async {
    await _font('Inter', 'assets/fonts/Inter.ttf');
    await _font('SpaceGrotesk', 'assets/fonts/SpaceGrotesk.ttf');
    await _font('NotoNastaliqUrdu', 'assets/fonts/NotoNastaliqUrdu.ttf');
  });

  test('links use the first 8 hex digits of the id', () {
    expect(publicLink('m', '8F3K2A1B-0000-4000-8000-000000000000'), endsWith('/m/8f3k2a1b'));
    expect(publicLink('t', 'abcd'), endsWith('/t/abcd'));
  });

  testWidgets('share sheets render in English and Urdu, and the switches work', (t) async {
    for (final (lang, width) in [('en', 1080.0), ('ur', 1080.0), ('en', 990.0), ('ur', 990.0)]) {
      SharedPreferences.setMockInitialValues({'demo': true, 'lang': lang});
      final s = AppState();
      await t.runAsync(() => s.init());
      t.view.physicalSize = Size(width, 2340);
      t.view.devicePixelRatio = 2.75;
      await t.pumpWidget(ChangeNotifierProvider.value(value: s, child: const CricketApp()));
      await t.pumpAndSettle();
      final ctx = t.element(find.byType(Scaffold).first);
      for (final id in ['match_live', 'match_done', 'match_next']) {
        final m = s.data.matches.firstWhere((x) => x.id == id);
        showMatchShare(ctx, m);
        await t.pumpAndSettle();
        _check(t, '$lang $id sheet');
        expect(find.byType(Switch), findsOneWidget);
        if (id == 'match_live') {
          // Hiding commentary takes it off the public card.
          await t.tap(find.byType(Switch));
          await t.pumpAndSettle();
          expect(m.isPublic, isFalse);
          expect(m.publicCard, isNull);
          await t.tap(find.byType(Switch));
          await t.pumpAndSettle();
          expect(m.isPublic, isTrue);
          expect(m.publicCard, isNotNull);
          expect(m.publicCard!.containsKey('commentary'), isTrue);
          final chips = find.descendant(of: find.byType(BottomSheet), matching: find.byType(AppChip));
          await t.tap(chips.first);
          await t.pumpAndSettle();
          expect(m.publicHide, contains('commentary'));
          expect(m.publicCard!.containsKey('commentary'), isFalse);
          await t.tap(chips.first);
          await t.pumpAndSettle();
          expect(m.publicHide, isEmpty);
          _check(t, '$lang $id after toggles');
        }
        Navigator.of(ctx).pop();
        await t.pumpAndSettle();
      }
      final tour = s.data.tournaments.first;
      showTournamentShare(ctx, tour);
      await t.pumpAndSettle();
      _check(t, '$lang tournament sheet');
      await t.tap(find.byType(Switch));
      await t.pumpAndSettle();
      expect(tour.isPublic, isTrue);
      expect(tour.publicCard, isNotNull);
      Navigator.of(ctx).pop();
      await t.pumpAndSettle();
    }
  });

  testWidgets('score image is a 1200 x 630 PNG', (t) async {
    SharedPreferences.setMockInitialValues({'demo': true});
    final s = AppState();
    await t.runAsync(() => s.init());
    for (final id in ['match_live', 'match_done', 'match_next']) {
      final m = s.data.matches.firstWhere((x) => x.id == id);
      s.saveMatch(m);
      final png = await t.runAsync(() => scoreImagePng(m.publicCard!));
      expect(png!.sublist(1, 4), 'PNG'.codeUnits);
      // Width and height sit in the IHDR chunk.
      final w = (png[16] << 24) | (png[17] << 16) | (png[18] << 8) | png[19];
      final h = (png[20] << 24) | (png[21] << 16) | (png[22] << 8) | png[23];
      expect((w, h), (1200, 630));
      final out = Platform.environment['SCORE_IMAGE_DIR'];
      if (out != null) File('$out/$id.png').writeAsBytesSync(png);
      expect(m.status == MatchStatus.upcoming || m.publicCard!['innings'] is List, isTrue);
    }
    // A scheduled match with no date or opponent yet still makes a poster.
    final next = MatchRecord.fromJson(s.data.matches.firstWhere((x) => x.id == 'match_next').toJson())
      ..teamB = ''
      ..overs = 12
      ..ballsPerOver = 8
      ..details = {'no_date': '1'};
    final png = await t.runAsync(() => scoreImagePng(buildMatchCard(next, clubName: s.club.name)));
    expect(png!.sublist(1, 4), 'PNG'.codeUnits);
    final out = Platform.environment['SCORE_IMAGE_DIR'];
    if (out != null) File('$out/match_next_undated.png').writeAsBytesSync(png);
  });
}
