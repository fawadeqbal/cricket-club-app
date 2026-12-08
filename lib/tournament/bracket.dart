import '../models/models.dart';

/// Fixture planning for tournaments: the group or league stage, then a
/// knockout bracket that runs all the way to the final.
///
/// Every knockout fixture says where its two teams come from:
///   `T:<teamId>`       a fixed team (straight knockout),
///   `G:<group>:<pos>`  a finishing place in a group (1 = top),
///   `W:<fixtureId>`    the winner of an earlier knockout match.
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

bool isKnockout(Fixture f) => f.stage != 'group';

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
void generateFixtures(Tournament t, DateTime start, List<String> grounds, {required String Function() newId}) {
  t.fixtures = [];
  if (t.format == 'knockout') {
    for (final tm in t.teams) {
      tm.group = 'A';
    }
    t.fixtures = buildBracket([for (final tm in t.teams) 'T:${tm.id}'],
        from: start, grounds: grounds, newId: newId);
    return;
  }
  final groupCount = t.format == 'league' ? 1 : t.groupCount.clamp(1, t.teams.length ~/ 2).toInt();
  assignGroups(t, groupCount < 1 ? 1 : groupCount);
  t.fixtures = roundRobin(t, start, grounds, newId: newId);
  final smallest = t.groups.map((g) => t.teams.where((x) => x.group == g).length).reduce((a, b) => a < b ? a : b);
  final per = t.qualify.clamp(0, smallest).toInt();
  if (per == 0 || t.groups.length * per < 2) return;
  final last = t.fixtures.isEmpty
      ? start
      : t.fixtures.map((f) => f.startsAt).reduce((a, b) => a.isAfter(b) ? a : b);
  t.fixtures.addAll(buildBracket(groupSeeds(t.groups, per),
      from: DateTime(last.year, last.month, last.day + 2), grounds: grounds, newId: newId));
}

/// True when every group match in [group] has a result.
bool groupFinished(Tournament t, String group) {
  final fs = t.fixtures.where((f) => f.stage == 'group' && f.group == group);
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
  if (src.startsWith('W:')) {
    final f = t.fixtures.where((x) => x.id == src.substring(2)).firstOrNull;
    if (f == null || f.status != 'done') return '';
    final w = f.winner ?? '';
    return w == f.teamA || w == f.teamB ? w : '';
  }
  return '';
}

/// What a source means, for fixtures whose teams are not known yet:
/// "Winner Group A", "2nd Group B", "Winner SF 1".
String describeSource(Tournament t, String src) {
  if (src.startsWith('T:')) return t.teamName(src.substring(2));
  if (src.startsWith('G:')) {
    final p = src.split(':');
    final pos = int.tryParse(p.last) ?? 0;
    final place = switch (pos) { 1 => 'Winner', 2 => '2nd', 3 => '3rd', _ => '${pos}th' };
    return t.groups.length > 1 ? '$place Group ${p[1]}' : (pos == 1 ? 'League 1st' : 'League $place');
  }
  if (src.startsWith('W:')) {
    final f = t.fixtures.where((x) => x.id == src.substring(2)).firstOrNull;
    if (f == null) return 'TBD';
    return 'Winner ${shortStage(t, f)}';
  }
  return 'TBD';
}

/// "SF 1", "QF 3", "R16 2", "Final".
String shortStage(Tournament t, Fixture f) {
  if (f.stage == 'final') return 'Final';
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
  // Rounds feed later rounds, so go in bracket order.
  final ko = t.fixtures.where(isKnockout).toList()
    ..sort((a, b) => knockoutStages.indexOf(a.stage).compareTo(knockoutStages.indexOf(b.stage)));
  for (final f in ko) {
    if (f.srcA.isEmpty && f.srcB.isEmpty) continue;
    if (f.status != 'scheduled' || f.matchId != null) continue;
    final a = f.srcA.isEmpty ? f.teamA : resolveSource(t, f.srcA);
    final b = f.srcB.isEmpty ? f.teamB : resolveSource(t, f.srcB);
    if (a != f.teamA || b != f.teamB) {
      f
        ..teamA = a
        ..teamB = b;
      changed = true;
    }
  }
  return changed;
}

/// Tournaments made by older versions had knockout slots with no sources
/// (two semis and a final, or only a first knockout round). Gives them
/// sources and adds any missing rounds up to the final. Returns true when
/// something changed.
bool upgradeBracket(Tournament t, {required String Function() newId}) {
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
  final fin = t.fixtures.where((f) => f.stage == 'final' && f.status == 'done').firstOrNull;
  if (fin != null) {
    final w = fin.winner ?? '';
    return w == fin.teamA || w == fin.teamB ? w : null;
  }
  // A league with no knockouts: top of the table once every match is done.
  if (!t.fixtures.any(isKnockout) && t.groups.length == 1 && groupFinished(t, t.groups.first)) {
    final rows = standings(t, t.groups.first);
    return rows.isEmpty ? null : rows.first.team.id;
  }
  return null;
}

/// The beaten finalist, once the final has a winner.
String? runnerUp(Tournament t) {
  final fin = t.fixtures.where((f) => f.stage == 'final' && f.status == 'done').firstOrNull;
  if (fin != null) {
    final w = fin.winner ?? '';
    if (w == fin.teamA) return fin.teamB;
    if (w == fin.teamB) return fin.teamA;
    return null;
  }
  if (!t.fixtures.any(isKnockout) && t.groups.length == 1 && groupFinished(t, t.groups.first)) {
    final rows = standings(t, t.groups.first);
    return rows.length < 2 ? null : rows[1].team.id;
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
