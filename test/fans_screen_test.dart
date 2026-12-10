import 'dart:io';

import 'package:cricket_club/live/camera_link.dart';
import 'package:cricket_club/live/fans.dart';
import 'package:cricket_club/screens/matches/fans_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_camera_db.dart';
import 'live_fans_test.dart' show serverFans;
import 'teams_test.dart' show boot, check, nav;

Future<void> _font(String family, String path) async {
  final l = FontLoader(family)..addFont(Future.value(ByteData.sublistView(File(path).readAsBytesSync())));
  await l.load();
}

void main() {
  setUpAll(() async {
    await _font('Inter', 'assets/fonts/Inter.ttf');
    await _font('SpaceGrotesk', 'assets/fonts/SpaceGrotesk.ttf');
    await _font('NotoNastaliqUrdu', 'assets/fonts/NotoNastaliqUrdu.ttf');
  });

  testWidgets('the fans screen renders in English and Urdu, and puts a comment on the video', (t) async {
    for (final (lang, width) in [('en', 1080.0), ('ur', 990.0)]) {
      await boot(t, lang: lang, width: width);
      final db = FakeCameraDb();
      final c = CameraLinkController(db, 'm1', pollEvery: const Duration(hours: 1));
      await t.runAsync(() async {
        await c.create(destinationId: 'd1', title: 'Lions vs Eagles');
        db.rows['cam1']!['fans'] = serverFans;
        await c.refresh();
      });
      c.startPoll(FanPoll('Who wins today?', ['Lions', 'Eagles']));
      final presets = [FanPoll('Who wins today?', ['Lions', 'Eagles'])];

      nav(t).push(MaterialPageRoute(builder: (_) => FansScreen(controller: c, polls: () => presets)));
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      check(t, '$lang fans');
      expect(find.text('37'), findsOneWidget);
      expect(find.text('52'), findsOneWidget);
      expect(find.text('67%'), findsOneWidget);

      // Show the first comment on the video.
      final show = find.byType(OutlinedButton).first;
      await t.ensureVisible(show);
      await t.pump();
      await t.tap(show);
      await t.pump();
      expect(c.shout?.text, '2 Eagles all the way');
      check(t, '$lang fans showing');

      // Like it on Facebook from the menu, then comment as the club.
      if (lang == 'en') {
        final more = find.byType(PopupMenuButton<String>).first;
        await t.ensureVisible(more);
        await t.tap(more);
        await t.pumpAndSettle();
        await t.runAsync(() async {
          await t.tap(find.text('Like').last);
          await t.pump();
          await Future<void>.delayed(const Duration(milliseconds: 50));
        });
        await t.pump();
        expect(db.fanActs, ['like']);
        expect(c.active!.fans!.latest.first.liked, isTrue);

        await t.enterText(find.byType(TextField).first, 'Thanks for watching!');
        await t.runAsync(() async {
          await t.tap(find.text('Post'));
          await t.pump();
          await Future<void>.delayed(const Duration(milliseconds: 50));
        });
        await t.pump();
        expect(db.fanActs, ['like', 'post']);
        expect(c.active!.fans!.latest.first.mine, isTrue);
        await t.pump(const Duration(seconds: 3)); // the toast goes
      }

      // End the poll: the presets come back.
      c.endPoll();
      await t.pump();
      check(t, '$lang fans poll closed');

      nav(t).pop();
      await t.pump(const Duration(seconds: 1));
      c.dispose();
    }
  });

  testWidgets('a profile live keeps the counts and hides comments and polls', (t) async {
    for (final (lang, width) in [('en', 1080.0), ('ur', 990.0)]) {
      await boot(t, lang: lang, width: width);
      final db = FakeCameraDb();
      final c = CameraLinkController(db, 'm1', pollEvery: const Duration(hours: 1));
      await t.runAsync(() async {
        await c.create(destinationId: 'd1', title: 'Lions vs Eagles');
        db.rows['cam1']!['fans'] = serverFans;
        db.rows['cam1']!['dest'] = {'kind': 'profile'};
        await c.refresh();
      });
      expect(c.active!.onProfile, isTrue);

      nav(t).push(MaterialPageRoute(
          builder: (_) => FansScreen(controller: c, polls: () => [FanPoll('Who wins today?', ['Lions', 'Eagles'])])));
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      check(t, '$lang fans on a profile');
      // Viewers and reactions still come through.
      expect(find.text('37'), findsOneWidget);
      expect(find.text('52'), findsOneWidget);
      // No comments, no comment menu, no comment box, no polls.
      expect(find.byType(PopupMenuButton<String>), findsNothing);
      expect(find.byType(TextField), findsNothing);
      expect(find.byType(OutlinedButton), findsNothing);
      expect(find.text(lang == 'en' ? 'Fan poll' : 'فین پول'), findsNothing);
      if (lang == 'en') {
        expect(find.text('Comments and polls need a Page'), findsOneWidget);
        expect(find.text('2 Eagles all the way'), findsNothing);
      }

      nav(t).pop();
      await t.pump(const Duration(seconds: 1));
      c.dispose();
    }
  });

  test('a link knows a profile from a Page, and an unknown kind shows everything', () {
    CameraLink row(Object? dest) => CameraLink.fromRow({
          'id': 'x', 'token': 'T', 'match_id': 'm', 'created_at': '2026-12-10T04:00:00Z', //
          'dest': ?dest,
        });
    expect(row({'kind': 'profile'}).onProfile, isTrue);
    expect(row({'kind': 'page'}).onProfile, isFalse);
    expect(row(null).onProfile, isFalse);
    // A later read without the kind keeps what it knew.
    final l = row({'kind': 'profile'})..update({'state': 'live'});
    expect(l.onProfile, isTrue);
  });
}
