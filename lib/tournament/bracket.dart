import '../models/models.dart';
import 'schedule.dart';
import 'stages.dart' show fixtureTitle;

/// Fixture planning for tournaments: the group or league stage, then a
/// knockout bracket that runs all the way to the final.
///
/// Every knockout fixture says where its two teams come from:
///   `T:<teamId>`       a fixed team (straight knockout),
///   `G:<group>:<pos>`  a finishing place in a group or league (1 = top),
///   `W:<fixtureId>`    the winner of an earlier knockout match,
///   `L:<fixtureId>`    the loser of one (IPL Qualifier 2, losers bracket).
/// [resolveBracket] fills the teams in from those sources as results come
/// in, so winners move forward on their own up to the final.

/// Knockout stage names by the number of teams left in the round.
String stageForTeams(int teams) => switch (teams) {
      <= 2 => 'final',
      <= 4 => 'semi',
      <= 8 => 'quarter',
      <= 16 => 'r16',
      _ => 'r32',
    };

const knockoutStages = ['r32', 'r16', 'quarter', 'semi', 'final'];

/// Stage codes. 'group' and 'super' are table matches (points, NRR);
/// everything else is a knockout-style match: someone has to win it.
/// 'ko' is any knockout match with its own name in [Fixture.round]
/// (Qualifier 1, Eliminator, Pre semi, Losers round 2, 3rd place).
bool isKnockout(Fixture f) => f.stage != 'group' && f.stage != 'super';

/// True for a match that counts in a points table.
bool isTableMatch(Fixture f) => !isKnockout(f);

/// The formats the create screen offers, in its order. Each can be played
/// in groups or not; a league or a knockout in groups is saved as
/// 'groups_knockout', which tournaments made before keep too.
const tournamentFormats = [
  'knockout',
  'double_knockout',
  'league',
  'double_league',
  'ipl',
  'super',
  'custom',
];

/// Points tables: the groups of teams, then any Super league.
List<String> tableGroups(Tournament t) => [
      ...t.groups,
      for (final g in {for (final f in t.fixtures.where((f) => f.stage == 'super')) f.group})
        if (!t.groups.contains(g)) g,
    ];

/// Name of a Super league table ("Super 4").
String superName(Tournament t, String group) =>
    t.fixtures.where((f) => f.stage == 'super' && f.group == group && f.round.isNotEmpty).firstOrNull?.round ?? 'Super league';

int _nextPow2(int n) {
  var p = 1;
  while (p < n) {
    p *= 2;
  }
  return p;
}

/// Standard bracket order for [size] seeds (1-based), so that seeds 1 and 2
/// can only meet in the final: 8 -> 1,8,4,5,2,7,3,6.
List<int> bracketOrder(int size) {
  var order = [1];
  while (order.length < size) {
    final n = order.length * 2;
    order = [for (final s in order) ...[s, n + 1 - s]];
  }
  return order;
}

/// Times for [n] matches from [from]: 9:00 and 13:30 on each ground, then
/// the next day.
List<({DateTime at, String ground})> slotTimes(DateTime from, int n, List<String> grounds) {
  final s = _Slots(grounds, from);
  return [for (var i = 0; i < n; i++) s.next()];
}

/// Schedules matches a few a day: 9:00 and 13:30 on each ground.
class _Slots {
  final List<String> grounds;
  DateTime day;
  int used = 0;
  _Slots(this.grounds, DateTime from) : day = DateTime(from.year, from.month, from.day);
  int get _perDay => 2 * (grounds.isEmpty ? 1 : grounds.length);

  ({DateTime at, String ground}) next() {
    if (used >= _perDay) newDay();
    final g = grounds.isEmpty ? 1 : grounds.length;
    final half = used ~/ g;
    final at = DateTime(day.year, day.month, day.day, half == 0 ? 9 : 13, half == 0 ? 0 : 30);
    final ground = grounds.isEmpty ? '' : grounds[used % g];
    used++;
    return (at: at, ground: ground);
  }

  void newDay() {
    day = DateTime(day.year, day.month, day.day + 1);
    used = 0;
  }
}

/// Builds a knockout bracket for [seeds] (sources, best seed first). When the
/// count is not a power of two the top seeds get a bye into round two.
List<Fixture> buildBracket(
  List<String> seeds, {
  required DateTime from,
  List<String> grounds = const [],
  required String Function() newId,
}) {
  final n = seeds.length;
  if (n < 2) return [];
  final size = _nextPow2(n);
  final order = bracketOrder(size);
  final out = <Fixture>[];
  final slots = _Slots(grounds, from);

  // Round one: real matches, or a bye that passes the seed straight on.
  var current = <String>[];
  final roundOne = <Fixture>[];
  for (var i = 0; i < order.length; i += 2) {
    final a = order[i], b = order[i + 1];
    if (a > n || b > n) {
      current.add(seeds[(a > n ? b : a) - 1]);
      continue;
    }
    final f = Fixture(
      id: newId(),
      teamA: '',
      teamB: '',
      startsAt: from,
      stage: stageForTeams(size),
      group: '',
      srcA: seeds[a - 1],
      srcB: seeds[b - 1],
    );
    roundOne.add(f);
    current.add('W:${f.id}');
  }
  for (final f in roundOne) {
    final s = slots.next();
    f
      ..startsAt = s.at
      ..ground = s.ground;
  }
  out.addAll(roundOne);

  // Later rounds pair the slots in order until one team is left.
  var teamsLeft = size ~/ 2;
  while (current.length > 1) {
    slots.newDay();
    final next = <String>[];
    final isFinal = current.length == 2;
    for (var i = 0; i + 1 < current.length; i += 2) {
      final s = isFinal
          ? (at: DateTime(slots.day.year, slots.day.month, slots.day.day, 14), ground: grounds.isEmpty ? '' : grounds.first)
          : slots.next();
      final f = Fixture(
        id: newId(),
        teamA: '',
        teamB: '',
        startsAt: s.at,
        ground: s.ground,
        stage: stageForTeams(teamsLeft),
        group: '',
        srcA: current[i],
        srcB: current[i + 1],
      );
      out.add(f);
      next.add('W:${f.id}');
    }
    current = next;
    teamsLeft ~/= 2;
  }
  return out;
}

/// Seeds for the knockouts after a group stage: group winners first, then
/// runners-up and so on, ordered so no two teams from the same group meet
/// in the first knockout round where that can be avoided.
List<String> groupSeeds(List<String> groups, int perGroup) {
  final total = groups.length * perGroup;
  if (total < 2) return [];
  final size = _nextPow2(total);
  final order = bracketOrder(size);
  // Opponent of each seed in round one (null for a bye).
  final opp = <int, int>{};
  for (var i = 0; i < order.length; i += 2) {
    final a = order[i], b = order[i + 1];
    if (a <= total && b <= total) {
      opp[a] = b;
      opp[b] = a;
    }
  }
  final seeds = <String>[];
  final seedGroup = <String>[];
  for (var p = 1; p <= perGroup; p++) {
    // Try every rotation (and its reverse) of the group order for this
    // finishing place and keep the one with fewest same-group pairs.
    List<String>? best;
    var bestClash = 1 << 30;
    for (final rev in [false, true]) {
      for (var r = 0; r < groups.length; r++) {
        final g = [for (var i = 0; i < groups.length; i++) groups[(i + r) % groups.length]];
        final cand = rev ? g.reversed.toList() : g;
        var clash = 0;
        final trial = [...seedGroup, ...cand];
        for (var s = seedGroup.length + 1; s <= trial.length; s++) {
          final o = opp[s];
          if (o != null && o < s && trial[o - 1] == trial[s - 1]) clash++;
        }
        if (clash < bestClash) {
          bestClash = clash;
          best = cand;
        }
      }
      if (p == 1) break; // group winners keep A, B, C order
    }
    for (final g in best!) {
      seeds.add('G:$g:$p');
      seedGroup.add(g);
    }
  }
  return seeds;
}

/// Puts teams into [count] groups, one at a time round the groups
/// (A, B, C, A, B, C ...), so list order spreads strong sides.
void assignGroups(Tournament t, int count) {
  final names = [for (var i = 0; i < count; i++) String.fromCharCode(65 + i)];
  for (var i = 0; i < t.teams.length; i++) {
    t.teams[i].group = names[i % count];
  }
}

/// Makes every fixture for a new tournament, from the first group or league
/// match to the final.
///
/// - league: one round robin; then the top [Tournament.qualify] (0, 2, 4, 8)
///   play knockouts.
/// - groups_knockout: [Tournament.groupCount] groups; the top
///   [Tournament.qualify] of each go into the knockouts.
/// - knockout: every team in a bracket, seeded in the order listed.
/// - double league, double knockout and IPL style play in groups when the
///   teams are already split into groups (the create screen does that):
///   home and away in each group, then knockouts for the top
///   [Tournament.qualify] of each; groups, then a double knockout for the
///   top [Tournament.qualify] of each; two groups, then Qualifier 1 (the
///   group winners), the Eliminator (the runners-up), Qualifier 2 and the
///   final.
///
/// Teams already split into as many groups as the format needs (on the
/// create screen, or moved by hand) keep their groups.
///
/// With a [MatchSchedule] on [t] the matches then go into its daily slots
/// (see [planMatchDays]); without one they keep the old times, two a day.
void generateFixtures(Tournament t, DateTime start, List<String> grounds, {required String Function() newId}) {
  _generate(t, start, grounds, newId: newId);
  final sch = t.schedule;
  if (sch != null && t.fixtures.isNotEmpty) planMatchDays(t, sch, from: start, grounds: grounds);
}

void _generate(Tournament t, DateTime start, List<String> grounds, {required String Function() newId}) {
  t.fixtures = [];
  if (t.format == 'custom') return;
  final n = t.teams.length;
  if (n < 2) return;
  void split(int count) {
    final c = count.clamp(1, n < 4 ? 1 : n ~/ 2).toInt();
    if (t.groups.length != c) assignGroups(t, c);
  }

  void allInOne() {
    for (final tm in t.teams) {
      tm.group = 'A';
    }
  }

  if (t.format == 'knockout') {
    allInOne();
    t.fixtures = buildBracket([for (final tm in t.teams) 'T:${tm.id}'], from: start, grounds: grounds, newId: newId);
    return;
  }
  if (t.format == 'double_knockout') {
    if (t.groups.length > 1 && t.qualify > 0) {
      // Groups, then the top of each in a double knockout (none when the
      // count going through is not 4, 8 or 16).
      t.fixtures = roundRobin(t, start, grounds, newId: newId);
      final seeds = groupSeeds(t.groups, t.qualify.clamp(1, smallestGroup(t)).toInt());
      t.fixtures.addAll(buildDoubleKnockout(seeds, from: _dayAfter(t.fixtures, start, 2), grounds: grounds, newId: newId));
      return;
    }
    allInOne();
    t.fixtures = buildDoubleKnockout([for (final tm in t.teams) 'T:${tm.id}'], from: start, grounds: grounds, newId: newId);
    return;
  }
  split(switch (t.format) {
    'league' => 1,
    'ipl' => t.groups.length > 1 ? 2 : 1,
    'double_league' => t.groups.length,
    _ => t.groupCount,
  });
  t.fixtures = roundRobin(t, start, grounds, newId: newId);
  if (t.format == 'double_league') t.fixtures.addAll(secondLeg(t.fixtures, grounds: grounds, newId: newId));
  final next = _dayAfter(t.fixtures, start, 2);
  if (t.format == 'ipl') {
    if (n >= 4) t.fixtures.addAll(iplPlayoffs(t.groups.first, seeds: iplSeeds(t.groups), from: next, grounds: grounds, newId: newId));
    return;
  }
  if (t.format == 'super') {
    final per = t.qualify.clamp(1, smallestGroup(t)).toInt();
    final seeds = [for (var p = 1; p <= per; p++) for (final g in t.groups) 'G:$g:$p'];
    t.fixtures.addAll(superLeague(seeds, from: next, grounds: grounds, newId: newId));
    return;
  }
  final per = t.qualify.clamp(0, smallestGroup(t)).toInt();
  if (per == 0 || t.groups.length * per < 2) return;
  t.fixtures.addAll(buildBracket(groupSeeds(t.groups, per), from: next, grounds: grounds, newId: newId));
}

/// Teams in the smallest group of [t] (all of them with no groups).
int smallestGroup(Tournament t) => t.groups.isEmpty
    ? t.teams.length
    : t.groups.map((g) => t.teams.where((x) => x.group == g).length).reduce((a, b) => a < b ? a : b);

/// How many teams play the double knockout of [t]: all of them, or the top
/// [Tournament.qualify] of each group when it starts with groups.
int doubleKnockoutEntrants(Tournament t) =>
    t.groups.length > 1 && t.qualify > 0 ? t.groups.length * t.qualify.clamp(1, smallestGroup(t)).toInt() : t.teams.length;

/// True when every group match in [group] has a result.
bool groupFinished(Tournament t, String group) {
  final fs = t.fixtures.where((f) => isTableMatch(f) && f.group == group);
  return fs.isNotEmpty && fs.every((f) => f.status == 'done');
}

/// The team id a source points at, or '' while it is not known yet.
String resolveSource(Tournament t, String src) {
  if (src.startsWith('T:')) return src.substring(2);
  if (src.startsWith('G:')) {
    final p = src.split(':');
    if (p.length != 3) return '';
    final g = p[1], pos = int.tryParse(p[2]) ?? 0;
    if (!groupFinished(t, g)) return '';
    final rows = standings(t, g);
    return pos >= 1 && pos <= rows.length ? rows[pos - 1].team.id : '';
  }
  if (src.startsWith('W:') || src.startsWith('L:')) {
    final f = t.fixtures.where((x) => x.id == src.substring(2)).firstOrNull;
    if (f == null || f.status != 'done') return '';
    final w = f.winner ?? '';
    if (w != f.teamA && w != f.teamB) return '';
    return src.startsWith('W:') ? w : (w == f.teamA ? f.teamB : f.teamA);
  }
  return '';
}

/// "1st", "2nd", "3rd", "11th", "22nd".
String ordinal(int n) {
  if (n % 100 >= 11 && n % 100 <= 13) return '${n}th';
  return switch (n % 10) { 1 => '${n}st', 2 => '${n}nd', 3 => '${n}rd', _ => '${n}th' };
}

/// What a source means, in the words cricket uses, for matches whose teams
/// are not known yet: "Group A winner", "Group B runner-up", "3rd in League",
/// "1st in Super 4", "Winner of Semi-final 1", "Loser of Qualifier 1".
String describeSource(Tournament t, String src) {
  if (src.startsWith('T:')) return t.teamName(src.substring(2));
  if (src.startsWith('G:')) {
    final p = src.split(':');
    if (p.length != 3) return 'TBD';
    final g = p[1], pos = int.tryParse(p[2]) ?? 1;
    if (!t.groups.contains(g)) return '${ordinal(pos)} in ${superName(t, g)}';
    if (t.groups.length < 2) return '${ordinal(pos)} in League';
    return switch (pos) { 1 => 'Group $g winner', 2 => 'Group $g runner-up', _ => 'Group $g ${ordinal(pos)}' };
  }
  if (src.startsWith('W:') || src.startsWith('L:')) {
    final f = t.fixtures.where((x) => x.id == src.substring(2)).firstOrNull;
    if (f == null) return 'TBD';
    return '${src.startsWith('W:') ? 'Winner' : 'Loser'} of ${fixtureTitle(t, f)}';
  }
  return 'TBD';
}

/// "SF 1", "QF 3", "R16 2", "Final".
String shortStage(Tournament t, Fixture f) {
  if (f.round.isNotEmpty && isKnockout(f)) {
    // "Qualifier 1" names one match; "Pre semi" with two matches gets a number.
    final same = t.fixtures.where((x) => x.round == f.round && x.stage == f.stage).toList()
      ..sort((a, b) => a.startsAt.compareTo(b.startsAt));
    if (same.length < 2) return f.round;
    // "Semi-final 2", but "Round 1, match 2" when the name ends in a number.
    final n = same.indexOf(f) + 1;
    // A no-break space keeps "match 2" on one line.
    return RegExp(r'\d$').hasMatch(f.round) ? '${f.round}, match\u00A0$n' : '${f.round} $n';
  }
  if (f.stage == 'final') return 'Final';
  if (f.stage == 'super') return superName(t, f.group);
  final same = t.fixtures.where((x) => x.stage == f.stage).toList()
    ..sort((a, b) {
      final c = a.startsAt.compareTo(b.startsAt);
      return c != 0 ? c : t.fixtures.indexOf(a).compareTo(t.fixtures.indexOf(b));
    });
  final n = same.indexOf(f) + 1;
  final code = switch (f.stage) { 'semi' => 'SF', 'quarter' => 'QF', 'r16' => 'R16', 'r32' => 'R32', _ => f.stage };
  return '$code $n';
}

/// Fills knockout teams from their sources. Only matches that have not
/// started change, so a corrected group result re-seeds the bracket but a
/// knockout match already being played keeps its teams. Returns true when
/// something changed.
bool resolveBracket(Tournament t) {
  var changed = false;
  // Matches feed later matches (and Super leagues feed finals), so repeat
  // until nothing moves. Each pass fills at least one more round.
  final fed = t.fixtures.where((f) => f.srcA.isNotEmpty || f.srcB.isNotEmpty).toList();
  for (var pass = 0; pass <= fed.length; pass++) {
    var moved = false;
    for (final f in fed) {
      if (f.status != 'scheduled' || f.matchId != null) continue;
      final a = f.srcA.isEmpty ? f.teamA : resolveSource(t, f.srcA);
      final b = f.srcB.isEmpty ? f.teamB : resolveSource(t, f.srcB);
      if (a != f.teamA || b != f.teamB) {
        f
          ..teamA = a
          ..teamB = b;
        moved = true;
      }
    }
    if (!moved) break;
    changed = true;
  }
  return changed;
}

/// Tournaments made by older versions had knockout slots with no sources
/// (two semis and a final, or only a first knockout round). Gives them
/// sources and adds any missing rounds up to the final. Returns true when
/// something changed.
bool upgradeBracket(Tournament t, {required String Function() newId}) {
  // Only tournaments from older versions: one built as it goes, or with
  // stages this version added (named rounds, Super leagues, matches with
  // no date), is never changed behind the organiser's back.
  if (t.open || t.fixtures.any((f) => f.round.isNotEmpty || f.stage == 'ko' || f.stage == 'super' || f.noDate)) {
    return false;
  }
  final ko = t.fixtures.where(isKnockout).toList();
  if (ko.isEmpty || ko.any((f) => f.srcA.isNotEmpty || f.srcB.isNotEmpty)) return false;
  if (t.format == 'groups_knockout') {
    final semis = ko.where((f) => f.stage == 'semi').toList();
    final fin = ko.where((f) => f.stage == 'final').firstOrNull;
    if (semis.length != 2 || fin == null) return false;
    final gs = t.groups;
    if (gs.length >= 2) {
      semis[0]..srcA = 'G:${gs[0]}:1'..srcB = 'G:${gs[1]}:2';
      semis[1]..srcA = 'G:${gs[1]}:1'..srcB = 'G:${gs[0]}:2';
    } else {
      semis[0]..srcA = 'G:${gs[0]}:1'..srcB = 'G:${gs[0]}:4';
      semis[1]..srcA = 'G:${gs[0]}:2'..srcB = 'G:${gs[0]}:3';
    }
    fin
      ..srcA = 'W:${semis[0].id}'
      ..srcB = 'W:${semis[1].id}';
    t.qualify = gs.length >= 2 ? 2 : 4;
    t.groupCount = gs.length;
    return true;
  }
  if (t.format == 'knockout') {
    // The first round exists; mark its teams and build the rest.
    final first = ko.toList()..sort((a, b) => a.startsAt.compareTo(b.startsAt));
    for (final f in first) {
      f
        ..srcA = f.teamA.isEmpty ? '' : 'T:${f.teamA}'
        ..srcB = f.teamB.isEmpty ? '' : 'T:${f.teamB}';
    }
    final playing = {for (final f in first) ...[f.teamA, f.teamB]};
    final seeds = [
      for (final f in first) 'W:${f.id}',
      // A team left out by an odd count gets a bye into round two.
      for (final tm in t.teams)
        if (!playing.contains(tm.id)) 'T:${tm.id}',
    ];
    final last = first.last.startsAt;
    t.fixtures.addAll(_laterRounds(seeds, DateTime(last.year, last.month, last.day + 1), newId));
    return true;
  }
  return false;
}

/// Pairs [seeds] in order round after round down to a final (no reseeding).
List<Fixture> _laterRounds(List<String> seeds, DateTime from, String Function() newId) {
  if (seeds.length < 2) return [];
  return buildBracket(seeds, from: from, newId: newId);
}

/// The champion's team id once the final has a winner.
String? champion(Tournament t) {
  final fin = _final(t);
  if (fin != null) {
    final w = fin.winner ?? '';
    return w == fin.teamA || w == fin.teamB ? w : null;
  }
  // A league with no knockouts: top of the table once every match is done
  // (a tournament built as it goes waits until the organiser finishes it).
  if (_leagueDone(t)) {
    final rows = standings(t, t.groups.first);
    return rows.isEmpty ? null : rows.first.team.id;
  }
  return null;
}

/// The beaten finalist, once the final has a winner.
String? runnerUp(Tournament t) {
  final fin = _final(t);
  if (fin != null) {
    final w = fin.winner ?? '';
    if (w == fin.teamA) return fin.teamB;
    if (w == fin.teamB) return fin.teamA;
    return null;
  }
  if (_leagueDone(t)) {
    final rows = standings(t, t.groups.first);
    return rows.length < 2 ? null : rows[1].team.id;
  }
  return null;
}

bool _leagueDone(Tournament t) =>
    !t.open && !t.fixtures.any(isKnockout) && t.groups.length == 1 && groupFinished(t, t.groups.first);

/// The final once it has been played: the last match marked 'final'.
Fixture? _final(Tournament t) {
  final fs = t.fixtures.where((f) => f.stage == 'final').toList()..sort((a, b) => a.startsAt.compareTo(b.startsAt));
  return fs.isEmpty || fs.last.status != 'done' ? null : fs.last;
}

/// Third place, where the format decides one: the winner of a 3rd place
/// match, the loser of IPL Qualifier 2, or the loser of the losers final.
String? thirdPlace(Tournament t) {
  final third = t.fixtures.where((f) => f.round.toLowerCase().contains('3rd') && f.status == 'done').firstOrNull;
  if (third != null) {
    final w = third.winner ?? '';
    return w == third.teamA || w == third.teamB ? w : null;
  }
  final fin = _final(t);
  if (fin == null) return null;
  // The match whose winner went into the final from the weaker side.
  for (final src in [fin.srcB, fin.srcA]) {
    if (!src.startsWith('W:')) continue;
    final f = t.fixtures.where((x) => x.id == src.substring(2)).firstOrNull;
    if (f == null || f.stage == 'final' || f.status != 'done' || f.round.isEmpty) continue;
    final l = resolveSource(t, 'L:${f.id}');
    if (l.isNotEmpty && (f.round.startsWith('Qualifier 2') || f.round.startsWith('Losers'))) return l;
  }
  return null;
}

/// A knockout match that ended level (or with no result) needs someone to
/// say who goes through: super over, bowl-out or toss.
bool needsDecider(Fixture f) =>
    isKnockout(f) && f.status == 'done' && (f.winner == null || f.winner == 'tie' || f.winner == 'nr');

/// One line on how the fixtures will run, for the create screen.
String planSummary({required String format, required int teams, required int groups, required int qualify}) {
  if (teams < 2) return '';
  int rr(int n) => n * (n - 1) ~/ 2;
  String ko(int n) {
    if (n < 2) return '';
    final size = _nextPow2(n);
    final rounds = <String>[];
    for (var k = size; k >= 2; k ~/= 2) {
      rounds.add(switch (stageForTeams(k)) {
        'final' => 'final',
        'semi' => 'semi-finals',
        'quarter' => 'quarter-finals',
        'r16' => 'round of 16',
        _ => 'round of 32',
      });
    }
    final byes = size - n;
    return '${rounds.join(', ')}${byes > 0 ? ' ($byes ${byes == 1 ? 'bye' : 'byes'} for the top seeds)' : ''}';
  }

  if (format == 'knockout') return 'Knockout: ${ko(teams)}. ${teams - 1} matches.';
  final g = format == 'league' ? 1 : groups.clamp(1, teams ~/ 2).toInt();
  var groupMatches = 0;
  var smallest = teams;
  for (var i = 0; i < g; i++) {
    final n = teams ~/ g + (i < teams % g ? 1 : 0);
    groupMatches += rr(n);
    if (n < smallest) smallest = n;
  }
  final per = qualify.clamp(0, smallest).toInt();
  final through = g * per;
  final first = format == 'league' ? '$groupMatches league matches' : '$g groups, $groupMatches group matches';
  if (through < 2) return '$first. Top of the table wins.';
  return '$first, then ${ko(through)}. ${groupMatches + through - 1} matches in all.';
}

// ------------------------------------------------------------ more formats

/// Midnight [days] after the last of [fs] (or [start] when there are none).
DateTime _dayAfter(List<Fixture> fs, DateTime start, int days) {
  final last = fs.isEmpty ? start : fs.map((f) => f.startsAt).reduce((a, b) => a.isAfter(b) ? a : b);
  return DateTime(last.year, last.month, last.day + days);
}

/// The return matches of a double league: every pairing again with the
/// sides swapped, starting the day after the first leg ends.
List<Fixture> secondLeg(List<Fixture> first, {List<String> grounds = const [], required String Function() newId}) {
  final slots = _Slots(grounds, _dayAfter(first, DateTime.now(), 1));
  return [
    for (final f in first)
      () {
        final s = slots.next();
        return Fixture(id: newId(), teamA: f.teamB, teamB: f.teamA, startsAt: s.at, ground: s.ground, group: f.group);
      }(),
  ];
}

/// The four places that play the IPL playoffs, best first: the top four of
/// one table, or with two groups the winners, then the runners-up.
List<String> iplSeeds(List<String> groups) => groups.length == 2
    ? ['G:${groups[0]}:1', 'G:${groups[1]}:1', 'G:${groups[0]}:2', 'G:${groups[1]}:2']
    : [for (var p = 1; p <= 4; p++) 'G:${groups.isEmpty ? 'A' : groups.first}:$p'];

/// IPL playoffs from a league table [group] (or the four [seeds] places,
/// best first): Qualifier 1 (1st v 2nd) and
/// the Eliminator (3rd v 4th), then Qualifier 2 (loser of Q1 v winner of the
/// Eliminator), then the final (winner of Q1 v winner of Q2).
List<Fixture> iplPlayoffs(String group,
    {List<String>? seeds, required DateTime from, List<String> grounds = const [], required String Function() newId}) {
  final g = grounds.isEmpty ? '' : grounds.first;
  final s = seeds ?? [for (var p = 1; p <= 4; p++) 'G:$group:$p'];
  DateTime at(int day, int hour) => DateTime(from.year, from.month, from.day + day, hour);
  final q1 = Fixture(
      id: newId(), teamA: '', teamB: '', startsAt: at(0, 14), ground: g, stage: 'ko', group: '',
      round: 'Qualifier 1', srcA: s[0], srcB: s[1]);
  final el = Fixture(
      id: newId(), teamA: '', teamB: '', startsAt: at(1, 14), ground: g, stage: 'ko', group: '',
      round: 'Eliminator', srcA: s[2], srcB: s[3]);
  final q2 = Fixture(
      id: newId(), teamA: '', teamB: '', startsAt: at(2, 14), ground: g, stage: 'ko', group: '',
      round: 'Qualifier 2', srcA: 'L:${q1.id}', srcB: 'W:${el.id}');
  final fin = Fixture(
      id: newId(), teamA: '', teamB: '', startsAt: at(4, 14), ground: g, stage: 'final', group: '',
      round: 'Final', srcA: 'W:${q1.id}', srcB: 'W:${q2.id}');
  return [q1, el, q2, fin];
}

/// A Super league for [seeds] (finishing places in the groups): everyone
/// plays everyone once, then 1st and 2nd of the Super table meet in the final.
List<Fixture> superLeague(List<String> seeds,
    {required DateTime from,
    List<String> grounds = const [],
    required String Function() newId,
    String group = 'S',
    String? name,
    bool withFinal = true}) {
  if (seeds.length < 2) return [];
  name ??= 'Super ${seeds.length}';
  final slots = _Slots(grounds, from);
  final out = <Fixture>[];
  final ids = [...seeds];
  if (ids.length.isOdd) ids.add('BYE');
  final n = ids.length;
  for (var round = 0; round < n - 1; round++) {
    for (var k = 0; k < n ~/ 2; k++) {
      final a = ids[k], b = ids[n - 1 - k];
      if (a == 'BYE' || b == 'BYE') continue;
      final s = slots.next();
      out.add(Fixture(
          id: newId(), teamA: '', teamB: '', startsAt: s.at, ground: s.ground, stage: 'super', group: group,
          round: name, srcA: a, srcB: b));
    }
    ids.insert(1, ids.removeLast());
  }
  if (withFinal && seeds.length > 2) {
    final last = _dayAfter(out, from, 2);
    out.add(Fixture(
        id: newId(), teamA: '', teamB: '', startsAt: DateTime(last.year, last.month, last.day, 14),
        ground: grounds.isEmpty ? '' : grounds.first, stage: 'final', group: '', round: 'Final',
        srcA: 'G:$group:1', srcB: 'G:$group:2'));
  }
  return out;
}

/// Team counts a double knockout can have.
bool doubleKnockoutFits(int teams) => teams == 4 || teams == 8 || teams == 16;

/// Double knockout (double elimination) for 4, 8 or 16 [seeds]: lose once
/// and you drop into the losers bracket, lose twice and you are out. The
/// winners bracket champion meets the losers bracket champion in the
/// grand final.
List<Fixture> buildDoubleKnockout(List<String> seeds,
    {required DateTime from, List<String> grounds = const [], required String Function() newId}) {
  final n = seeds.length;
  if (!doubleKnockoutFits(n)) return [];
  final order = bracketOrder(n);
  final out = <Fixture>[];
  final slots = _Slots(grounds, from);
  var rounds = 0;
  for (var k = n; k > 1; k ~/= 2) {
    rounds++;
  }

  Fixture add(String round, String a, String b, {String stage = 'ko'}) {
    final s = slots.next();
    final f = Fixture(
        id: newId(), teamA: '', teamB: '', startsAt: s.at, ground: s.ground, stage: stage, group: '',
        round: round, srcA: a, srcB: b);
    out.add(f);
    return f;
  }

  // Winners bracket, round by round.
  final wb = <List<Fixture>>[];
  var current = [for (final s in order) seeds[s - 1]];
  for (var r = 1; r <= rounds; r++) {
    final name = r == rounds ? 'Winners final' : 'Round $r';
    final ms = [for (var i = 0; i + 1 < current.length; i += 2) add(name, current[i], current[i + 1])];
    wb.add(ms);
    current = [for (final m in ms) 'W:${m.id}'];
    slots.newDay();
  }
  // Losers bracket: losers of winners round 1 play each other, then each
  // later winners round drops its losers in against the survivors.
  var lbRound = 1;
  String lbName(bool last) => last ? 'Losers final' : 'Losers round $lbRound';
  final first = wb.first;
  var lb = <String>[];
  if (first.length == 1) {
    lb = ['L:${first.first.id}'];
  } else {
    final ms = [
      for (var i = 0; i + 1 < first.length; i += 2)
        add(lbName(false), 'L:${first[i].id}', 'L:${first[i + 1].id}')
    ];
    lb = [for (final m in ms) 'W:${m.id}'];
    lbRound++;
    slots.newDay();
  }
  for (var r = 2; r <= rounds; r++) {
    // Reversed so teams don't meet the side that just beat them.
    final drop = [for (final m in wb[r - 1].reversed) 'L:${m.id}'];
    final last = r == rounds;
    final ms = [for (var i = 0; i < lb.length; i++) add(lbName(last && lb.length == 1), lb[i], drop[i])];
    lb = [for (final m in ms) 'W:${m.id}'];
    lbRound++;
    slots.newDay();
    if (lb.length > 1) {
      final cs = [
        for (var i = 0; i + 1 < lb.length; i += 2) add(lbName(false), lb[i], lb[i + 1])
      ];
      lb = [for (final m in cs) 'W:${m.id}'];
      lbRound++;
      slots.newDay();
    }
  }
  add('Grand final', 'W:${wb.last.first.id}', lb.first, stage: 'final');
  return out;
}

/// One line on how a format runs, for formats [planSummary] doesn't cover.
String formatSummary({required String format, required int teams, required int groups, required int qualify}) {
  int rr(int n) => n * (n - 1) ~/ 2;
  final g = teams < 4 ? 1 : groups.clamp(1, teams ~/ 2).toInt();
  var gm = 0, smallest = teams;
  for (var i = 0; i < g; i++) {
    final k = teams ~/ g + (i < teams % g ? 1 : 0);
    gm += rr(k);
    if (k < smallest) smallest = k;
  }
  switch (format) {
    case 'custom':
      return '${g > 1 ? '$g groups. ' : ''}No matches yet. Add stages and matches yourself, before or during the tournament.';
    case 'double_knockout':
      if (g > 1) {
        final through = g * qualify.clamp(1, smallest).toInt();
        if (!doubleKnockoutFits(through)) return 'Double knockout needs 4, 8 or 16 teams going through. With these groups $through go through.';
        return '$g groups ($gm matches), then the top ${qualify.clamp(1, smallest)} of each play a double knockout. ${gm + 2 * through - 2} matches in all.';
      }
      if (!doubleKnockoutFits(teams)) return 'Double knockout needs 4, 8 or 16 teams. You have $teams.';
      return 'Winners and losers brackets, then a grand final. ${2 * teams - 2} matches in all.';
    case 'double_league':
      if (teams < 2) return '';
      if (g > 1) {
        final per = qualify.clamp(1, smallest).toInt();
        final through = g * per;
        return '$g groups, home and away (${2 * gm} matches), then knockouts for the top $per of each. ${2 * gm + through - 1} matches in all.';
      }
      final l = 2 * rr(teams);
      final per = qualify.clamp(0, teams).toInt();
      return per < 2
          ? '$l league matches, home and away. Top of the table wins.'
          : '$l league matches, home and away, then knockouts for the top $per. ${l + per - 1} matches in all.';
    case 'ipl':
      if (teams < 4) return 'League + playoffs needs at least 4 teams.';
      if (g > 1) {
        final m = rr(teams ~/ 2) + rr(teams - teams ~/ 2);
        return '2 groups ($m matches), then Qualifier 1 (the group winners), the Eliminator (the runners-up), Qualifier 2 and the Final. ${m + 4} matches in all.';
      }
      return '${rr(teams)} league matches, then Qualifier 1, Eliminator, Qualifier 2 and the Final. ${rr(teams) + 4} matches in all.';
    case 'super':
      final through = g * qualify.clamp(1, smallest).toInt();
      final first = g > 1 ? '$g groups ($gm matches)' : 'A league ($gm matches)';
      return '$first, then a Super $through league (${rr(through)} matches) and the final. ${gm + rr(through) + (through > 2 ? 1 : 0)} matches in all.';
    default:
      return planSummary(format: format, teams: teams, groups: groups, qualify: qualify);
  }
}
