import 'package:cricket_club/live/camera_link.dart';
import 'package:cricket_club/live/overlay.dart';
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
}
