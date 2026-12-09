import 'package:cricket_club/live/camera_link.dart';
import 'package:cricket_club/live/fans.dart';
import 'package:cricket_club/models/models.dart';
import 'package:cricket_club/scoring/engine.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_camera_db.dart';

MatchRecord match() => MatchRecord(
      id: 'm1',
      teamA: 'Lions',
      teamB: 'Eagles',
      format: 'T20',
      overs: 20,
      startsAt: DateTime(2026, 12, 13, 14, 30),
      squadA: [for (var i = 0; i < 11; i++) Player('a$i', 'Lion $i')],
      squadB: [for (var i = 0; i < 11; i++) Player('b$i', 'Eagle $i')],
      tossWinner: 'A',
      tossDecision: 'bat',
      battingFirst: 'A',
    );

/// What camera_fans() gives back (from a run against the real function
/// with Facebook's answer stubbed).
const serverFans = {
  'at': '2026-12-09T05:01:46.125749+00:00',
  'top': [
    {'n': 3, 'name': 'Ali Raza'},
    {'n': 1, 'name': 'Sara Khan'},
  ],
  'peak': 37,
  'poll': {
    'votes': 3,
    'counts': [2, 1],
  },
  'latest': [
    {'at': '2026-12-09T05:20:00+00:00', 'id': 'c5', 'name': 'Sara Khan', 'text': '2 Eagles all the way'},
    {'at': '2026-12-09T05:18:00+00:00', 'id': 'c2', 'name': '', 'text': '10 runs this over!'},
    {'at': '2026-12-09T05:17:00+00:00', 'id': 'c1', 'name': '', 'text': '  '},
  ],
  'viewers': 37,
  'comments': 6,
  'reactions': 52,
};

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('reads the fans the server saved', () {
    final f = LiveFans.fromJson(serverFans)!;
    expect(f.viewers, 37);
    expect(f.peak, 37);
    expect(f.reactions, 52);
    expect(f.comments, 6);
    expect(f.hasNumbers, isTrue);
    // Blank comments are dropped; no name reads "A fan".
    expect(f.latest.map((c) => c.text), ['2 Eagles all the way', '10 runs this over!']);
    expect(f.latest[1].who, 'A fan');
    expect(f.latest[0].at, DateTime.utc(2026, 12, 9, 5, 20).toLocal());
    expect(f.top, [('Ali Raza', 3), ('Sara Khan', 1)]);
    expect(f.pollCounts, [2, 1]);
    expect(f.pollVotes, 3);
    expect(pollPercent(2, 3), 67);
    expect(pollPercent(0, 0), 0);

    // Facebook said nothing yet.
    final none = LiveFans.fromJson({'error': '(#4) Application request limit reached'})!;
    expect(none.hasNumbers, isFalse);
    expect(none.error, startsWith('(#4)'));
    expect(LiveFans.fromJson(null), isNull);
  });

  test('a poll tells fans how to vote, and survives the strip', () {
    final p = FanPoll('Who wins today?', ['Lions', 'Eagles'], since: DateTime(2026, 12, 9, 10));
    expect(p.hint, 'Comment 1 for Lions or 2 for Eagles');
    expect(p.open, isTrue);
    final three = FanPoll('Score?', ['under 150', '150 to 170', 'over 170']);
    expect(three.hint, 'Comment 1 for under 150, 2 for 150 to 170, 3 for over 170');

    p.until = DateTime(2026, 12, 9, 10, 30);
    final j = p.toJson();
    expect(j['since'], DateTime(2026, 12, 9, 10).millisecondsSinceEpoch);
    final back = FanPoll.fromJson(j)!;
    expect(back.question, 'Who wins today?');
    expect(back.options, ['Lions', 'Eagles']);
    expect(back.open, isFalse);
    expect(back.until, DateTime(2026, 12, 9, 10, 30));
    expect(FanPoll.fromJson({'question': 'Only one?', 'options': ['x']}), isNull);
  });

  test('polls to start fit the match as it stands', () {
    final m = match();
    expect(FanPoll.presets(m, 0).map((p) => p.question), ['Who wins today?']);

    final i = Innings(m.rulesFor(0));
    m.innings = [i.events];
    i.add(const NewBatter('a0'));
    i.add(const NewBatter('a1', striker: false));
    i.add(const NewBowler('b5'));
    for (var b = 0; b < 12; b++) {
      if (i.needsBowler) i.add(NewBowler(i.lastOverBowler == 'b5' ? 'b6' : 'b5'));
      i.add(Ball(runs: b.isEven ? 4 : 1, boundary: b.isEven));
    }
    i.add(const NewBowler('b5'));
    i.add(const Ball(wicket: Dismissal.bowled));
    final polls = FanPoll.presets(m, 0);
    expect(polls.map((p) => p.question), ['Who wins today?', 'What will Lions score?', 'Player of the match?']);
    // 31 from 2.1 overs: about 14 an over, so 280 or so in 20 overs.
    expect(polls[1].options.length, 3);
    expect(polls[1].options[1], matches(RegExp(r'^\d+ to \d+$')));
    expect(polls[2].options.first, 'Lion 0');
    expect(polls[2].options, contains('Eagle 5'));
  });

  test('the scorer picks what of the fans shows on the video', () async {
    final db = FakeCameraDb();
    final c = CameraLinkController(db, 'm1', pollEvery: const Duration(hours: 1));
    await c.init();
    await c.create(destinationId: 'd1', title: 'Lions vs Eagles');
    var pushes = 0;
    c.onFansChanged = () => pushes++;

    expect(c.fanOverlay, {
      'fans': {'viewers': true, 'reactions': false, 'comments': 'picked'},
    });

    await c.setFans(comments: 'all', viewers: false);
    expect(c.fanOverlay['fans'], {'viewers': false, 'reactions': false, 'comments': 'all'});
    expect(pushes, 1);

    c.showComment(const FanComment('c5', 'Sara Khan', 'Shabash Lions!'));
    expect(c.fanOverlay['shout'], {'name': 'Sara Khan', 'text': 'Shabash Lions!'});
    c.showComment(const FanComment('c6', '', 'Great shot'));
    expect(c.fanOverlay['shout'], {'name': 'A fan', 'text': 'Great shot'});
    c.hideComment();
    expect(c.fanOverlay.containsKey('shout'), isFalse);

    c.startPoll(FanPoll('Who wins today?', ['Lions', 'Eagles']));
    expect((c.fanOverlay['poll'] as Map)['options'], ['Lions', 'Eagles']);
    expect((c.fanOverlay['poll'] as Map).containsKey('until'), isFalse);
    c.endPoll();
    expect((c.fanOverlay['poll'] as Map)['until'], isA<int>());
    expect(pushes, 6);

    // The numbers come back with the link's row.
    db.rows['cam1']!['fans'] = serverFans;
    await c.refresh();
    expect(c.active!.fans!.viewers, 37);

    // The settings stay on this phone for the next match.
    final next = CameraLinkController(db, 'm2', pollEvery: const Duration(hours: 1));
    await next.init();
    expect(next.fanSettings.comments, 'all');
    expect(next.fanSettings.viewers, isFalse);
    c.dispose();
    next.dispose();
  });

  test('a poll still running comes back after the app restarts', () async {
    final db = FakeCameraDb();
    final c = CameraLinkController(db, 'm1', pollEvery: const Duration(hours: 1));
    await c.init();
    await c.create(destinationId: 'd1', title: 'Lions vs Eagles');
    final p = FanPoll('Who wins today?', ['Lions', 'Eagles']);
    db.rows['cam1']!['poll'] = p.toJson(); // overlay->poll, as the app reads it
    c.dispose();

    final again = CameraLinkController(db, 'm1', pollEvery: const Duration(hours: 1));
    await again.init();
    expect(again.poll?.question, 'Who wins today?');
    expect(again.poll?.open, isTrue);
    again.dispose();
  });
}
