// Renders key screens with the real fonts to PNG files in test/shots/.
// Run: flutter test test/screenshot_test.dart --update-goldens
@Tags(['screenshots'])
library;

import 'dart:io';

import 'package:cricket_club/data/app_state.dart';
import 'package:cricket_club/main.dart';
import 'package:cricket_club/public/share_sheet.dart';
import 'package:cricket_club/screens/matches/awards_screens.dart';
import 'package:cricket_club/screens/matches/new_match_screen.dart';
import 'package:cricket_club/screens/more/facebook_live_screen.dart';
import 'package:cricket_club/screens/matches/scorecard_screen.dart';
import 'package:cricket_club/screens/matches/scoring_screen.dart';
import 'package:cricket_club/screens/matches/go_live_screen.dart';
import 'package:cricket_club/live/overlay.dart';
import 'package:cricket_club/models/models.dart';
import 'package:cricket_club/live/live_stream.dart';
import 'package:cricket_club/screens/money/sponsors_screen.dart';
import 'package:cricket_club/screens/money/statement_screen.dart';
import 'package:cricket_club/screens/players/player_screens.dart';
import 'package:cricket_club/screens/teams/teams_screens.dart';
import 'package:cricket_club/screens/tournaments/tournament_report_screen.dart';
import 'package:cricket_club/screens/tournaments/tournament_screen.dart';
import 'package:cricket_club/screens/tournaments/tournaments_screen.dart';
import 'package:cricket_club/widgets/picture_sheet.dart';
import 'package:cricket_club/services/pictures.dart';
import 'package:cricket_club/services/weather.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_camera_db.dart';
import 'fake_weather.dart';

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
    WeatherStore.fetcher = (place) async => fakeWeather(DateTime.now(), place: place);
  });
  setUp(WeatherStore.instance.reset);

  Future<void> shot(WidgetTester t, String name,
      {String lang = 'en', Widget? push, int tab = -1, bool landscape = false, bool realPhone = false,
      Map<String, Object> prefs = const {},
      Future<void> Function(WidgetTester t, AppState s)? then}) async {
    SharedPreferences.setMockInitialValues({'demo': true, 'lang': lang, ...prefs});
    final s = AppState();
    await t.runAsync(() => s.init());
    t.view.physicalSize = landscape ? const Size(2340, 1080) : const Size(1080, 2340);
    t.view.devicePixelRatio = 2.75;
    if (realPhone) {
      // A 2400 × 1080 phone held sideways, as a scorer sent it: the status
      // bar stays on top and the camera hole takes a strip on the left.
      addTearDown(t.view.reset);
      t.view.physicalSize = const Size(2400, 1080);
      t.view.devicePixelRatio = 2.625;
      t.view.padding = const FakeViewPadding(top: 105, left: 87);
      t.view.viewPadding = const FakeViewPadding(top: 105, left: 87);
    }
    await t.pumpWidget(ChangeNotifierProvider.value(value: s, child: const CricketApp()));
    await t.pumpAndSettle();
    if (tab >= 0) {
      await t.tap(find.byType(NavigationDestination).at(tab));
      await t.pumpAndSettle();
    }
    if (push != null) {
      t.state<NavigatorState>(find.byType(Navigator).first).push(MaterialPageRoute(builder: (_) => push));
      await t.pumpAndSettle();
    }
    if (then != null) {
      await then(t, s);
      await t.pumpAndSettle();
    }
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/$name.png'));
  }

  testWidgets('home', (t) => shot(t, 'home'));
  testWidgets('share_link', (t) => shot(t, 'share_link',
      push: const ScoringScreen(matchId: 'match_live'),
      then: (t, s) async {
        showMatchShare(t.element(find.byType(ScoringScreen)), s.data.matches.firstWhere((m) => m.id == 'match_live'));
      }));
  testWidgets('share_link_urdu', (t) => shot(t, 'share_link_urdu',
      lang: 'ur',
      push: const ScoringScreen(matchId: 'match_live'),
      then: (t, s) async {
        showMatchShare(t.element(find.byType(ScoringScreen)), s.data.matches.firstWhere((m) => m.id == 'match_live'));
      }));
  testWidgets('home_urdu', (t) => shot(t, 'home_urdu', lang: 'ur'));
  testWidgets('money', (t) => shot(t, 'money', tab: 1));
  testWidgets('matches', (t) => shot(t, 'matches', tab: 2));
  testWidgets('more', (t) => shot(t, 'more', tab: 4));
  testWidgets('scoring', (t) => shot(t, 'scoring', push: const ScoringScreen(matchId: 'match_live')));
  testWidgets('scoring_landscape', (t) =>
      shot(t, 'scoring_landscape', landscape: true, push: const ScoringScreen(matchId: 'match_live')));
  // Live: the camera picture must stay clear of every card.
  Future<void> streaming(WidgetTester t, String name,
      {bool landscape = false, bool lowered = false, bool onAir = false, bool realPhone = false}) async {
    t.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('cricket_club/live'), (_) async => null);
    final live = LiveStream.instance
      ..textureId = 1
      ..matchId = 'match_live'
      ..state = lowered || onAir ? LiveState.live : LiveState.reconnecting
      ..retryReason = lowered || onAir ? null : 'Connection refused'
      ..retryAttempt = lowered || onAir ? 0 : 2;
    if (lowered) {
      live
        ..liveSince = DateTime.now()
        ..bitrate = 900000
        ..qHeight = 480
        ..qTopHeight = 720
        ..qTarget = 900000
        ..qMax = 1200000;
    }
    if (onAir) {
      live
        ..liveSince = DateTime.now()
        ..bitrate = 4000000
        ..qHeight = 1080
        ..qTopHeight = 1080
        ..qTarget = 4000000
        ..qMax = 4000000;
    }
    try {
      await shot(t, name,
          landscape: landscape, realPhone: realPhone, push: const ScoringScreen(matchId: 'match_live'));
    } finally {
      live
        ..textureId = null
        ..matchId = null
        ..state = LiveState.off
        ..retryReason = null
        ..retryAttempt = 0
        ..liveSince = null
        ..bitrate = 0
        ..qHeight = 0
        ..qTopHeight = 0
        ..qTarget = 0
        ..qMax = 0;
    }
  }

  testWidgets('scoring_live', (t) => streaming(t, 'scoring_live'));
  testWidgets('scoring_landscape_live', (t) => streaming(t, 'scoring_landscape_live', landscape: true));
  testWidgets('scoring_live_auto_quality', (t) => streaming(t, 'scoring_live_auto_quality', landscape: true, lowered: true));
  // Sideways and live on a real phone: the keypad keeps thumb-sized keys.
  testWidgets('scoring_landscape_live_phone',
      (t) => streaming(t, 'scoring_landscape_live_phone', landscape: true, onAir: true, realPhone: true));
  testWidgets('go_live', (t) => shot(t, 'go_live', push: const GoLiveScreen(matchId: 'match_live', innings: 1)));
  const savedDests = {
    'live.dests': '[{"id":"a","name":"Lions CC","kind":"page","fbPageId":"111","accountId":"9","accountName":"Bilal Ahmed"},'
        '{"id":"p","name":"Bilal Ahmed","kind":"profile","fbPageId":"9","accountId":"9","accountName":"Bilal Ahmed"},'
        '{"id":"b","name":"Model Town Cricket","kind":"page","fbPageId":"222","accountId":"8","accountName":"Hamza Zafar"}]',
    'live.destId': 'a',
  };
  testWidgets('go_live_saved', (t) => shot(t, 'go_live_saved',
      prefs: savedDests, push: const GoLiveScreen(matchId: 'match_live', innings: 1)));
  // Camera link: this phone only scores; another phone or laptop films
  // through the web page. [row] is the link as the database has it.
  Future<void> camera(WidgetTester t, String name,
      {Map<String, dynamic>? row, bool landscape = false, Map<String, Object> prefs = const {},
      Size? size, double dpr = 2.75, double textScale = 1,
      Future<void> Function(WidgetTester t)? then}) async {
    SharedPreferences.setMockInitialValues({'demo': true, 'lang': 'en', ...prefs});
    final s = AppState();
    await t.runAsync(() => s.init());
    final db = FakeCameraDb();
    String ago(Duration d) => DateTime.now().toUtc().subtract(d).toIso8601String();
    if (row != null) {
      db.rows['cam1'] = {
        'id': 'cam1',
        'token': '7KQ4M2ABXY',
        'match_id': 'match_live',
        'created_at': ago(const Duration(minutes: 2)),
        'stop_requested': false,
        'overlay_seq': 3,
        for (final e in row.entries) e.key: e.value is Duration ? ago(e.value as Duration) : e.value,
      };
    }
    s.repo = db;
    t.view.physicalSize = size ?? (landscape ? const Size(2340, 1080) : const Size(1080, 2340));
    t.view.devicePixelRatio = dpr;
    t.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await t.pumpWidget(ChangeNotifierProvider.value(value: s, child: const CricketApp()));
    await t.pumpAndSettle();
    t.state<NavigatorState>(find.byType(Navigator).first)
        .push(MaterialPageRoute(builder: (_) => const ScoringScreen(matchId: 'match_live')));
    await t.pumpAndSettle();
    if (then != null) {
      await then(t);
      await t.pumpAndSettle();
    }
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/$name.png'));
    // Leave the screen so its timers stop.
    await t.pumpWidget(const SizedBox());
  }

  const camLive = {
    'state': 'live',
    'camera_seen_at': Duration(seconds: 1),
    'live_since': Duration(minutes: 42, seconds: 18),
    'camera': {
      'device': 'Android phone',
      'camera': 'Back camera',
      'height': 720,
      'kbps': 2400,
      'fps': 30,
      'mic': true,
      'battery': {'level': 78, 'charging': false},
    },
    'relay': {'state': 'sending'},
  };
  testWidgets('scoring_camera_waiting', (t) => camera(t, 'scoring_camera_waiting', row: {'state': 'waiting'}));
  testWidgets('scoring_camera_live', (t) => camera(t, 'scoring_camera_live', row: camLive));
  testWidgets('scoring_camera_landscape_live',
      (t) => camera(t, 'scoring_camera_landscape_live', row: camLive, landscape: true));
  testWidgets('scoring_camera_reconnecting', (t) => camera(t, 'scoring_camera_reconnecting', row: {
        'state': 'reconnecting',
        'camera_seen_at': const Duration(seconds: 3),
        'live_since': const Duration(minutes: 12),
        'camera': {'device': 'Android phone', 'attempt': 2},
      }));
  // The scorer sizes to the screen (scorerScale) and caps a large system
  // font: a 411 × 914 phone with its font at 115%, a small 360 × 640 phone
  // and an 800 × 1280 tablet.
  const reconnecting = {
    'state': 'reconnecting',
    'camera_seen_at': Duration(seconds: 3),
    'live_since': Duration(minutes: 12),
    'camera': {'device': 'Android phone', 'attempt': 1},
  };
  testWidgets('scoring_size_phone_big_font', (t) => camera(t, 'scoring_size_phone_big_font',
      row: reconnecting, size: const Size(1080, 2400), dpr: 2.625, textScale: 1.15));
  for (final (name, row) in [
    ('waiting', <String, dynamic>{'state': 'waiting'}),
    ('live', camLive),
    ('lost', <String, dynamic>{
      'state': 'reconnecting',
      'camera_seen_at': const Duration(minutes: 2),
      'live_since': const Duration(minutes: 12),
      'camera': {'device': 'Android phone', 'attempt': 6},
    }),
  ]) {
    testWidgets('scoring_size_camera_$name', (t) => camera(t, 'scoring_size_camera_$name',
        row: row, size: const Size(1080, 2400), dpr: 2.625, textScale: 1.15));
  }
  testWidgets('scoring_size_small', (t) => camera(t, 'scoring_size_small',
      row: reconnecting, size: const Size(720, 1280), dpr: 2));
  testWidgets('scoring_size_tablet', (t) => camera(t, 'scoring_size_tablet',
      row: camLive, size: const Size(1600, 2560), dpr: 2));
  // The menu offers Go live on Facebook (the same card as Start match; see
  // go_live_shots_test.dart).
  testWidgets('scoring_menu', (t) => camera(t, 'scoring_menu', then: (t) async {
        await t.tap(find.byIcon(Icons.more_vert));
      }));
  // Every ⋮ menu: the same design, with icons, on/off for settings, red
  // for risky options, and feedback after a choice.
  testWidgets('menu_scoring_live', (t) => camera(t, 'menu_scoring_live', row: camLive, then: (t) async {
        await t.tap(find.byIcon(Icons.more_vert));
      }));
  testWidgets('menu_scoring_shots_on', (t) => camera(t, 'menu_scoring_shots_on', then: (t) async {
        await t.tap(find.byIcon(Icons.more_vert));
        await t.pumpAndSettle();
        await t.tap(find.text('Record where shots go'));
        await t.pumpAndSettle();
        await t.tap(find.byIcon(Icons.more_vert));
      }));
  testWidgets('menu_scoring_end_confirm', (t) => camera(t, 'menu_scoring_end_confirm', then: (t) async {
        await t.tap(find.byIcon(Icons.more_vert));
        await t.pumpAndSettle();
        await t.tap(find.text('End innings'));
      }));
  testWidgets('menu_player', (t) => shot(t, 'menu_player', push: const PlayerProfileScreen(playerId: 'a_m1'),
      then: (t, s) async => t.tap(find.byIcon(Icons.more_vert))));
  testWidgets('scoring_camera_battery_low', (t) => camera(t, 'scoring_camera_battery_low', row: {
        ...camLive,
        'camera': {'device': 'Android phone', 'height': 720, 'kbps': 2400, 'fps': 30, 'mic': true,
          'battery': {'level': 14, 'charging': false}},
      }));
  testWidgets('camera_link_send', (t) => camera(t, 'camera_link_send',
      row: {'state': 'waiting'}, then: (t) => t.tap(find.text('Send again'))));
  testWidgets('camera_manage', (t) => camera(t, 'camera_manage',
      row: camLive, then: (t) => t.tap(find.text('Manage'))));
  // Pairing QR on its own: a big code in the middle, sized to its content.
  testWidgets('camera_pair_qr', (t) => camera(t, 'camera_pair_qr',
      row: {...camLive, 'secure': true}, then: (t) async {
        await t.tap(find.text('Manage'));
        await t.pumpAndSettle();
        await t.ensureVisible(find.text('Pairing QR'));
        await t.pumpAndSettle();
        await t.tap(find.text('Pairing QR'));
      }));
  // A camera last heard from half an hour ago: every reading still shows,
  // with how long ago it came in ("31m ago").
  testWidgets('camera_manage_stale', (t) => camera(t, 'camera_manage_stale',
      row: {
        'state': 'live',
        'camera_seen_at': const Duration(minutes: 31),
        'live_since': const Duration(minutes: 40),
        'camera': {'device': 'iPhone', 'mic': false},
        'relay': {'state': 'waiting'},
      },
      then: (t) => t.tap(find.text('Manage'))));
  // The fans on Facebook: counts, what shows on the video, comments, a poll.
  testWidgets('camera_fans', (t) => camera(t, 'camera_fans',
      row: {
        ...camLive,
        'fans': {
          'viewers': 1248,
          'peak': 1402,
          'reactions': 1158,
          'comments': 214,
          'latest': [
            {'id': '3', 'name': 'Ahsan Raza', 'text': 'What a shot! Bilal is on fire'},
            {'id': '2', 'name': 'Sana Tariq', 'text': '180 on the cards today'},
            {'id': '1', 'name': '', 'text': 'Watching from Dubai. Go Lions!'},
          ],
          'poll': {'counts': [264, 148], 'votes': 412},
        },
        'poll': {
          'question': 'Who wins today?',
          'hint': 'Comment 1 for Lions or 2 for Eagles Gulberg',
          'options': ['Lions', 'Eagles Gulberg'],
          'since': 1,
        },
      },
      then: (t) async {
        await t.tap(find.byIcon(Icons.more_vert));
        await t.pumpAndSettle();
        await t.tap(find.text('Fans on the stream'));
      }));

  // Facebook live, set up once in More, then on by itself for every match.
  // Two Facebook accounts: Bilal's profile and the club page, and a page
  // Hamza manages.
  const clubPages = {
    'live.dests': '[{"id":"0b6c1f2e-3d4a-4b5c-8d9e-0f1a2b3c4d5e","name":"Lions CC","kind":"page","key":"","fbPageId":"104729388812345","accountId":"100012345678901","accountName":"Bilal Ahmed"},'
        '{"id":"5a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d","name":"Bilal Ahmed","kind":"profile","key":"","fbPageId":"100012345678901","accountId":"100012345678901","accountName":"Bilal Ahmed","audience":"friends"},'
        '{"id":"7e1d2c3b-4a59-4687-9a0b-1c2d3e4f5a6b","name":"Lions CC Juniors","kind":"page","key":"","fbPageId":"104729388899999","accountId":"100098765432109","accountName":"Hamza Zafar"}]',
  };
  Map<String, dynamic> clubRow({bool open = true, String dest = '0b6c1f2e-3d4a-4b5c-8d9e-0f1a2b3c4d5e'}) => {
        'destination_id': dest,
        'auto_start': true,
        'show_strip': true,
        'show_popups': true,
        'end_after_result': true,
        'camera_token': 'LIONS7K2345A',
        'camera': {'device': 'Android phone', 'battery': {'level': 64}},
        if (open) 'camera_seen_at': DateTime.now().toUtc().subtract(const Duration(seconds: 2)).toIso8601String(),
      };
  Future<void> fb(WidgetTester t, String name, Widget screen,
      {Map<String, dynamic>? club,
      Map<String, Object> prefs = const {},
      bool pro = false,
      Future<void> Function(WidgetTester t)? then}) async {
    SharedPreferences.setMockInitialValues({'demo': true, 'lang': 'en', ...prefs});
    final s = AppState();
    await t.runAsync(() => s.init());
    // The club's studio is on, as for a real club: the website live.
    s.repo = FakeCameraDb()
      ..clubLive = club
      ..studio = true;
    if (pro) s.club.plan = Plan.pro;
    t.view.physicalSize = const Size(1080, 2340);
    t.view.devicePixelRatio = 2.75;
    await t.pumpWidget(ChangeNotifierProvider.value(value: s, child: const CricketApp()));
    await t.pumpAndSettle();
    t.state<NavigatorState>(find.byType(Navigator).first).push(MaterialPageRoute(builder: (_) => screen));
    await t.pumpAndSettle();
    if (then != null) {
      await then(t);
      await t.pumpAndSettle();
    }
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/$name.png'));
    await t.pumpWidget(const SizedBox());
  }

  testWidgets('fb_live_intro', (t) => fb(t, 'fb_live_intro', const FacebookLiveScreen()));
  testWidgets('fb_live_settings',
      (t) => fb(t, 'fb_live_settings', const FacebookLiveScreen(), club: clubRow(), prefs: clubPages));
  testWidgets('fb_live_page_sheet', (t) => fb(t, 'fb_live_page_sheet', const FacebookLiveScreen(),
      club: clubRow(), prefs: clubPages, then: (t) => t.tap(find.text('Lions CC'))));
  testWidgets('fb_live_profile_sheet', (t) => fb(t, 'fb_live_profile_sheet', const FacebookLiveScreen(),
      club: clubRow(), prefs: clubPages, then: (t) => t.tap(find.text('Bilal Ahmed').last)));
  testWidgets('fb_live_audience', (t) => fb(t, 'fb_live_audience', const FacebookLiveScreen(),
      club: clubRow(), prefs: clubPages, then: (t) async {
    await t.tap(find.text('Bilal Ahmed').last);
    await t.pumpAndSettle();
    await t.tap(find.text('Who can watch'));
  }));
  // Back from Facebook Login: tick what to use.
  testWidgets('fb_live_choose', (t) async {
    FacebookLiveScreen.login = (url, {fresh = false}) async => 'com.cricketclubmanager.app://facebook?choice=c1';
    await fb(t, 'fb_live_choose', const FacebookLiveScreen(), pro: true, prefs: const {'fb_public_tip_seen': true},
        then: (t) async {
      await t.tap(find.text('Continue with Facebook'));
      await t.pumpAndSettle();
    });
  });
  testWidgets('fb_live_account_menu', (t) => fb(t, 'fb_live_account_menu', const FacebookLiveScreen(),
      club: clubRow(), prefs: clubPages, then: (t) => t.tap(find.byIcon(Icons.more_vert).first)));
  testWidgets('stream_overlay', (t) async {
    SharedPreferences.setMockInitialValues({'demo': true});
    final s = AppState();
    await t.runAsync(() => s.init());
    final m = s.data.matches.firstWhere((m) => m.id == 'match_live');
    final n = m.innings.length - 1;
    final d = OverlayData.fromMatch(m, n, club: s.club.name);
    final inn = m.inningsAt(n);
    final four = d.withPopup(const OverlayPopup(PopupKind.four, 'Waqar Ali', 'Now 61 (40) · 6th four of the innings'));
    t.view.physicalSize = const Size(1280, 720 * 2 + 8);
    t.view.devicePixelRatio = 1;
    Widget frame(OverlayData d) => SizedBox(
          width: 1280,
          height: 720,
          child: Stack(fit: StackFit.expand, children: [
            const DecoratedBox(
                decoration: BoxDecoration(
                    gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Color(0xFFA9CCE2), Color(0xFF33433E), Color(0xFF4F8E3B), Color(0xFF5A9B45)],
                        stops: [0, .3, .4, 1]))),
            CustomPaint(painter: OverlayPainter(d)),
          ]),
        );
    expect(inn.score, greaterThanOrEqualTo(0));
    await t.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: Column(children: [frame(d), const SizedBox(height: 8), frame(four)])));
    await expectLater(find.byType(Column).first, matchesGoldenFile('shots/stream_overlay.png'));
  });
  testWidgets('scorecard', (t) => shot(t, 'scorecard', push: const ScorecardScreen(matchId: 'match_live')));
  testWidgets('statement', (t) => shot(t, 'statement', push: const StatementScreen()));
  testWidgets('points', (t) => shot(t, 'tournament', push: const TournamentScreen(tournamentId: 'tour1')));
  testWidgets('tournament_create', (t) => shot(t, 'tournament_create',
      push: const CreateTournamentScreen(),
      then: (t, s) async {
        // Step 1 names it and picks the format; step 2 takes the teams.
        await t.enterText(find.byType(TextField).first, 'Lahore Winter Cup');
        await t.pumpAndSettle();
        await t.tap(find.text('Next: teams'));
        await t.pumpAndSettle();
        await t.enterText(find.byType(TextField).first, 'Lions\nEagles\nFalcons\nTigers\nHawks\nSharks\nKings\nStars\n');
        await t.pumpAndSettle();
        await t.drag(find.byType(ListView).first, const Offset(0, -260));
      }));
  testWidgets('tournament_knockouts', (t) => shot(t, 'tournament_knockouts',
      push: const TournamentScreen(tournamentId: 'tour1'),
      then: (t, s) async {
        await t.drag(find.byType(ListView).first, const Offset(0, -3000));
      }));
  testWidgets('tournament_report', (t) => shot(t, 'tournament_report', push: const TournamentReportScreen(tournamentId: 'tour1')));
  testWidgets('tournament_report_batting', (t) => shot(t, 'tournament_report_batting',
      push: const TournamentReportScreen(tournamentId: 'tour1'),
      then: (t, s) async {
        await t.tap(find.text('BATTING'));
      }));
  testWidgets('tournament_report_urdu', (t) => shot(t, 'tournament_report_urdu', lang: 'ur', push: const TournamentReportScreen(tournamentId: 'tour1')));
  testWidgets('teams', (t) => shot(t, 'teams', push: const TeamsScreen()));
  testWidgets('squad', (t) => shot(t, 'squad', push: const TeamSquadScreen(teamId: 'team_lions')));
  // Pictures, as the shared Avatar shows them: a sponsor's and the club's
  // logo, the team's logo and two players' photos (member m1 and m3).
  Future<void> withPictures(WidgetTester t, AppState s) async {
    final logo = MemoryImage(File('test/fixtures/sample_logo.png').readAsBytesSync());
    final photo = MemoryImage(File('test/fixtures/sample_photo.jpg').readAsBytesSync());
    final pics = {
      PicRef.sponsor('Malik Sports'): logo,
      PicRef.club(s.club.id): logo,
      const PicRef.team('team_lions'): logo,
      const PicRef.person('m1'): photo,
      const PicRef.person('m3'): photo,
    };
    for (final e in pics.entries) {
      Pictures.instance.debugSet(e.key, e.value);
    }
    addTearDown(() {
      for (final k in pics.keys) {
        Pictures.instance.debugSet(k, null);
      }
    });
    final ctx = t.element(find.byType(Scaffold).last);
    await t.runAsync(() => Future.wait([precacheImage(logo, ctx), precacheImage(photo, ctx)]));
    await t.pump();
  }

  testWidgets('sponsors', (t) => shot(t, 'sponsors', push: const SponsorsScreen(), then: withPictures));
  testWidgets('squad_photos',
      (t) => shot(t, 'squad_photos', push: const TeamSquadScreen(teamId: 'team_lions'), then: withPictures));
  testWidgets('player_photo', (t) => shot(t, 'player_photo',
      push: const PlayerProfileScreen(playerId: 'a_m1'), then: withPictures));
  testWidgets('picture_sheet', (t) => shot(t, 'picture_sheet', push: const SponsorsScreen(), then: (t, s) async {
        await withPictures(t, s);
        await t.tap(find.byType(EditableAvatar).first);
      }));
  testWidgets('player', (t) => shot(t, 'player', push: const PlayerProfileScreen(playerId: 'a_m1')));
  testWidgets('leaderboards', (t) => shot(t, 'leaderboards', push: const LeaderboardsScreen()));
  testWidgets('new_match', (t) => shot(t, 'new_match', push: const NewMatchScreen(teamB: 'Eagles Gulberg')));
  testWidgets('player_of_match', (t) => shot(t, 'player_of_match', push: const PlayerOfMatchScreen(matchId: 'match_done')));
  testWidgets('result', (t) => shot(t, 'result', push: const MatchResultScreen(matchId: 'match_done')));
  testWidgets('tournament_awards',
      (t) => shot(t, 'tournament_awards', push: const TournamentAwardsScreen(tournamentId: 'tour1')));
  testWidgets('squad_urdu', (t) => shot(t, 'squad_urdu', lang: 'ur', push: const TeamSquadScreen(teamId: 'team_lions')));
}
