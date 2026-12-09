import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:qr/qr.dart';

import '../models/models.dart';
import '../scoring/engine.dart';

/// Everything the score strip on the live stream shows. Built from the match
/// after every ball, then drawn by [OverlayPainter] onto a transparent image
/// the size of the video, which the phone lays over the camera picture.
class OverlayData {
  final String title; // tournament or format line, top left
  final String club; // top right
  final String team, teamShort;
  final int score, wickets;
  final String overs;
  final OverlayBatter? striker, nonStriker;
  final String bowlerName, bowlerFigures, bowlerOvers;
  final List<String> thisOver;
  final int ballsPerOver;
  final String equation; // "Need 35 off 14" or "CRR 8.60"
  final String rates; // "CRR 8.60 · RRR 15.00"
  final String ticker; // the thin line under the strip
  final OverlayPopup? popup;
  final OverlayCard? card;
  // Drawn by the camera page only (strip.js), not yet by [OverlayPainter].
  final OverlayPre? pre; // "starting soon" card before the first ball
  final OverlayMoment? moment; // fifty, hundred, 3 wickets ... after the pop-up
  final OverlayOverSummary? overSummary; // end of an over, right of the pop-up

  const OverlayData({
    required this.title,
    required this.club,
    required this.team,
    required this.teamShort,
    required this.score,
    required this.wickets,
    required this.overs,
    this.striker,
    this.nonStriker,
    this.bowlerName = '',
    this.bowlerFigures = '',
    this.bowlerOvers = '',
    this.thisOver = const [],
    this.ballsPerOver = 6,
    this.equation = '',
    this.rates = '',
    this.ticker = '',
    this.popup,
    this.card,
    this.pre,
    this.moment,
    this.overSummary,
  });

  /// For the camera web page, which draws the same strip (web_public/pub/strip.js).
  Map<String, dynamic> toJson() => {
        'title': title,
        'club': club,
        'team': team,
        'teamShort': teamShort,
        'score': score,
        'wickets': wickets,
        'overs': overs,
        'striker': striker?.toJson(),
        'nonStriker': nonStriker?.toJson(),
        'bowlerName': bowlerName,
        'bowlerFigures': bowlerFigures,
        'bowlerOvers': bowlerOvers,
        'thisOver': thisOver,
        'ballsPerOver': ballsPerOver,
        'equation': equation,
        'rates': rates,
        'ticker': ticker,
        'popup': popup?.toJson(),
        'card': card?.toJson(),
        'pre': pre?.toJson(),
        'moment': moment?.toJson(),
        'overSummary': overSummary?.toJson(),
      };

  OverlayData withPopup(OverlayPopup? p) => withBanners(popup: p, moment: moment, overSummary: overSummary);

  /// The same strip with other banners: the pop-up, a milestone, the over summary.
  OverlayData withBanners({OverlayPopup? popup, OverlayMoment? moment, OverlayOverSummary? overSummary}) =>
      OverlayData(
        title: title,
        club: club,
        team: team,
        teamShort: teamShort,
        score: score,
        wickets: wickets,
        overs: overs,
        striker: striker,
        nonStriker: nonStriker,
        bowlerName: bowlerName,
        bowlerFigures: bowlerFigures,
        bowlerOvers: bowlerOvers,
        thisOver: thisOver,
        ballsPerOver: ballsPerOver,
        equation: equation,
        rates: rates,
        ticker: ticker,
        popup: popup,
        card: card,
        pre: pre,
        moment: moment,
        overSummary: overSummary,
      );

  /// Builds the strip for innings [n] of [m]. Before the first ball it also
  /// carries the "starting soon" card, with a QR code for [link] (the public
  /// scorecard) when there is one. [event] is the tournament's name for it.
  static OverlayData fromMatch(MatchRecord m, int n,
      {String club = '',
      String? tournament,
      String? event,
      String? link,
      OverlayPopup? popup,
      OverlayMoment? moment,
      OverlayOverSummary? overSummary}) {
    final inn = m.inningsAt(n);
    final bat = m.battingSide(n);
    final bpo = inn.rules.ballsPerOver;
    OverlayBatter? card(String? id) {
      if (id == null) return null;
      final c = inn.batters[id];
      return OverlayBatter(m.playerName(id), c?.runs ?? 0, c?.balls ?? 0);
    }

    final bowler = inn.bowler == null ? null : inn.bowlers[inn.bowler];
    final crr = inn.runRate.toStringAsFixed(2);
    String equation, rates;
    if (inn.runsNeeded != null && inn.ballsLeft != null) {
      equation = 'Need ${inn.runsNeeded} off ${inn.ballsLeft}';
      final rrr = inn.requiredRate;
      rates = 'CRR $crr${rrr == null ? '' : ' · RRR ${rrr.toStringAsFixed(2)}'}';
    } else {
      equation = 'CRR $crr';
      rates = m.overs > 0 ? '${m.overs} overs · ${m.format}' : m.format;
    }

    final tick = <String>[];
    if (n == 1 && m.innings.isNotEmpty) {
      final first = m.inningsAt(0);
      tick.add('${m.team(m.battingSide(0)).toUpperCase()} ${first.score}/${first.wickets} (${first.oversText})');
      tick.add('Target ${inn.rules.target}');
    }
    final p = inn.currentPartnership;
    if (p != null) tick.add('Partnership ${p.runs} (${p.balls})');
    if (inn.fow.isNotEmpty) {
      final f = inn.fow.last;
      final c = inn.batters[f.player];
      tick.add('Last wicket: ${m.playerName(f.player)} ${c?.runs ?? 0} (${c?.balls ?? 0})');
    }

    // Innings break or result card.
    OverlayCard? summary;
    if (m.status == MatchStatus.completed && m.result.isNotEmpty) {
      summary = OverlayCard.result(m);
    } else if (n == 0 && inn.isComplete) {
      summary = OverlayCard.inningsBreak(m);
    }

    final team = m.team(bat);
    return OverlayData(
      title: tournament ?? '${m.format}${m.ground.isEmpty ? '' : ' · ${m.ground}'}',
      club: club,
      team: team,
      teamShort: _initials(team),
      score: inn.score,
      wickets: inn.wickets,
      overs: inn.oversText,
      striker: card(inn.striker),
      nonStriker: card(inn.nonStriker),
      bowlerName: inn.bowler == null ? '' : m.playerName(inn.bowler!),
      bowlerFigures: bowler == null ? '' : '${bowler.wickets}-${bowler.runs}',
      bowlerOvers: bowler == null ? '' : bowler.overs(bpo),
      thisOver: [for (final b in inn.thisOver) b.label],
      ballsPerOver: bpo,
      equation: equation,
      rates: rates,
      ticker: tick.join(' · '),
      popup: popup,
      card: summary,
      pre: n == 0 && inn.log.isEmpty && m.status != MatchStatus.completed
          ? OverlayPre.fromMatch(m, event: event ?? tournament, link: link)
          : null,
      moment: moment,
      overSummary: overSummary,
    );
  }
}

/// The batting side's short code on the strip: "LIO" for Lions, "EG" for
/// Eagles Gulberg, "RCB" for three words.
String teamCode(String team, [String fallback = '?']) {
  final p = team.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  if (p.isEmpty) return fallback.toUpperCase();
  if (p.length == 1) return p.first.substring(0, math.min(3, p.first.length)).toUpperCase();
  return p.take(3).map((w) => w[0]).join().toUpperCase();
}

String _initials(String name) {
  final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
  if (parts.isEmpty) return '?';
  if (parts.length == 1) return parts.first.substring(0, math.min(2, parts.first.length)).toUpperCase();
  return (parts[0][0] + parts[1][0]).toUpperCase();
}

class OverlayBatter {
  final String name;
  final int runs, balls;
  const OverlayBatter(this.name, this.runs, this.balls);

  Map<String, dynamic> toJson() => {'name': name, 'runs': runs, 'balls': balls};
}

enum PopupKind { four, six, wicket }

/// The banner above the strip for a few seconds after a 4, 6 or wicket.
class OverlayPopup {
  final PopupKind kind;
  final String title, sub;
  const OverlayPopup(this.kind, this.title, this.sub);

  Map<String, dynamic> toJson() => {'kind': kind.name, 'title': title, 'sub': sub};

  /// Pop-up for the last ball of [inn], if it was a boundary or a wicket.
  /// [batterId] is the batter who faced it.
  static OverlayPopup? forBall(MatchRecord m, Innings inn, Ball b, String? batterId) {
    String who(String? id) => id == null ? '' : m.playerName(id);
    if (b.wicket != null && b.wicket!.countsAsWicket) {
      final out = b.outPlayer ?? batterId;
      final c = out == null ? null : inn.batters[out];
      final bowlerId = inn.bowler;
      final how = c == null ? '' : dismissalText(c, m);
      return OverlayPopup(
        PopupKind.wicket,
        '${who(out)}${how.isEmpty ? '' : ' $how'}',
        '${c?.runs ?? 0} (${c?.balls ?? 0})'
            '${c == null ? '' : ' · ${c.fours} fours, ${c.sixes} sixes'}'
            ' · ${inn.score}/${inn.wickets} after ${inn.oversText} overs'
            '${bowlerId == null ? '' : ''}',
      );
    }
    if (b.extra == Extra.none && b.boundary && (b.runs == 4 || b.runs == 6)) {
      final c = batterId == null ? null : inn.batters[batterId];
      final six = b.runs == 6;
      final count = six ? c?.sixes : c?.fours;
      return OverlayPopup(
        six ? PopupKind.six : PopupKind.four,
        who(batterId),
        'Now ${c?.runs ?? 0} (${c?.balls ?? 0})${count == null ? '' : ' · ${_nth(count)} ${six ? 'six' : 'four'} of the innings'}',
      );
    }
    return null;
  }
}

String _nth(int n) {
  if (n % 100 >= 11 && n % 100 <= 13) return '${n}th';
  return switch (n % 10) { 1 => '${n}st', 2 => '${n}nd', 3 => '${n}rd', _ => '${n}th' };
}

/// "c Ali b Hamza", "b Hamza", "run out" ...
String dismissalText(BatterCard c, MatchRecord m) {
  final how = c.how;
  if (how == null) return '';
  String n(String? id) => id == null ? '' : m.playerName(id);
  final b = n(c.bowler), f = n(c.fielder);
  return switch (how) {
    Dismissal.bowled => 'b $b',
    Dismissal.caught => f.isEmpty || f == b ? 'c & b $b' : 'c $f b $b',
    Dismissal.lbw => 'lbw b $b',
    Dismissal.stumped => 'st $f b $b',
    Dismissal.hitWicket => 'hit wicket b $b',
    Dismissal.runOut => f.isEmpty ? 'run out' : 'run out ($f)',
    _ => '',
  };
}

// ---------------------------------------------------------------- starting soon

/// One side's XI on the "starting soon" card.
class OverlayXi {
  final String team, short;
  final List<String> players; // "Bilal Ahmed (c)", "Ali Khan (wk)"
  const OverlayXi(this.team, this.short, this.players);

  Map<String, dynamic> toJson() => {'name': team, 'short': short, 'players': players};

  static OverlayXi of(MatchRecord m, String side) {
    final cap = m.captain(side), wk = m.keeper(side);
    String tag(String id) {
      final t = [if (id == cap) 'c', if (id == wk) 'wk'];
      return t.isEmpty ? '' : ' (${t.join(', ')})';
    }

    final team = m.team(side);
    return OverlayXi(team, _initials(team), [for (final p in m.eleven(side)) '${p.name}${tag(p.id)}']);
  }
}

/// The card on the stream before the first ball: who is playing, when, the
/// toss and a QR code for the public scorecard.
class OverlayPre {
  final String head, sub, toss;
  final DateTime startsAt;
  final OverlayXi a, b;
  final String link; // public scorecard, empty when the match isn't public
  const OverlayPre({
    required this.head,
    required this.sub,
    required this.toss,
    required this.startsAt,
    required this.a,
    required this.b,
    this.link = '',
  });

  /// The QR code for [link], one string of 0s and 1s per row.
  List<String> get qr {
    if (link.isEmpty) return const [];
    final q = QrImage(QrCode.fromData(data: link, errorCorrectLevel: QrErrorCorrectLevel.M));
    return [
      for (var y = 0; y < q.moduleCount; y++)
        [for (var x = 0; x < q.moduleCount; x++) q.isDark(y, x) ? '1' : '0'].join(),
    ];
  }

  Map<String, dynamic> toJson() => {
        'head': head,
        'sub': sub,
        'toss': toss,
        'startsAt': startsAt.millisecondsSinceEpoch,
        'teams': [a.toJson(), b.toJson()],
        'link': link,
        'qr': qr,
      };

  static OverlayPre fromMatch(MatchRecord m, {String? event, String? link}) {
    String toss = '';
    if (m.tossWinner != null) {
      final d = m.tossDecision;
      toss = 'Toss: ${m.team(m.tossWinner!)} won${d == null ? '' : ' and chose to ${d == 'bowl' ? 'bowl' : 'bat'}'}';
    } else if (m.battingFirst != null) {
      toss = '${m.team(m.battingFirst!)} bat first';
    }
    return OverlayPre(
      head: '${m.teamA} vs ${m.teamB}',
      sub: [m.format, if (m.ground.isNotEmpty) m.ground, if (event != null && event.isNotEmpty) event].join(' · '),
      toss: toss,
      startsAt: m.startsAt,
      a: OverlayXi.of(m, 'A'),
      b: OverlayXi.of(m, 'B'),
      link: link ?? '',
    );
  }
}

// ---------------------------------------------------------------- big moments

/// Colour of a moment: batting (gold), bowling (red) or a partnership (green).
enum MomentKind { bat, bowl, pair }

/// A milestone banner, shown where the 4/6/W pop-up goes, after it.
class OverlayMoment {
  final MomentKind kind;
  final String word, badge, title, sub; // "FIFTY", "50", "Bilal Ahmed", "52 off 31 balls ..."
  const OverlayMoment(this.kind, this.word, this.badge, this.title, this.sub);

  Map<String, dynamic> toJson() => {'kind': kind.name, 'word': word, 'badge': badge, 'title': title, 'sub': sub};

  /// Milestones reached on the last delivery of [inn]: a batter's fifty or
  /// hundred, a bowler's 3 or 5 wickets or hat-trick, a 50 or 100 partnership.
  static List<OverlayMoment> forLastBall(MatchRecord m, Innings inn) {
    if (inn.log.isEmpty || inn.events.isEmpty || inn.events.last is! Ball) return const [];
    final last = inn.log.last;
    final before = Innings(inn.rules, inn.events.sublist(0, inn.events.length - 1));
    final out = <OverlayMoment>[];

    // Batter: runs go to the striker who faced it.
    final bat = inn.batters[last.striker];
    if (bat != null) {
      final was = before.batters[last.striker]?.runs ?? 0;
      for (final t in const [50, 100, 150, 200]) {
        if (was < t && bat.runs >= t) {
          out.add(OverlayMoment(
            MomentKind.bat,
            switch (t) { 50 => 'FIFTY', 100 => 'HUNDRED', 200 => 'DOUBLE HUNDRED', _ => '$t RUNS' },
            '$t',
            m.playerName(bat.id),
            '${bat.runs} off ${bat.balls} balls · ${_count(bat.fours, 'four', 'fours')}, ${_count(bat.sixes, 'six', 'sixes')}',
          ));
        }
      }
    }

    // Bowler.
    final bw = inn.bowlers[last.bowler];
    final hatTrick = _hatTrick(inn, last.bowler);
    if (hatTrick != null) {
      out.add(OverlayMoment(MomentKind.bowl, 'HAT-TRICK', '3', m.playerName(last.bowler),
          'Three wickets in three balls: ${_and([for (final id in hatTrick) m.playerName(id)])}'));
    }
    if (bw != null) {
      final was = before.bowlers[last.bowler]?.wickets ?? 0;
      for (final t in const [3, 5]) {
        if (was < t && bw.wickets >= t && !(t == 3 && hatTrick != null && bw.wickets == 3)) {
          out.add(OverlayMoment(MomentKind.bowl, '$t WICKETS', '${t}W', m.playerName(bw.id),
              '${bw.wickets} for ${bw.runs} in ${bw.overs(inn.rules.ballsPerOver)} overs'));
        }
      }
    }

    // Partnership: only while it lasts, so not on a wicket ball.
    final p = inn.currentPartnership, q = before.currentPartnership;
    final wicketBall = last.ball.wicket?.countsAsWicket ?? false;
    if (!wicketBall && p != null && q != null && inn.partnerships.length == before.partnerships.length && p.a == q.a && p.b == q.b) {
      for (final t in const [50, 100, 150]) {
        if (q.runs < t && p.runs >= t) {
          out.add(OverlayMoment(MomentKind.pair, '$t PARTNERSHIP', '$t',
              '${m.playerName(p.a)} and ${m.playerName(p.b)}',
              '${p.runs} runs off ${p.balls} balls for the ${_nth(inn.wickets + 1)} wicket'));
        }
      }
    }
    return out;
  }

  /// The batters out in a hat-trick finished by the last ball, oldest first.
  static List<String>? _hatTrick(Innings inn, String bowler) {
    // The bowler's deliveries, without wides and no balls that took no wicket.
    final mine = [
      for (final l in inn.log)
        if (l.bowler == bowler && (l.ball.legal || (l.ball.wicket?.bowlerCredit ?? false))) l,
    ];
    if (mine.length < 3 || !identical(mine.last, inn.log.last)) return null;
    bool takes(BallLog l) => l.ball.wicket?.bowlerCredit ?? false;
    final run = mine.reversed.takeWhile(takes).length;
    if (run != 3) return null; // four in four is not shown again
    return [for (final l in mine.sublist(mine.length - 3)) l.ball.outPlayer ?? l.striker];
  }
}

String _count(int n, String one, String many) => '$n ${n == 1 ? one : many}';

String _and(List<String> xs) =>
    xs.length <= 1 ? xs.join() : '${xs.sublist(0, xs.length - 1).join(', ')} and ${xs.last}';

/// The over that just ended, shown for a few seconds above the strip.
class OverlayOverSummary {
  final int over;
  final String runs; // "14 runs", "Maiden"
  final List<String> balls;
  final String line; // "Lions 134/2 after 13 · Hamza Butt 3-0-41-0"
  const OverlayOverSummary(this.over, this.runs, this.balls, this.line);

  Map<String, dynamic> toJson() => {'over': over, 'runs': runs, 'balls': balls, 'line': line};

  /// The summary when the last delivery of innings [n] ([inn]) ended an over,
  /// unless it also ended the innings (the innings break card shows then).
  static OverlayOverSummary? forLastBall(MatchRecord m, Innings inn, int n) {
    if (inn.log.isEmpty || !inn.log.last.endOfOver || inn.overs.isEmpty || inn.isComplete) return null;
    if (inn.events.isEmpty || inn.events.last is! Ball) return null;
    final bpo = inn.rules.ballsPerOver;
    final balls = inn.overs.last;
    final runs = balls.fold<int>(0, (a, b) => a + b.total);
    final bowlerId = inn.log.last.bowler;
    final bw = inn.bowlers[bowlerId];
    final team = m.team(m.battingSide(n));
    final over = inn.legalBalls ~/ bpo;
    return OverlayOverSummary(
      over,
      runs == 0 ? 'Maiden' : _count(runs, 'run', 'runs'),
      [for (final b in balls) b.label],
      '$team ${inn.score}/${inn.wickets} after $over'
          '${bw == null ? '' : ' · ${m.playerName(bowlerId)} ${bw.overs(bpo)}-${bw.maidens}-${bw.runs}-${bw.wickets}'}',
    );
  }
}

/// Big lower-third card at the innings break or the end of the match.
class OverlayCard {
  final bool isResult;
  final String head, headScore, headSub;
  final String leftLabel, rightLabel;
  final List<(String, String, String)> left, right; // name, figure, sub
  final String foot, footSub;
  const OverlayCard({
    required this.isResult,
    required this.head,
    required this.headScore,
    required this.headSub,
    required this.leftLabel,
    required this.rightLabel,
    required this.left,
    required this.right,
    required this.foot,
    required this.footSub,
  });

  Map<String, dynamic> toJson() => {
        'isResult': isResult,
        'head': head,
        'headScore': headScore,
        'headSub': headSub,
        'leftLabel': leftLabel,
        'rightLabel': rightLabel,
        'left': [for (final r in left) [r.$1, r.$2, r.$3]],
        'right': [for (final r in right) [r.$1, r.$2, r.$3]],
        'foot': foot,
        'footSub': footSub,
      };

  static OverlayCard inningsBreak(MatchRecord m) {
    final inn = m.inningsAt(0);
    final bat = m.battingSide(0), bowl = m.other(bat);
    final bpo = inn.rules.ballsPerOver;
    final batters = inn.batters.values.where((c) => c.balls > 0 || c.runs > 0).toList()
      ..sort((a, b) => b.runs.compareTo(a.runs));
    final bowlers = inn.bowlers.values.toList()
      ..sort((a, b) => b.wickets != a.wickets ? b.wickets.compareTo(a.wickets) : a.runs.compareTo(b.runs));
    final target = inn.score + 1;
    final balls = m.overs * bpo;
    return OverlayCard(
      isResult: false,
      head: '${m.team(bat)} batted first',
      headScore: '${inn.score}/${inn.wickets}',
      headSub: '${inn.oversText} ov · RR ${inn.runRate.toStringAsFixed(2)}',
      leftLabel: 'TOP BATTERS · ${m.team(bat).toUpperCase()}',
      rightLabel: 'TOP BOWLERS · ${m.team(bowl).toUpperCase()}',
      left: [
        for (final c in batters.take(3))
          (m.playerName(c.id), '${c.runs}${c.isOut ? '' : '*'}', '(${c.balls})')
      ],
      right: [
        for (final c in bowlers.take(3)) (m.playerName(c.id), '${c.wickets}-${c.runs}', '(${c.overs(bpo)} ov)')
      ],
      foot: m.overs > 0
          ? '${m.team(bowl)} need $target to win from $balls balls'
          : '${m.team(bowl)} need $target to win',
      footSub: m.overs > 0 ? 'Required rate ${(target * bpo / balls).toStringAsFixed(2)}' : '',
    );
  }

  static OverlayCard result(MatchRecord m) {
    final rows = <(String, String, String)>[];
    for (var i = 0; i < m.innings.length; i++) {
      final inn = m.inningsAt(i);
      rows.add((m.team(m.battingSide(i)), '${inn.score}/${inn.wickets}', '(${inn.oversText})'));
    }
    final pomId = m.awards['pom'];
    return OverlayCard(
      isResult: true,
      head: m.result.toUpperCase(),
      headScore: '',
      headSub: m.format,
      leftLabel: 'SCORES',
      rightLabel: pomId == null ? '' : 'PLAYER OF THE MATCH',
      left: rows,
      right: pomId == null ? const [] : [(m.playerName(pomId), '', '')],
      foot: 'Thanks for watching',
      footSub: 'Scored live with Club Manager',
    );
  }
}

// ---------------------------------------------------------------- painting

class _K {
  static const g900 = Color(0xFF0B3D2E);
  static const g700 = Color(0xFF0F5C46);
  static const ink = Color(0xFF13201B);
  static const muted = Color(0xFF53625C);
  static const line = Color(0xFFD9E1DC);
  static const pale = Color(0xFFCFE7DC);
  static const four = Color(0xFF1F5FD1);
  static const six = Color(0xFFC2570C);
  static const red = Color(0xFFC62828);
  static const green = Color(0xFF1B7F47);
  static const gold = Color(0xFFF6C453);
  static const night = Color(0xFF13201B);
  static const grey = Color(0xFFC9D6D0);
}

/// Draws the overlay for a 1280 × 720 frame. A bigger frame (1920 × 1080) is
/// drawn by scaling the canvas first, so the layout stays the same.
class OverlayPainter extends CustomPainter {
  final OverlayData d;
  final bool showStrip, showPopups;
  const OverlayPainter(this.d, {this.showStrip = true, this.showPopups = true});

  static const base = Size(1280, 720);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / base.width, size.height / base.height);
    _top(canvas);
    if (d.card != null) {
      _card(canvas, d.card!);
    } else if (showStrip) {
      _strip(canvas);
      if (showPopups && d.popup != null) _popup(canvas, d.popup!);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(OverlayPainter old) => true;

  // ---- helpers

  static TextStyle _inter(double s, int w, Color c) => TextStyle(
        fontFamily: 'Inter',
        fontSize: s,
        fontWeight: FontWeight.values[(w ~/ 100) - 1],
        fontVariations: [FontVariation.weight(w.toDouble())],
        color: c,
      );
  static TextStyle _grot(double s, int w, Color c) => TextStyle(
        fontFamily: 'SpaceGrotesk',
        fontSize: s,
        fontWeight: FontWeight.values[(w ~/ 100) - 1],
        fontVariations: [FontVariation.weight(w.toDouble())],
        color: c,
        height: 1,
      );

  static TextPainter _tp(String text, TextStyle style, {double max = 2000, double spacing = 0}) {
    final tp = TextPainter(
      text: TextSpan(text: text, style: spacing == 0 ? style : style.copyWith(letterSpacing: spacing)),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: max);
    return tp;
  }

  /// Draws text with its top-left at [x],[y]; returns its width.
  static double _text(Canvas c, String t, TextStyle s, double x, double y, {double max = 2000, double spacing = 0}) {
    final tp = _tp(t, s, max: max, spacing: spacing);
    tp.paint(c, Offset(x, y));
    return tp.width;
  }

  /// Text vertically centred on [cy].
  static double _textC(Canvas c, String t, TextStyle s, double x, double cy, {double max = 2000, double spacing = 0}) {
    final tp = _tp(t, s, max: max, spacing: spacing);
    tp.paint(c, Offset(x, cy - tp.height / 2));
    return tp.width;
  }

  static void _rect(Canvas c, Rect r, Color color, [double radius = 0]) {
    c.drawRRect(RRect.fromRectAndRadius(r, Radius.circular(radius)), Paint()..color = color);
  }

  static void _shadow(Canvas c, RRect r) {
    c.drawShadow(Path()..addRRect(r), const Color(0xFF000000), 8, false);
  }

  // ---- top chips

  static const _glass = Color(0xCC0A1410); // rgba(10,20,16,.80)
  static const _bar = Color(0xED0C1612); // rgba(12,22,18,.93)
  static const _sep = Color(0x1FFFFFFF);
  static const _dim = Color(0x9EFFFFFF);
  static const _faint = Color(0x73FFFFFF);
  static const _white = Color(0xFFFFFFFF);

  /// LIVE on the left, the club on the right. Nothing else, so the picture
  /// stays clear.
  void _top(Canvas c) {
    const y = 24.0, h = 30.0;
    final live = _tp('LIVE', _inter(13, 800, _white), spacing: 1.2);
    final lw = live.width + 38;
    c.drawShadow(Path()..addRRect(RRect.fromLTRBR(32, y, 32 + lw, y + h, const Radius.circular(8))),
        const Color(0xFF000000), 3, false);
    _rect(c, Rect.fromLTWH(32, y, lw, h), _K.red, 8);
    c.drawCircle(const Offset(32 + 15, y + h / 2), 4.5, Paint()..color = _white);
    live.paint(c, Offset(32 + 26, y + (h - live.height) / 2));
    if (d.club.isNotEmpty) {
      final t = _tp(d.club, _inter(13, 600, _white), max: 220);
      final w = 4 + 24 + 8 + t.width + 12;
      final x = 1280 - 32 - w;
      _rect(c, Rect.fromLTWH(x, y, w, h), _glass, 15);
      c.drawCircle(Offset(x + 4 + 12, y + h / 2), 12, Paint()..color = _white);
      final ini = _tp(_initials(d.club), _inter(10, 800, _K.g700));
      ini.paint(c, Offset(x + 16 - ini.width / 2, y + h / 2 - ini.height / 2));
      t.paint(c, Offset(x + 4 + 24 + 8, y + h / 2 - t.height / 2));
    }
  }

  // ---- the strip
  //
  // One dark glass bar: the batting side on brand green at the left, then
  // batters, bowler and this over in two aligned rows, and the target or run
  // rate on the right. A slim line under it carries the ticker.

  static const _mainH = 64.0, _tickH = 26.0;
  static const _stripTop = 720.0 - 24 - _mainH - _tickH;

  void _strip(Canvas c) {
    const left = 32.0, right = 1248.0, top = _stripTop, h = _mainH;
    const r1 = top + 21, r2 = top + 44;
    final outer = RRect.fromLTRBR(left, top, right, top + h + _tickH, const Radius.circular(14));
    _shadow(c, outer);
    c.save();
    c.clipRRect(outer);
    _rect(c, const Rect.fromLTWH(left, top, right - left, h), _bar);

    // batting side
    var x = left;
    const teamW = 270.0;
    c.drawRect(
        const Rect.fromLTWH(left, top, teamW, h),
        Paint()
          ..shader = ui.Gradient.linear(const Offset(left, top), const Offset(left + teamW, top), [_K.g900, _K.g700]));
    _rect(c, const Rect.fromLTWH(left, top, 5, h), _K.gold);
    final code = _tp(teamCode(d.team, d.teamShort), _grot(20, 700, const Color(0xDBFFFFFF)), max: 70, spacing: 1);
    code.paint(c, Offset(x + 22, top + h / 2 - code.height / 2));
    final sx = x + 22 + math.max(code.width, 36) + 14;
    final score = _tp('${d.score}/${d.wickets}', _grot(34, 700, _white));
    score.paint(c, Offset(sx, top + h / 2 - score.height / 2));
    final ov = _tp(d.overs, _grot(17, 600, _K.pale), max: math.max(10, teamW - (sx - x) - score.width - 40));
    ov.paint(c, Offset(sx + score.width + 10, top + h / 2 - ov.height / 2 + 4));
    _textC(c, 'OV', _inter(10, 700, const Color(0xBFCFE7DC)), sx + score.width + 10 + ov.width + 4, top + h / 2 + 4,
        spacing: .8);
    x += teamW;

    // batters
    const batW = 296.0;
    void batter(OverlayBatter? b, bool on, double cy) {
      if (b == null) return;
      var bx = x + 18;
      if (on) {
        final p = Path()
          ..moveTo(bx, cy - 5)
          ..lineTo(bx + 7, cy)
          ..lineTo(bx, cy + 5)
          ..close();
        c.drawPath(p, Paint()..color = _K.gold);
      }
      bx += 13;
      final balls = _tp('${b.balls}', _inter(12, 500, _faint));
      final rx = x + batW - 18 - balls.width;
      balls.paint(c, Offset(rx, cy - balls.height / 2 + 1));
      final runs = _tp('${b.runs}', _grot(18, 700, _white));
      runs.paint(c, Offset(rx - 6 - runs.width, cy - runs.height / 2));
      _textC(c, b.name, _inter(15, on ? 700 : 500, on ? _white : _dim), bx, cy,
          max: math.max(10, rx - 6 - runs.width - 12 - bx));
    }

    batter(d.striker, true, r1);
    batter(d.nonStriker, false, r2);
    x += batW;
    _rect(c, Rect.fromLTWH(x, top + 12, 1, h - 24), _sep);

    // bowler: name, then figures
    const bowlW = 186.0;
    if (d.bowlerName.isNotEmpty) {
      c.drawCircle(Offset(x + 22, r1), 5, Paint()..color = _K.red);
      _textC(c, d.bowlerName, _inter(15, 600, _white), x + 34, r1, max: bowlW - 34 - 14);
    }
    if (d.bowlerFigures.isNotEmpty) {
      final fw = _textC(c, d.bowlerFigures, _grot(18, 700, _white), x + 34, r2);
      if (d.bowlerOvers.isNotEmpty) _textC(c, '${d.bowlerOvers} ov', _inter(12, 500, _faint), x + 34 + fw + 8, r2 + 1);
    }
    x += bowlW;
    _rect(c, Rect.fromLTWH(x, top + 12, 1, h - 24), _sep);

    // this over
    const eqW = 220.0;
    final overW = right - eqW - x;
    _text(c, 'THIS OVER', _inter(10, 700, _faint), x + 18, r1 - 6, spacing: 1.2);
    var bx = x + 18;
    final maxR = x + overW - 12;
    final labels = d.thisOver.length > 8 ? d.thisOver.sublist(d.thisOver.length - 8) : d.thisOver;
    for (final l in labels) {
      bx += _ball(c, l, bx, r2, maxRight: maxR) + 5;
    }
    // empty slots for the balls still to come
    final legal = d.thisOver.where((l) => !l.contains('wd') && !l.contains('nb')).length;
    for (var i = legal; i < d.ballsPerOver && bx + 24 <= maxR; i++) {
      c.drawCircle(Offset(bx + 12, r2), 10.5,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5
            ..color = const Color(0x47FFFFFF));
      bx += 29;
    }
    x += overW;

    // target or run rate
    _rect(c, Rect.fromLTWH(x, top, eqW, h), _K.g700);
    _textC(c, d.equation, _grot(18, 700, _white), x + 18, r1, max: eqW - 30);
    _textC(c, d.rates, _inter(12, 500, _K.pale), x + 18, r2, max: eqW - 30);

    // ticker
    const ty = top + h;
    _rect(c, const Rect.fromLTWH(left, ty, right - left, _tickH), const Color(0xEB050C09));
    final brand = _tp('Club Manager', _inter(11, 600, _faint), spacing: .4);
    brand.paint(c, Offset(right - 16 - brand.width, ty + _tickH / 2 - brand.height / 2));
    c.drawCircle(Offset(right - 16 - brand.width - 9, ty + _tickH / 2), 3, Paint()..color = _K.green);
    _textC(c, d.ticker, _inter(12, 600, _K.gold), left + 18, ty + _tickH / 2, max: right - left - 60 - brand.width);
    c.restore();
  }

  /// One ball of this over, centred on [cy]; returns its width.
  double _ball(Canvas c, String label, double x, double cy, {required double maxRight}) {
    final isW = label.contains('W');
    final four = label == '4', six = label == '6';
    final extra = !isW && RegExp(r'(wd|nb|b|lb)').hasMatch(label);
    final bg = isW
        ? _K.red
        : four
            ? _K.four
            : six
                ? _K.six
                : extra
                    ? const Color(0x33F6C453)
                    : const Color(0x24FFFFFF);
    final t = _tp(label, _inter(label.length > 2 ? 11 : 12, 700, extra ? _K.gold : _white));
    final w = math.max(24.0, t.width + 12);
    if (x + w > maxRight) return 0;
    c.drawRRect(RRect.fromLTRBR(x, cy - 12, x + w, cy + 12, const Radius.circular(12)), Paint()..color = bg);
    t.paint(c, Offset(x + (w - t.width) / 2, cy - t.height / 2));
    return w;
  }

  // ---- pop-up

  void _popup(Canvas c, OverlayPopup p) {
    const y = _stripTop - 12 - 68, h = 68.0;
    final color = switch (p.kind) { PopupKind.four => _K.four, PopupKind.six => _K.six, PopupKind.wicket => _K.red };
    final word = switch (p.kind) { PopupKind.four => 'FOUR', PopupKind.six => 'SIX', PopupKind.wicket => 'WICKET' };
    final tag = _tp(word, _grot(40, 700, const Color(0xFFFFFFFF)));
    final hasCircle = p.kind != PopupKind.wicket;
    final tagW = 24 + (hasCircle ? 52 + 12 : 0) + tag.width + 24;
    final title = _tp(p.title, _inter(20, 700, _K.ink), max: 640);
    final sub = _tp(p.sub, _inter(15, 500, _K.muted), max: 640);
    final bodyW = math.max(360.0, math.max(title.width, sub.width) + 40);
    final r = RRect.fromLTRBR(32, y, 32 + tagW + bodyW, y + h, const Radius.circular(10));
    _shadow(c, r);
    c.save();
    c.clipRRect(r);
    _rect(c, Rect.fromLTWH(32, y, tagW, h), color);
    var x = 32 + 24.0;
    if (hasCircle) {
      c.drawCircle(Offset(x + 26, y + h / 2), 26, Paint()..color = const Color(0xFFFFFFFF));
      final n = _tp(p.kind == PopupKind.six ? '6' : '4', _grot(34, 700, color));
      n.paint(c, Offset(x + 26 - n.width / 2, y + h / 2 - n.height / 2));
      x += 52 + 12;
    }
    tag.paint(c, Offset(x, y + h / 2 - tag.height / 2));
    _rect(c, Rect.fromLTWH(32 + tagW, y, bodyW, h), const Color(0xFFFFFFFF));
    title.paint(c, Offset(32 + tagW + 20, y + 12));
    sub.paint(c, Offset(32 + tagW + 20, y + 40));
    c.restore();
  }

  // ---- innings break / result

  void _card(Canvas c, OverlayCard k) {
    const left = 32.0, right = 1248.0, bottom = 696.0;
    const headH = 64.0, footH = 48.0;
    final rows = math.max(k.left.length, k.right.length).clamp(1, 3);
    final bodyH = 14 + 18 + rows * 32 + 10.0;
    final top = bottom - footH - bodyH - headH;
    final r = RRect.fromLTRBR(left, top, right, bottom, const Radius.circular(12));
    _shadow(c, r);
    c.save();
    c.clipRRect(r);

    // head
    _rect(c, Rect.fromLTRB(left, top, right, top + headH), k.isResult ? _K.night : _K.g900);
    final chip = _tp(k.isResult ? 'RESULT' : 'INNINGS BREAK', _inter(14, 700, k.isResult ? const Color(0xFFFFFFFF) : _K.ink), spacing: .8);
    _rect(c, Rect.fromLTWH(left + 24, top + headH / 2 - 16, chip.width + 24, 32), k.isResult ? _K.green : _K.gold, 6);
    chip.paint(c, Offset(left + 36, top + headH / 2 - chip.height / 2));
    final hx = left + 24 + chip.width + 24 + 14;
    if (k.isResult) {
      _textC(c, k.head, _grot(30, 700, _K.gold), hx, top + headH / 2, max: 760);
      final s = _tp(k.headSub, _inter(16, 600, _K.grey));
      s.paint(c, Offset(right - 24 - s.width, top + headH / 2 - s.height / 2));
    } else {
      _textC(c, k.head, _inter(18, 600, _K.pale), hx, top + headH / 2, max: 520);
      final sub = _tp(k.headSub, _inter(18, 500, _K.pale));
      final score = _tp(k.headScore, _grot(40, 700, const Color(0xFFFFFFFF)));
      sub.paint(c, Offset(right - 24 - sub.width, top + headH / 2 - sub.height / 2 + 4));
      score.paint(c, Offset(right - 24 - sub.width - 8 - score.width, top + headH / 2 - score.height / 2));
    }

    // body
    final by = top + headH;
    _rect(c, Rect.fromLTRB(left, by, right, by + bodyH), const Color(0xFFFFFFFF));
    const mid = (left + right) / 2;
    _rect(c, Rect.fromLTWH(mid, by, 1, bodyH), _K.line);
    void column(double x0, double x1, String label, List<(String, String, String)> rows) {
      _text(c, label, _inter(11, 700, _K.muted), x0 + 24, by + 14, spacing: 1.1);
      var y = by + 38.0;
      for (var i = 0; i < rows.length && i < 3; i++) {
        final (name, fig, sub) = rows[i];
        final s = _tp(sub, _inter(14, 400, _K.muted));
        s.paint(c, Offset(x1 - 24 - s.width, y + 4));
        final f = _tp(fig, _grot(20, 700, _K.ink));
        final fx = x1 - 24 - 64 - f.width;
        f.paint(c, Offset(fx, y + 2));
        _text(c, name, _inter(17, i == 0 ? 700 : 500, _K.ink), x0 + 24, y + 2, max: fx - x0 - 40);
        y += 32;
      }
    }

    column(left, mid, k.leftLabel, k.left);
    if (k.isResult && k.right.isNotEmpty) {
      final cx = mid + 24.0, cy = by + bodyH / 2;
      c.drawCircle(Offset(cx + 32, cy), 32, Paint()..color = const Color(0xFFDCEFE6));
      final ini = _tp(_initials(k.right.first.$1), _inter(20, 700, _K.g700));
      ini.paint(c, Offset(cx + 32 - ini.width / 2, cy - ini.height / 2));
      _text(c, k.rightLabel, _inter(11, 700, const Color(0xFF8A5200)), cx + 80, cy - 30, spacing: 1.1);
      _text(c, k.right.first.$1, _grot(24, 700, _K.ink), cx + 80, cy - 10, max: right - cx - 110);
    } else if (!k.isResult) {
      column(mid, right, k.rightLabel, k.right);
    }

    // foot
    final fy = bottom - footH;
    _rect(c, Rect.fromLTRB(left, fy, right, bottom), _K.night);
    final fs = _tp(k.footSub, _inter(15, 600, _K.grey));
    fs.paint(c, Offset(right - 24 - fs.width, fy + footH / 2 - fs.height / 2));
    _textC(c, k.foot, _grot(20, 700, _K.gold), left + 24, fy + footH / 2, max: right - left - 72 - fs.width);
    c.restore();
  }
}

/// Renders the overlay to a transparent PNG of [width] × [height].
Future<Uint8List> renderOverlayPng(OverlayData d,
    {int width = 1280, int height = 720, bool showStrip = true, bool showPopups = true}) async {
  final rec = ui.PictureRecorder();
  final canvas = Canvas(rec, Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()));
  OverlayPainter(d, showStrip: showStrip, showPopups: showPopups)
      .paint(canvas, Size(width.toDouble(), height.toDouble()));
  final img = await rec.endRecording().toImage(width, height);
  final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
  img.dispose();
  return bytes!.buffer.asUint8List();
}
