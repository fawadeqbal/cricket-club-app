// Edge cases the live screens must survive: long overs (wides and
// no-balls), long names, big scores and 50-over innings.
// GRAPHICS_OUT=dir also writes stress_*.json for tool/graphics_preview.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:cricket_club/live/ball_fit.dart';
import 'package:cricket_club/live/overlay.dart';
import 'package:cricket_club/models/models.dart';
import 'package:cricket_club/scoring/engine.dart';
import 'package:flutter_test/flutter_test.dart';

/// The extras-heavy over added to stress matches: 3 legal balls and 8
/// extras, with the widest labels the scorer can make.
const longOver = [
  Ball(extra: Extra.wide),
  Ball(runs: 1),
  Ball(extra: Extra.noBall, runs: 4, boundary: true),
  Ball(extra: Extra.wide, runs: 4),
  Ball(extra: Extra.legBye, runs: 2),
  Ball(extra: Extra.noBall, runs: 1, nbRunsAs: Extra.legBye),
  Ball(extra: Extra.wide),
  Ball(runs: 6, boundary: true),
  Ball(extra: Extra.noBall),
  Ball(extra: Extra.wide, runs: 1),
  Ball(runs: 4, boundary: true),
];

/// A 50-over match between clubs with long names, the first innings
/// played to [balls] legal balls and then [longOver] bowled.
MatchRecord stressMatch({int balls = 282, bool addLongOver = true, bool finishOver = false}) {
  const namesA = ['Muhammad Abdullah Shafique', 'Sahibzada Farhan Ahmed', 'Khushdil Shah', 'Iftikhar Ahmed Khan',
    'Mohammad Haris', 'Azam Khan', 'Shadab Khan', 'Faheem Ashraf', 'Haris Rauf', 'Naseem Shah', 'Abrar Ahmed'];
  const namesB = ['Ghulam Mohiuddin Chaudhry', 'Kamran Ghulam', 'Saim Ayub', 'Usama Mir', 'Aamer Jamal',
    'Mohammad Wasim Junior', 'Zaman Khan', 'Mir Hamza', 'Sajid Khan', 'Noman Ali', 'Arshad Iqbal'];
  final a = [for (final (i, n) in namesA.indexed) Player('sa$i', n)];
  final b = [for (final (i, n) in namesB.indexed) Player('sb$i', n)];
  final m = MatchRecord(
    id: '5e5e5e5e-0000-0000-0000-000000000000',
    teamA: 'Gulberg Gymkhana Cricket Club',
    teamB: 'Defence Raya Strikers Eleven',
    format: 'ODI',
    overs: 50,
    ground: 'Lahore Gymkhana',
    startsAt: DateTime(2026, 12, 13, 9),
    squadA: a,
    squadB: b,
    tossWinner: 'A',
    tossDecision: 'bat',
    battingFirst: 'A',
  );
  final rnd = math.Random(3);
  final i = Innings(m.rulesFor(0));
  m.innings.add(i.events);
  var next = 2, k = 0;
  i.add(NewBatter(a[0].id));
  i.add(NewBatter(a[1].id, striker: false));
  final bowlers = [for (final p in b.skip(3).take(6)) p.id];
  void step(ScoreEvent Function() ball) {
    if (i.needsBowler) i.add(NewBowler(bowlers[k++ % bowlers.length]));
    if (i.needsBatter) i.add(NewBatter(a[next++].id, striker: i.striker == null));
    i.add(ball());
  }

  // The openers bat long: wickets are rare, so one batter faces 150+ balls.
  while (!i.isComplete && i.legalBalls < balls) {
    step(() {
      int dir() => rnd.nextInt(360);
      final r = rnd.nextDouble();
      return switch (r) {
        < 0.25 => const Ball(),
        < 0.55 => Ball(runs: 1, dir: dir()),
        < 0.68 => Ball(runs: 2, dir: dir()),
        < 0.82 => Ball(runs: 4, boundary: true, dir: dir()),
        < 0.92 => Ball(runs: 6, boundary: true, dir: dir()),
        < 0.96 => const Ball(extra: Extra.wide),
        < 0.985 => Ball(runs: 3, dir: dir()),
        _ => const Ball(wicket: Dismissal.caught),
      };
    });
  }
  if (addLongOver) {
    for (final b in longOver) {
      step(() => b);
    }
    if (finishOver) {
      while (i.thisOver.isNotEmpty && !i.isComplete) {
        step(() => const Ball());
      }
    }
  }
  return m;
}

void main() {
  double w(String l, double s) => math.max(28 * s, (l.length * 8 + 12) * s);

  group('fitBalls', () {
    test('a normal over fits at full size', () {
      final f = fitBalls(['1', '4', '0', 'W', '6', '1'], 300, 6, w);
      expect(f, (scale: 1.0, hidden: 0));
    });
    test('a long over shrinks before folding any ball away', () {
      final labels = [for (final b in longOver) b.label];
      final wide = fitBalls(labels, 1000, 6, w);
      expect(wide.hidden, 0);
      final f = fitBalls(labels, 420, 6, w);
      expect(f.scale, lessThan(1));
      expect(f.hidden, 0);
    });
    test('past the smallest size the oldest fold into +n and the newest stays', () {
      final labels = [for (final b in longOver) b.label];
      final f = fitBalls(labels, 200, 6, w);
      expect(f.scale, ballScales.last);
      expect(f.hidden, greaterThan(0));
      // what is drawn fits
      final shown = ['+${f.hidden}', ...labels.skip(f.hidden)];
      final total = shown.fold<double>(0, (t, l) => t + w(l, f.scale)) + (shown.length - 1) * 6 * f.scale;
      expect(total, lessThanOrEqualTo(200));
      expect(shown.last, labels.last);
    });
    test('an empty over and a tiny width do not throw', () {
      expect(fitBalls(const [], 100, 6, w), (scale: 1.0, hidden: 0));
      expect(fitBalls(['1', '2'], 10, 6, w).hidden, 1);
    });
  });

  test('a stress match builds every graphic and keeps the whole long over', () {
    final m = stressMatch();
    final inn = m.inningsAt(0);
    expect(inn.thisOver.length, greaterThanOrEqualTo(longOver.length));
    final d = OverlayData.fromMatch(m, 0, club: 'Gulberg Gymkhana Cricket Club');
    expect(d.thisOver.length, inn.thisOver.length);
    for (final k in GraphicKind.values) {
      if (!OverlayGraphic.available(k, m, 0)) continue;
      expect(OverlayGraphic.build(k, m, 0), isNotNull, reason: k.name);
    }

    final out = Platform.environment['GRAPHICS_OUT'];
    if (out == null) return;
    Directory(out).createSync(recursive: true);
    File('$out/stress_strip.json').writeAsStringSync(jsonEncode(d.toJson()));
    for (final k in GraphicKind.values) {
      if (!OverlayGraphic.available(k, m, 0)) continue;
      final g = OverlayData.fromMatch(m, 0, club: 'Gulberg Gymkhana Cricket Club', graphic: OverlayGraphic.build(k, m, 0));
      File('$out/stress_${k.name}.json').writeAsStringSync(jsonEncode(g.toJson()));
    }
    // The end-of-over card for the 13-ball over.
    final ended = stressMatch(finishOver: true);
    final over = OverlayGraphic.build(GraphicKind.over, ended, 0)!.toJson();
    expect((over['balls'] as List).length, longOver.length + 2);
    final g = OverlayData.fromMatch(ended, 0, club: 'Gulberg Gymkhana Cricket Club', graphic: OverlayGraphic.build(GraphicKind.over, ended, 0));
    File('$out/stress_over_long.json').writeAsStringSync(jsonEncode(g.toJson()));
  });
}
