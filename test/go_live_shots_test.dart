// The one Go live flow, every state: the Live on Facebook card on a new
// match, a tournament's Start match and a running match; its pickers; each
// place while live; the videos after the match; the tip before Facebook.
// Run: flutter test test/go_live_shots_test.dart --update-goldens
@Tags(['screenshots'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:cricket_club/config/features.dart';
import 'package:cricket_club/data/app_state.dart';
import 'package:cricket_club/live/live_plan.dart';
import 'package:cricket_club/main.dart';
import 'package:cricket_club/models/models.dart';
import 'package:cricket_club/screens/matches/awards_screens.dart';
import 'package:cricket_club/screens/matches/live_setup_card.dart';
import 'package:cricket_club/screens/matches/scoring_screen.dart';
import 'package:cricket_club/screens/more/facebook_live_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_camera_db.dart';

Future<void> _font(String family, String path) async {
  final l = FontLoader(family)..addFont(Future.value(ByteData.sublistView(File(path).readAsBytesSync())));
  await l.load();
}

const lions = '0b6c1f2e-3d4a-4b5c-8d9e-0f1a2b3c4d5e';
const juniors = '7e1d2c3b-4a59-4687-9a0b-1c2d3e4f5a6b';
const strikers = '2f3e4d5c-6b7a-4988-8a7b-6c5d4e3f2a1b';
const bilal = '5a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d';
const hamza = '9c8b7a6d-5e4f-4321-8765-0fedcba98765';

/// Two Facebook accounts: Bilal's profile and two club pages, and Hamza's
/// profile and the page he runs. One page is short of followers, Hamza's
/// account is too new, and Facebook keeps Bilal's profile at Friends.
Map<String, Object> pages({bool capped = true}) => {
      'live.dests': jsonEncode([
        {'id': lions, 'name': 'Lions CC', 'kind': 'page', 'fbPageId': '1047', 'accountId': '1001', 'accountName': 'Bilal Ahmed', 'followers': 2340},
        {'id': juniors, 'name': 'Lions Juniors', 'kind': 'page', 'fbPageId': '1048', 'accountId': '1001', 'accountName': 'Bilal Ahmed', 'followers': 410},
        {'id': bilal, 'name': 'Bilal Ahmed', 'kind': 'profile', 'fbPageId': '1001', 'accountId': '1001', 'accountName': 'Bilal Ahmed', 'cap': ?(capped ? 'friends' : null)},
        {
          'id': strikers,
          'name': 'Model Town Strikers',
          'kind': 'page',
          'fbPageId': '2047',
          'accountId': '2001',
          'accountName': 'Hamza Zafar',
          'followers': 64,
          'liveCheck': {'ok': false, 'reason': 'followers', 'n': 64},
        },
        {
          'id': hamza,
          'name': 'Hamza Zafar',
          'kind': 'profile',
          'fbPageId': '2001',
          'accountId': '2001',
          'accountName': 'Hamza Zafar',
          'liveCheck': {'ok': false, 'reason': 'age'},
        },
      ]),
    };

Map<String, dynamic> clubRow({bool open = true, List<String> places = const [lions, juniors]}) => {
      'destination_id': places.firstOrNull,
      'website_only': places.isEmpty,
      'extra_destinations': places.skip(1).toList(),
      'auto_start': true,
      'show_strip': true,
      'show_popups': true,
      'end_after_result': true,
      'camera_token': 'LIONS7K2345A',
      'camera': {'device': 'Android phone', 'battery': {'level': 64}},
      if (open) 'camera_seen_at': DateTime.now().toUtc().subtract(const Duration(seconds: 2)).toIso8601String(),
    };

const info = LivePostInfo(
  teamA: 'Lions',
  teamB: 'Eagles Gulberg',
  format: 'T20',
  ground: 'Model Town ground',
  toss: 'Toss: Lions chose to bat.',
  xiA: ['Waqar Ali', 'Bilal Ahmed', 'Usman Tariq'],
  xiB: ['Hamza Zafar', 'Ali Raza'],
  link: 'https://fawadeqbal.github.io/cricket-club-app/m/8KQ2',
);

/// The last step of a new match (or a tournament's Start match): the card
/// above Start scoring.
Widget startStep({String title = 'New match', String tournament = ''}) {
  final plan = LivePlan();
  return Scaffold(
    appBar: AppBar(title: Text(title)),
    body: ListView(padding: const EdgeInsets.all(16), children: [
      if (tournament.isNotEmpty)
        Card(
          margin: EdgeInsets.zero,
          child: ListTile(title: const Text('Lions vs Eagles Gulberg'), subtitle: Text(tournament)),
        )
      else
        const Text('Openers can be picked later, when scoring starts.', style: TextStyle(color: Color(0xFF53625C))),
      LiveSetupCard(
        plan: plan,
        info: tournament.isEmpty
            ? info
            : const LivePostInfo(
                teamA: 'Lions',
                teamB: 'Eagles Gulberg',
                format: 'T20',
                tournament: 'Summer Cup 2026',
                toss: 'Toss: Lions chose to bat.',
                link: 'https://fawadeqbal.github.io/cricket-club-app/m/8KQ2',
              ),
      ),
      Padding(
        padding: const EdgeInsets.only(top: 24, bottom: 16),
        child: FilledButton(onPressed: () {}, child: const Text('Start scoring')),
      ),
    ]),
  );
}

void main() {
  setUpAll(() async {
    await _font('Inter', 'assets/fonts/Inter.ttf');
    await _font('SpaceGrotesk', 'assets/fonts/SpaceGrotesk.ttf');
    await _font('NotoNastaliqUrdu', 'assets/fonts/NotoNastaliqUrdu.ttf');
    final sdk = Platform.environment['FLUTTER_ROOT'] ?? '/opt/sdk/flutter';
    await _font('MaterialIcons', '$sdk/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  });

  Future<void> shot(WidgetTester t, String name, Widget Function() screen,
      {Map<String, dynamic>? club,
      Map<String, Object> prefs = const {},
      bool pro = true,
      String lang = 'en',
      FakeCameraDb? db,
      bool spin = false,
      Future<void> Function(WidgetTester t)? then}) async {
    SharedPreferences.setMockInitialValues({'demo': true, 'lang': lang, ...prefs});
    final s = AppState();
    await t.runAsync(() => s.init());
    // The club's studio is on, as it is for a real club: the website live.
    s.repo = (db ?? (FakeCameraDb()..studio = true))..clubLive = club;
    if (pro) {
      s.club.plan = Plan.pro;
    } else {
      // The Free plan, with the trial used up.
      s.club
        ..plan = Plan.free
        ..trialEndsAt = null;
    }
    t.view.physicalSize = const Size(1080, 2340);
    t.view.devicePixelRatio = 2.75;
    Future<void> settle() async {
      if (!spin) {
        await t.pumpAndSettle();
        return;
      }
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 250));
      }
    }

    await t.pumpWidget(ChangeNotifierProvider.value(value: s, child: const CricketApp()));
    await t.pumpAndSettle();
    t.state<NavigatorState>(find.byType(Navigator).first).push(MaterialPageRoute(builder: (_) => screen()));
    await settle();
    if (then != null) {
      await then(t);
      await settle();
    }
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/$name.png'));
    await t.pumpWidget(const SizedBox());
  }

  Future<void> tapKey(WidgetTester t, String key) async {
    final f = find.byKey(ValueKey(key));
    await t.ensureVisible(f);
    await t.pumpAndSettle();
    await t.tap(f);
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
  }

  // 1, 2: the same card on a new match and on a tournament's Start match.
  testWidgets('go_live_new_match', (t) => shot(t, 'go_live_new_match', startStep, club: clubRow(), prefs: pages()));
  testWidgets('go_live_tournament', (t) => shot(t, 'go_live_tournament',
      () => startStep(title: 'Start match', tournament: 'Summer Cup 2026 · Group A · Match 4'),
      club: clubRow(), prefs: pages()));
  // The club website alone: no Facebook place picked.
  testWidgets('go_live_website_only', (t) => shot(t, 'go_live_website_only', startStep,
      club: clubRow(places: []), prefs: pages()));
  testWidgets('go_live_website_places', (t) => shot(t, 'go_live_website_places', startStep,
      club: clubRow(places: []), prefs: pages(), then: (t) => tapKey(t, 'live_places_row')));
  // The scorer unticks the club website for this live: Facebook only.
  testWidgets('go_live_website_off', (t) => shot(t, 'go_live_website_off', startStep,
      club: clubRow(places: [lions]), prefs: pages(), then: (t) async {
        await tapKey(t, 'live_places_row');
        await tapKey(t, 'place_website');
      }));
  // 8: not set up yet, and the Free plan.
  testWidgets('go_live_not_set_up', (t) => shot(t, 'go_live_not_set_up', startStep, club: clubRow()));
  testWidgets('go_live_free', (t) => shot(t, 'go_live_free', startStep, club: clubRow(), prefs: pages(), pro: false));
  // 9: warnings before Start: a place that will be skipped, a profile
  // Facebook keeps at Friends, a club camera that isn't open.
  testWidgets('go_live_warnings', (t) => shot(t, 'go_live_warnings', startStep,
      club: clubRow(open: false, places: [lions, strikers, bilal]), prefs: pages()));
  // 4-7: the pickers.
  testWidgets('go_live_places', (t) => shot(t, 'go_live_places', startStep,
      club: clubRow(places: [lions, juniors]), prefs: pages(), then: (t) => tapKey(t, 'live_places_row')));
  testWidgets('go_live_audience', (t) => shot(t, 'go_live_audience', startStep,
      club: clubRow(places: [lions, bilal]), prefs: pages(), then: (t) => tapKey(t, 'live_audience_row')));
  testWidgets('go_live_post', (t) => shot(t, 'go_live_post', startStep,
      club: clubRow(), prefs: pages(), then: (t) => tapKey(t, 'live_post_row')));
  testWidgets('go_live_post_preview', (t) => shot(t, 'go_live_post_preview', startStep,
      club: clubRow(), prefs: pages(), then: (t) async {
    await tapKey(t, 'live_post_row');
    await t.pumpAndSettle();
    final preview = find.text('Preview');
    await t.ensureVisible(preview);
    await t.pumpAndSettle();
    await t.tap(preview);
  }));
  // Who films? is hidden for now (Features.phoneCamera): these show it
  // turned back on.
  testWidgets('go_live_camera', (t) async {
    Features.phoneCamera = true;
    addTearDown(() => Features.phoneCamera = false);
    await shot(t, 'go_live_camera', startStep,
        club: clubRow(), prefs: pages(), then: (t) => tapKey(t, 'live_camera_row'));
  });
  // With the club's relay studio: No camera, the score screen only.
  testWidgets('go_live_camera_score', (t) async {
    Features.phoneCamera = true;
    addTearDown(() => Features.phoneCamera = false);
    await shot(t, 'go_live_camera_score', startStep,
        club: clubRow(), prefs: pages(), db: FakeCameraDb()..studio = true, then: (t) async {
      await tapKey(t, 'live_camera_row');
      await t.pumpAndSettle();
      await tapKey(t, 'cam_score');
    });
  });
  testWidgets('go_live_urdu', (t) => shot(t, 'go_live_urdu', startStep,
      lang: 'ur', club: clubRow(open: false, places: [lions, strikers, bilal]), prefs: pages()));

  // 3: a match already running: the match menu, then the same card in a
  // sheet with Go live now.
  testWidgets('go_live_running', (t) => shot(t, 'go_live_running', () => const ScoringScreen(matchId: 'match_live'),
      club: clubRow(), prefs: pages(), db: FakeCameraDb()..studio = true, then: (t) async {
    await t.tap(find.byIcon(Icons.more_vert));
    await t.pumpAndSettle();
    await t.tap(find.text('Go live'));
  }));

  // 10, 11: each place while live.
  String ago(Duration d) => DateTime.now().toUtc().subtract(d).toIso8601String();
  FakeCameraDb live(Map<String, dynamic> targets, Map<String, dynamic> lives, {bool camera = true}) {
    final db = FakeCameraDb()..studio = true;
    db.rows['cam1'] = {
      'id': 'cam1',
      'token': '7KQ4M2ABXY',
      'match_id': 'match_live',
      'destination_id': lions,
      'extra_destinations': [juniors, bilal],
      'created_at': ago(const Duration(minutes: 3)),
      'stop_requested': false,
      'overlay_seq': 3,
      'auto': true,
      'state': camera ? 'live' : 'waiting',
      if (camera) 'camera_seen_at': ago(const Duration(seconds: 1)),
      if (camera) 'live_since': ago(const Duration(minutes: 1, seconds: 12)),
      'camera': {'device': 'Android phone', 'height': 720, 'kbps': 2400, 'fps': 30, 'battery': {'level': 64}},
      'relay': {'state': 'sending'},
      'studio': {'output': 'sending', 'background': 'camera', 'at': ago(const Duration(seconds: 2)), 'targets': targets},
      'lives': lives,
      'fans': {'viewers': 186, 'all_viewers': 214, 'peak': 302, 'reactions': 486, 'comments': 48},
    };
    return db;
  }

  testWidgets('go_live_starting', (t) => shot(t, 'go_live_starting', () => const ScoringScreen(matchId: 'match_live'),
      club: clubRow(), prefs: pages(capped: false), spin: true,
      db: live({lions: 'sending', juniors: 'starting'}, {
        lions: {'state': 'made', 'since': ago(const Duration(minutes: 1))},
        juniors: {'state': 'waiting'},
      })));
  testWidgets('go_live_places_live', (t) => shot(t, 'go_live_places_live', () => const ScoringScreen(matchId: 'match_live'),
      club: clubRow(), prefs: pages(), db: live({lions: 'sending', juniors: 'sending', bilal: 'failed'}, {
        lions: {'state': 'made', 'viewers': 186, 'url': 'https://www.facebook.com/lionscc/videos/1/'},
        juniors: {'state': 'made', 'viewers': 28, 'url': 'https://www.facebook.com/lionsjuniors/videos/2/'},
        bilal: {'state': 'failed', 'reason': 'expired', 'error': 'Session expired'},
      }), then: (t) async {
    await t.tap(find.text('Manage'));
  }));

  // 12: after the match, each place's video.
  testWidgets('go_live_videos', (t) {
    final db = FakeCameraDb();
    String at(int mins) => DateTime.now().toUtc().subtract(Duration(minutes: mins)).toIso8601String();
    db.rows['cam9'] = {
      'id': 'cam9',
      'match_id': 'match_done',
      'destination_id': lions,
      'extra_destinations': [juniors, bilal],
      'created_at': at(140),
      'live_since': at(115),
      'ended_at': at(3),
      'lives': {
        lions: {'url': 'https://www.facebook.com/lionscc/videos/1/', 'since': at(115), 'ended': at(3), 'peak': 302, 'reactions': 486},
        juniors: {'url': 'https://www.facebook.com/lionsjuniors/videos/2/', 'since': at(115), 'ended': at(3), 'peak': 41},
        bilal: {'url': 'https://www.facebook.com/bilal/videos/3/', 'since': at(103), 'ended': at(3)},
      },
    };
    return shot(t, 'go_live_videos', () => const MatchResultScreen(matchId: 'match_done'),
        club: clubRow(), prefs: pages(), db: db);
  });

  // 13: once, before Facebook Login.
  testWidgets('go_live_public_tip', (t) {
    FacebookLiveScreen.login = (url, {fresh = false}) async => 'com.cricketclubmanager.app://facebook?error=cancelled';
    return shot(t, 'go_live_public_tip', () => const FacebookLiveScreen(),
        then: (t) => t.tap(find.text('Continue with Facebook')));
  });
}
