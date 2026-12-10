import 'package:cricket_club/live/fan_commentary.dart';
import 'package:cricket_club/live/fans.dart';
import 'package:cricket_club/models/models.dart';
import 'package:cricket_club/scoring/engine.dart';
import 'package:flutter_test/flutter_test.dart';

final t0 = DateTime.utc(2026, 12, 10, 10);

/// A match with [balls] dot balls, one every 30 seconds from [t0].
MatchRecord _match(int balls) => MatchRecord(
      id: 'm1',
      teamA: 'Lions',
      teamB: 'Eagles',
      startsAt: t0,
      status: MatchStatus.live,
      battingFirst: 'A',
      innings: [
        [
          const NewBatter('imran'),
          const NewBatter('bilal', striker: false),
          const NewBowler('fawad'),
          for (var i = 0; i < balls; i++) const Ball().stamped(t0.add(Duration(seconds: 30 * i))),
        ],
      ],
    );

FanComment _c(String id, String text,
        {int at = 0, bool liked = false, bool hidden = false, bool mine = false, String? parent, int likes = 0,
        String name = 'Ahsan Raza'}) =>
    FanComment(id, name, text, t0.add(Duration(seconds: at)), liked, hidden, mine, parent, likes);

void main() {
  group('names', () {
    test('first name and initial', () {
      expect(fanShortName('Ahsan Raza Khan'), 'Ahsan K.');
      expect(fanShortName('Ahsan Raza'), 'Ahsan R.');
      expect(fanShortName('Ahsan'), 'Ahsan');
      expect(fanShortName('  '), '');
      expect(fanShortName('احسن رضا'), 'احسن ر.');
      expect(fanInitials('Ahsan R.'), 'AR');
      expect(fanInitials('Fawad'), 'FA');
    });
  });

  group('what counts', () {
    test('questions', () {
      expect(FanFilter.isQuestion('Who is the next batter?'), isTrue);
      expect(FanFilter.isQuestion('Kaun aa raha hai ab'), isTrue);
      expect(FanFilter.isQuestion('How many overs left'), isTrue);
      expect(FanFilter.isQuestion('اگلا بیٹر کون ہے؟'), isTrue);
      expect(FanFilter.isQuestion('What a shot!'), isFalse);
      expect(FanFilter.isQuestion('kya baat hai'), isFalse);
      expect(FanFilter.isQuestion('How good was that!'), isFalse);
    });

    test('bad words in English, Roman Urdu and Urdu', () {
      for (final bad in [
        'fuuuuck this umpire',
        'f*ck',
        'what sh1t batting',
        'bhen chod',
        'Teri maa ki',
        'chutiya captain',
        'harami bowler',
        'یہ بولر حرامی ہے',
        'BC kya kar raha hai',
      ]) {
        expect(FanFilter.isAbusive(bad), isTrue, reason: bad);
      }
      for (final ok in [
        'What a night for the Lions!',
        'Sussex style batting',
        'ganda shot tha',
        'chod do yaar, next ball',
        'kya kamaal ki batting',
        'زبردست شاٹ',
        'Lions are bossing it',
        'Shabash Imran bhai',
      ]) {
        expect(FanFilter.isAbusive(ok), isFalse, reason: ok);
      }
    });

    test('links, phone numbers and spam', () {
      expect(FanFilter.isSpam('Join my channel for free giveaways www.example.com'), isTrue);
      expect(FanFilter.isSpam('call 0300 1234567 for tickets'), isTrue);
      expect(FanFilter.isSpam('Follow my page for more'), isTrue);
      expect(FanFilter.isSpam('free stuff at bit.ly/xyz'), isTrue);
      expect(FanFilter.isSpam('Great over by Fawad'), isFalse);
      expect(FanFilter.isSpam('Need 46 off 42'), isFalse);
    });

    test('very short, emoji only and poll votes', () {
      expect(FanFilter.isTooShort('gg'), isTrue);
      expect(FanFilter.isTooShort('🔥🔥'), isTrue);
      expect(FanFilter.isTooShort('nice'), isTrue);
      expect(FanFilter.isTooShort('Shabash'), isFalse);
      expect(FanFilter.isTooShort('Score?'), isFalse);
      expect(FanFilter.isPollVote('1'), isTrue);
      expect(FanFilter.isPollVote('2 Lions'), isTrue);
      expect(FanFilter.isPollVote('2 wickets in the over!'), isFalse);
    });

    test('reasons', () {
      expect(FanCommentary.reason(_c('1', 'Who is the next batter?')), 'question');
      expect(FanCommentary.reason(_c('2', 'Imran is batting like a pro', liked: true)), 'liked');
      expect(FanCommentary.reason(_c('3', 'Imran is batting like a pro'), replied: true), 'replied');
      expect(FanCommentary.reason(_c('4', 'Imran is batting like a pro', likes: 3)), 'popular');
      expect(FanCommentary.reason(_c('5', 'Imran is batting like a pro', likes: 2)), isNull);
      expect(FanCommentary.reason(_c('6', 'Who is this chutiya?')), isNull);
      expect(FanCommentary.reason(_c('7', 'Who is the next batter?', hidden: true)), isNull);
      expect(FanCommentary.reason(_c('8', 'Who is the next batter?', mine: true)), isNull);
      expect(FanCommentary.reason(_c('9', 'Who is the next batter?', parent: '1')), isNull);
    });
  });

  group('picking', () {
    final s = FanSettings();

    test('after the ball it came in on, with the club reply under it', () {
      final m = _match(6); // balls at 0, 30, 60 ... 150 s
      final latest = [
        _c('r1', 'Hamza is padded up', at: 80, mine: true, parent: 'q1', name: 'Lions CC'),
        _c('q1', 'Who is the next batter?', at: 70),
        _c('p1', 'Imran is batting like a pro today', at: 40, likes: 5, name: 'Bilal Mahmood'),
        _c('x1', 'nice', at: 45, liked: true),
      ];
      expect(FanCommentary.update(m, latest, s), isTrue);
      final byId = {for (final n in m.fanNotes) n.id: n};
      expect(byId.keys, unorderedEquals(['q1', 'p1']));
      expect(byId['q1']!.after, 2); // after the ball at 60 s
      expect(byId['q1']!.why, 'question');
      expect(byId['q1']!.reply, 'Hamza is padded up');
      expect(byId['q1']!.name, 'Ahsan R.');
      expect(byId['p1']!.after, 1);
      expect(byId['p1']!.why, 'popular');
      expect(byId['p1']!.name, 'Bilal M.');
      // Nothing new: no change.
      expect(FanCommentary.update(m, latest, s), isFalse);
    });

    test('one between two balls, three an over, repeats out', () {
      final m = _match(6);
      final latest = [
        _c('a', 'Who bowls the next over?', at: 5),
        _c('b', 'Who is keeping today?', at: 10), // same gap as a
        _c('c', 'Kaun jeetay ga aaj?', at: 35),
        _c('d', 'Who is the umpire?', at: 65),
        _c('e', 'Kitne overs ka match hai?', at: 95), // fourth in the over
        _c('f', 'Who bowls the next over?', at: 125), // the same words again
      ].reversed.toList();
      FanCommentary.update(m, latest, s);
      expect([for (final n in m.fanNotes) n.id], ['a', 'c', 'd']);
    });

    test('pinned ones always go in; taken out ones stay out', () {
      final m = _match(3);
      final plain = _c('z', 'Lovely day for cricket', at: 50);
      FanCommentary.update(m, [plain], s);
      expect(m.fanNotes, isEmpty);
      FanCommentary.pin(m, plain, shortNames: false);
      expect(m.fanNotes.single.why, 'pinned');
      expect(m.fanNotes.single.name, 'Ahsan Raza');
      expect(m.fanNotes.single.after, 1);
      expect(FanCommentary.showing(m, 'z'), isTrue);
      expect(FanCommentary.unpin(m, 'z'), isTrue);
      expect(FanCommentary.showing(m, 'z'), isFalse);
      // Liked by the club later: still out, the scorer took it out.
      FanCommentary.update(m, [_c('z', 'Lovely day for cricket', at: 50, liked: true)], s);
      expect(FanCommentary.showing(m, 'z'), isFalse);
    });

    test('hidden later comes out; likes keep counting', () {
      final m = _match(3);
      FanCommentary.update(m, [_c('q', 'Who is the next batter?', at: 20)], s);
      expect(FanCommentary.showing(m, 'q'), isTrue);
      FanCommentary.update(m, [_c('q', 'Who is the next batter?', at: 20, likes: 7)], s);
      expect(m.fanNotes.single.likes, 7);
      FanCommentary.update(m, [_c('q', 'Who is the next batter?', at: 20, hidden: true)], s);
      expect(FanCommentary.showing(m, 'q'), isFalse);
    });

    test('only pinned, or off: the phone picks nothing', () {
      for (final mode in ['pinned', 'off']) {
        final m = _match(3);
        FanCommentary.update(m, [_c('q', 'Who is the next batter?', at: 20)], FanSettings(commentary: mode));
        expect(m.fanNotes, isEmpty, reason: mode);
      }
    });

    test('before the first ball, and balls scored before balls kept a time', () {
      final m = _match(2);
      FanCommentary.update(m, [_c('early', 'Who won the toss?', at: -600)], s);
      expect(m.fanNotes.single.after, -1);
      final old = MatchRecord(id: 'm2', teamA: 'A', teamB: 'B', startsAt: t0, innings: [
        [const NewBatter('x'), const NewBatter('y', striker: false), const NewBowler('z'), const Ball(), const Ball()],
      ]);
      FanCommentary.update(old, [_c('q', 'Who is the next batter?', at: 20)], s);
      expect(old.fanNotes.single.after, 1);
    });
  });

  test('saved with the match', () {
    final m = _match(2);
    FanCommentary.update(m, [_c('q', 'Who is the next batter?', at: 40, likes: 4)], FanSettings());
    m.fanNotes.single.reply = 'Hamza';
    final back = MatchRecord.fromJson(m.toJson());
    final n = back.fanNotes.single;
    expect((n.id, n.name, n.text, n.inn, n.after, n.why, n.likes, n.reply, n.out),
        ('q', 'Ahsan R.', 'Who is the next batter?', 0, 1, 'question', 4, 'Hamza', false));
    expect(n.at, t0.add(const Duration(seconds: 40)));
    final b = back.innings[0].whereType<Ball>().last;
    expect(b.time, t0.add(const Duration(seconds: 30)));
    expect(_match(0).toJson()['fan_notes'], isNull);
  });
}
