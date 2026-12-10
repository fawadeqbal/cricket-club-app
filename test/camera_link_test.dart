import 'package:cricket_club/data/seed.dart';
import 'package:cricket_club/live/camera_link.dart';
import 'package:cricket_club/live/club_live.dart';
import 'package:cricket_club/live/live_stream.dart';
import 'package:cricket_club/live/overlay.dart';
import 'package:cricket_club/screens/matches/facebook_start_card.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_camera_db.dart';

String ago(int seconds) => DateTime.now().toUtc().subtract(Duration(seconds: seconds)).toIso8601String();

void main() {
  test('status follows what the camera page reports', () {
    final l = CameraLink.fromRow({'id': 'c', 'token': 'ABCDEFGHJK', 'match_id': 'm', 'state': 'waiting'});
    expect(l.status(), CameraStatus.waiting);
    expect(l.url, endsWith('/cam/#ABCDEFGHJK'));
    expect(l.shortCode, 'ABCDE FGHJK');

    l.update({'state': 'live', 'camera_seen_at': ago(2), 'live_since': ago(600)});
    expect(l.status(), CameraStatus.live);

    // Not heard from for a while: reconnecting, then lost.
    l.update({'camera_seen_at': ago(30)});
    expect(l.status(), CameraStatus.reconnecting);
    l.update({'camera_seen_at': ago(120)});
    expect(l.status(), CameraStatus.lost);

    l.update({'state': 'reconnecting', 'camera_seen_at': ago(1), 'camera': {'attempt': 2, 'device': 'iPhone'}});
    expect(l.status(), CameraStatus.reconnecting);
    expect(l.attempt, 2);
    expect(l.device, 'iPhone');

    l.update({'stop_requested': true});
    expect(l.status(), CameraStatus.ended);
  });

  test('the studio: Go live from the app, choose what viewers see', () async {
    final db = FakeCameraDb()..studio = true;
    final c = CameraLinkController(db, 'match1', pollEvery: const Duration(hours: 1));
    await c.init();
    await Future<void>.delayed(Duration.zero);
    expect(c.studioOn, isTrue);
    final l = await c.create(destinationId: 'd1', title: 'Eagles vs Lions');
    expect(l.onAirAt, isNull);
    expect(l.background, 'auto');

    await c.goLive();
    expect(db.rows['cam1']!['on_air_at'], isNotNull);
    expect(l.onAirSince, isNotNull);
    await c.goLive(); // once only
    expect(db.updates.where((u) => u.containsKey('on_air_at')), hasLength(1));

    await c.setBackground('score');
    expect(db.rows['cam1']!['background'], 'score');
    await c.setBackground('nonsense');
    expect(l.background, 'score');

    // Offline: the choice goes back and the scorer is told.
    db.offline = true;
    await expectLater(c.setBackground('camera'), throwsA(isA<StateError>()));
    expect(l.background, 'score');
    db.offline = false;

    // The studio reports what viewers see, at least every 20 s while it holds the stream.
    expect(l.studioLive(), isFalse);
    l.update({'studio': {'background': 'score', 'output': 'sending', 'at': ago(5)}});
    expect(l.studioLive(), isTrue);
    expect(l.studioBackground, 'score');
    expect(l.status(), CameraStatus.waiting); // no camera yet, but on air
    // Cards and the strip go on: the live is on air for viewers.
    expect(c.streamStatus, CameraStatus.live);
    l.update({'studio': {'background': 'score', 'output': 'sending', 'at': ago(90)}});
    expect(l.studioLive(), isFalse);
    expect(c.streamStatus, CameraStatus.waiting);
    l.update({'studio': {'background': 'score', 'output': 'idle', 'at': ago(1)}});
    expect(l.studioLive(), isFalse);
    c.dispose();
  });

  test('one phone directs; another watches, then takes over', () async {
    final db = FakeCameraDb();
    final a = CameraLinkController(db, 'match1', pollEvery: const Duration(hours: 1));
    await a.init();
    a.deviceId = 'phoneA-000000';
    await a.create(destinationId: 'd1', title: 'Eagles vs Lions');
    a.pushOverlay({'score': 4});
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(db.rows['cam1']!['director'], 'phoneA-000000');
    expect(a.directing, isTrue);

    final b = CameraLinkController(db, 'match1', pollEvery: const Duration(hours: 1));
    await b.init();
    b.deviceId = 'phoneB-000000';
    expect(b.viewOnly, isTrue);
    b.pushOverlay({'score': 99}); // kept for Take over, not sent
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(db.rows['cam1']!['overlay'], {'score': 4});

    await b.takeOver();
    expect(db.rows['cam1']!['director'], 'phoneB-000000');
    expect(db.rows['cam1']!['overlay'], {'score': 99});
    expect(b.directing, isTrue);
    await a.refresh();
    expect(a.viewOnly, isTrue);
    a.pushOverlay({'score': 5}); // the old phone's balls no longer go on
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(db.rows['cam1']!['overlay'], {'score': 99});

    // B's phone dies: after a quiet minute A carries on with its next ball.
    db.rows['cam1']!['director_seen_at'] = ago(90);
    await a.refresh();
    expect(a.viewOnly, isFalse);
    a.pushOverlay({'score': 6});
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(db.rows['cam1']!['director'], 'phoneA-000000');
    expect(db.rows['cam1']!['overlay'], {'score': 6});
    a.dispose();
    b.dispose();
  });

  test('a strip that waited offline loses its old pop-up', () async {
    final db = FakeCameraDb();
    final c = CameraLinkController(db, 'match1', pollEvery: const Duration(hours: 1));
    await c.init();
    await c.create(destinationId: 'd1', title: 'Eagles vs Lions');
    c.staleMoment = Duration.zero;
    c.pushOverlay({'score': 10, 'popup': {'kind': 'six'}, 'moment': {'kind': 'bat'}});
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(db.rows['cam1']!['overlay'], {'score': 10});
    c.dispose();
  });

  test('the note for viewers is one short line', () async {
    final db = FakeCameraDb();
    final c = CameraLinkController(db, 'match1', pollEvery: const Duration(hours: 1));
    await c.init();
    await c.create(destinationId: 'd1', title: 'Eagles vs Lions');
    await c.setNote('  Rain delay, back at 4:30  ');
    expect(db.rows['cam1']!['note'], 'Rain delay, back at 4:30');
    await c.setNote('x' * 200);
    expect((db.rows['cam1']!['note'] as String).length, 80);
    c.dispose();
  });

  test('known cameras: a new link is secure; the scorer allows, denies and removes', () async {
    final db = FakeCameraDb();
    final c = CameraLinkController(db, 'match1', pollEvery: const Duration(hours: 1));
    await c.init();
    final l = await c.create(destinationId: 'd1', title: 'Eagles vs Lions');
    expect(db.rows['cam1']!['secure'], isTrue);
    expect(db.rows['cam1']!['approval'], isTrue);
    expect(DateTime.parse(db.rows['cam1']!['join_until'] as String).difference(DateTime.now().toUtc()).inMinutes, inInclusiveRange(29, 30));
    l.secure = true;

    final p = await c.pairing();
    expect(p!.url, contains('/cam/#pair-'));

    final a = db.opens('cam1', 'Android phone · Chrome');
    final b = db.opens('cam1', 'iPhone · Safari');
    await c.refresh();
    expect(c.asking, isNotNull);
    expect(await c.allow(c.devices.firstWhere((d) => d.id == a['id'])), isTrue);
    // Only one camera at a time: the second can't be allowed too.
    expect(await c.allow(c.devices.firstWhere((d) => d.id == b['id'])), isFalse);
    await c.deny(c.devices.firstWhere((d) => d.id == b['id']));
    expect(c.asking, isNull);

    await c.remove(c.devices.firstWhere((d) => d.id == a['id']));
    expect(db.devices[a['id']]!['status'], 'removed');

    await c.setApproval(false);
    expect(db.rows['cam1']!['approval'], isFalse);
    c.dispose();
  });

  test('makes a link, sends the strip after balls, and ends it', () async {
    final db = FakeCameraDb();
    final c = CameraLinkController(db, 'match1', pollEvery: const Duration(hours: 1));
    await c.init();
    expect(c.active, isNull);

    final l = await c.create(destinationId: 'd1', title: 'Eagles vs Lions', overlay: {'score': 1});
    expect(c.active, same(l));
    expect(db.rows['cam1']!['overlay_seq'], 1);
    expect(db.rows['cam1']!['destination_id'], 'd1');

    // Quick taps write once, with the newest strip.
    c.pushOverlay({'score': 4});
    c.pushOverlay({'score': 10});
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(db.rows['cam1']!['overlay'], {'score': 10});
    expect(db.rows['cam1']!['overlay_seq'], 2);

    // Another scorer's phone opening the match finds the same link.
    final other = CameraLinkController(db, 'match1', pollEvery: const Duration(hours: 1));
    await other.init();
    expect(other.active?.token, l.token);
    other.dispose();

    // Never came on air: ending marks it ended straight away.
    await c.end();
    expect(db.rows['cam1']!['stop_requested'], isTrue);
    expect(db.rows['cam1']!['state'], 'ended');
    expect(c.active, isNull);
    c.dispose();
  });

  test('a strip written while offline goes once the internet is back', () async {
    final db = FakeCameraDb();
    final c = CameraLinkController(db, 'match1', pollEvery: const Duration(hours: 1));
    await c.create(destinationId: 'd1', title: 'A vs B');
    db.offline = true;
    c.pushOverlay({'score': 5});
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(db.rows['cam1']!['overlay'], isNull);
    db.offline = false;
    await Future<void>.delayed(const Duration(seconds: 3, milliseconds: 200));
    expect(db.rows['cam1']!['overlay'], {'score': 5});
    c.dispose();
  });

  test('a new link stops the old one', () async {
    final db = FakeCameraDb();
    final c = CameraLinkController(db, 'match1', pollEvery: const Duration(hours: 1));
    await c.create(destinationId: 'd1', title: 'A vs B');
    await c.create(destinationId: 'd2', title: 'A vs B');
    expect(db.rows['cam1']!['stop_requested'], isTrue);
    expect(c.active!.id, 'cam2');
    c.dispose();
  });

  test('the strip goes to the camera page as JSON the page can draw', () {
    final d = OverlayData(
      title: 'Lahore Winter Cup',
      club: 'Lions CC',
      team: 'Eagles',
      teamShort: 'EA',
      score: 152,
      wickets: 7,
      overs: '17.4',
      striker: const OverlayBatter('Waqar Ali', 62, 42),
      thisOver: const ['4', '1wd', 'W'],
      equation: 'Need 35 off 14',
      popup: const OverlayPopup(PopupKind.six, 'Waqar Ali', 'Now 62 (42)'),
    );
    final j = d.toJson();
    expect(j['striker'], {'name': 'Waqar Ali', 'runs': 62, 'balls': 42});
    expect(j['nonStriker'], isNull);
    expect(j['popup'], {'kind': 'six', 'title': 'Waqar Ali', 'sub': 'Now 62 (42)'});
    expect(j['thisOver'], ['4', '1wd', 'W']);
    expect(j['card'], isNull);
    for (final k in ['title', 'club', 'team', 'teamShort', 'score', 'wickets', 'overs', 'bowlerName',
      'bowlerFigures', 'bowlerOvers', 'ballsPerOver', 'equation', 'rates', 'ticker']) {
      expect(j.containsKey(k), isTrue, reason: k);
    }
  });

  test('a camera link reads the filming phone\'s battery, sound and lens', () {
    final l = CameraLink.fromRow({
      'id': 'c', 'token': 'ABCDE12345', 'match_id': 'm', 'created_at': DateTime.now().toIso8601String(),
      'camera': {'device': 'Android phone', 'camera': ' Back camera ', 'fps': 30, 'mic': false,
        'battery': {'level': 14.4, 'charging': false}},
    });
    expect(l.battery, 14);
    expect(l.batteryLow, isTrue);
    expect(l.mic, isFalse);
    expect(l.lens, 'Back camera');
    expect(l.fps, 30);
    l.update({'camera': {'battery': {'level': 14, 'charging': true}}});
    expect(l.charging, isTrue);
    expect(l.batteryLow, isFalse, reason: 'charging is fine');
    l.update({'camera': {'device': 'iPhone'}});
    expect(l.battery, isNull, reason: 'iPhones don\'t tell');
    expect(l.batteryLow, isFalse);
    expect(l.mic, isNull);
  });

  test('the club camera: open while it reports, with device and battery', () {
    final c = ClubLive.fromRow({
      'destination_id': 'd1',
      'auto_start': false,
      'show_popups': false,
      'camera_token': 'LIONS7K2345A',
      'camera': {'device': 'Android phone', 'battery': {'level': 63.6, 'charging': false}},
      'camera_seen_at': ago(4),
    });
    expect(c.autoStart, isFalse);
    expect(c.strip, isTrue);
    expect(c.popups, isFalse);
    expect(c.endAfterResult, isTrue);
    expect(c.cameraUrl, endsWith('/cam/#LIONS7K2345A'));
    expect(c.cameraOpen(), isTrue);
    expect(c.cameraDevice, 'Android phone');
    expect(c.cameraBattery, 64);
    expect(c.cameraOpen(DateTime.now().add(const Duration(seconds: 30))), isFalse);
    expect(c.toRow(), {
      'destination_id': 'd1',
      'auto_start': false,
      'show_strip': true,
      'show_popups': false,
      'end_after_result': true,
    });
  });

  test('a link ends a set time after the result', () async {
    final db = FakeCameraDb();
    final c = CameraLinkController(db, 'match1', pollEvery: const Duration(hours: 1));
    await c.init();
    await c.create(destinationId: 'd1', title: 'Eagles vs Lions');
    await c.endAfter(const Duration(minutes: 1));
    final endAt = DateTime.parse(db.rows['cam1']!['end_at'] as String);
    expect(endAt.difference(DateTime.now().toUtc()).inSeconds, inInclusiveRange(55, 60));
    expect(c.active, isNotNull, reason: 'still on air for the minute');
    final l = CameraLink.fromRow({...db.rows['cam1']!, 'end_at': ago(1)});
    expect(l.status(), CameraStatus.ended);
    c.dispose();
  });

  test('starting a match makes a link the club camera joins by itself', () async {
    final db = FakeCameraDb();
    final m = demoSnapshot().matches.firstWhere((m) => m.id == 'match_live');
    final ch = FbStartChoice()
      ..club = ClubLive.fromRow({'show_popups': false, 'camera_token': 'LIONS7K2345A'})
      ..dest = LiveDestination(id: '0b6c1f2e-3d4a-4b5c-8d9e-0f1a2b3c4d5e', name: 'Lions CC page', key: 'FB-1')
      ..on = true;
    expect(await ch.start(db, m, clubName: 'Lions CC', tournament: 'Winter Cup'), isTrue);
    final row = db.rows['cam1']!;
    expect(row['match_id'], 'match_live');
    expect(row['destination_id'], '0b6c1f2e-3d4a-4b5c-8d9e-0f1a2b3c4d5e');
    expect(row['auto'], isTrue);
    expect(row['show_strip'], isTrue);
    expect(row['show_popups'], isFalse);
    expect(row['title'], '${m.teamA} vs ${m.teamB}');
    expect(row['subtitle'], startsWith('Winter Cup · ${m.format}'));
    expect(row['overlay'], isA<Map>());
    expect(row['overlay_seq'], 1);

    // Switched off: no link. Offline: the match still starts, with a note.
    final off = FbStartChoice()
      ..club = ch.club
      ..dest = ch.dest;
    expect(await off.start(db, m, clubName: 'Lions CC'), isTrue);
    expect(db.rows.length, 1);
    db.offline = true;
    expect(await ch.start(db, m, clubName: 'Lions CC'), isFalse);
  });

  test('a connected page goes live through the server, with no key', () {
    final d = LiveDestination.fromRow({'id': 'a', 'name': 'Lions CC', 'kind': 'page', 'stream_key': '', 'fb_page_id': '1047'});
    expect(d.connected, isTrue);
    expect(d.usable, isTrue);
    expect(d.toRow(),
        {'id': 'a', 'name': 'Lions CC', 'kind': 'page', 'stream_key': '', 'fb_page_id': '1047', 'audience': 'public'});
    // Who can watch is kept for the club and on the phone.
    final f = LiveDestination.fromRow({'id': 'f', 'kind': 'profile', 'stream_key': '', 'fb_page_id': '9', 'audience': 'friends'});
    expect(f.toRow()['audience'], 'friends');
    expect(LiveDestination.fromJson(f.toJson()).audience, 'friends');
    expect(LiveDestination.fromJson(d.toJson()).fbPageId, '1047');

    // A connected profile is the same, with kind 'profile'.
    final pr = LiveDestination.fromRow({'id': 'p', 'name': 'Me', 'kind': 'profile', 'stream_key': '', 'fb_page_id': '1000'});
    expect(pr.connected, isTrue);
    expect(pr.usable, isTrue);
    expect(LiveDestination.fromJson(pr.toJson()).kind, 'profile');

    final k = LiveDestination.fromRow({'id': 'b', 'name': 'Group', 'kind': 'group', 'stream_key': 'FB-1-AB'});
    expect(k.connected, isFalse);
    expect(k.toRow().containsKey('fb_page_id'), isFalse);
    expect(LiveDestination(id: 'c').usable, isFalse);

    // Phone streaming goes to the server's address for a connected page.
    // An old stream key saved on a phone is no longer offered or picked.
    final s = LiveSettings(destinations: [d, k], currentId: 'a')..liveUrl = 'rtmps://live-api-s.facebook.com:443/rtmp/LV1';
    expect(s.url, 'rtmps://live-api-s.facebook.com:443/rtmp/LV1');
    expect(s.connected.map((e) => e.id), ['a']);
    s.currentId = 'b';
    expect(s.current!.id, 'a');
    expect(s.url, 'rtmps://live-api-s.facebook.com:443/rtmp/LV1');
  });
}
