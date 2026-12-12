import 'dart:io';

import 'package:cricket_club/live/camera_link.dart';
import 'package:cricket_club/live/fans.dart';
import 'package:cricket_club/models/models.dart';
import 'package:cricket_club/scoring/engine.dart';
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

String _ago(int seconds) => DateTime.now().toUtc().subtract(Duration(seconds: seconds)).toIso8601String();

/// A page live with a question the club answered, a comment the club liked,
/// one it hid, and its own post.
Map<String, Object> pageFans() => {
      'viewers': 214,
      'peak': 230,
      'reactions': 486,
      'comments': 132,
      'poll': {
        'votes': 3,
        'counts': [2, 1],
      },
      'latest': [
        {'id': 'c9', 'name': 'Lions CC', 'text': 'Hamza Zafar is padded up and walking out now', 'at': _ago(20), 'mine': true, 'parent': 'c7'},
        {'id': 'c8', 'name': 'Zain Haider', 'text': 'Join my channel for free giveaways www.example.com', 'at': _ago(50), 'hidden': true},
        {'id': 'c7', 'name': 'Sana Khan', 'text': 'Who is the next batter?', 'at': _ago(70)},
        {'id': 'c6', 'name': 'Ahsan Raza', 'text': 'What a spell from Fawad bhai, 2 wickets in the over!', 'at': _ago(130), 'liked': true, 'likes': 12},
        {'id': 'c5', 'name': 'Lions CC', 'text': 'Score update: Lions 112/4 after 13 overs.', 'at': _ago(250), 'mine': true},
        {'id': 'c3', 'name': 'Bilal Mahmood', 'text': 'Imran Shah is batting like a pro today', 'at': _ago(300), 'likes': 4},
      ],
    };

/// A match with a few balls scored a while ago.
MatchRecord fanMatch() {
  final t0 = DateTime.now().subtract(const Duration(minutes: 10));
  return MatchRecord(id: 'm1', teamA: 'Lions', teamB: 'Eagles', startsAt: t0, battingFirst: 'A', innings: [
    [
      const NewBatter('imran'),
      const NewBatter('bilal', striker: false),
      const NewBowler('fawad'),
      for (var i = 0; i < 8; i++) const Ball(runs: 1).stamped(t0.add(Duration(seconds: 40 * i))),
    ],
  ]);
}

void main() {
  setUpAll(() async {
    await _font('Inter', 'assets/fonts/Inter.ttf');
    await _font('SpaceGrotesk', 'assets/fonts/SpaceGrotesk.ttf');
    await _font('NotoNastaliqUrdu', 'assets/fonts/NotoNastaliqUrdu.ttf');
  });

  Future<CameraLinkController> link(WidgetTester t, FakeCameraDb db, Map<String, Object?> fans, Map<String, String> dest) async {
    final c = CameraLinkController(db, 'm1', pollEvery: const Duration(hours: 1));
    await t.runAsync(() async {
      await c.create(destinationId: 'd1', title: 'Lions vs Eagles · T20 · Model Town ground');
      db.rows['cam1']!['fans'] = fans;
      db.rows['cam1']!['dest'] = dest;
      await c.refresh();
    });
    return c;
  }

  // A toast slides in, shows four seconds, then slides away: frame by frame.
  Future<void> toastGone(WidgetTester t) async {
    for (var i = 0; i < 8; i++) {
      await t.pump(const Duration(seconds: 1));
    }
  }

  Future<void> tapAndWait(WidgetTester t, Finder f) async {
    await t.ensureVisible(f);
    await t.pump();
    await t.runAsync(() async {
      await t.tap(f);
      await t.pump();
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await t.pump();
  }

  testWidgets('a page live reads like the Facebook post: like, reply, show, commentary, post', (t) async {
    for (final (lang, width) in [('en', 1080.0), ('ur', 990.0)]) {
      await boot(t, lang: lang, width: width);
      final db = FakeCameraDb();
      final c = await link(t, db, pageFans(), {'kind': 'page', 'name': 'Lions CC page'});
      final m = fanMatch();
      var saved = 0;
      nav(t).push(MaterialPageRoute(
          builder: (_) => FansScreen(
                controller: c,
                polls: () => [FanPoll('Who wins today?', ['Lions', 'Eagles'])],
                match: m,
                onMatchChanged: () => saved++,
                scoreLine: () => 'LIONS 112/4 · 13 ov · Need 46 off 42',
              )));
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      check(t, '$lang fans');
      expect(find.text('486'), findsOneWidget);
      expect(find.text('LIONS 112/4 · 13 ov · Need 46 off 42'), findsOneWidget);
      // The club's answer sits under the question; the hidden one waits under Hidden.
      expect(find.text('Hamza Zafar is padded up and walking out now'), findsOneWidget);
      expect(find.text('Join my channel for free giveaways www.example.com'), findsNothing);
      if (lang != 'en') {
        nav(t).pop();
        await t.pump(const Duration(seconds: 1));
        c.dispose();
        continue;
      }
      expect(find.text('Facebook post · Lions CC page'), findsOneWidget);
      expect(find.text('214 watching'), findsOneWidget);
      expect(find.text('132 comments'), findsOneWidget);

      // Show the question on the video.
      await t.tap(find.text('Show').first);
      await t.pump();
      expect(c.shout?.text, 'Who is the next batter?');

      // Like it on Facebook.
      await tapAndWait(t, find.text('Like').first);
      expect(db.fanActs, ['like']);
      expect(c.active!.fans!.latest.firstWhere((x) => x.id == 'c7').liked, isTrue);

      // Put Bilal's comment in the commentary, after the ball it came in on.
      await tapAndWait(t, find.text('Add to commentary').last);
      expect(m.fanNotes.single.id, 'c3');
      expect(m.fanNotes.single.why, 'pinned');
      expect(m.fanNotes.single.name, 'Bilal M.');
      expect(saved, 1);
      await toastGone(t);

      // Answer Ahsan from the box at the bottom.
      await t.tap(find.text('Reply').at(1));
      await t.pump();
      expect(find.text('Replying to Ahsan Raza'), findsOneWidget);
      await t.enterText(find.byType(TextField), 'Thanks Ahsan!');
      await tapAndWait(t, find.byTooltip('Post'));
      expect(db.fanActs, ['like', 'reply']);
      expect(find.text('Replying to Ahsan Raza'), findsNothing);
      await toastGone(t);

      // Edit the club's own comment.
      await t.tap(find.text('Edit').last);
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField).last, 'Score update: Lions 118/4 after 14 overs.');
      await t.runAsync(() async {
        await t.tap(find.text('Save'));
        await t.pump();
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await t.pump();
      await t.pump(const Duration(milliseconds: 500)); // the dialog goes
      expect(db.fanActs.last, 'edit');
      expect(find.text('Score update: Lions 118/4 after 14 overs.'), findsOneWidget);
      await toastGone(t);

      // The filters.
      await t.ensureVisible(find.text('Questions 1'));
      await t.pump();
      await t.tap(find.text('Questions 1'));
      await t.pump();
      expect(find.text('Who is the next batter?'), findsOneWidget);
      expect(find.text('Imran Shah is batting like a pro today'), findsNothing);
      await t.ensureVisible(find.text('Hidden 1'));
      await t.pump();
      await t.tap(find.text('Hidden 1'));
      await t.pump();
      expect(find.text('Join my channel for free giveaways www.example.com'), findsOneWidget);
      await t.ensureVisible(find.text('In commentary 1'));
      await t.pump();
      await t.tap(find.text('In commentary 1'));
      await t.pump();
      expect(find.text('Imran Shah is batting like a pro today'), findsOneWidget);
      await t.tap(find.text('Remove from commentary'));
      await t.pump();
      expect(m.fanNotes.single.out, isTrue);
      expect(saved, 2);
      check(t, 'en fans after the actions');
      await toastGone(t);

      // The poll sheet: the votes.
      c.startPoll(FanPoll('Who wins today?', ['Lions', 'Eagles']));
      await t.pump();
      await t.tap(find.text('Fan poll'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      expect(find.text('67%'), findsOneWidget);
      check(t, 'en poll sheet');
      nav(t).pop();
      await t.pump(const Duration(milliseconds: 500));

      // The commentary sheet: only the ones I pin.
      await t.tap(find.text('Commentary'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      check(t, 'en commentary sheet');
      await t.tap(find.text('Only the ones I pin'));
      await t.pump();
      expect(c.fanSettings.commentary, 'pinned');
      nav(t).pop();
      await t.pump(const Duration(milliseconds: 500));

      nav(t).pop();
      await t.pump(const Duration(seconds: 1));
      c.dispose();
    }
  });

  testWidgets('a profile live is locked, with the reason and Open in Facebook', (t) async {
    for (final (lang, width) in [('en', 1080.0), ('ur', 990.0)]) {
      await boot(t, lang: lang, width: width);
      final db = FakeCameraDb();
      final c = await link(t, db, serverFans, {'kind': 'profile', 'name': 'Bilal Ahmed'});
      expect(c.active!.onProfile, isTrue);

      nav(t).push(MaterialPageRoute(
          builder: (_) => FansScreen(
              controller: c, polls: () => [FanPoll('Who wins today?', ['Lions', 'Eagles'])], match: fanMatch())));
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      check(t, '$lang fans on a profile');
      // No comments, no comment box, no comment actions.
      expect(find.byType(TextField), findsNothing);
      expect(find.byType(PopupMenuButton<String>), findsNothing);
      expect(find.text('2 Eagles all the way'), findsNothing);
      if (lang == 'en') {
        expect(find.text('Facebook keeps profile comments private'), findsOneWidget);
        expect(find.text('Open in Facebook'), findsOneWidget);
        // Poll and commentary are greyed: tapping them opens nothing.
        await t.tap(find.text('Fan poll'));
        await t.pump(const Duration(milliseconds: 300));
        expect(find.text('Who wins today?'), findsNothing);
        expect(await c.liveUrl(), 'https://www.facebook.com/lionscc/videos/987654/');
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
    expect(row({'kind': 'page', 'name': 'Lions CC page'}).destinationName, 'Lions CC page');
    // A later read without the kind keeps what it knew.
    final l = row({'kind': 'profile'})..update({'state': 'live'});
    expect(l.onProfile, isTrue);
  });
}
