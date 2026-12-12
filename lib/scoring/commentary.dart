import 'engine.dart';

/// Ball-by-ball commentary in the style of a broadcast, built on the phone
/// from what the scorer recorded: runs, extras, the wicket and the fielder,
/// and where the shot went (direction and, when tapped, how far).
///
/// Nothing is made up that the scorer didn't record: no lengths, edges or
/// footwork. Shot words follow from where the ball went (through the
/// covers reads "driven", through midwicket "whipped" or "pulled").
///
/// The wording is picked from several lines for each kind of ball, by the
/// match and ball number, so every phone (and the public page) shows the
/// same words, and the same line never comes twice in a row.

/// Where on the field a shot went, named for the batter's hand.
enum Zone {
  straight,
  midOff,
  cover,
  point,
  backwardPoint,
  thirdMan,
  fine,
  fineLeg,
  backwardSquare,
  squareLeg,
  midwicket,
  midOn,
}

/// A position on the field: the zone and whether it's out near the rope.
class FieldSpot {
  final Zone zone;
  final bool deep;
  const FieldSpot(this.zone, this.deep);
  bool get offSide => const {
        Zone.midOff,
        Zone.cover,
        Zone.point,
        Zone.backwardPoint,
        Zone.thirdMan,
      }.contains(zone);

  @override
  bool operator ==(Object other) => other is FieldSpot && other.zone == zone && other.deep == deep;
  @override
  int get hashCode => Object.hash(zone, deep);
}

/// The field position for a shot at [deg] degrees (clockwise from straight
/// past the bowler, as seen on the picture), [dist] percent of the way to
/// the rope (null when not recorded) and [runs]. A left-hander's field is
/// the mirror image of the picture.
FieldSpot fieldSpot(int deg, {int? dist, int runs = 1, bool leftHanded = false}) {
  var d = ((deg % 360) + 360) % 360;
  if (leftHanded) d = (360 - d) % 360;
  final Zone z;
  if (d < 10 || d >= 350) {
    z = Zone.straight;
  } else if (d < 35) {
    z = Zone.midOff;
  } else if (d < 70) {
    z = Zone.cover;
  } else if (d < 105) {
    z = Zone.point;
  } else if (d < 135) {
    z = Zone.backwardPoint;
  } else if (d < 165) {
    z = Zone.thirdMan;
  } else if (d < 195) {
    z = Zone.fine;
  } else if (d < 225) {
    z = Zone.fineLeg;
  } else if (d < 255) {
    z = Zone.backwardSquare;
  } else if (d < 290) {
    z = Zone.squareLeg;
  } else if (d < 325) {
    z = Zone.midwicket;
  } else {
    z = Zone.midOn;
  }
  final deep = runs >= 4 || (dist != null ? dist > 55 : runs >= 2);
  return FieldSpot(z, deep);
}

/// The fielding position's name, e.g. "deep midwicket" or "cover".
String spotName(FieldSpot s, String lang) {
  final ur = lang == 'ur';
  if (ur) {
    final base = switch (s.zone) {
      Zone.straight => s.deep ? 'سیدھا باؤنڈری کی طرف' : 'بولر',
      Zone.midOff => s.deep ? 'لانگ آف' : 'مڈ آف',
      Zone.cover => 'کور',
      Zone.point => 'پوائنٹ',
      Zone.backwardPoint => 'بیک ورڈ پوائنٹ',
      Zone.thirdMan => 'تھرڈ مین',
      Zone.fine => 'وکٹ کیپر کے پیچھے',
      Zone.fineLeg => 'فائن لیگ',
      Zone.backwardSquare => 'بیک ورڈ اسکوائر لیگ',
      Zone.squareLeg => 'اسکوائر لیگ',
      Zone.midwicket => 'مڈ وکٹ',
      Zone.midOn => s.deep ? 'لانگ آن' : 'مڈ آن',
    };
    final deepPrefix = s.deep &&
        !{Zone.straight, Zone.midOff, Zone.midOn, Zone.thirdMan, Zone.fine, Zone.fineLeg}.contains(s.zone);
    final shortPrefix = !s.deep && {Zone.thirdMan, Zone.fineLeg}.contains(s.zone);
    return '${deepPrefix ? 'ڈیپ ' : shortPrefix ? 'شارٹ ' : ''}$base';
  }
  return switch (s.zone) {
    Zone.straight => s.deep ? 'straight down the ground' : 'back to the bowler',
    Zone.midOff => s.deep ? 'long-off' : 'mid-off',
    Zone.cover => s.deep ? 'deep cover' : 'cover',
    Zone.point => s.deep ? 'deep point' : 'point',
    Zone.backwardPoint => s.deep ? 'deep backward point' : 'backward point',
    Zone.thirdMan => s.deep ? 'third man' : 'short third man',
    Zone.fine => s.deep ? 'fine, behind the keeper' : 'behind the keeper',
    Zone.fineLeg => s.deep ? 'fine leg' : 'short fine leg',
    Zone.backwardSquare => s.deep ? 'deep backward square leg' : 'backward square leg',
    Zone.squareLeg => s.deep ? 'deep square leg' : 'square leg',
    Zone.midwicket => s.deep ? 'deep midwicket' : 'midwicket',
    Zone.midOn => s.deep ? 'long-on' : 'mid-on',
  };
}

/// "to cover", "back to the bowler", "behind the keeper": where a shot
/// was played, to follow a verb.
String spotTo(FieldSpot s, String lang) {
  if (lang == 'ur') {
    return switch (s.zone) {
      Zone.straight => s.deep ? 'سیدھا' : 'بولر کی طرف',
      Zone.fine => 'وکٹ کیپر کے پیچھے',
      _ => '${spotName(s, lang)} کی طرف',
    };
  }
  return switch (s.zone) {
    Zone.straight => s.deep ? 'straight down the ground' : 'back to the bowler',
    Zone.fine => s.deep ? 'fine, behind the keeper' : 'behind the keeper',
    _ => 'to ${spotName(s, lang)}',
  };
}

/// "at deep midwicket", "down the ground": where a fielder stood.
String spotAt(FieldSpot s, String lang) {
  if (lang == 'ur') {
    return switch (s.zone) {
      Zone.straight => s.deep ? 'سیدھا باؤنڈری پر' : 'بولر کے پاس',
      Zone.fine => 'وکٹ کیپر کے پیچھے',
      _ => '${spotName(s, lang)} پر',
    };
  }
  return switch (s.zone) {
    Zone.straight => s.deep ? 'down the ground' : 'straight back',
    Zone.fine => 'behind the keeper',
    _ => 'at ${spotName(s, lang)}',
  };
}

/// The commentary for one delivery.
class CommentaryLine {
  final int innings; // 0-based
  final int index; // position in the innings log
  final BallLog log;
  final String over; // "12.3"
  final String head; // "Fawad to Imran, FOUR"
  final String result; // the "FOUR" part of [head], for colouring
  final String body; // the sentence
  final String? dismissal; // "Imran Shah c Nadeem b Fawad 54 (27b · 4×4)"
  final List<String> milestones; // "FIFTY for Imran Shah, 50 off 25 balls"
  final String? endOfOver; // "End of over 13 · 14 runs, 1 wicket"
  final String? overDetail; // "Lions 112/4 · Bilal 21 (17) · Fawad 3-0-31-2"
  final List<String> overBalls; // labels of the over just ended
  final FieldSpot? spot;
  const CommentaryLine({
    required this.innings,
    required this.index,
    required this.log,
    required this.over,
    required this.head,
    required this.result,
    required this.body,
    this.dismissal,
    this.milestones = const [],
    this.endOfOver,
    this.overDetail,
    this.overBalls = const [],
    this.spot,
  });

  Ball get ball => log.ball;
  bool get isWicket => ball.wicket != null && ball.wicket!.countsAsWicket;
  bool get isBoundary => ball.boundary && (ball.runs == 4 || ball.runs == 6);
}

/// Builds commentary for one innings.
class CommentaryBuilder {
  final String matchId;
  final String lang; // en or ur
  final String Function(String id) name;
  final bool Function(String id) leftHanded;
  final String teamName;
  CommentaryBuilder({
    required this.matchId,
    required this.lang,
    required this.name,
    required this.leftHanded,
    required this.teamName,
  });

  bool get _ur => lang == 'ur';

  /// The short name used in "Fawad to Imran": the first word, unless
  /// another player in the innings shares it.
  final Map<String, String> _short = {};
  final Map<String, int> _lastPick = {};

  String short(String id) => _iso(_short[id] ?? name(id));

  /// A name inside Urdu text, kept apart from the words around it, so two
  /// English names in a row ("Fawad، Imran کو") never swap places.
  String _iso(String s) => _ur ? '\u2068$s\u2069' : s;

  void _prepareNames(Innings inn) {
    final ids = <String>{for (final l in inn.log) ...[l.striker, l.bowler]};
    final firsts = <String, int>{};
    for (final id in ids) {
      final f = name(id).trim().split(RegExp(r'\s+')).first;
      firsts[f] = (firsts[f] ?? 0) + 1;
    }
    for (final id in ids) {
      final full = name(id).trim();
      final f = full.split(RegExp(r'\s+')).first;
      _short[id] = (firsts[f] ?? 0) > 1 ? full : f;
    }
  }

  int _seed(int innings, int index, String kind) {
    // FNV-1a: the same on every phone and every run.
    var h = 0x811c9dc5;
    for (final c in '$matchId/$innings/$index/$kind'.codeUnits) {
      h ^= c;
      h = (h * 0x01000193) & 0xffffffff;
    }
    return h;
  }

  /// One of [options], never the one picked last time for [kind].
  String _pick(List<String> options, int innings, int index, String kind) {
    if (options.length == 1) return options.first;
    var i = _seed(innings, index, kind) % options.length;
    if (_lastPick[kind] == i) i = (i + 1) % options.length;
    _lastPick[kind] = i;
    return options[i];
  }

  /// Whether this innings plays free hits after a no ball.
  bool _freeHits = true;

  List<CommentaryLine> build(Innings inn, int innings) {
    _prepareNames(inn);
    _freeHits = inn.rules.freeHit;
    _lastPick.clear();
    final bpo = inn.rules.ballsPerOver;
    final out = <CommentaryLine>[];
    final runs = <String, int>{}, balls = <String, int>{}, fours = <String, int>{}, sixes = <String, int>{};
    final bowlerRuns = <String, int>{}, bowlerWkts = <String, int>{}, bowlerBalls = <String, int>{};
    var overRuns = 0, overWkts = 0, overToBowler = 0;
    final maidens = <String, int>{};
    final overLabels = <String>[];
    var lastScore = 0;
    final seen = <String>[];
    final outs = <String>{};
    for (final (idx, l) in inn.log.indexed) {
      final b = l.ball;
      final s = l.striker;
      if (!seen.contains(s)) seen.add(s);
      final offBat = b.extra == Extra.none || (b.extra == Extra.noBall && b.nbRunsAs == Extra.none);
      if (b.extra != Extra.wide) balls[s] = (balls[s] ?? 0) + 1;
      final before = runs[s] ?? 0;
      if (offBat) {
        runs[s] = before + b.runs;
        if (b.boundary && b.runs == 4) fours[s] = (fours[s] ?? 0) + 1;
        if (b.boundary && b.runs == 6) sixes[s] = (sixes[s] ?? 0) + 1;
      }
      final toBowler = switch (b.extra) {
        Extra.wide || Extra.noBall => 1 + (offBat || b.extra == Extra.wide ? b.runs : 0),
        Extra.bye || Extra.legBye => 0,
        Extra.none => b.runs,
      };
      bowlerRuns[l.bowler] = (bowlerRuns[l.bowler] ?? 0) + toBowler;
      overToBowler += toBowler;
      if (b.legal) bowlerBalls[l.bowler] = (bowlerBalls[l.bowler] ?? 0) + 1;
      final wicket = b.wicket != null && b.wicket!.countsAsWicket;
      if (wicket && b.wicket!.bowlerCredit) bowlerWkts[l.bowler] = (bowlerWkts[l.bowler] ?? 0) + 1;
      overRuns += b.total;
      if (wicket) {
        overWkts++;
        outs.add(b.outPlayer ?? s);
      }
      overLabels.add(b.label);

      final over = l.legalBallsBefore ~/ bpo;
      final ballNo = l.legalBallsBefore % bpo + (b.legal ? 1 : 0);
      final spot = b.dir == null
          ? null
          : fieldSpot(b.dir!, dist: b.dist, runs: b.runs, leftHanded: leftHanded(s));
      final (result, body) = _describe(l, spot, innings, idx);
      final head = _ur
          ? '${short(l.bowler)}، ${short(s)} کو: $result'
          : '${short(l.bowler)} to ${short(s)}, $result';

      String? dismissal;
      if (wicket) {
        final outId = b.outPlayer ?? s;
        final c = inn.batters[outId];
        if (c != null) {
          final bits = <String>['${c.balls}b'];
          if (c.fours > 0) bits.add('${c.fours}×4');
          if (c.sixes > 0) bits.add('${c.sixes}×6');
          dismissal = '${name(outId)} ${dismissalText(c, name)} ${c.runs} (${bits.join(' · ')})';
        }
      }

      final ms = <String>[];
      final now = runs[s] ?? 0;
      for (final mark in const [50, 100, 150, 200]) {
        if (before < mark && now >= mark) {
          final f = fours[s] ?? 0, x = sixes[s] ?? 0;
          final word = mark == 50 ? (_ur ? 'نصف سنچری' : 'FIFTY') : mark == 100 ? (_ur ? 'سنچری' : 'HUNDRED') : '$mark';
          ms.add(_ur
              ? '${_iso(name(s))} کی $word، ${balls[s]} گیندوں پر $now رنز ($f چوکے، $x چھکے)'
              : '$word for ${name(s)}, $now off ${balls[s]} balls ($f four${f == 1 ? '' : 's'}, $x six${x == 1 ? 'e' : 'es'})');
        }
      }
      for (final mark in const [50, 100, 150, 200, 250, 300]) {
        if (lastScore < mark && l.score >= mark) {
          // Overs bowled after this ball: "4.3", or "5" once the over is done.
          final done = l.legalBallsBefore + (b.legal ? 1 : 0);
          final o = '${done ~/ bpo}${done % bpo == 0 ? '' : '.${done % bpo}'}';
          ms.add(_ur ? '${_iso(teamName)} کے $mark رنز مکمل، $o اوورز میں' : '$mark up for $teamName, in $o overs');
        }
      }
      if (wicket && b.wicket!.bowlerCredit) {
        final w = bowlerWkts[l.bowler] ?? 0;
        if (w == 3 || w == 5) {
          ms.add(_ur ? '${_iso(name(l.bowler))} کی $w وکٹیں' : '$w wickets for ${name(l.bowler)}');
        }
      }
      lastScore = l.score;

      String? endOver, overDetail;
      List<String> labels = const [];
      if (l.endOfOver) {
        endOver = _ur
            ? 'اوور ${over + 1} ختم · $overRuns رنز${overWkts > 0 ? '، $overWkts وکٹ' : ''}${overToBowler == 0 ? ' · میڈن' : ''}'
            : 'End of over ${over + 1} · $overRuns run${overRuns == 1 ? '' : 's'}'
                '${overWkts > 0 ? ', $overWkts wicket${overWkts == 1 ? '' : 's'}' : ''}'
                '${overToBowler == 0 ? ' · maiden' : ''}';
        if (overToBowler == 0) maidens[l.bowler] = (maidens[l.bowler] ?? 0) + 1;
        final bb = bowlerBalls[l.bowler] ?? 0;
        final fig = '${name(l.bowler)} ${bb ~/ bpo}${bb % bpo == 0 ? '' : '.${bb % bpo}'}-'
            '${maidens[l.bowler] ?? 0}-${bowlerRuns[l.bowler] ?? 0}-${bowlerWkts[l.bowler] ?? 0}';
        final current = seen.where((id) => !outs.contains(id)).toList();
        final bat = [
          for (final id in current.skip(current.length > 2 ? current.length - 2 : 0))
            '${name(id)} ${runs[id] ?? 0} (${balls[id] ?? 0})',
        ];
        overDetail = ['$teamName ${l.score}/${l.wickets}', ...bat, fig].join(' · ');
        labels = List.of(overLabels);
        overRuns = 0;
        overWkts = 0;
        overToBowler = 0;
        overLabels.clear();
      }

      out.add(CommentaryLine(
        innings: innings,
        index: idx,
        log: l,
        over: '$over.$ballNo',
        head: head,
        result: result,
        body: body,
        dismissal: dismissal,
        milestones: ms,
        endOfOver: endOver,
        overDetail: overDetail,
        overBalls: labels,
        spot: spot,
      ));
    }
    return out;
  }

  // ------------------------------------------------------------- wording

  (String, String) _describe(BallLog l, FieldSpot? spot, int inn, int idx) {
    final b = l.ball;
    String pick(String kind, List<String> en, List<String> ur) => _pick(_ur ? ur : en, inn, idx, kind);
    final fh = l.freeHit ? (_ur ? 'فری ہٹ، ' : 'Free hit, ') : '';

    if (b.wicket != null && b.wicket!.countsAsWicket) {
      return (_ur ? 'آؤٹ!' : 'OUT!', _wicket(l, spot, inn, idx));
    }
    if (b.wicket == Dismissal.retiredHurt) {
      return (_ur ? 'ریٹائرڈ ہرٹ' : 'retired hurt',
          _ur ? '${short(b.outPlayer ?? l.striker)} زخمی ہو کر میدان سے باہر جا رہے ہیں۔' : '${short(b.outPlayer ?? l.striker)} has to go off, retired hurt.');
    }

    switch (b.extra) {
      case Extra.wide:
        final extra = b.runs;
        if (b.boundary) {
          return (
            _ur ? '${1 + extra} وائیڈز' : '${1 + extra} wides',
            pick('wide4', [
              'Way too wide, past the keeper and away to the rope. ${1 + extra} to the total.',
              'Wide, and the keeper can\'t stop it either. Runs away for ${1 + extra}.',
            ], [
              'بہت باہر، وکٹ کیپر بھی نہ روک سکے اور گیند باؤنڈری پار۔',
              'وائیڈ، اور گیند کیپر سے نکل کر باؤنڈری تک چلی گئی۔',
            ])
          );
        }
        if (extra > 0) {
          return (
            _ur ? '${1 + extra} وائیڈز' : '${1 + extra} wides',
            pick('wide_run', [
              'Wide, the keeper fumbles and they sneak $extra more.',
              'Called wide, and they run $extra as it gets away from the keeper.',
            ], [
              'وائیڈ، اور کیپر سے گیند نکلی تو $extra رن مزید دوڑ لیے۔',
              'وائیڈ کا اشارہ، اور بلے بازوں نے $extra رن بھی لے لیے۔',
            ])
          );
        }
        return (
          _ur ? 'وائیڈ' : 'wide',
          pick('wide', [
            'Strays too far, and the umpire stretches out the arms.',
            'Called wide. An extra ball to come.',
            'Too wide to reach, the umpire signals wide.',
            'Loses the line, wide.',
          ], [
            'گیند بہت باہر، امپائر نے وائیڈ کا اشارہ کیا۔',
            'وائیڈ، اوور میں ایک گیند اور۔',
            'لائن سے بھٹک گئی، وائیڈ۔',
          ])
        );
      case Extra.noBall:
        final fhNext = !_freeHits ? '' : _ur ? 'اگلی گیند فری ہٹ۔' : 'Free hit coming up.';
        if (b.runs > 0 && b.nbRunsAs == Extra.none) {
          final shot = _shot(b, spot, inn, idx);
          return (_ur ? 'نو بال، ${_runsWord(b)}' : 'no ball, ${_runsWord(b)}', '$shot $fhNext'.trim());
        }
        if (b.runs > 0) {
          final what = b.nbRunsAs == Extra.bye ? (_ur ? 'بائی' : 'byes') : (_ur ? 'لیگ بائی' : 'leg byes');
          return (_ur ? 'نو بال، ${b.runs} $what' : 'no ball, ${b.runs} $what',
              (_ur ? 'نو بال، اور ${b.runs} $what بھی۔ $fhNext' : 'No ball, and ${b.runs} $what on top. $fhNext').trim());
        }
        return (
          _ur ? 'نو بال' : 'no ball',
          pick('nb', [
            'No ball called. $fhNext',
            'The umpire calls no ball. $fhNext',
          ], [
            'نو بال! $fhNext',
            'امپائر نے نو بال دیا۔ $fhNext',
          ]).trim()
        );
      case Extra.bye:
        return (
          _ur ? '${b.runs} بائی' : '${b.runs} bye${b.runs == 1 ? '' : 's'}',
          b.boundary
              ? (_ur ? 'بلے باز اور کیپر دونوں سے بچ کر گیند سیدھی باؤنڈری پار۔ ${b.runs} بائیز۔' : 'Beats the bat and the keeper, and runs away for ${b.runs} byes.')
              : pick('bye', [
                  'Gets past the keeper and they scamper through for ${b.runs}.',
                  'Through to the keeper, who can\'t gather, and they run ${b.runs}.',
                ], [
                  'گیند کیپر سے نکل گئی اور ${b.runs} رن بائی میں۔',
                  'کیپر سنبھال نہ سکے، بلے بازوں نے ${b.runs} رن دوڑ لیے۔',
                ])
        );
      case Extra.legBye:
        final where = spot == null ? '' : ' ${spotTo(spot, lang)}';
        return (
          _ur ? '${b.runs} لیگ بائی' : '${b.runs} leg bye${b.runs == 1 ? '' : 's'}',
          b.boundary
              ? (_ur ? 'پیڈ سے لگ کر$where گئی اور باؤنڈری پار۔ ${b.runs} لیگ بائیز۔' : 'Off the pad$where and all the way to the rope. ${b.runs} leg byes.')
              : pick('lb', [
                  'Off the pad$where, and they take ${b.runs}.',
                  'Goes off the body$where, ${b.runs} leg bye${b.runs == 1 ? '' : 's'}.',
                ], [
                  'پیڈ سے لگ کر$where، ${b.runs} رن لیگ بائی۔',
                  'جسم سے لگ کر گیند$where گئی، ${b.runs} لیگ بائی۔',
                ])
        );
      case Extra.none:
        break;
    }

    if (b.runs == 0) {
      return (
        _ur ? 'کوئی رن نہیں' : 'no run',
        fh +
            pick('dot', [
              'Defended solidly.',
              'No run. Tight from ${short(l.bowler)}.',
              'Can\'t get it away, a dot ball.',
              'Played back towards the bowler, no run.',
              'Straight to the fielder, no run.',
              'Kept quiet, dot ball.',
            ], [
              'مضبوط دفاع، کوئی رن نہیں۔',
              '${short(l.bowler)} کی اچھی گیند، ڈاٹ بال۔',
              'گیپ نہ مل سکا، کوئی رن نہیں۔',
              'سیدھا فیلڈر کے ہاتھ میں، کوئی رن نہیں۔',
            ])
      );
    }
    return (_runsHeadline(b), fh + _shot(b, spot, inn, idx));
  }

  String _runsWord(Ball b) {
    if (b.boundary && b.runs == 4) return _ur ? 'چوکا' : 'FOUR';
    if (b.boundary && b.runs == 6) return _ur ? 'چھکا' : 'SIX';
    return _ur ? '${b.runs} رن' : '${b.runs} run${b.runs == 1 ? '' : 's'}';
  }

  String _runsHeadline(Ball b) {
    if (b.boundary && b.runs == 4) return _ur ? 'چوکا!' : 'FOUR!';
    if (b.boundary && b.runs == 6) return _ur ? 'چھکا!' : 'SIX!';
    return _runsWord(b);
  }

  /// The sentence for runs off the bat, from where the ball went.
  String _shot(Ball b, FieldSpot? spot, int inn, int idx) {
    String pick(String kind, List<String> en, List<String> ur) => _pick(_ur ? ur : en, inn, idx, kind);
    final four = b.boundary && b.runs == 4, six = b.boundary && b.runs == 6;
    if (spot == null) {
      if (six) {
        return pick('six_any', [
          'Huge hit, that has cleared the rope with plenty to spare.',
          'Sent into the stands! Maximum.',
          'Clean strike, and that\'s gone a long way.',
        ], [
          'زوردار شاٹ، گیند رسی سے کہیں دور۔',
          'سیدھی اسٹینڈز میں! چھکا۔',
        ]);
      }
      if (four) {
        return pick('four_any', [
          'Finds the gap, and it races away to the boundary.',
          'Beautifully timed, no stopping that.',
          'Too good for the field, four more.',
        ], [
          'گیپ مل گیا، گیند تیزی سے باؤنڈری کی طرف۔',
          'شاندار ٹائمنگ، کوئی نہیں روک سکا۔',
        ]);
      }
      return switch (b.runs) {
        1 => pick('one_any', ['Pushed into the gap for a single.', 'Quick single.', 'Rotates the strike with a single.'],
            ['گیپ میں کھیل کر ایک رن۔', 'تیز سنگل۔']),
        2 => pick('two_any', ['Into the gap, and they come back for two.', 'Placed well, two runs.'],
            ['گیپ میں، اور دو رن۔', 'اچھی جگہ کھیلا، دو رن۔']),
        _ => _ur ? '${b.runs} رن دوڑ لیے۔' : 'They run hard and get ${b.runs}.',
      };
    }
    final z = spot.zone;
    if (_ur) return _shotUr(b, spot, inn, idx);
    if (six) {
      final over = switch (z) {
        Zone.straight => ['Launched straight back over the bowler\'s head!', 'Smashed straight down the ground and over the sightscreen!'],
        Zone.midOff => ['Lofted over long-off!', 'Goes inside-out over long-off!'],
        Zone.cover => ['Lofted over extra cover!', 'Carved over the covers and into the crowd!'],
        Zone.point => ['Slapped over point!', 'Cut hard and high over point!'],
        Zone.backwardPoint => ['Upper-cut over backward point!', 'Sliced high over backward point!'],
        Zone.thirdMan => ['Upper-cut over third man!', 'Guided high over third man!'],
        Zone.fine => ['Ramped over the keeper!', 'Scooped over the keeper\'s head!'],
        Zone.fineLeg => ['Hooked over fine leg!', 'Flicked high over fine leg!'],
        Zone.backwardSquare => ['Pulled over deep backward square!', 'Hooked behind square and over the rope!'],
        Zone.squareLeg => ['Pulled over deep square leg!', 'Swept hard over square leg!'],
        Zone.midwicket => ['Swung over deep midwicket!', 'Heaved over midwicket!', 'Pulled into the crowd at midwicket!'],
        Zone.midOn => ['Launched over long-on!', 'Lofted cleanly over long-on!'],
      };
      return '${pick('six_${z.name}', over, over)} ${pick('six_end', [
            'That has gone a long way.',
            'Clears the rope with plenty to spare.',
            'Maximum.',
            'Clean strike.',
            'What a hit.',
          ], const [''])}';
    }
    if (four) {
      final through = switch (z) {
        Zone.straight => ['Driven straight, past the bowler', 'Drilled down the ground'],
        Zone.midOff => ['Driven past mid-off', 'Punched wide of mid-off'],
        Zone.cover => ['Driven through the covers', 'Creamed through extra cover', 'Punched through cover'],
        Zone.point => ['Cut hard past point', 'Slashed through point'],
        Zone.backwardPoint => ['Cut late past backward point', 'Steered behind point'],
        Zone.thirdMan => ['Opens the face and runs it down to third man', 'Steered fine, past the keeper, down to third man'],
        Zone.fine => ['Flicked very fine, past the keeper', 'Ramped fine, over the keeper'],
        Zone.fineLeg => ['Glanced fine', 'Tickled down to fine leg'],
        Zone.backwardSquare => ['Pulled behind square', 'Swept behind square'],
        Zone.squareLeg => ['Pulled through square leg', 'Swept hard, square of the wicket'],
        Zone.midwicket => ['Whipped through midwicket', 'Pulled in front of square'],
        Zone.midOn => ['Driven past mid-on', 'Clipped wide of mid-on'],
      };
      return '${pick('four_${z.name}', through, through)}, ${pick('four_end', [
            'and it races away to the boundary.',
            'no stopping that.',
            'too good for the fielder.',
            'beautifully timed.',
            'one bounce and into the rope.',
            'the chase is in vain.',
          ], const [''])}';
    }
    final to = spotTo(spot, lang);
    switch (b.runs) {
      case 1:
        return pick('one', [
          'Worked $to for a single.',
          'Pushed $to, quick single.',
          'Tapped $to and they scamper through.',
          'Played $to, easy single.',
          'Nudged $to to keep the strike moving.',
        ], const ['']);
      case 2:
        return pick('two', [
          'Pushed into the gap $to, and they come back for two.',
          'Placed $to, two runs.',
          'Worked $to, and they hurry back for the second.',
        ], const ['']);
      default:
        return pick('three', [
          'Placed $to, and they run hard for ${b.runs}.',
          'Finds the gap $to, and they come back for ${b.runs}.',
        ], const ['']);
    }
  }

  String _shotUr(Ball b, FieldSpot spot, int inn, int idx) {
    String pick(String kind, List<String> ur) => _pick(ur, inn, idx, kind);
    final four = b.boundary && b.runs == 4, six = b.boundary && b.runs == 6;
    final pos = spotName(spot, 'ur');
    final tw = spotTo(spot, 'ur');
    if (six) {
      final over = switch (spot.zone) {
        Zone.straight => 'بولر کے سر کے اوپر سے',
        Zone.fine => 'وکٹ کیپر کے سر کے اوپر سے',
        _ => '$pos کے اوپر سے',
      };
      return pick('six', [
        '$over زوردار شاٹ! گیند رسی سے کہیں دور۔',
        '$over سیدھا اسٹینڈز میں!',
        '$over کمال کا چھکا!',
        'گیند $over باؤنڈری پار، کیا شاٹ ہے!',
      ]);
    }
    if (four) {
      final verb = switch (spot.zone) {
        Zone.straight || Zone.midOff || Zone.cover || Zone.midOn => 'شاندار ڈرائیو',
        Zone.point || Zone.backwardPoint => 'زوردار کٹ',
        Zone.thirdMan || Zone.fine => 'نزاکت سے کھیلا',
        Zone.fineLeg => 'خوبصورت گلانس',
        Zone.backwardSquare || Zone.squareLeg || Zone.midwicket => 'زوردار پُل',
      };
      return pick('four', [
        '$tw $verb، گیند تیزی سے باؤنڈری کی طرف دوڑ گئی۔',
        '$verb، $tw گیند باؤنڈری پار۔',
        '$tw $verb، فیلڈر کے پاس کوئی موقع نہیں۔',
      ]);
    }
    return switch (b.runs) {
      1 => pick('one', ['$tw کھیل کر ایک رن۔', '$tw، آسان سنگل۔', '$tw تیز سنگل۔']),
      2 => pick('two', ['$tw گیپ میں، دو رن۔', '$tw کھیلا اور دو رن دوڑ لیے۔']),
      _ => '$tw کھیلا، ${b.runs} رن دوڑ لیے۔',
    };
  }

  String _wicket(BallLog l, FieldSpot? spot, int inn, int idx) {
    final b = l.ball;
    String pick(String kind, List<String> en, List<String> ur) => _pick(_ur ? ur : en, inn, idx, kind);
    final f = b.fielder == null ? null : short(b.fielder!);
    final out = short(b.outPlayer ?? l.striker);
    final bw = short(l.bowler);
    final at = spot == null ? null : spotAt(spot, lang);
    final to = spot == null ? null : spotTo(spot, lang);
    switch (b.wicket!) {
      case Dismissal.bowled:
        return pick('bowled', [
          'Bowled! The stumps are rattled.',
          'Clean bowled! $bw knocks the stumps back.',
          'Through the defences and into the stumps.',
          'Bowled him! $out has to go.',
        ], [
          'بولڈ! وکٹیں بکھر گئیں۔',
          'کلین بولڈ! $bw نے وکٹیں اڑا دیں۔',
          'دفاع کو چیرتی ہوئی گیند وکٹوں میں۔',
        ]);
      case Dismissal.caught:
        if (b.fielder == null || b.fielder == l.bowler) {
          return pick('cnb', [
            'Caught and bowled! $bw takes the return catch.',
            'Straight back to $bw, who holds on. Caught and bowled.',
          ], [
            'کاٹ اینڈ بولڈ! $bw نے خود کیچ پکڑ لیا۔',
            'گیند سیدھی $bw کے ہاتھوں میں، کاٹ اینڈ بولڈ۔',
          ]);
        }
        if (at != null && to != null) {
          return spot!.deep
              ? pick('caught_deep', [
                  'Goes for the big one, and $f takes it $at.',
                  'Hit high, it hangs in the air, and $f settles under it $at.',
                  'Picks out $f $at. Gone!',
                ], [
                  '$to بڑا شاٹ، اور $f نے $at کیچ پکڑ لیا۔',
                  'گیند ہوا میں $to گئی، اور $f نے $at آرام سے کیچ تھام لیا۔',
                ])
              : pick('caught_in', [
                  'Straight to $f $at, who makes no mistake.',
                  'Uppish, and $f snaps it up $at.',
                  'Picks out $f $at. Gone!',
                ], [
                  'سیدھا $f کے ہاتھوں میں، $at کوئی غلطی نہیں۔',
                  'گیند اونچی گئی اور $f نے $at کیچ پکڑ لیا۔',
                ]);
        }
        return pick('caught', [
          'Caught by $f! $bw gets the breakthrough.',
          'In the air, and $f holds on. Gone!',
          '$f takes the catch, and $out has to go.',
        ], [
          '$f نے کیچ پکڑ لیا! $bw کو کامیابی۔',
          'گیند ہوا میں، اور $f نے کوئی غلطی نہیں کی۔',
        ]);
      case Dismissal.lbw:
        return pick('lbw', [
          'Trapped in front! The finger goes up.',
          'Struck on the pad, big appeal, and that\'s given. LBW.',
          'Plumb! $bw has him LBW.',
        ], [
          'ایل بی ڈبلیو! امپائر کی انگلی اٹھ گئی۔',
          'پیڈ پر لگی، زوردار اپیل، اور آؤٹ!',
        ]);
      case Dismissal.runOut:
        final who = f == null ? '' : (_ur ? '$f کی تھرو پر ' : ' $f with the throw,');
        return pick('ro', [
          'Run out!$who and $out is short of the crease.',
          'Run out! A mix-up, and $out has to go.',
        ], [
          'رن آؤٹ! $who$out کریز سے دور رہ گئے۔',
          'رن آؤٹ! غلط فہمی مہنگی پڑ گئی، $out واپس۔',
        ]);
      case Dismissal.stumped:
        return pick('st', [
          'Stumped! Out of the crease, and ${f ?? 'the keeper'} whips the bails off.',
          'Down the track, misses, and ${f ?? 'the keeper'} does the rest. Stumped.',
        ], [
          'اسٹمپڈ! کریز سے باہر نکلے اور ${f ?? 'کیپر'} نے بیلز اڑا دیں۔',
        ]);
      case Dismissal.hitWicket:
        return pick('hw', [
          'Hit wicket! $out disturbs the stumps.',
          'Oh no, hit wicket! The bails are off and $out has to go.',
        ], [
          'ہٹ وکٹ! $out کا بلا وکٹوں سے لگ گیا۔',
        ]);
      default:
        return _ur ? '$out آؤٹ۔' : '$out is out.';
    }
  }
}
