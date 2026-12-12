/// Ball-by-ball scoring engine following the MCC Laws of Cricket and the
/// standard international scorecard.
///
/// The match is stored as an ordered list of [ScoreEvent]s. The full state
/// (scorecards, partnerships, fall of wickets, whose strike it is) is derived
/// by replaying the events, which makes undo a matter of dropping the last
/// event and makes the log easy to sync.
library;

enum Extra { none, wide, noBall, bye, legBye }

enum Dismissal {
  bowled,
  caught,
  lbw,
  runOut,
  stumped,
  hitWicket,
  handledBall, // now "obstructing the field" (Law 37) – kept for old data
  obstructing,
  hitTwice,
  timedOut,
  retiredOut,
  retiredHurt, // not out (Law 25.4.2)
}

extension DismissalX on Dismissal {
  /// Credited to the bowler (Law 32-39, 35).
  bool get bowlerCredit => const {
        Dismissal.bowled,
        Dismissal.caught,
        Dismissal.lbw,
        Dismissal.stumped,
        Dismissal.hitWicket,
      }.contains(this);

  /// Counts as a wicket in the team total.
  bool get countsAsWicket => this != Dismissal.retiredHurt;

  /// Possible off a no ball (Law 21.18).
  bool get allowedOnNoBall => const {
        Dismissal.runOut,
        Dismissal.obstructing,
        Dismissal.handledBall,
        Dismissal.hitTwice,
        Dismissal.retiredOut,
        Dismissal.retiredHurt,
      }.contains(this);

  /// Possible off a wide (Law 22.7).
  bool get allowedOnWide => const {
        Dismissal.runOut,
        Dismissal.stumped,
        Dismissal.hitWicket,
        Dismissal.obstructing,
        Dismissal.handledBall,
        Dismissal.retiredOut,
        Dismissal.retiredHurt,
      }.contains(this);

  /// Possible off a free hit (playing conditions): same as a no ball.
  bool get allowedOnFreeHit => allowedOnNoBall;

  /// Happens between deliveries, not off a ball.
  bool get notOffBall => const {
        Dismissal.timedOut,
        Dismissal.retiredOut,
        Dismissal.retiredHurt,
      }.contains(this);
}

sealed class ScoreEvent {
  const ScoreEvent();
  Map<String, dynamic> toJson();
  static ScoreEvent fromJson(Map<String, dynamic> j) {
    switch (j['t']) {
      case 'ball':
        return Ball.fromJson(j);
      case 'bat':
        return NewBatter(j['p'] as String, striker: j['s'] as bool? ?? true);
      case 'bowl':
        return NewBowler(j['p'] as String);
      case 'swap':
        return const SwapStrike();
      case 'pen':
        return PenaltyRuns(j['r'] as int, toBatting: j['b'] as bool? ?? true);
      case 'out':
        return NonBallDismissal(
            j['p'] as String, Dismissal.values.byName(j['k'] as String));
      case 'end':
        return const EndInnings();
    }
    throw ArgumentError('Unknown event ${j['t']}');
  }
}

/// One delivery. [runs] are runs completed by the batters (or boundary).
/// For a wide, [runs] are additional runs beyond the 1 wide penalty.
/// For a no ball, [runs] are off the bat unless [nbRunsAs] says byes/leg byes.
class Ball extends ScoreEvent {
  final int runs;
  final Extra extra;
  final Extra nbRunsAs; // none (off bat), bye, legBye – only for no balls
  final bool boundary;
  final Dismissal? wicket;
  final String? outPlayer; // defaults to striker
  final String? fielder;
  final bool crossed; // batters crossed before a run out
  /// Where the shot went, for the wagon wheel: degrees clockwise from
  /// straight back past the bowler, seen from behind the batter (90 is
  /// square on the right of the picture). Null when not recorded.
  final int? dir;

  /// How far the shot went, in percent of the way from the batter to the
  /// rope (where it was fielded). Null when only the direction is known.
  final int? dist;

  /// When the scorer recorded it, in seconds since 1970 (UTC). Places fan
  /// comments from the live video between the balls. Null in older matches.
  final int? at;

  const Ball({
    this.runs = 0,
    this.extra = Extra.none,
    this.nbRunsAs = Extra.none,
    this.boundary = false,
    this.wicket,
    this.outPlayer,
    this.fielder,
    this.crossed = false,
    this.dir,
    this.dist,
    this.at,
  });

  /// This ball with the time it was recorded.
  Ball stamped(DateTime t) => Ball(
        runs: runs,
        extra: extra,
        nbRunsAs: nbRunsAs,
        boundary: boundary,
        wicket: wicket,
        outPlayer: outPlayer,
        fielder: fielder,
        crossed: crossed,
        dir: dir,
        dist: dist,
        at: t.toUtc().millisecondsSinceEpoch ~/ 1000,
      );

  /// When it was recorded, if known.
  DateTime? get time => at == null ? null : DateTime.fromMillisecondsSinceEpoch(at! * 1000, isUtc: true);

  @override
  Map<String, dynamic> toJson() => {
        't': 'ball',
        'r': runs,
        if (extra != Extra.none) 'x': extra.name,
        if (nbRunsAs != Extra.none) 'nx': nbRunsAs.name,
        if (boundary) 'bd': true,
        if (wicket != null) 'w': wicket!.name,
        if (outPlayer != null) 'op': outPlayer,
        if (fielder != null) 'f': fielder,
        if (crossed) 'c': true,
        if (dir != null) 'd': dir,
        if (dist != null) 'dd': dist,
        if (at != null) 'at': at,
      };

  factory Ball.fromJson(Map<String, dynamic> j) => Ball(
        runs: j['r'] as int? ?? 0,
        extra: j['x'] == null ? Extra.none : Extra.values.byName(j['x']),
        nbRunsAs: j['nx'] == null ? Extra.none : Extra.values.byName(j['nx']),
        boundary: j['bd'] as bool? ?? false,
        wicket: j['w'] == null ? null : Dismissal.values.byName(j['w']),
        outPlayer: j['op'] as String?,
        fielder: j['f'] as String?,
        crossed: j['c'] as bool? ?? false,
        dir: (j['d'] as num?)?.toInt(),
        dist: (j['dd'] as num?)?.toInt(),
        at: (j['at'] as num?)?.toInt(),
      );

  bool get legal => extra != Extra.wide && extra != Extra.noBall;

  /// Runs credited to the batter: off a legal ball, or hit off a no ball.
  /// Byes, leg byes and wides are never the batter's.
  int get offBat =>
      extra == Extra.none || (extra == Extra.noBall && nbRunsAs == Extra.none)
          ? runs
          : 0;

  /// A four or six hit by the batter (also off a no ball), not byes or wides.
  bool get batBoundary => boundary && offBat >= 4;

  /// Counts as a ball faced by the striker: every delivery but a wide
  /// (a no ball is a ball faced, though not a ball of the over).
  bool get faced => extra != Extra.wide;

  /// Total runs this delivery adds to the team score.
  int get total {
    switch (extra) {
      case Extra.wide:
      case Extra.noBall:
        return 1 + runs;
      default:
        return runs;
    }
  }

  /// Short label for the "this over" strip, e.g. `4`, `1wd`, `nb+4`, `W`.
  String get label {
    final w = wicket != null && wicket!.countsAsWicket ? 'W' : '';
    switch (extra) {
      case Extra.wide:
        return '${1 + runs}wd$w';
      case Extra.noBall:
        final tag = nbRunsAs == Extra.bye
            ? 'b'
            : nbRunsAs == Extra.legBye
                ? 'lb'
                : '';
        return runs == 0 ? 'nb$w' : 'nb+$runs$tag$w';
      case Extra.bye:
        return '${runs}b$w';
      case Extra.legBye:
        return '${runs}lb$w';
      case Extra.none:
        if (w.isNotEmpty) return runs > 0 ? '$runs$w' : 'W';
        return '$runs';
    }
  }
}

class NewBatter extends ScoreEvent {
  final String player;
  final bool striker;
  const NewBatter(this.player, {this.striker = true});
  @override
  Map<String, dynamic> toJson() => {'t': 'bat', 'p': player, 's': striker};
}

class NewBowler extends ScoreEvent {
  final String player;
  const NewBowler(this.player);
  @override
  Map<String, dynamic> toJson() => {'t': 'bowl', 'p': player};
}

class SwapStrike extends ScoreEvent {
  const SwapStrike();
  @override
  Map<String, dynamic> toJson() => {'t': 'swap'};
}

/// Penalty runs awarded by the umpires (Law 41), 5 runs by default.
class PenaltyRuns extends ScoreEvent {
  final int runs;
  final bool toBatting;
  const PenaltyRuns(this.runs, {this.toBatting = true});
  @override
  Map<String, dynamic> toJson() => {'t': 'pen', 'r': runs, 'b': toBatting};
}

/// Retired, timed out: dismissals that do not happen off a delivery.
class NonBallDismissal extends ScoreEvent {
  final String player;
  final Dismissal how;
  const NonBallDismissal(this.player, this.how);
  @override
  Map<String, dynamic> toJson() => {'t': 'out', 'p': player, 'k': how.name};
}

/// Declare or close the innings early.
class EndInnings extends ScoreEvent {
  const EndInnings();
  @override
  Map<String, dynamic> toJson() => {'t': 'end'};
}

class BatterCard {
  final String id;
  int runs = 0, balls = 0, fours = 0, sixes = 0;
  Dismissal? how;
  String? bowler, fielder;
  BatterCard(this.id);
  bool get isOut => how != null && how!.countsAsWicket;
  double get strikeRate => balls == 0 ? 0 : runs * 100 / balls;
}

class BowlerCard {
  final String id;
  int legalBalls = 0, runs = 0, wickets = 0, maidens = 0, wides = 0,
      noBalls = 0;
  BowlerCard(this.id);
  String overs(int bpo) => '${legalBalls ~/ bpo}'
      '${legalBalls % bpo == 0 ? '' : '.${legalBalls % bpo}'}';
  double economy(int bpo) =>
      legalBalls == 0 ? 0 : runs * bpo / legalBalls;
}

class FallOfWicket {
  final int wicket, score, legalBalls;
  final String player;
  FallOfWicket(this.wicket, this.score, this.player, this.legalBalls);
}

class Partnership {
  final String a, b;
  int runs = 0, balls = 0;
  Partnership(this.a, this.b);
}

/// What happened on one delivery, for commentary.
class BallLog {
  final Ball ball;
  final String striker, bowler;
  final int score, wickets, legalBallsBefore;
  final bool freeHit;
  final bool endOfOver;
  BallLog(this.ball, this.striker, this.bowler, this.score, this.wickets,
      this.legalBallsBefore, this.freeHit, this.endOfOver);
}

class Extras {
  int byes = 0, legByes = 0, wides = 0, noBalls = 0, penalties = 0;
  int get total => byes + legByes + wides + noBalls + penalties;
  @override
  String toString() =>
      'b $byes, lb $legByes, w $wides, nb $noBalls, pen $penalties';
}

/// Rules for one innings.
class InningsRules {
  final int overs; // 0 = unlimited
  final int ballsPerOver;
  final int players; // squad size, all out at players - 1 wickets
  final bool freeHit;
  final bool lastManBats; // common in tape-ball cricket
  final int? target; // runs needed to win (2nd innings)
  const InningsRules({
    this.overs = 20,
    this.ballsPerOver = 6,
    this.players = 11,
    this.freeHit = true,
    this.lastManBats = false,
    this.target,
  });
}

class Innings {
  /// Stands in for a bowler or batter a saved ball has none for (balls an
  /// older app lost while syncing): the ball still counts in the score.
  static const unknown = '?';

  final InningsRules rules;
  final List<ScoreEvent> events;

  // Derived state
  int score = 0, wickets = 0, legalBalls = 0;
  final Extras extras = Extras();
  final Map<String, BatterCard> batters = {};
  final List<String> battingOrder = [];
  final Map<String, BowlerCard> bowlers = {};
  final List<String> bowlingOrder = [];
  final List<FallOfWicket> fow = [];
  final List<Partnership> partnerships = [];
  String? striker, nonStriker, bowler, lastOverBowler;
  bool freeHitNext = false;
  bool declared = false;
  int penaltiesToFielding = 0;

  /// Balls of the over in progress (legal and illegal).
  final List<Ball> thisOver = [];
  final List<List<Ball>> overs = [];
  final List<BallLog> log = [];
  int _overRunsToBowler = 0;

  Innings(this.rules, [List<ScoreEvent>? events]) : events = events ?? [] {
    _replay();
  }

  int get wicketLimit =>
      rules.lastManBats ? rules.players : rules.players - 1;

  /// True at the start of the innings and after each completed over, until
  /// the next bowler is chosen.
  bool awaitingBowler = true;

  bool get needsBowler => !isComplete && awaitingBowler;

  bool get needsBatter =>
      !isComplete && (striker == null || (nonStriker == null && !_soloLastMan));

  bool get _soloLastMan =>
      rules.lastManBats && wickets == rules.players - 1;

  bool get isComplete {
    if (declared) return true;
    if (wickets >= wicketLimit) return true;
    if (rules.overs > 0 && legalBalls >= rules.overs * rules.ballsPerOver) {
      return true;
    }
    if (rules.target != null && score >= rules.target!) return true;
    return false;
  }

  String get oversText => '${legalBalls ~/ rules.ballsPerOver}'
      '${legalBalls % rules.ballsPerOver == 0 ? '' : '.${legalBalls % rules.ballsPerOver}'}';

  double get runRate =>
      legalBalls == 0 ? 0 : score * rules.ballsPerOver / legalBalls;

  int? get runsNeeded =>
      rules.target == null ? null : (rules.target! - score).clamp(0, 9999);

  int? get ballsLeft => rules.overs == 0
      ? null
      : rules.overs * rules.ballsPerOver - legalBalls;

  double? get requiredRate {
    final need = runsNeeded, left = ballsLeft;
    if (need == null || left == null || left <= 0) return null;
    return need * rules.ballsPerOver / left;
  }

  Partnership? get currentPartnership =>
      partnerships.isEmpty ? null : partnerships.last;

  /// Bowlers who may bowl the next over (Law 17.8: not two in a row).
  bool canBowl(String id) => id != lastOverBowler;

  // ---------------- mutation (append + replay) ----------------

  void add(ScoreEvent e) {
    validate(e);
    events.add(e);
    _replay();
  }

  bool undo() {
    if (events.isEmpty) return false;
    events.removeLast();
    _replay();
    return true;
  }

  /// Throws [StateError] if [e] breaks the Laws in the current state.
  void validate(ScoreEvent e) {
    if (e is Ball) {
      if (isComplete) throw StateError('Innings is complete');
      if (awaitingBowler || bowler == null) {
        throw StateError('Choose the bowler for this over');
      }
      if (striker == null) throw StateError('Choose the batsman');
      if (e.runs < 0) throw StateError('Runs cannot be negative');
      if (e.extra == Extra.bye || e.extra == Extra.legBye) {
        if (e.runs < 1 && e.wicket == null) {
          throw StateError('Byes need at least 1 run');
        }
      }
      final w = e.wicket;
      if (w != null) {
        if (w.notOffBall) {
          throw StateError('Record ${w.name} between balls');
        }
        if (e.extra == Extra.noBall && !w.allowedOnNoBall) {
          throw StateError('${w.name} is not possible off a no ball');
        }
        if (e.extra == Extra.wide && !w.allowedOnWide) {
          throw StateError('${w.name} is not possible off a wide');
        }
        if (freeHitNext && e.extra != Extra.wide && !w.allowedOnFreeHit) {
          throw StateError('Only run out is possible on a free hit');
        }
        final out = e.outPlayer ?? striker;
        if (out != striker && out != nonStriker) {
          throw StateError('Out batsman must be at the crease');
        }
        if (out == nonStriker &&
            !(w == Dismissal.runOut || w == Dismissal.obstructing)) {
          throw StateError('Non-striker can only be run out or obstruct');
        }
      }
    } else if (e is NewBowler) {
      // A mid-over change (injury, suspension – Law 17.8) is allowed, but
      // the bowler of the previous over may not take over.
      if (e.player == lastOverBowler) {
        throw StateError('A bowler cannot bowl two overs in a row');
      }
    } else if (e is NewBatter) {
      if (batters[e.player] != null &&
          batters[e.player]!.how != Dismissal.retiredHurt) {
        throw StateError('That batsman has already batted');
      }
      if (e.player == striker || e.player == nonStriker) {
        throw StateError('That batsman is already in');
      }
      if (striker != null && nonStriker != null) {
        throw StateError('Two batsmen are already in');
      }
    }
  }

  void _replay() {
    score = wickets = legalBalls = 0;
    extras
      ..byes = 0
      ..legByes = 0
      ..wides = 0
      ..noBalls = 0
      ..penalties = 0;
    batters.clear();
    battingOrder.clear();
    bowlers.clear();
    bowlingOrder.clear();
    fow.clear();
    partnerships.clear();
    striker = nonStriker = bowler = lastOverBowler = null;
    freeHitNext = false;
    awaitingBowler = true;
    declared = false;
    penaltiesToFielding = 0;
    thisOver.clear();
    overs.clear();
    log.clear();
    _overRunsToBowler = 0;
    for (final e in events) {
      _apply(e);
    }
  }

  BatterCard _bat(String id) {
    return batters.putIfAbsent(id, () {
      battingOrder.add(id);
      return BatterCard(id);
    });
  }

  BowlerCard _bowl(String id) {
    return bowlers.putIfAbsent(id, () {
      bowlingOrder.add(id);
      return BowlerCard(id);
    });
  }

  void _startPartnershipIfReady() {
    if (striker != null && nonStriker != null) {
      final p = currentPartnership;
      final pair = {striker, nonStriker};
      if (p == null || !pair.containsAll({p.a, p.b})) {
        partnerships.add(Partnership(striker!, nonStriker!));
      }
    } else if (striker != null && _soloLastMan) {
      final p = currentPartnership;
      if (p == null || p.a != striker || p.b != '') {
        partnerships.add(Partnership(striker!, ''));
      }
    }
  }

  void _swap() {
    final s = striker;
    striker = nonStriker;
    nonStriker = s;
    if (striker == null && nonStriker != null && _soloLastMan) {
      striker = nonStriker;
      nonStriker = null;
    }
  }

  void _apply(ScoreEvent e) {
    switch (e) {
      case NewBatter(:final player, striker: final asStriker):
        final card = _bat(player);
        if (card.how == Dismissal.retiredHurt) card.how = null;
        if (asStriker && striker == null) {
          striker = player;
        } else if (nonStriker == null) {
          nonStriker = player;
        } else {
          striker ??= player;
        }
        _startPartnershipIfReady();
      case NewBowler(:final player):
        bowler = player;
        awaitingBowler = false;
        _bowl(player);
      case SwapStrike():
        _swap();
      case PenaltyRuns(:final runs, :final toBatting):
        if (toBatting) {
          score += runs;
          extras.penalties += runs;
        } else {
          penaltiesToFielding += runs;
        }
      case NonBallDismissal(:final player, :final how):
        final card = _bat(player);
        card.how = how;
        if (how.countsAsWicket) {
          wickets++;
          fow.add(FallOfWicket(wickets, score, player, legalBalls));
        }
        if (striker == player) striker = null;
        if (nonStriker == player) nonStriker = null;
      case EndInnings():
        declared = true;
      case Ball():
        _applyBall(e);
    }
  }

  void _applyBall(Ball b) {
    final s = striker ?? unknown;
    final bowledBy = bowler ?? unknown;
    final bw = _bowl(bowledBy);
    final sc = _bat(s);
    final freeHit = freeHitNext;
    final p = currentPartnership;
    final ballsBefore = legalBalls;

    score += b.total;
    p?.runs += b.total;

    switch (b.extra) {
      case Extra.none:
        sc.runs += b.runs;
        sc.balls++;
        if (b.boundary && b.runs == 4) sc.fours++;
        if (b.boundary && b.runs == 6) sc.sixes++;
        bw.runs += b.runs;
        _overRunsToBowler += b.runs;
      case Extra.wide:
        extras.wides += 1 + b.runs;
        bw.wides += 1 + b.runs;
        bw.runs += 1 + b.runs;
        _overRunsToBowler += 1 + b.runs;
      case Extra.noBall:
        extras.noBalls += 1;
        bw.noBalls += 1;
        bw.runs += 1;
        _overRunsToBowler += 1;
        sc.balls++; // a no ball counts as a ball faced (Law 21.12 note)
        if (b.nbRunsAs == Extra.bye) {
          extras.byes += b.runs;
        } else if (b.nbRunsAs == Extra.legBye) {
          extras.legByes += b.runs;
        } else {
          sc.runs += b.runs;
          if (b.boundary && b.runs == 4) sc.fours++;
          if (b.boundary && b.runs == 6) sc.sixes++;
          bw.runs += b.runs;
          _overRunsToBowler += b.runs;
        }
      case Extra.bye:
        extras.byes += b.runs;
        sc.balls++;
      case Extra.legBye:
        extras.legByes += b.runs;
        sc.balls++;
    }

    if (b.legal) {
      legalBalls++;
      bw.legalBalls++;
      p?.balls++;
    } else if (b.extra == Extra.noBall) {
      p?.balls++;
    }

    // Free hit: the next delivery after a no ball (and stays on if that
    // delivery is itself a wide or no ball).
    if (rules.freeHit) {
      freeHitNext = b.extra == Extra.noBall ||
          (freeHit && b.extra == Extra.wide);
    }

    // Runs actually run decide the strike. Boundaries do not change ends.
    final ran = b.boundary ? 0 : b.runs;
    bool swapped = ran.isOdd;

    thisOver.add(b);

    // Wicket
    if (b.wicket != null) {
      final out = b.outPlayer ?? s;
      final oc = _bat(out);
      oc.how = b.wicket;
      oc.fielder = b.fielder;
      if (b.wicket!.bowlerCredit) {
        oc.bowler = bowler;
        bw.wickets++;
      }
      if (b.wicket!.countsAsWicket) {
        wickets++;
        fow.add(FallOfWicket(wickets, score, out, legalBalls));
      }
      // Run out: if the batters crossed, the not-out batter is at the other end.
      if (b.wicket == Dismissal.runOut && b.crossed) swapped = !swapped;
      if (swapped) _swap();
      if (striker == out) striker = null;
      if (nonStriker == out) nonStriker = null;
      // Caught: new batter takes strike (Law 18.11.2, 2022 code) –
      // the not-out batter stays at their end, which the swap above handles
      // since runs off a catch do not count.
    } else if (swapped) {
      _swap();
    }

    final endOver = b.legal && legalBalls % rules.ballsPerOver == 0;
    log.add(BallLog(b, s, bowledBy, score, wickets, ballsBefore, freeHit, endOver));

    // End of over
    if (endOver) {
      // A maiden: no runs conceded by the bowler (byes, leg byes allowed).
      if (_overRunsToBowler == 0) bw.maidens++;
      overs.add(List.of(thisOver));
      thisOver.clear();
      _overRunsToBowler = 0;
      lastOverBowler = bowler;
      awaitingBowler = true;
      if (!isComplete) _swap();
    }
  }
}

/// Short commentary text for one delivery, such as "FOUR" or "2 leg byes".
String describeBall(Ball b) {
  if (b.wicket != null && b.wicket!.countsAsWicket) {
    final how = switch (b.wicket!) {
      Dismissal.bowled => 'bowled',
      Dismissal.caught => 'caught',
      Dismissal.lbw => 'LBW',
      Dismissal.runOut => 'run out',
      Dismissal.stumped => 'stumped',
      Dismissal.hitWicket => 'hit wicket',
      _ => b.wicket!.name,
    };
    return 'OUT! $how${b.runs > 0 ? ' (${b.runs} run${b.runs == 1 ? '' : 's'})' : ''}';
  }
  switch (b.extra) {
    case Extra.wide:
      return b.runs == 0 ? 'wide' : '${b.total} wides';
    case Extra.noBall:
      return 'no ball${b.runs > 0 ? ', ${b.runs} ${b.nbRunsAs == Extra.none ? 'off the bat' : b.nbRunsAs == Extra.bye ? 'byes' : 'leg byes'}' : ''}';
    case Extra.bye:
      return '${b.runs} bye${b.runs == 1 ? '' : 's'}';
    case Extra.legBye:
      return '${b.runs} leg bye${b.runs == 1 ? '' : 's'}';
    case Extra.none:
      if (b.boundary && b.runs == 4) return 'FOUR';
      if (b.boundary && b.runs == 6) return 'SIX';
      return b.runs == 0 ? 'no run' : '${b.runs} run${b.runs == 1 ? '' : 's'}';
  }
}

/// Text shown in the dismissal column of a batting scorecard.
String dismissalText(BatterCard c, String Function(String id) name) {
  final b = c.bowler == null ? '' : name(c.bowler!);
  final f = c.fielder == null ? '' : name(c.fielder!);
  switch (c.how) {
    case null:
      return 'not out';
    case Dismissal.bowled:
      return 'b $b';
    case Dismissal.caught:
      return c.fielder == c.bowler || c.fielder == null
          ? 'c & b $b'
          : 'c $f b $b';
    case Dismissal.lbw:
      return 'lbw b $b';
    case Dismissal.runOut:
      return f.isEmpty ? 'run out' : 'run out ($f)';
    case Dismissal.stumped:
      return 'st $f b $b';
    case Dismissal.hitWicket:
      return 'hit wicket b $b';
    case Dismissal.handledBall:
    case Dismissal.obstructing:
      return 'obstructing the field';
    case Dismissal.hitTwice:
      return 'hit the ball twice';
    case Dismissal.timedOut:
      return 'timed out';
    case Dismissal.retiredOut:
      return 'retired out';
    case Dismissal.retiredHurt:
      return 'retired not out';
  }
}

/// Net run rate inputs for one team across matches (ICC method): when a team
/// is bowled out, the full quota of overs counts.
class NrrTally {
  int runsFor = 0, ballsFaced = 0, runsAgainst = 0, ballsBowled = 0;
  double get nrr {
    if (ballsFaced == 0 || ballsBowled == 0) return 0;
    return runsFor * 6 / ballsFaced - runsAgainst * 6 / ballsBowled;
  }
}
