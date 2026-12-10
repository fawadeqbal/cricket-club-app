import 'package:cricket_club/models/models.dart';
import 'package:cricket_club/scoring/commentary.dart';
import 'package:cricket_club/scoring/engine.dart';
import 'package:flutter_test/flutter_test.dart';

Innings _innings(List<ScoreEvent> balls) => Innings(
      const InningsRules(overs: 20),
      [const NewBatter('imran'), const NewBatter('bilal', striker: false), const NewBowler('fawad'), ...balls],
    );

CommentaryBuilder _builder({String lang = 'en', bool lefty = false}) => CommentaryBuilder(
      matchId: 'm1',
      lang: lang,
      name: (id) => const {
            'imran': 'Imran Shah',
            'bilal': 'Bilal Ahmed',
            'fawad': 'Fawad Iqbal',
            'nadeem': 'Nadeem Akhtar',
          }[id] ??
          id,
      leftHanded: (id) => lefty && id == 'imran',
      teamName: 'Lions',
    );

void main() {
  group('field positions', () {
    test('right-hander', () {
      expect(fieldSpot(52, runs: 4).zone, Zone.cover);
      expect(spotName(fieldSpot(52, runs: 4), 'en'), 'deep cover');
      expect(spotName(fieldSpot(52, dist: 30, runs: 1), 'en'), 'cover');
      expect(spotName(fieldSpot(300, runs: 6), 'en'), 'deep midwicket');
      expect(spotName(fieldSpot(340, runs: 6), 'en'), 'long-on');
      expect(spotName(fieldSpot(150, runs: 4), 'en'), 'third man');
      expect(spotName(fieldSpot(205, dist: 80, runs: 2), 'en'), 'fine leg');
      expect(spotName(fieldSpot(115, dist: 82, runs: 2), 'en'), 'deep backward point');
      expect(fieldSpot(0, runs: 4).zone, Zone.straight);
    });

    test('a left-hander is the mirror image', () {
      // Right of the picture is the leg side for a left-hander.
      expect(fieldSpot(52, runs: 4, leftHanded: true).zone, Zone.midwicket);
      expect(fieldSpot(300, runs: 4, leftHanded: true).zone, Zone.cover);
      expect(fieldSpot(150, runs: 4, leftHanded: true).zone, Zone.fineLeg);
    });

    test('distance decides inner or deep, boundaries are always deep', () {
      expect(fieldSpot(90, dist: 40, runs: 2).deep, isFalse);
      expect(fieldSpot(90, dist: 70, runs: 1).deep, isTrue);
      expect(fieldSpot(90, runs: 1).deep, isFalse); // no distance: a single stays inside
      expect(fieldSpot(90, runs: 2).deep, isTrue);
      expect(fieldSpot(90, dist: 10, runs: 4).deep, isTrue);
    });
  });

  group('commentary lines', () {
    test('a four through the covers', () {
      final inn = _innings([const Ball(runs: 4, boundary: true, dir: 52)]);
      final l = _builder().build(inn, 0).single;
      expect(l.head, 'Fawad to Imran, FOUR!');
      expect(l.result, 'FOUR!');
      expect(l.body.toLowerCase(), anyOf(contains('cover'), contains('extra cover')));
      expect(l.over, '0.1');
    });

    test('the same ball reads the same every time', () {
      final evs = [
        const Ball(runs: 4, boundary: true, dir: 52),
        const Ball(runs: 1, dir: 262, dist: 30),
        const Ball(),
        const Ball(runs: 6, boundary: true, dir: 340),
      ];
      final a = _builder().build(_innings(evs), 0).map((l) => '${l.head}|${l.body}').toList();
      final b = _builder().build(_innings(evs), 0).map((l) => '${l.head}|${l.body}').toList();
      expect(a, b);
    });

    test('dot balls in a row never repeat the same line twice running', () {
      final inn = _innings([for (var k = 0; k < 6; k++) const Ball()]);
      final lines = _builder().build(inn, 0);
      for (var k = 1; k < lines.length; k++) {
        expect(lines[k].body, isNot(lines[k - 1].body));
      }
      expect(lines.last.endOfOver, contains('maiden'));
    });

    test('a catch names the fielder and the place, with the batter\'s score', () {
      final inn = _innings([
        const Ball(runs: 4, boundary: true, dir: 52),
        const Ball(wicket: Dismissal.caught, fielder: 'nadeem', dir: 300, dist: 90),
      ]);
      final l = _builder().build(inn, 0).last;
      expect(l.isWicket, isTrue);
      expect(l.result, 'OUT!');
      expect(l.body, contains('Nadeem'));
      expect(l.body, contains('deep midwicket'));
      expect(l.dismissal, startsWith('Imran Shah c Nadeem Akhtar b Fawad Iqbal 4'));
    });

    test('a fifty is a milestone', () {
      final evs = <ScoreEvent>[
        for (var k = 0; k < 6; k++) const Ball(runs: 6, boundary: true, dir: 340),
        const NewBowler('nadeem'),
        const Ball(runs: 1, dir: 90, dist: 30), // Bilal, after the over
        const Ball(runs: 6, boundary: true, dir: 300),
        const Ball(runs: 6, boundary: true, dir: 300),
        const Ball(runs: 2, dir: 90, dist: 80),
      ];
      final lines = _builder().build(_innings(evs), 0);
      expect(lines.last.milestones.first, startsWith('FIFTY for Imran Shah, 50 off'));
      expect(lines.expand((l) => l.milestones), contains(startsWith('50 up for Lions')));
    });

    test('extras', () {
      final lines = _builder().build(
          _innings([
            const Ball(extra: Extra.wide),
            const Ball(extra: Extra.noBall),
            const Ball(runs: 4, boundary: true, dir: 150),
            const Ball(runs: 1, extra: Extra.legBye, dir: 200),
          ]),
          0);
      expect(lines[0].result, 'wide');
      expect(lines[1].result, 'no ball');
      expect(lines[1].body, contains('Free hit'));
      expect(lines[2].log.freeHit, isTrue);
      expect(lines[2].body, startsWith('Free hit, '));
      expect(lines[3].result, '1 leg bye');
      expect(lines[3].body, contains('fine leg'));
    });

    test('a left-hander\'s shot to the right of the picture is on the leg side', () {
      final l = _builder(lefty: true).build(_innings([const Ball(runs: 4, boundary: true, dir: 52)]), 0).single;
      expect(l.spot!.zone, Zone.midwicket);
    });

    test('Urdu', () {
      final lines = _builder(lang: 'ur').build(
          _innings([
            const Ball(runs: 4, boundary: true, dir: 52),
            const Ball(runs: 6, boundary: true, dir: 340),
            const Ball(wicket: Dismissal.bowled),
          ]),
          0);
      // Names are wrapped in Unicode isolates so they keep their order.
      expect(lines[0].head, '\u2068Fawad\u2069، \u2068Imran\u2069 کو: چوکا!');
      expect(lines[0].body, contains('کور'));
      expect(lines[1].body, contains('لانگ آن'));
      expect(lines[2].result, 'آؤٹ!');
      for (final l in lines) {
        expect(l.body.trim(), isNotEmpty);
      }
    });

    test('every kind of ball has words, in both languages', () {
      final evs = <ScoreEvent>[
        for (final d in [0, 20, 50, 90, 120, 150, 180, 210, 240, 270, 300, 335])
          for (final r in [1, 2, 3, 4, 6]) Ball(runs: r, boundary: r >= 4, dir: d, dist: r < 4 ? 60 : null),
        const Ball(runs: 2, extra: Extra.wide),
        const Ball(runs: 4, extra: Extra.wide),
        const Ball(runs: 4, extra: Extra.bye, boundary: true),
        const Ball(runs: 2, extra: Extra.bye),
        const Ball(runs: 4, extra: Extra.noBall, boundary: true, dir: 60),
        const Ball(runs: 1, extra: Extra.noBall, nbRunsAs: Extra.legBye),
        const Ball(wicket: Dismissal.lbw),
        const NewBatter('a'),
        const Ball(wicket: Dismissal.stumped, fielder: 'nadeem'),
        const NewBatter('b'),
        const Ball(wicket: Dismissal.runOut, fielder: 'nadeem'),
        const NewBatter('c'),
        const Ball(wicket: Dismissal.hitWicket),
        const NewBatter('d'),
        const Ball(wicket: Dismissal.caught, fielder: 'fawad'),
      ];
      for (final lang in ['en', 'ur']) {
        for (final l in _builder(lang: lang).build(_innings(evs), 0)) {
          expect(l.body.trim(), isNotEmpty, reason: '$lang ${l.over} ${l.ball.label}');
          expect(l.head, isNot(contains('null')));
          expect(l.body, isNot(contains('null')));
        }
      }
    });
  });

  test('a batter\'s hand carries over from their last match', () {
    MatchRecord match(String id, DateTime at, bool? lh) => MatchRecord(
          id: id,
          teamA: 'Lions',
          teamB: 'Eagles',
          startsAt: at,
          squadA: [Player('imran', 'Imran Shah', leftHanded: lh)],
        );
    final old = match('a', DateTime(2026, 1, 1), true);
    final newer = match('b', DateTime(2026, 3, 1), false);
    final today = match('c', DateTime(2026, 6, 1), null);
    expect(today.leftHanded('imran', [old]), isTrue);
    expect(today.leftHanded('imran', [old, newer]), isFalse);
    expect(today.leftHanded('nobody', [old]), isFalse);
    expect(Player.fromJson(Player('x', 'X', leftHanded: true).toJson()).leftHanded, isTrue);
    expect(Player('x', 'X').toJson().containsKey('lh'), isFalse);
  });

  test('a shot keeps its distance through save and load', () {
    final b = Ball.fromJson(const Ball(runs: 2, dir: 115, dist: 82).toJson());
    expect(b.dir, 115);
    expect(b.dist, 82);
  });
}
