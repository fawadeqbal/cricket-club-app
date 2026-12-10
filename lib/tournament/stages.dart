import '../models/models.dart';
import 'bracket.dart';

/// Stages as the organiser sees them: the league or each group, a Super
/// league, and each named knockout round (Qualifier 1, Pre semi, Final).
/// Built from the fixtures themselves, so any change to the schedule shows
/// at once.
class StageInfo {
  /// 'group:A', 'super:S', 'round:Qualifier 1' or 'stage:semi' (older
  /// fixtures without a round name).
  final String key;
  final String name;
  final bool table;
  final List<Fixture> fixtures;
  StageInfo(this.key, this.name, this.table, this.fixtures);

  int get played => fixtures.where((f) => f.status == 'done').length;
  bool get started => fixtures.any((f) => f.status != 'scheduled' || f.matchId != null);

  /// Earliest date with a date set, for ordering.
  DateTime? get first {
    DateTime? d;
    for (final f in fixtures) {
      if (f.noDate) continue;
      if (d == null || f.startsAt.isBefore(d)) d = f.startsAt;
    }
    return d;
  }
}

/// The key of the stage a fixture belongs to.
String stageKey(Fixture f) {
  if (f.stage == 'group') return 'group:${f.group}';
  if (f.stage == 'super') return 'super:${f.group}';
  if (f.round.isNotEmpty) return 'round:${f.round}';
  return 'stage:${f.stage}';
}

/// English name of a knockout stage code from older versions.
String legacyStageName(String stage) => switch (stage) {
      'final' => 'Final',
      'semi' => 'Semi-final',
      'quarter' => 'Quarter-final',
      'r16' => 'Round of 16',
      'r32' => 'Round of 32',
      'ko' => 'Knockout',
      _ => stage,
    };

/// Name of the stage a fixture belongs to: "League", "Group A", "Super 4",
/// "Qualifier 1", "Semi-final".
String stageTitle(Tournament t, Fixture f) {
  if (f.stage == 'group') return t.groups.length > 1 ? 'Group ${f.group}' : 'League';
  if (f.stage == 'super') return superName(t, f.group);
  if (f.round.isNotEmpty) return f.round;
  return legacyStageName(f.stage);
}

/// Name of a points table: "League", "Group A" or "Super 4".
String tableTitle(Tournament t, String group) =>
    t.groups.contains(group) ? (t.groups.length > 1 ? 'Group $group' : 'League') : superName(t, group);

/// Name of one match: "League", "Group A", "Semi-final 2", "Pre semi 1",
/// "Qualifier 1", "Final".
String fixtureTitle(Tournament t, Fixture f) {
  if (isTableMatch(f)) return stageTitle(t, f);
  if (f.round.isNotEmpty) return shortStage(t, f);
  if (f.stage == 'final') return 'Final';
  final n = shortStage(t, f).split(' ').last;
  return '${legacyStageName(f.stage)} $n';
}

/// Formats whose teams play in a points table first.
bool formatHasTable(String format) => !{'knockout', 'double_knockout', 'custom'}.contains(format);

/// True when [t] starts with points tables: a table format, or any format
/// played in groups (a double knockout or a custom tournament in groups).
bool hasTables(Tournament t) => formatHasTable(t.format) || t.groups.length > 1;

/// Every stage in order: by the date of its first match, tables first on
/// a tie. Groups with no matches yet still show for table formats, so a
/// tournament started without a plan lists its league.
List<StageInfo> stagesOf(Tournament t) {
  final by = <String, StageInfo>{};
  for (final f in t.fixtures) {
    final k = stageKey(f);
    by.putIfAbsent(k, () => StageInfo(k, stageTitle(t, f), isTableMatch(f), [])).fixtures.add(f);
  }
  if (hasTables(t)) {
    for (final g in t.groups.isEmpty ? const ['A'] : t.groups) {
      by.putIfAbsent('group:$g', () => StageInfo('group:$g', t.groups.length > 1 ? 'Group $g' : 'League', true, []));
    }
  }
  final far = DateTime(9999);
  final list = by.values.toList();
  final pos = {for (final (i, st) in list.indexed) st.key: i};
  list.sort((a, b) {
    final c = (a.first ?? (a.fixtures.isEmpty && a.table ? DateTime(0) : far))
        .compareTo(b.first ?? (b.fixtures.isEmpty && b.table ? DateTime(0) : far));
    if (c != 0) return c;
    if (a.table != b.table) return a.table ? -1 : 1;
    return pos[a.key]!.compareTo(pos[b.key]!);
  });
  for (final st in list) {
    st.fixtures.sort((a, b) {
      if (a.noDate != b.noDate) return a.noDate ? 1 : -1;
      return a.startsAt.compareTo(b.startsAt);
    });
  }
  return list;
}

// ------------------------------------------------------------ schedule checks

/// Something worth a second look before saving a match's time or teams.
class ScheduleIssue {
  /// 'same_team', 'ground_clash', 'team_twice', 'feeds_later'
  final String kind;
  final Map<String, Object> args;
  const ScheduleIssue(this.kind, [this.args = const {}]);
}

/// Checks [f] against the rest of [t]: the same team on both sides,
/// another match on the same ground at the same time, a team playing twice
/// that day, or a slot that waits for a match played later.
List<ScheduleIssue> scheduleIssues(Tournament t, Fixture f) {
  final out = <ScheduleIssue>[];
  if (f.teamA.isNotEmpty && f.teamA == f.teamB) out.add(const ScheduleIssue('same_team'));
  if (f.srcA.isNotEmpty && f.srcA == f.srcB) out.add(const ScheduleIssue('same_team'));
  if (f.noDate) return out;
  bool sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;
  for (final o in t.fixtures) {
    if (o.id == f.id || o.noDate) continue;
    if (f.ground.isNotEmpty && o.ground == f.ground && o.startsAt == f.startsAt) {
      out.add(ScheduleIssue('ground_clash', {'match': fixtureTitle(t, o), 'ground': f.ground}));
    }
    if (sameDay(o.startsAt, f.startsAt)) {
      for (final id in {f.teamA, f.teamB}) {
        if (id.isNotEmpty && (o.teamA == id || o.teamB == id)) {
          out.add(ScheduleIssue('team_twice', {'team': t.teamName(id), 'match': fixtureTitle(t, o)}));
        }
      }
    }
  }
  for (final src in [f.srcA, f.srcB]) {
    if (!src.startsWith('W:') && !src.startsWith('L:')) continue;
    final o = t.fixtures.where((x) => x.id == src.substring(2)).firstOrNull;
    if (o == null) continue;
    if (o.noDate || !o.startsAt.isBefore(f.startsAt)) {
      out.add(ScheduleIssue('feeds_later', {'match': fixtureTitle(t, o)}));
    }
  }
  return out;
}

// ------------------------------------------------------------ stage changes

/// A ready-made stage for the "Add stage" sheet.
class StagePreset {
  final String id, name, code;
  final int matches;
  final bool table;
  const StagePreset(this.id, this.name, this.code, this.matches, {this.table = false});
}

const stagePresets = [
  StagePreset('r32', 'Round of 32', 'r32', 16),
  StagePreset('pre_quarter', 'Pre-quarter final', 'r16', 8),
  StagePreset('quarter', 'Quarter-final', 'quarter', 4),
  StagePreset('pre_semi', 'Pre-semi final', 'ko', 2),
  StagePreset('semi', 'Semi-final', 'semi', 2),
  StagePreset('final', 'Final', 'final', 1),
  StagePreset('third', '3rd place', 'ko', 1),
  StagePreset('qualifier', 'Qualifier', 'ko', 1),
  StagePreset('eliminator', 'Eliminator', 'ko', 1),
  StagePreset('ipl', 'IPL playoffs', 'ko', 4),
  StagePreset('super', 'Super league', 'super', 4, table: true),
  StagePreset('league', 'League', 'group', 0, table: true),
  StagePreset('match', 'Single match', 'ko', 1),
];

/// Where a knockout round usually comes, from Round of 32 (1) to the final
/// (7). Null for tables and for rounds with no usual place (Qualifier 1, a
/// single match).
int? roundRank(StageInfo st) {
  if (st.table || st.fixtures.isEmpty) return null;
  final f = st.fixtures.first;
  final byCode = const {'r32': 1, 'r16': 2, 'quarter': 3, 'semi': 5, 'final': 7}[f.stage];
  if (byCode != null) return byCode;
  final n = f.round.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
  if (n.startsWith('presemi')) return 4;
  if (n.startsWith('3rdplace') || n.startsWith('thirdplace')) return 6;
  return null;
}

const _presetRank = {'r32': 1, 'pre_quarter': 2, 'quarter': 3, 'pre_semi': 4, 'semi': 5, 'third': 6, 'final': 7};

/// The stage a new [p] stage goes after unless the organiser picks another:
/// just before the first round that usually comes later (a Pre semi before
/// the Semi final, a 3rd place match before the Final), else after the last
/// stage. Null puts it at the start.
String? defaultAfter(Tournament t, StagePreset p) {
  final st = stagesOf(t);
  if (st.isEmpty) return null;
  final r = _presetRank[p.id];
  final i = r == null ? -1 : st.indexWhere((x) => (roundRank(x) ?? 0) > r);
  if (i < 0) return st.last.key;
  return i == 0 ? null : st[i - 1].key;
}

/// Pairs [seeds] best against worst: 1 v n, 2 v n-1 (bracket order when n
/// is a power of two, so 1 and 2 meet last).
List<(String, String)> _pairSeeds(List<String> seeds) {
  final n = seeds.length;
  if (n >= 2 && n & (n - 1) == 0) {
    final o = bracketOrder(n);
    return [for (var i = 0; i + 1 < n; i += 2) (seeds[o[i] - 1], seeds[o[i + 1] - 1])];
  }
  return [for (var i = 0; i < n ~/ 2; i++) (seeds[i], seeds[n - 1 - i])];
}

/// Table groups a new stage can take its teams from: the stage's own
/// groups (all groups for the league or group stage, one Super league).
List<String> _feedGroups(Tournament t, StageInfo st) {
  if (st.key.startsWith('group:')) return t.groups;
  return [st.key.substring(st.key.indexOf(':') + 1)];
}

/// Adds a stage after [after] (the last stage when null, the very start
/// with [atStart]) and wires its teams where the numbers fit: the winners
/// of the round before, the top places of the table before, or the losers
/// of two semi-finals for a 3rd place match. Put in front of a knockout
/// round with half as many matches (Quarter finals before the Semi finals),
/// that round takes the new round's winners. A team that already goes to
/// another match is never wired twice. Slots that can't be guessed stay
/// "to be decided" for the organiser to set. Returns the new matches.
List<Fixture> addStage(
  Tournament t, {
  required StagePreset preset,
  required String name,
  required int matches,
  required DateTime from,
  StageInfo? after,
  bool atStart = false,
  List<String> grounds = const [],
  required String Function() newId,
}) {
  final stages = stagesOf(t);
  final prev = atStart ? null : (after ?? (stages.isEmpty ? null : stages.last));
  final out = <Fixture>[];

  if (preset.id == 'league') {
    // A league for every team, for custom tournaments that start with one.
    if (t.groups.isEmpty) return out;
    out.addAll(roundRobin(t, from, grounds, newId: newId));
    t.fixtures.addAll(out);
    return out;
  }

  if (preset.id == 'ipl') {
    final gs = prev != null && prev.table ? _feedGroups(t, prev) : (t.groups.isEmpty ? const ['A'] : t.groups);
    out.addAll(iplPlayoffs(gs.first, seeds: iplSeeds(gs), from: from, grounds: grounds, newId: newId));
    t.fixtures.addAll(out);
    return out;
  }

  if (preset.table) {
    // Super league: [matches] is the number of teams in it.
    final groups = prev != null && prev.table ? _feedGroups(t, prev) : t.groups;
    final per = groups.isEmpty ? 0 : (matches / groups.length).ceil();
    final seeds = [for (var p = 1; p <= per; p++) for (final g in groups) 'G:$g:$p'].take(matches).toList();
    var group = 'S';
    for (var k = 2; t.fixtures.any((f) => f.stage == 'super' && f.group == group); k++) {
      group = 'S$k';
    }
    out.addAll(superLeague(seeds, from: from, grounds: grounds, newId: newId, group: group, name: name, withFinal: false));
    t.fixtures.addAll(out);
    return out;
  }

  // Knockout: work out who plays in each match.
  var pairs = <(String, String)>[];
  if (prev != null && !prev.table) {
    final fs = prev.fixtures;
    if (preset.id == 'third' && fs.length == 2) {
      pairs = [('L:${fs[0].id}', 'L:${fs[1].id}')];
    } else if (fs.length == 2 * matches) {
      pairs = [for (var i = 0; i < matches; i++) ('W:${fs[2 * i].id}', 'W:${fs[2 * i + 1].id}')];
    }
  } else if (prev != null && prev.table) {
    final groups = _feedGroups(t, prev);
    final need = 2 * matches;
    if (groups.isNotEmpty && need % groups.length == 0) {
      final per = need ~/ groups.length;
      final seeds = groups.length == 1
          ? [for (var p = 1; p <= per; p++) 'G:${groups.first}:$p']
          : groupSeeds(groups, per);
      if (seeds.length == need) pairs = _pairSeeds(seeds);
    }
  }
  final times = slotTimes(from, matches, grounds);
  for (var i = 0; i < matches; i++) {
    final (a, b) = i < pairs.length ? pairs[i] : ('', '');
    out.add(Fixture(
      id: newId(),
      teamA: '',
      teamB: '',
      startsAt: preset.code == 'final' ? DateTime(times[i].at.year, times[i].at.month, times[i].at.day, 14) : times[i].at,
      ground: times[i].ground,
      stage: preset.code,
      group: '',
      round: name,
      srcA: a,
      srcB: b,
    ));
  }
  final at = prev == null ? 0 : stages.indexWhere((x) => x.key == prev.key) + 1;
  final next = at > 0 || prev == null ? (at < stages.length ? stages[at] : null) : null;
  if (next != null && !next.table && !next.started && next.fixtures.length * 2 == matches) {
    for (final (j, f) in next.fixtures.indexed) {
      f
        ..srcA = 'W:${out[2 * j].id}'
        ..srcB = 'W:${out[2 * j + 1].id}';
    }
  }
  final used = {for (final f in t.fixtures) ...[f.srcA, f.srcB]}..remove('');
  for (final f in out) {
    if (used.contains(f.srcA)) f.srcA = '';
    if (used.contains(f.srcB)) f.srcB = '';
  }
  t.fixtures.addAll(out);
  return out;
}

/// Played or started matches that stop [st] from being deleted.
int playedIn(StageInfo st) => st.fixtures.where((f) => f.status != 'scheduled' || f.matchId != null).length;

/// Deletes a stage that has no played matches. Matches that took their
/// teams from it go back to "to be decided". False when it has results.
bool deleteStage(Tournament t, StageInfo st) {
  if (playedIn(st) > 0) return false;
  final ids = {for (final f in st.fixtures) f.id};
  t.fixtures.removeWhere((f) => ids.contains(f.id));
  _forget(t, ids);
  return true;
}

/// Deletes one match; later matches fed by it go back to "to be decided".
void deleteFixture(Tournament t, Fixture f) {
  t.fixtures.removeWhere((x) => x.id == f.id);
  _forget(t, {f.id});
}

void _forget(Tournament t, Set<String> ids) {
  for (final f in t.fixtures) {
    bool gone(String src) => (src.startsWith('W:') || src.startsWith('L:')) && ids.contains(src.substring(2));
    if (gone(f.srcA)) {
      f.srcA = '';
      if (f.status == 'scheduled' && f.matchId == null) f.teamA = '';
    }
    if (gone(f.srcB)) {
      f.srcB = '';
      if (f.status == 'scheduled' && f.matchId == null) f.teamB = '';
    }
  }
}

/// Renames a stage. Groups keep their letter; everything else takes the
/// new name on each of its matches.
void renameStage(Tournament t, StageInfo st, String name) {
  if (st.key.startsWith('group:') || name.trim().isEmpty) return;
  for (final f in st.fixtures) {
    f.round = name.trim();
  }
}

/// A replay of [f]: same teams and stage, no result and no date yet.
Fixture replayOf(Fixture f, {required String Function() newId}) => f.copy()
  ..id = newId()
  ..status = 'scheduled'
  ..aRuns = 0
  ..aWkts = 0
  ..aBalls = 0
  ..aAllOut = false
  ..bRuns = 0
  ..bWkts = 0
  ..bBalls = 0
  ..bAllOut = false
  ..winner = null
  ..matchId = null
  ..noDate = true;

/// A new match for "Add match": in the first group when the tournament has
/// a table, otherwise in the latest knockout stage before the final (or
/// "Match" when there is none yet).
Fixture newFixture(Tournament t, {required DateTime at, required String Function() newId}) {
  if (hasTables(t)) {
    return Fixture(id: newId(), teamA: '', teamB: '', startsAt: at, group: t.groups.isEmpty ? 'A' : t.groups.first);
  }
  final ko = stagesOf(t).where((s) => !s.table && s.fixtures.isNotEmpty && s.fixtures.first.stage != 'final').toList();
  if (ko.isNotEmpty) return fixtureInStage(t, ko.last, at: at, newId: newId);
  return Fixture(id: newId(), teamA: '', teamB: '', startsAt: at, stage: 'ko', group: '', round: 'Match');
}

/// The first match of a stage the organiser names while adding a match
/// ("Semi final", "Qualifier"). Known knockout names keep their stage code
/// so the final still decides the champion.
Fixture fixtureForNewStage(String name, {required DateTime at, required String Function() newId}) {
  final n = name.trim();
  String plain(String x) => x.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
  final preset = stagePresets.where((p) => !p.table && p.id != 'match' && plain(p.name) == plain(n)).firstOrNull;
  final code = preset?.code ??
      switch (plain(n)) {
        'semi' || 'semifinal' || 'semifinals' || 'semis' => 'semi',
        'quarter' || 'quarterfinal' || 'quarterfinals' || 'quarters' => 'quarter',
        'grandfinal' => 'final',
        'prequarter' || 'prequarterfinal' || 'prequarterfinals' || 'prequarters' || 'roundof16' => 'r16',
        _ => 'ko',
      };
  return Fixture(id: newId(), teamA: '', teamB: '', startsAt: at, stage: code, group: '', round: n);
}

/// The stage "Add match" starts in: the first stage with matches still to
/// play, else the latest stage that has matches, else the first stage.
String? defaultStageKey(Tournament t) {
  final st = stagesOf(t);
  if (st.isEmpty) return null;
  final open = st.where((x) => x.fixtures.any((f) => f.status != 'done')).firstOrNull;
  if (open != null) return open.key;
  final used = st.where((x) => x.fixtures.isNotEmpty).toList();
  return (used.isEmpty ? st.first : used.last).key;
}

/// A new match in stage [st], with no teams yet.
Fixture fixtureInStage(Tournament t, StageInfo st, {required DateTime at, required String Function() newId}) {
  final k = st.key.substring(st.key.indexOf(':') + 1);
  if (st.key.startsWith('group:')) return Fixture(id: newId(), teamA: '', teamB: '', startsAt: at, group: k);
  final like = st.fixtures.isEmpty ? null : st.fixtures.first;
  if (st.key.startsWith('super:')) {
    return Fixture(id: newId(), teamA: '', teamB: '', startsAt: at, stage: 'super', group: k, round: like?.round ?? st.name);
  }
  return Fixture(
      id: newId(),
      teamA: '',
      teamB: '',
      startsAt: at,
      stage: like?.stage ?? 'ko',
      group: '',
      round: like?.round.isNotEmpty == true ? like!.round : st.name);
}
