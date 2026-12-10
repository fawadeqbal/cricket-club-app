// Renders fan comments in the Commentary tab, the Fans screen as a Facebook
// post, its commentary settings, and the locked profile view to test/shots/.
// Run: flutter test test/fans_shots_test.dart --update-goldens
@Tags(['screenshots'])
library;

import 'dart:io';

import 'package:cricket_club/data/app_state.dart';
import 'package:cricket_club/live/camera_link.dart';
import 'package:cricket_club/live/fans.dart';
import 'package:cricket_club/main.dart';
import 'package:cricket_club/models/models.dart';
import 'package:cricket_club/screens/matches/fans_screen.dart';
import 'package:cricket_club/screens/matches/scorecard_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_camera_db.dart';
import 'fans_screen_test.dart' show fanMatch, pageFans;
import 'live_fans_test.dart' show serverFans;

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
    t.view.devicePixelRatio = 2.625;
    await t.pumpWidget(ChangeNotifierProvider.value(value: s, child: const CricketApp()));
    await t.pumpAndSettle();
    return s;
  }

  NavigatorState nav(WidgetTester t) => t.state<NavigatorState>(find.byType(Navigator).first);

  /// The demo's live match with three fans' comments between its last balls.
  MatchRecord withFans(AppState s) {
    final m = s.data.matches.firstWhere((x) => x.id == 'match_live');
    final n = m.innings.length - 1;
    final last = m.inningsAt(n).log.length - 1;
    m.fanNotes
      ..clear()
      ..addAll([
        FanNote(id: 'f1', name: 'Ahsan R.', text: 'What a spell, two wickets in the over!', inn: n, after: last, why: 'pinned'),
        FanNote(
            id: 'f2',
            name: 'Sana K.',
            text: 'Who is the next batter?',
            inn: n,
            after: last - 1,
            why: 'question',
            reply: 'Hamza Zafar is padded up and walking out now.'),
        FanNote(
            id: 'f3', name: 'Bilal M.', text: 'Batting like a pro today', inn: n, after: last - 3, why: 'popular', likes: 12),
      ]);
    return m;
  }

  for (final lang in ['en', 'ur']) {
    testWidgets('commentary with fans $lang', (t) async {
      final s = await open(t, lang: lang, height: 3400);
      final m = withFans(s);
      nav(t).push(MaterialPageRoute(
          builder: (_) => ScorecardScreen(matchId: m.id, initialTab: m.superOvers > 0 ? 3 : 2)));
      await t.pumpAndSettle();
      await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/commentary_fans_$lang.png'));
      if (lang == 'en') {
        await t.tap(find.text('Fans'));
        await t.pumpAndSettle();
        await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/commentary_fans_only.png'));
      }
    });
  }

  Future<CameraLinkController> link(WidgetTester t, Map<String, Object?> fans, Map<String, String> dest) async {
    final db = FakeCameraDb();
    final c = CameraLinkController(db, 'm1', pollEvery: const Duration(hours: 1));
    await t.runAsync(() async {
      await c.create(destinationId: 'd1', title: 'Lions vs Eagles · T20 · Model Town ground');
      db.rows['cam1']!['fans'] = fans;
      db.rows['cam1']!['dest'] = dest;
      await c.refresh();
    });
    return c;
  }

  Future<void> settle(WidgetTester t) async {
    await t.pump();
    await t.pump(const Duration(milliseconds: 600));
  }

  for (final lang in ['en', 'ur']) {
    testWidgets('fans as a Facebook post $lang', (t) async {
      await open(t, lang: lang, height: 3000);
      final c = await link(t, pageFans(), {'kind': 'page', 'name': 'Lions CC page'});
      final m = fanMatch();
      // One comment already in the commentary, one on the video.
      m.fanNotes.add(FanNote(
          id: 'c6', name: 'Ahsan R.', text: 'What a spell from Fawad bhai, 2 wickets in the over!', inn: 0, after: 7, why: 'liked'));
      c.showComment(c.active!.fans!.latest.firstWhere((x) => x.id == 'c7'));
      nav(t).push(MaterialPageRoute(
          builder: (_) => FansScreen(
                controller: c,
                polls: () => [FanPoll('Who wins today?', ['Lions', 'Eagles'])],
                match: m,
                onMatchChanged: () {},
                scoreLine: () => 'LIONS 112/4 · 13 ov · Need 46 off 42',
              )));
      await settle(t);
      await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/fans_post_$lang.png'));
      if (lang == 'en') {
        await t.tap(find.text('Commentary'));
        await settle(t);
        await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/fans_commentary_settings.png'));
      }
      c.hideComment();
      c.dispose();
    });
  }

  testWidgets('fans on a profile live', (t) async {
    await open(t, height: 2340);
    final c = await link(t, serverFans, {'kind': 'profile', 'name': 'Bilal Ahmed'});
    nav(t).push(MaterialPageRoute(
        builder: (_) => FansScreen(
              controller: c,
              polls: () => [FanPoll('Who wins today?', ['Lions', 'Eagles'])],
              match: fanMatch(),
              scoreLine: () => 'LIONS 112/4 · 13 ov',
            )));
    await settle(t);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/fans_profile_locked.png'));
    c.dispose();
  });
}
