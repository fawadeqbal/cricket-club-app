import 'package:intl/intl.dart';

import '../models/models.dart';
import '../scoring/commentary.dart';
import '../scoring/engine.dart';
import '../stats/stats.dart';
import '../tournament/bracket.dart';
import '../tournament/stages.dart';

/// Ready-made data for the public web pages (`/m/<code>` and `/t/<code>`).
///
/// The app builds these whenever it saves a public match or tournament, so the
/// web page only draws what it is given and never has to re-run the scoring
/// rules. Only names and cricket numbers go in: no phone numbers, member ids
/// or money.
const publicCardVersion = 1;

String _hex(int argb) => '#${(argb & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';
String _f2(double v) => v.toStringAsFixed(2);
String _first(String name) => name.trim().split(RegExp(r'\s+')).first;

String _overs(int balls, int bpo) => '${balls ~/ bpo}${balls % bpo == 0 ? '' : '.${balls % bpo}'}';

/// Kind of delivery for colouring the ball chip on the web page.
String _kind(Ball b) {
  if (b.wicket != null && b.wicket!.countsAsWicket) return 'wicket';
  if (b.extra == Extra.wide || b.extra == Extra.noBall) return 'extra';
  if (b.boundary && b.runs == 6) return 'six';
  if (b.boundary && b.runs == 4) return 'four';
  return b.total == 0 ? 'dot' : 'run';
}

/// The scorecard for one match.
Map<String, dynamic> buildMatchCard(
  MatchRecord m, {
  required String clubName,
  Team? teamA,
  Team? teamB,
  Tournament? tournament,
  List<MatchRecord> history = const [],
  Tournament? standingsFrom,
  Map<String, List<String>> squadNames = const {},
  DateTime? now,
}) {
  String name(String id) => m.playerName(id);
  final hide = m.publicHide.toSet();

  // Where the match sits: "Lahore Winter Cup · Group A · T20".
  final fixture = tournament?.fixtures.where((f) => f.id == m.fixtureId).firstOrNull;
  final stage = fixture == null || tournament == null ? null : fixtureTitle(tournament, fixture);
  final comp = [
    if (tournament != null) tournament.name else if (m.kind == 'practice') 'Practice match' else 'Friendly',
    ?stage,
    m.format,
  ].join(' · ');

  Map<String, dynamic> teamJson(String side, Team? t) => {
        'name': m.team(side).isEmpty ? 'TBD' : m.team(side),
        'short': t?.shortName ?? (m.team(side).isEmpty ? '?' : shortNameOf(m.team(side))),
        'color': _hex(t?.color ?? (side == 'A' ? 0xFF0F5C46 : 0xFF1F5FD1)),
      };

  final innings = <Map<String, dynamic>>[];
  final commentary = <Map<String, dynamic>>[];
  Innings? current;
  String? currentSide;
  for (var n = 0; n < m.innings.length; n++) {
    final i = m.inningsAt(n);
    final side = m.battingSide(n);
    final bowlSide = m.other(side);
    final bpo = i.rules.ballsPerOver;
    final captain = m.captain(side), keeper = m.keeper(bowlSide), batKeeper = m.keeper(side);
    final so = MatchRecord.superOverOf(n); // 0 for the match itself
    final yetToBat = [
      if (so == 0)
        for (final p in m.eleven(side))
          if (!i.batters.containsKey(p.id)) p.name
    ];
    final batting = [
      for (final id in i.battingOrder)
        () {
          final c = i.batters[id]!;
          final atCrease = c.how == null && (id == i.striker || id == i.nonStriker);
          return {
            'name': name(id),
            'how': c.how == null ? (atCrease || i.isComplete ? 'not out' : 'not out') : dismissalText(c, name),
            'r': c.runs,
            'b': c.balls,
            '4s': c.fours,
            '6s': c.sixes,
            'sr': _f2(c.strikeRate),
            'out': c.isOut,
            if (!i.isComplete && id == i.striker) 'striker': true,
            if (!i.isComplete && id == i.nonStriker) 'non_striker': true,
            if (id == captain) 'c': true,
            if (id == batKeeper) 'wk': true,
          };
        }(),
    ];
    final bowling = [
      for (final id in i.bowlingOrder)
        () {
          final c = i.bowlers[id]!;
          return {
            'name': name(id),
            'o': c.overs(bpo),
            'm': c.maidens,
            'r': c.runs,
            'w': c.wickets,
            'nb': c.noBalls,
            'wd': c.wides,
            'econ': _f2(c.economy(bpo)),
            if (!i.isComplete && id == i.bowler) 'current': true,
            if (id == keeper) 'wk': true,
          };
        }(),
    ];
    innings.add({
      'n': n + 1,
      'side': side,
      'team': m.team(side),
      'score': i.score,
      'wkts': i.wickets,
      'overs': i.oversText,
      'balls': i.legalBalls,
      'max_overs': i.rules.overs,
      if (so > 0) 'super_over': so,
      'rr': _f2(i.runRate),
      'complete': i.isComplete,
      'all_out': i.wickets >= i.wicketLimit,
      'extras': {
        'b': i.extras.byes,
        'lb': i.extras.legByes,
        'w': i.extras.wides,
        'nb': i.extras.noBalls,
        'pen': i.extras.penalties,
        'total': i.extras.total,
      },
      'batting': batting,
      'dnb': yetToBat,
      'fow': [
        for (final f in i.fow)
          {'n': f.wicket, 'score': f.score, 'name': name(f.player), 'over': _overs(f.legalBalls, bpo)}
      ],
      'bowling': bowling,
      'partnerships': [
        for (final (k, p) in i.partnerships.indexed)
          if (p.balls > 0 || p.runs > 0)
            {'n': k + 1, 'runs': p.runs, 'balls': p.balls, 'a': _first(name(p.a)), 'b': _first(name(p.b))}
      ],
    });

    // Commentary, newest first across innings: the same broadcast-style
    // lines as the app's Commentary tab (in English).
    final lines = <Map<String, dynamic>>[];
    final built = CommentaryBuilder(
      matchId: m.id,
      lang: 'en',
      name: name,
      leftHanded: (id) => m.leftHanded(id),
      teamName: m.team(side),
    ).build(i, n);
    // Fans' comments from the Facebook live, after the ball they came in on.
    final fans = <int, List<FanNote>>{};
    for (final f in m.fanNotes) {
      if (f.out || f.inn != n) continue;
      (fans[f.after < built.length ? f.after : built.length - 1] ??= []).add(f);
    }
    for (final list in fans.values) {
      list.sort((a, b) => (a.at ?? DateTime(0)).compareTo(b.at ?? DateTime(0)));
    }
    Map<String, dynamic> fan(FanNote f) => {
          'inn': n + 1,
          'kind': 'fan',
          'name': f.name,
          'text': f.text,
          'why': f.why,
          if (f.likes > 0) 'likes': f.likes,
          if (f.reply != null) 'reply': f.reply,
        };
    lines.addAll([for (final f in fans[-1] ?? const <FanNote>[]) fan(f)]);
    for (final c in built) {
      final b = c.ball;
      final offBat = b.extra == Extra.none || (b.extra == Extra.noBall && b.nbRunsAs == Extra.none) ? b.runs : 0;
      lines.add({
        'inn': n + 1,
        'over': c.over,
        'label': b.label,
        'kind': _kind(b),
        'text': c.head,
        'body': c.body,
        if (c.dismissal != null) 'dis': c.dismissal,
        if (c.milestones.isNotEmpty) 'ms': c.milestones,
        if (b.dir != null && offBat > 0) 'shot': [b.dir, offBat, if (!b.boundary && b.dist != null) b.dist],
        if (c.log.freeHit) 'free_hit': true,
        if (c.endOfOver != null) 'end_over': c.endOfOver,
        if (c.overDetail != null) 'over_detail': c.overDetail,
      });
      lines.addAll([for (final f in fans[c.index] ?? const <FanNote>[]) fan(f)]);
    }
    commentary.insertAll(0, lines.reversed);
    if (!i.isComplete) {
      current = i;
      currentSide = side;
    }
  }

  // A result typed in after the match: the two totals, no ball by ball.
  final ms = m.manualScore;
  if (ms != null && m.innings.isEmpty && ms['winner'] != 'nr') {
    final first = ms['first'] == 'B' ? 'B' : 'A';
    for (final (k, side) in [first, first == 'A' ? 'B' : 'A'].indexed) {
      final p = side == 'A' ? 'a' : 'b';
      final r = (ms['${p}_runs'] as num?)?.toInt() ?? 0, w = (ms['${p}_wkts'] as num?)?.toInt() ?? 0;
      final balls = (ms['${p}_balls'] as num?)?.toInt() ?? 0;
      final bpo = m.ballsPerOver <= 0 ? 6 : m.ballsPerOver;
      innings.add({
        'n': k + 1,
        'side': side,
        'team': m.team(side),
        'score': r,
        'wkts': w,
        'overs': balls == 0 ? '${m.overs}' : _overs(balls, bpo),
        'balls': balls,
        'max_overs': m.overs,
        'rr': _f2(balls == 0 ? 0 : r * bpo / balls),
        'complete': true,
        'all_out': w >= 10,
        'extras': {'b': 0, 'lb': 0, 'w': 0, 'nb': 0, 'pen': 0, 'total': 0},
        'batting': const [],
        'dnb': const [],
        'fow': const [],
        'bowling': const [],
        'partnerships': const [],
        'manual': true,
      });
    }
  }

  // Live block: what the hero and the "this over" card show.
  Map<String, dynamic>? live;
  if (m.status == MatchStatus.live && current != null && currentSide != null) {
    final i = current;
    final side = currentSide;
    final bpo = i.rules.ballsPerOver;
    Map<String, dynamic>? bat(String? id) {
      if (id == null) return null;
      final c = i.batters[id];
      if (c == null) return {'name': name(id), 'r': 0, 'b': 0, '4s': 0, '6s': 0, 'sr': '0.00'};
      return {'name': name(id), 'r': c.runs, 'b': c.balls, '4s': c.fours, '6s': c.sixes, 'sr': _f2(c.strikeRate)};
    }

    final bw = i.bowler == null ? null : i.bowlers[i.bowler];
    final overBalls = i.thisOver.isNotEmpty ? i.thisOver : (i.overs.isNotEmpty ? i.overs.last : const <Ball>[]);
    final lastFow = i.fow.isEmpty ? null : i.fow.last;
    final lastOut = lastFow == null ? null : i.batters[lastFow.player];
    final p = i.currentPartnership;
    String? need;
    final target = i.rules.target;
    if (target != null) {
      final runs = target - i.score;
      final left = i.ballsLeft;
      need = left == null
          ? '${m.team(side)} need $runs run${runs == 1 ? '' : 's'}'
          : '${m.team(side)} need $runs run${runs == 1 ? '' : 's'} from $left ball${left == 1 ? '' : 's'}';
    }
    live = {
      'batting': side,
      'innings': m.innings.length,
      if (MatchRecord.isSuperOver(m.innings.length - 1)) 'super_over': MatchRecord.superOverOf(m.innings.length - 1),
      'striker': bat(i.striker),
      'non_striker': bat(i.nonStriker),
      if (bw != null)
        'bowler': {
          'name': name(bw.id),
          'o': bw.overs(bpo),
          'm': bw.maidens,
          'r': bw.runs,
          'w': bw.wickets,
          'econ': _f2(bw.economy(bpo)),
        },
      'this_over': [for (final b in overBalls) {'label': b.label, 'kind': _kind(b)}],
      'this_over_runs': overBalls.fold<int>(0, (a, b) => a + b.total),
      'over_label': i.thisOver.isNotEmpty || i.overs.isEmpty ? 'This over' : 'Last over',
      if (p != null) 'partnership': '${p.runs} (${p.balls})',
      if (lastFow != null && lastOut != null)
        'last_wicket': '${name(lastFow.player)} ${dismissalText(lastOut, name)} ${lastOut.runs} (${lastOut.balls}), '
            '${lastFow.wicket}-${lastFow.score} at ${_overs(lastFow.legalBalls, bpo)}',
      'crr': _f2(i.runRate),
      if (i.requiredRate != null) 'rrr': _f2(i.requiredRate!),
      'target': ?target,
      'need': ?need,
      if (i.freeHitNext) 'free_hit': true,
    };
  }

  // Result, awards and the short story of the match.
  final result = m.status == MatchStatus.completed ? (m.result.isNotEmpty ? m.result : m.computeResult()) : '';
  final lower = result.toLowerCase();
  final noResult = lower.contains('no result') || lower.contains('abandon');
  Map<String, dynamic>? pom, topBatter, bestBowling;
  final summaryParts = <String>[];
  final extraAwards = <Map<String, dynamic>>[];
  if (m.status == MatchStatus.completed && m.innings.isNotEmpty) {
    final lines = matchLines(m);
    PlayerMatch? line(String? id) => id == null ? null : lines.where((l) => l.playerId == id).firstOrNull;
    final pomId = m.awards['pom'];
    final pl = line(pomId);
    if (pomId != null) {
      pom = {
        'name': name(pomId),
        'initials': initialsOf(name(pomId)),
        'team': pl == null ? '' : m.team(pl.side),
        'line': pl?.summary ?? '',
      };
    }
    final bats = lines.where((l) => l.batted).toList()..sort((a, b) => b.runs.compareTo(a.runs));
    if (bats.isNotEmpty) {
      final b = bats.first;
      topBatter = {'name': name(b.playerId), 'team': m.team(b.side), 'line': b.battingLine};
    }
    final bowls = lines.where((l) => l.bowled).toList()
      ..sort((a, b) => a.wickets != b.wickets ? b.wickets.compareTo(a.wickets) : a.bowlRuns.compareTo(b.bowlRuns));
    if (bowls.isNotEmpty && bowls.first.wickets > 0) {
      final b = bowls.first;
      bestBowling = {'name': name(b.playerId), 'team': m.team(b.side), 'line': '${b.wickets}/${b.bowlRuns}'};
    }
    for (final e in m.awards.entries.where((e) => e.key != 'pom')) {
      final title = switch (e.key) {
        'best_batter' => 'Best batsman',
        'best_bowler' => 'Best bowler',
        'best_catch' => 'Best catch',
        _ => e.key,
      };
      extraAwards.add({'title': title, 'name': name(e.value)});
    }
    // "Ali Khan's 54 took Lions to 186/6. In reply Eagles finished 163/9. Hamza Zafar took 3/29."
    if (innings.isNotEmpty) {
      final first = innings[0];
      final firstBats = bats.where((b) => b.side == first['side']).toList();
      final lead = firstBats.isEmpty ? '' : "${name(firstBats.first.playerId)}'s ${firstBats.first.runs}${firstBats.first.out ? '' : '*'} took ";
      summaryParts.add('$lead${lead.isEmpty ? '${first['team']} made' : first['team']} ${lead.isEmpty ? '' : 'to '}${first['score']}/${first['wkts']}.');
      if (innings.length > 1) {
        final second = innings[1];
        final secondBats = bats.where((b) => b.side == second['side']).toList();
        final star = secondBats.isEmpty || secondBats.first.runs < 20
            ? ''
            : ', with ${name(secondBats.first.playerId)} scoring ${secondBats.first.battingLine.split(' ').first}';
        summaryParts.add('In reply ${second['team']} finished ${second['score']}/${second['wkts']} in ${second['overs']} overs$star.');
      }
      if (bestBowling != null) summaryParts.add('${bestBowling['name']} took ${bestBowling['line']}.');
    }
  }

  // Squads, captain and keeper marked.
  Map<String, dynamic> squad(String side) {
    final c = m.captain(side), k = m.keeper(side);
    // Before the XI is picked, show the team's saved squad.
    final fallback = squadNames[side] ?? const [];
    if (m.eleven(side).isEmpty && fallback.isNotEmpty) {
      return {'count': fallback.length, 'names': fallback, 'squad': true};
    }
    return {
      'count': m.eleven(side).length,
      'names': [
        for (final p in m.eleven(side))
          '${p.name}${p.id == c ? ' (c)' : ''}${p.id == k ? ' (wk)' : ''}',
      ],
    };
  }

  // Head to head from earlier matches between the same two sides.
  String? h2h;
  final earlier = history
      .where((x) =>
          x.id != m.id &&
          x.status == MatchStatus.completed &&
          x.innings.length > 1 &&
          {x.teamAId, x.teamBId}.containsAll({m.teamAId, m.teamBId}) &&
          m.teamAId != null &&
          m.teamBId != null)
      .toList()
    ..sort((a, b) => b.startsAt.compareTo(a.startsAt));
  if (earlier.isNotEmpty) {
    var aw = 0, bw = 0;
    for (final x in earlier) {
      final w = x.winnerSide;
      if (w == null || w == 'tie') continue;
      final wid = x.teamId(w);
      if (wid == m.teamAId) aw++;
      if (wid == m.teamBId) bw++;
    }
    final last = earlier.first;
    final lr = last.result.isNotEmpty ? last.result : last.computeResult();
    h2h = '${m.teamA} $aw · ${m.teamB} $bw · last met ${DateFormat('d MMM').format(last.startsAt)}'
        '${lr.isEmpty ? '' : ' ($lr)'}';
  }

  // Group position after this match.
  Map<String, dynamic>? standing;
  final st = standingsFrom ?? tournament;
  if (st != null && fixture != null && isTableMatch(fixture) && m.status == MatchStatus.completed) {
    final rows = standings(st, fixture.group);
    final ourIds = {fixture.teamA, fixture.teamB};
    final idx = rows.indexWhere((r) => ourIds.contains(r.team.id) && r.team.name == m.teamA) >= 0
        ? rows.indexWhere((r) => r.team.name == m.teamA)
        : rows.indexWhere((r) => ourIds.contains(r.team.id));
    if (idx >= 0) {
      final r = rows[idx];
      final nrr = r.tally.nrr;
      standing = {
        'group': fixture.group,
        'name': tableTitle(st, fixture.group),
        'line': '${r.team.name} ${_ordinal(idx + 1)} · ${r.pts} pts · NRR ${nrr >= 0 ? '+' : '−'}${nrr.abs().toStringAsFixed(3)}',
      };
    }
  }

  String scoreOf(String side) {
    for (final inn in innings) {
      if (inn['side'] == side) return '${inn['score']}/${inn['wkts']}';
    }
    return '';
  }

  String oversOf(String side) {
    for (final inn in innings) {
      if (inn['side'] == side) return '${inn['overs']}';
    }
    return '';
  }

  // Team batting now (or first) is listed first, as on the design.
  final leadSide = live?['batting'] as String? ??
      (m.status == MatchStatus.completed && m.innings.isNotEmpty
          ? m.battingSide(0)
          : (ms != null && ms['first'] == 'B' ? 'B' : 'A'));
  final line = m.status == MatchStatus.completed
      ? result
      : live?['need'] as String? ??
          (m.status == MatchStatus.live && current != null
              ? '${m.team(currentSide!)} ${current.score}/${current.wickets} · CRR ${_f2(current.runRate)}'
              : '');

  return {
    'v': publicCardVersion,
    'code': shortCode(m.id),
    'generated_at': (now ?? DateTime.now()).toUtc().toIso8601String(),
    'club': {'name': clubName, 'initials': initialsOf(clubName)},
    'comp': comp,
    if (tournament != null) 'tournament': {'code': shortCode(tournament.id), 'name': tournament.name, 'public': tournament.isPublic},
    'status': m.status.name,
    'starts_at': m.startsAt.toUtc().toIso8601String(),
    if (m.details['no_date'] == '1' && m.status == MatchStatus.upcoming) 'no_date': true,
    'venue': m.ground,
    if (m.isManual) 'manual': true,
    // Optional set-up shown before the match: reporting time, umpires and
    // scorer (notes stay in the app).
    if (m.status == MatchStatus.upcoming && m.details.keys.any((k) => {'report_at', 'umpires', 'scorer'}.contains(k)))
      'details': {
        for (final k in ['report_at', 'umpires', 'scorer'])
          if ((m.details[k] ?? '').isNotEmpty) k: m.details[k],
      },
    'free_hit': m.freeHit,
    'format': m.format,
    'overs': m.overs,
    'bpo': m.ballsPerOver,
    'ball': m.ballType,
    'teams': {'A': teamJson('A', teamA), 'B': teamJson('B', teamB)},
    if (m.tossWinner != null)
      'toss': '${m.team(m.tossWinner!)} won the toss and chose to ${m.tossDecision ?? 'bat'}',
    'batting_first': ?m.battingFirst,
    'innings': innings,
    'live': ?live,
    if (!hide.contains('commentary')) 'commentary': commentary.take(400).toList(),
    'result': result,
    if (noResult) 'no_result': true,
    'pom': ?pom,
    'top_batter': ?topBatter,
    'best_bowling': ?bestBowling,
    if (extraAwards.isNotEmpty) 'awards': extraAwards,
    if (summaryParts.isNotEmpty) 'summary_text': summaryParts.join(' '),
    if (!hide.contains('squads')) 'squads': {'A': squad('A'), 'B': squad('B')},
    'h2h': ?h2h,
    'standing': ?standing,
    'hide': hide.toList(),
    // Small version for tournament lists and link previews.
    'summary': {
      'status': m.status.name,
      'comp': comp,
      'stage': ?stage,
      'starts_at': m.startsAt.toUtc().toIso8601String(),
      if (m.details['no_date'] == '1' && m.status == MatchStatus.upcoming) 'no_date': true,
      'venue': m.ground,
      'lead': leadSide,
      'a': {'name': m.teamA.isEmpty ? 'TBD' : m.teamA, 'score': scoreOf('A'), 'overs': oversOf('A')},
      'b': {'name': m.teamB.isEmpty ? 'TBD' : m.teamB, 'score': scoreOf('B'), 'overs': oversOf('B')},
      'line': line,
      'pom': ?pom?['name'],
    },
  };
}

String _ordinal(int n) {
  if (n % 100 >= 11 && n % 100 <= 13) return '${n}th';
  return switch (n % 10) { 1 => '${n}st', 2 => '${n}nd', 3 => '${n}rd', _ => '${n}th' };
}

/// The public page for a tournament: fixtures, tables, leaders and awards.
Map<String, dynamic> buildTournamentCard(
  Tournament t, {
  required String clubName,
  required List<MatchRecord> matches,
  required Map<String, PlayerStats> stats,
  required String Function(String id) playerName,
  required String Function(String id) teamOf,
  DateTime? now,
}) {
  final byId = {for (final m in matches) m.id: m};
  String score(int r, int w, int balls) => balls == 0 && r == 0 ? '' : '$r/$w';
  String overs(int balls) => balls == 0 ? '' : _overs(balls, 6);
  final linked = {
    for (final m in matches)
      if (m.tournamentId == t.id && m.fixtureId != null && m.status != MatchStatus.completed) m.fixtureId!: m
  };

  final fixtures = [
    for (final f in (List.of(t.fixtures)
      ..sort((a, b) {
        if (a.noDate != b.noDate) return a.noDate ? 1 : -1;
        return a.startsAt.compareTo(b.startsAt);
      })))
      () {
        final m = (f.matchId == null ? null : byId[f.matchId]) ?? linked[f.id];
        String result = '';
        if (f.status == 'done') {
          if (m != null && m.result.isNotEmpty) {
            result = m.result;
          } else if (f.winner == 'tie') {
            result = 'Match tied';
          } else if (f.winner == 'nr') {
            result = 'No result';
          } else if (f.winner != null) {
            result = '${t.teamName(f.winner!)} won';
          }
          if (m != null && m.result.isNotEmpty && m.superOvers == 0 && f.stage != 'group' && f.aRuns == f.bRuns &&
              f.winner != null && f.winner != 'tie' && f.winner != 'nr') {
            result = '${m.result}. ${t.teamName(f.winner!)} go through';
          }
        }
        return {
          'id': f.id,
          'stage': fixtureTitle(t, f),
          if (f.noDate) 'no_date': true,
          'a': f.teamA.isNotEmpty ? t.teamName(f.teamA) : f.srcA.isNotEmpty ? describeSource(t, f.srcA) : 'TBD',
          'b': f.teamB.isNotEmpty ? t.teamName(f.teamB) : f.srcB.isNotEmpty ? describeSource(t, f.srcB) : 'TBD',
          'starts_at': f.startsAt.toUtc().toIso8601String(),
          'venue': f.ground,
          'status': m?.status == MatchStatus.live ? 'live' : f.status,
          'a_score': score(f.aRuns, f.aWkts, f.aBalls),
          'a_overs': overs(f.aBalls),
          'b_score': score(f.bRuns, f.bWkts, f.bBalls),
          'b_overs': overs(f.bBalls),
          'result': result,
          if (m != null && m.isPublic) 'match_code': shortCode(m.id),
        };
      }(),
  ];

  final tables = [
    for (final g in tableGroups(t))
      if (t.fixtures.any((f) => isTableMatch(f) && f.group == g) || t.teams.where((x) => x.group == g).length > 1)
        {
          'group': g,
          'name': tableTitle(t, g),
          'rows': [
            for (final (k, r) in standings(t, g).indexed)
              {
                'pos': k + 1,
                'team': r.team.name,
                'p': r.p,
                'w': r.w,
                'l': r.l,
                'nr': r.nr + r.t,
                'pts': r.pts,
                'nrr': '${r.tally.nrr >= 0 ? '+' : '−'}${r.tally.nrr.abs().toStringAsFixed(3)}',
              }
          ],
        }
  ];

  List<Map<String, dynamic>> leaders(Board b, int Function(PlayerStats) v) => [
        for (final p in leaderboard(stats, b).where((p) => v(p) > 0).take(5))
          {'name': playerName(p.playerId), 'team': teamOf(p.playerId), 'value': v(p)}
      ];

  final champId = champion(t), runnerId = runnerUp(t);

  final awards = <Map<String, dynamic>>[];
  if (t.awardsPublished) {
    final picks = tournamentAwards(stats);
    String? pick(String key, String? auto) => t.awards[key] ?? auto;
    void add(String title, String? id, String line) {
      if (id == null) return;
      awards.add({'title': title, 'name': playerName(id), 'team': teamOf(id), 'line': line});
    }

    final pot = pick('pot', picks.playerOfTournament?.playerId);
    add('Player of the tournament', pot, pot == null ? '' : '${stats[pot]?.points ?? 0} pts');
    final tr = pick('top_runs', picks.topRuns?.playerId);
    add('Top run scorer', tr, tr == null ? '' : '${stats[tr]?.runs ?? 0} runs');
    final tw = pick('top_wickets', picks.topWickets?.playerId);
    add('Top wicket taker', tw, tw == null ? '' : '${stats[tw]?.wickets ?? 0} wickets');
    final bb = pick('best_bowling', picks.bestBowling?.playerId);
    add('Best bowling', bb, bb == null ? '' : stats[bb]?.bestBowling ?? '');
    final ms = pick('most_sixes', picks.mostSixes?.playerId);
    add('Most sixes', ms, ms == null ? '' : '${stats[ms]?.sixes ?? 0} sixes');
  }

  final played = t.fixtures.where((f) => f.status == 'done').length;
  final datedAll = [for (final f in t.fixtures) if (!f.noDate) f.startsAt];
  final last = datedAll.isEmpty ? t.startsOn : datedAll.reduce((a, b) => a.isAfter(b) ? a : b);
  final dates = '${DateFormat('d MMM').format(t.startsOn)} – ${DateFormat('d MMM yyyy').format(last)}';

  return {
    'v': publicCardVersion,
    'code': shortCode(t.id),
    'generated_at': (now ?? DateTime.now()).toUtc().toIso8601String(),
    'club': {'name': clubName, 'initials': initialsOf(clubName)},
    'name': t.name,
    'format': 'T${t.overs} ${t.ballType == 'hard' ? 'hard ball' : 'tape ball'}',
    'teams_count': t.teams.length,
    'dates': dates,
    'organiser': t.organiserName.isEmpty ? clubName : t.organiserName,
    'played': played,
    'total': t.fixtures.length,
    'fixtures': fixtures,
    'tables': tables,
    'top_runs': leaders(Board.runs, (p) => p.runs),
    'top_wickets': leaders(Board.wickets, (p) => p.wickets),
    if (champId != null) 'champion': t.teamName(champId),
    if (champId != null && runnerId != null) 'runner_up': t.teamName(runnerId),
    if (awards.isNotEmpty) 'awards': awards,
  };
}
