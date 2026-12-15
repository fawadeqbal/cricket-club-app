import 'dart:convert';

import 'package:cricket_club/data/app_state.dart';
import 'package:cricket_club/live/camera_link.dart';
import 'package:cricket_club/main.dart';
import 'package:cricket_club/models/models.dart';
import 'package:cricket_club/screens/matches/camera_link_panel.dart' show CameraLinkSheet;
import 'package:cricket_club/screens/matches/scoring_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_camera_db.dart';
import 'teams_test.dart' show check, nav;

const lions = '0b6c1f2e-3d4a-4b5c-8d9e-0f1a2b3c4d5e';
const juniors = '7e1d2c3b-4a59-4687-9a0b-1c2d3e4f5a6b';
const strikers = '2f3e4d5c-6b7a-4988-8a7b-6c5d4e3f2a1b';
const bilal = '5a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d';

final pages = {
  'live.dests': jsonEncode([
    {'id': lions, 'name': 'Lions CC', 'kind': 'page', 'fbPageId': '1047', 'accountId': '1001', 'accountName': 'Bilal Ahmed', 'followers': 2340},
    {'id': juniors, 'name': 'Lions Juniors', 'kind': 'page', 'fbPageId': '1048', 'accountId': '1001', 'accountName': 'Bilal Ahmed'},
    {'id': bilal, 'name': 'Bilal Ahmed', 'kind': 'profile', 'fbPageId': '1001', 'accountId': '1001', 'accountName': 'Bilal Ahmed'},
    {
      'id': strikers,
      'name': 'Model Town Strikers',
      'kind': 'page',
      'fbPageId': '2047',
      'accountId': '2001',
      'accountName': 'Hamza Zafar',
      'liveCheck': {'ok': false, 'reason': 'followers', 'n': 64},
    },
  ]),
};

Future<(AppState, FakeCameraDb)> _boot(WidgetTester t) async {
  SharedPreferences.setMockInitialValues({'demo': true, 'lang': 'en', ...pages});
  final s = AppState();
  await t.runAsync(() => s.init());
  final db = FakeCameraDb()
    ..studio = true
    ..clubLive = {
      'destination_id': lions,
      'extra_destinations': [juniors],
      'auto_start': true,
      'show_strip': true,
      'show_popups': true,
      'end_after_result': true,
      'camera_token': 'LIONS7K2345A',
      'camera': {'device': 'Android phone'},
      'camera_seen_at': DateTime.now().toUtc().toIso8601String(),
    };
  s.repo = db;
  s.club.plan = Plan.pro;
  t.view.physicalSize = const Size(1080, 2340);
  t.view.devicePixelRatio = 2.75;
  addTearDown(t.view.reset);
  await t.pumpWidget(ChangeNotifierProvider.value(value: s, child: const CricketApp()));
  await t.pumpAndSettle();
  return (s, db);
}

Future<void> _tap(WidgetTester t, Finder f) async {
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.tap(f);
  await t.pumpAndSettle();
}

void main() {
  testWidgets('go live during a match: the same card, three places, the post, then each place and Retry', (t) async {
    final (_, db) = await _boot(t);
    nav(t).push(MaterialPageRoute(builder: (_) => const ScoringScreen(matchId: 'match_live')));
    await t.pumpAndSettle();

    await t.tap(find.byIcon(Icons.more_vert));
    await t.pumpAndSettle();
    await t.tap(find.text('Go live'));
    await t.pumpAndSettle();
    expect(find.text('Starts now'), findsOneWidget);
    expect(find.text('Go live now'), findsOneWidget);
    check(t, 'go live sheet');

    // The club's last picks, then the profile too: three at most, and a
    // page short of followers can't be ticked.
    await _tap(t, find.byKey(const ValueKey('live_places_row')));
    expect(find.text('Where should it go live?'), findsOneWidget);
    expect(find.text('Needs 100 followers, has 64'), findsOneWidget);
    check(t, 'places');
    await _tap(t, find.byKey(const ValueKey('place_$bilal')));
    expect(find.text('Done · 3'), findsOneWidget);
    await _tap(t, find.byKey(const ValueKey('place_$strikers')));
    expect(find.text('Done · 3'), findsOneWidget, reason: 'it can\'t go live, so it can\'t be picked');
    await _tap(t, find.text('Done · 3'));

    // The post: a new title, the scorecard link stays.
    await _tap(t, find.byKey(const ValueKey('live_post_row')));
    expect(find.text('Facebook post'), findsOneWidget);
    check(t, 'post');
    await t.enterText(find.byKey(const ValueKey('post_title')), 'Lions vs Eagles · Final · LIVE');
    await _tap(t, find.text('Save'));
    expect(find.text('Lions vs Eagles · Final · LIVE'), findsOneWidget);

    await t.tap(find.byKey(const ValueKey('go_live_now')));
    for (var i = 0; i < 5; i++) {
      await t.pump(const Duration(milliseconds: 300));
    }
    final row = db.rows.values.single;
    expect(row['destination_id'], lions);
    expect(row['extra_destinations'], [juniors, bilal]);
    expect(row['title'], 'Lions vs Eagles · Final · LIVE');
    expect(row['on_air_at'], isNotNull, reason: 'Go live now');
    expect(row['auto'], isFalse);
    expect(row['secure'], isTrue, reason: 'another phone films, by a one-time link');
    expect((row['post'] as Map)['text'], contains('Live scorecard: '));
    expect((row['post'] as Map)['comment'], startsWith('Live scorecard: '));
    expect(db.clubLive!['extra_destinations'], [juniors, bilal], reason: 'kept for the next match');
    expect(find.text('Go live now'), findsNothing, reason: 'the sheet closed');
    // Then the link to send to the phone that films.
    expect(find.byType(CameraLinkSheet), findsOneWidget);
    nav(t).pop();
    for (var i = 0; i < 4; i++) {
      await t.pump(const Duration(milliseconds: 200));
    }

    // The studio sends to two places; Facebook refused the profile.
    final now = DateTime.now().toUtc().toIso8601String();
    row
      ..['state'] = 'live'
      ..['camera_seen_at'] = now
      ..['live_since'] = now
      ..['relay'] = {'state': 'sending'}
      ..['studio'] = {
        'output': 'sending',
        'background': 'camera',
        'at': now,
        'targets': {lions: 'sending', juniors: 'sending', bilal: 'failed'},
      }
      ..['lives'] = {
        lions: {'state': 'made', 'viewers': 120},
        juniors: {'state': 'made', 'viewers': 30},
        bilal: {'state': 'failed', 'error': 'Facebook said no (#200)'},
      };
    await t.pump(const Duration(seconds: 4)); // the next read
    await t.pump();
    expect(find.text('Public · 120 watching'), findsOneWidget);
    expect(find.text('Facebook said no (#200)'), findsOneWidget);

    await t.tap(find.text('Manage'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    // The club website and the three Facebook places.
    expect(find.textContaining(' of 4 on'), findsOneWidget);
    expect(find.text('Club website'), findsWidgets);
    check(t, 'manage');
    final retry = find.byKey(const ValueKey('places_retry'));
    await t.ensureVisible(retry);
    await t.pump();
    await t.tap(retry);
    await t.pump();
    expect(db.retries, 1);
    expect(find.text('End all'), findsOneWidget);

    await t.pumpWidget(const SizedBox());
  });

  testWidgets('a page Facebook refused can be checked again', (t) async {
    final (_, db) = await _boot(t);
    db.clubLive!['extra_destinations'] = [strikers];
    db.liveChecks[strikers] = {'ok': false, 'reason': 'followers', 'n': 64};
    nav(t).push(MaterialPageRoute(builder: (_) => const ScoringScreen(matchId: 'match_live')));
    await t.pumpAndSettle();
    await t.tap(find.byIcon(Icons.more_vert));
    await t.pumpAndSettle();
    await t.tap(find.text('Go live'));
    await t.pumpAndSettle();
    // Picked last time, but it can't go live: it will be skipped.
    expect(find.textContaining('Model Town Strikers can\'t go live.'), findsOneWidget);
    await _tap(t, find.byKey(const ValueKey('live_places_row')));
    await _tap(t, find.text('Check again'));
    expect(find.text('Still no. Needs 100 followers, has 64.'), findsOneWidget);
    await _tap(t, find.text('Done · 2'));
    await t.pumpWidget(const SizedBox());
  });

  test('a link made before several places still lists its one place', () {
    final l = CameraLink.fromRow({
      'id': 'c',
      'token': 'ABCDEFGHJK',
      'destination_id': lions,
      'created_at': DateTime.now().toUtc().toIso8601String(),
    });
    expect(l.placeIds, [lions]);
    expect(l.places.single.state, PlaceState.waiting);
  });
}
