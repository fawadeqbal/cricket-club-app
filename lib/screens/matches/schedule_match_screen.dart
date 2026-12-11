import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../data/app_state.dart';
import '../../data/seed.dart' show newId;
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../theme/tokens.dart';
import '../../tournament/bracket.dart';
import '../../tournament/stages.dart';
import '../../widgets/ds.dart';
import '../../widgets/motion.dart';
import '../../widgets/search_picker.dart';
import '../../widgets/tap_guard.dart';
import '../teams/team_picker.dart';
import '../tournaments/fixture_sheets.dart' show sourceLabel;
import '../tournaments/stage_name_dialog.dart';
import '../../widgets/touch.dart' show withTick;

/// Schedule a match before it is played, change a scheduled one, or type in
/// the result of a match played somewhere else ([resultOnly]).
///
/// Kept short on purpose: teams, date, an optional ground and the overs.
/// Players, captain and the free hit / last man rules are set on match day
/// in Start match. A match edited here keeps anything it already had saved
/// (XI, captain, keeper, umpires, scorer, notes, reporting time, balls per
/// over, ball type), it just isn't asked for any more. A match can stand
/// alone or sit in a tournament stage.
class ScheduleMatchScreen extends StatefulWidget {
  final MatchRecord? existing;
  final String? tournamentId, fixtureId;
  /// For a new match in a tournament: the stage to put it in.
  final String? stageKey;
  final bool resultOnly;
  const ScheduleMatchScreen(
      {super.key, this.existing, this.tournamentId, this.fixtureId, this.stageKey, this.resultOnly = false});
  @override
  State<ScheduleMatchScreen> createState() => _ScheduleMatchScreenState();
}

class _ScheduleMatchScreenState extends State<ScheduleMatchScreen> {
  late final MatchRecord? ex = widget.existing;
  bool inTournament = false;
  String? tournamentId;
  String? stage; // stage key in the tournament, for a new fixture
  // Standalone: club teams. In a tournament: tournament team ids.
  Team? teamA, teamB;
  String? tTeamA, tTeamB;

  late DateTime day;
  late TimeOfDay time;
  bool noDate = false;
  TimeOfDay? reportAt;
  final ground = TextEditingController();

  final overs = TextEditingController(text: '20');
  final bpo = TextEditingController(text: '6');
  String ballType = 'tape';
  bool freeHit = true, lastMan = false;

  // Optional players.
  final xi = {'A': <String>[], 'B': <String>[]};
  final captain = <String, String?>{'A': null, 'B': null};
  final keeper = <String, String?>{'A': null, 'B': null};

  // Optional details.
  final umpires = TextEditingController(), scorer = TextEditingController(), notes = TextEditingController();

  // Result only.
  final runs = {'A': TextEditingController(), 'B': TextEditingController()};
  final wkts = {'A': TextEditingController(), 'B': TextEditingController()};
  final ov = {'A': TextEditingController(), 'B': TextEditingController()};
  String first = 'A';
  bool noResult = false;
  String? through; // tied knockout: 'A' or 'B'

  String? err;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final s = context.read<AppState>();
    final now = DateTime.now();
    final e = ex;
    tournamentId = widget.tournamentId ?? e?.tournamentId;
    final t = s.tournament(tournamentId);
    inTournament = t != null;
    final f = t?.fixtures.where((x) => x.id == (widget.fixtureId ?? e?.fixtureId)).firstOrNull;

    final start = e?.startsAt ?? f?.startsAt ?? DateTime(now.year, now.month, now.day, now.hour + 1);
    day = DateTime(start.year, start.month, start.day);
    time = TimeOfDay.fromDateTime(start);
    noDate = e?.details['no_date'] == '1' || (f?.noDate ?? false);
    if (widget.resultOnly && e == null && f == null) {
      day = DateTime(now.year, now.month, now.day);
      time = TimeOfDay.fromDateTime(now);
    }
    ground.text = e?.ground ?? f?.ground ?? '';
    overs.text = '${e?.overs ?? t?.overs ?? 20}';
    bpo.text = '${e?.ballsPerOver ?? 6}';
    ballType = e?.ballType ?? t?.ballType ?? 'tape';
    freeHit = e?.freeHit ?? true;
    lastMan = e?.lastManBats ?? false;
    final r = e?.details['report_at'];
    if (r != null && r.contains(':')) {
      final p = r.split(':');
      reportAt = TimeOfDay(hour: int.tryParse(p[0]) ?? 0, minute: int.tryParse(p[1]) ?? 0);
    }
    umpires.text = e?.details['umpires'] ?? '';
    scorer.text = e?.details['scorer'] ?? '';
    notes.text = e?.details['notes'] ?? '';

    if (t != null) {
      if (f != null) {
        stage = stageKey(f);
        tTeamA = f.teamA.isEmpty ? null : f.teamA;
        tTeamB = f.teamB.isEmpty ? null : f.teamB;
      } else {
        stage = widget.stageKey ?? defaultStageKey(t);
        TournamentTeam? byName(String? n) =>
            n == null || n.isEmpty ? null : t.teams.where((x) => x.name.toLowerCase() == n.toLowerCase()).firstOrNull;
        tTeamA = byName(e?.teamA)?.id;
        tTeamB = byName(e?.teamB)?.id;
      }
    } else {
      Team? byName(String? n) =>
          n == null || n.isEmpty ? null : s.teams.where((x) => x.name.toLowerCase() == n.toLowerCase()).firstOrNull;
      teamA = s.team(e?.teamAId) ?? byName(e?.teamA);
      teamB = s.team(e?.teamBId) ?? byName(e?.teamB);
    }
    if (e != null) {
      for (final side in ['A', 'B']) {
        xi[side]!.addAll([for (final p in e.eleven(side)) p.id]);
        captain[side] = e.captain(side);
        keeper[side] = e.keeper(side);
      }
      final ms = e.manualScore;
      if (ms != null) {
        for (final side in ['A', 'B']) {
          final k = side.toLowerCase();
          runs[side]!.text = '${ms['${k}_runs'] ?? ''}';
          wkts[side]!.text = '${ms['${k}_wkts'] ?? ''}';
          final b = (ms['${k}_balls'] as num?)?.toInt() ?? 0;
          final per = e.ballsPerOver <= 0 ? 6 : e.ballsPerOver;
          ov[side]!.text = b == 0 ? '' : '${b ~/ per}${b % per == 0 ? '' : '.${b % per}'}';
        }
        first = ms['first'] as String? ?? 'A';
        noResult = ms['winner'] == 'nr';
      }
    }
    // A fixture typed in by result has its scores on the fixture.
    if (widget.resultOnly && f != null && f.status == 'done' && e?.manualScore == null) {
      runs['A']!.text = '${f.aRuns}';
      wkts['A']!.text = '${f.aWkts}';
      runs['B']!.text = '${f.bRuns}';
      wkts['B']!.text = '${f.bWkts}';
      ov['A']!.text = f.aBalls == 0 ? '' : '${f.aBalls ~/ 6}${f.aBalls % 6 == 0 ? '' : '.${f.aBalls % 6}'}';
      ov['B']!.text = f.bBalls == 0 ? '' : '${f.bBalls ~/ 6}${f.bBalls % 6 == 0 ? '' : '.${f.bBalls % 6}'}';
      noResult = f.winner == 'nr';
    }
  }

  @override
  void dispose() {
    for (final c in [ground, overs, bpo, umpires, scorer, notes, ...runs.values, ...wkts.values, ...ov.values]) {
      c.dispose();
    }
    super.dispose();
  }

  Tournament? _t(AppState s) => inTournament ? s.tournament(tournamentId) : null;
  Fixture? _fixture(Tournament? t) =>
      t?.fixtures.where((x) => x.id == (widget.fixtureId ?? ex?.fixtureId)).firstOrNull;
  bool get _locked => widget.fixtureId != null || ex?.fixtureId != null;

  String _teamName(AppState s, String side) {
    final t = _t(s);
    if (t != null) {
      final id = side == 'A' ? tTeamA : tTeamB;
      return id == null ? '' : t.teamName(id);
    }
    return (side == 'A' ? teamA : teamB)?.name ?? '';
  }

  int _balls(String text, int per) {
    final p = text.trim().split('.');
    return (int.tryParse(p[0]) ?? 0) * per + (p.length > 1 ? (int.tryParse(p[1]) ?? 0).clamp(0, per - 1) : 0);
  }

  // ------------------------------------------------------------------ save

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await _doSave();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _doSave() async {
    final s = context.read<AppState>();
    final t = _t(s);
    final nameA = _teamName(s, 'A'), nameB = _teamName(s, 'B');
    final o = int.tryParse(overs.text.trim()) ?? 0;
    final per = int.tryParse(bpo.text.trim()) ?? 0;
    String? problem;
    if (inTournament && t == null) problem = context.tr('pick_tournament');
    if (o < 1 || o > 100) problem = context.tr('overs_1_100');
    if (per < 4 || per > 10) problem = context.tr('bpo_range');
    if (nameA.isNotEmpty && nameA.toLowerCase() == nameB.toLowerCase()) problem = context.tr('same_team_twice');
    if (widget.resultOnly) {
      if (nameA.isEmpty || nameB.isEmpty) problem = context.tr('result_needs_teams');
      if (!noResult && (int.tryParse(runs['A']!.text.trim()) == null || int.tryParse(runs['B']!.text.trim()) == null)) {
        problem = context.tr('result_needs_runs');
      }
    }
    if (problem != null) {
      setState(() => err = problem);
      return;
    }
    setState(() => err = null);

    final at = DateTime(day.year, day.month, day.day, time.hour, time.minute);
    final e = ex;
    final m = e ?? MatchRecord(id: newId(), teamA: '', teamB: '', startsAt: at);
    final clubA = await _clubTeamIfKnown(s, 'A'), clubB = await _clubTeamIfKnown(s, 'B');
    Player toPlayer(String id) {
      final cp = s.clubPlayer(id);
      return Player(id, cp?.name ?? e?.playerName(id) ?? id, memberId: cp?.memberId);
    }

    m
      ..teamA = nameA
      ..teamB = nameB
      ..teamAId = clubA?.id
      ..teamBId = clubB?.id
      ..format = formatForOvers(o)
      ..overs = o
      ..ballsPerOver = per
      ..ballType = ballType
      ..ground = ground.text.trim()
      ..startsAt = at
      ..freeHit = freeHit
      ..lastManBats = lastMan
      ..kind = 'match';
    if (m.status == MatchStatus.upcoming || widget.resultOnly) {
      m
        ..squadA = [for (final id in xi['A']!) toPlayer(id)]
        ..squadB = [for (final id in xi['B']!) toPlayer(id)]
        ..captainA = captain['A']
        ..keeperA = keeper['A']
        ..captainB = captain['B']
        ..keeperB = keeper['B'];
    }
    m.details = {
      if (umpires.text.trim().isNotEmpty) 'umpires': umpires.text.trim(),
      if (scorer.text.trim().isNotEmpty) 'scorer': scorer.text.trim(),
      if (notes.text.trim().isNotEmpty) 'notes': notes.text.trim(),
      if (reportAt != null)
        'report_at': '${reportAt!.hour.toString().padLeft(2, '0')}:${reportAt!.minute.toString().padLeft(2, '0')}',
      if (noDate && !widget.resultOnly) 'no_date': '1',
    };

    // The typed-in result.
    String? winSide;
    if (widget.resultOnly) {
      final ra = int.tryParse(runs['A']!.text.trim()) ?? 0, rb = int.tryParse(runs['B']!.text.trim()) ?? 0;
      final wa = (int.tryParse(wkts['A']!.text.trim()) ?? 0).clamp(0, 10), wb = (int.tryParse(wkts['B']!.text.trim()) ?? 0).clamp(0, 10);
      final second = first == 'A' ? 'B' : 'A';
      final r1 = first == 'A' ? ra : rb, r2 = first == 'A' ? rb : ra;
      winSide = noResult ? 'nr' : (r2 > r1 ? second : r2 < r1 ? first : 'tie');
      m.manualScore = {
        'a_runs': noResult ? 0 : ra,
        'a_wkts': noResult ? 0 : wa,
        'a_balls': noResult ? 0 : _balls(ov['A']!.text, per),
        'b_runs': noResult ? 0 : rb,
        'b_wkts': noResult ? 0 : wb,
        'b_balls': noResult ? 0 : _balls(ov['B']!.text, per),
        'first': first,
        'winner': winSide,
      };
      m
        ..status = MatchStatus.completed
        ..scoredByUs = false
        ..battingFirst = first
        ..result = _resultText(m, winSide, ra, rb, wa, wb);
    }

    // In a tournament the fixture carries the date, teams and result.
    if (t != null) {
      var f = _fixture(t);
      if (f == null) {
        final st = stagesOf(t).where((x) => x.key == stage).firstOrNull;
        f = st != null
            ? fixtureInStage(t, st, at: at, newId: newId)
            : (stage ?? '').startsWith('round:')
                ? fixtureForNewStage(stage!.substring(6), at: at, newId: newId)
                : newFixture(t, at: at, newId: newId);
        t.fixtures.add(f);
      }
      f
        ..startsAt = at
        ..ground = ground.text.trim()
        ..noDate = noDate && !widget.resultOnly;
      // Picking a team by hand replaces "winner of ..." for that slot; a
      // knockout slot keeps the team as its source. Clearing a slot leaves
      // it to be decided.
      final ff = f;
      void setSlot(String side, String? id) {
        final cur = side == 'A' ? ff.teamA : ff.teamB;
        if (id == null && cur.isEmpty) return;
        if (id != null && id == cur) return;
        final src = id == null ? '' : (isKnockout(ff) ? 'T:$id' : '');
        if (side == 'A') {
          ff
            ..teamA = id ?? ''
            ..srcA = src;
        } else {
          ff
            ..teamB = id ?? ''
            ..srcB = src;
        }
      }

      setSlot('A', tTeamA);
      setSlot('B', tTeamB);
      if (widget.resultOnly && winSide != null) {
        final ms = m.manualScore!;
        f
          ..aRuns = ms['a_runs'] as int
          ..aWkts = ms['a_wkts'] as int
          ..aBalls = ms['a_balls'] as int
          ..aAllOut = (ms['a_wkts'] as int) >= 10
          ..bRuns = ms['b_runs'] as int
          ..bWkts = ms['b_wkts'] as int
          ..bBalls = ms['b_balls'] as int
          ..bAllOut = (ms['b_wkts'] as int) >= 10
          ..status = 'done'
          ..matchId = m.id
          ..winner = switch (winSide) {
            'A' => f.teamA,
            'B' => f.teamB,
            'tie' => isKnockout(f) && through != null ? (through == 'A' ? f.teamA : f.teamB) : 'tie',
            _ => 'nr',
          };
      }
      m
        ..tournamentId = t.id
        ..fixtureId = f.id;
      await s.saveTournament(t);
    } else {
      m
        ..tournamentId = null
        ..fixtureId = null;
    }
    await s.saveMatch(m);
    if (!mounted) return;
    final when = noDate && !widget.resultOnly
        ? context.tr('date_not_set')
        : '${DateFormat('EEE d MMM', s.lang).format(at)}, ${clockText(s.lang, at)}';
    showSavedTick(context, label: context.tr('mo_saved'), sub: '${m.team('A')} ${context.tr('vs')} ${m.team('B')}');
    toast(context,
        context.tr(widget.resultOnly ? 'result_saved' : (e == null ? 'match_scheduled' : 'match_updated'), {'when': when}));
    Navigator.pop(context, m.id);
  }

  Future<Team?> _clubTeamIfKnown(AppState s, String side) async {
    if (!inTournament) return side == 'A' ? teamA : teamB;
    if (_teamName(s, side).isEmpty) return null;
    // Only link an existing club team; picking players makes one if needed.
    final name = _teamName(s, side).toLowerCase();
    return s.teams.where((x) => x.name.toLowerCase() == name).firstOrNull;
  }

  String _resultText(MatchRecord m, String w, int ra, int rb, int wa, int wb) {
    if (w == 'nr') return 'No result';
    if (w == 'tie') {
      final t = _t(context.read<AppState>());
      final f = _fixture(t);
      if (f != null && isKnockout(f) && through != null) return 'Match tied. ${m.team(through!)} go through';
      return 'Match tied';
    }
    final second = first == 'A' ? 'B' : 'A';
    if (w == second) {
      final left = 10 - (w == 'A' ? wa : wb);
      return '${m.team(w)} won by ${left < 1 ? 1 : left} wicket${left == 1 ? '' : 's'}';
    }
    final d = (ra - rb).abs();
    return '${m.team(w)} won by $d run${d == 1 ? '' : 's'}';
  }

  // ------------------------------------------------------------------ pickers

  Future<void> _pickTournamentTeam(AppState s, Tournament t, String side) async {
    final other = side == 'A' ? tTeamB : tTeamA;
    final f = _fixture(t);
    final src = f == null ? '' : (side == 'A' ? f.srcA : f.srcB);
    final choice = await showSearchPicker(
      context,
      title: context.tr(side == 'A' ? 'team_a' : 'team_b'),
      items: [
        for (final tm in t.teams)
          PickerItem(tm.id, tm.name,
              subtitle: t.groups.length > 1 ? '${context.tr('group')} ${tm.group}' : null,
              disabledReason: tm.id == other ? context.tr('picker_other_side', {'side': context.tr(side == 'A' ? 'team_b' : 'team_a')}) : null),
      ],
      selectedId: side == 'A' ? tTeamA : tTeamB,
      noneLabel: context.tr('not_decided'),
      noneSub: src.isEmpty ? context.tr('not_decided_sub') : sourceLabel(context, t, src),
      createKey: 'picker_add_team',
      createSub: context.tr('adds_to_tournament'),
      emptyTitle: context.tr('no_teams_yet'),
      allLabel: context.tr('all_teams'),
    );
    if (choice == null || !mounted) return;
    String? id = choice.id;
    if (choice.newName != null) {
      final name = choice.newName!.trim();
      final same = t.teams.where((x) => x.name.toLowerCase() == name.toLowerCase()).firstOrNull;
      if (same != null) {
        id = same.id;
      } else {
        // A new team joins the group this match is in.
        final g = (stage ?? '').startsWith('group:')
            ? stage!.substring(6)
            : f?.stage == 'group'
                ? f!.group
                : (t.groups.isEmpty ? 'A' : t.groups.first);
        final tm = TournamentTeam(id: newId(), name: name, group: g);
        t.teams.add(tm);
        await s.saveTournament(t);
        id = tm.id;
      }
    }
    setState(() {
      if (side == 'A') {
        tTeamA = choice.none ? null : id;
      } else {
        tTeamB = choice.none ? null : id;
      }
      xi[side]!.clear();
      captain[side] = keeper[side] = null;
    });
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: day,
      firstDate: DateTime(now.year - 2),
      lastDate: DateTime(now.year + 2),
    );
    if (d != null) setState(() => day = d);
  }

  Future<void> _pickTime() async {
    final v = await showTimePicker(context: context, initialTime: time);
    if (v != null) setState(() => time = v);
  }

  // ------------------------------------------------------------------ build

  Widget _section(int n, String title, Widget body, {String? sub, Widget? state}) => AppCard(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Container(
              width: 24,
              height: 24,
              alignment: Alignment.center,
              decoration: const BoxDecoration(color: C.g700, shape: BoxShape.circle),
              child: Text('$n', style: T.grotesk(12, 700, Colors.white)),
            ),
            const SizedBox(width: 10),
            Expanded(child: Text(title, style: T.grotesk(16, 600, C.ink))),
            ?state,
          ]),
          if (sub != null) Padding(padding: const EdgeInsets.only(left: 34, top: 2), child: Text(sub, style: T.sub)),
          const SizedBox(height: 12),
          body,
        ]),
      );

  Widget _pill(String text, BadgeKind kind) => StatusBadge(text, kind);

  int _stageRev = 0;

  /// The tournament's stages, plus "New stage…" for one that doesn't
  /// exist yet (a tournament built as it goes adds its semi-finals here).
  Widget _stageField(Tournament t) {
    final sts = stagesOf(t);
    final keys = {for (final x in sts) x.key};
    final pending = stage != null && !keys.contains(stage) && stage!.startsWith('round:') ? stage : null;
    return DropdownButtonFormField<String>(
      key: ValueKey('stage-${t.id}-$stage-$_stageRev'),
      initialValue: keys.contains(stage) || pending != null ? stage : null,
      isExpanded: true,
      decoration: InputDecoration(labelText: context.tr('stage')),
      items: [
        for (final x in sts)
          DropdownMenuItem(value: x.key, child: Text(x.name, overflow: TextOverflow.ellipsis)),
        if (pending != null)
          DropdownMenuItem(
              value: pending,
              child: Text('${stageKeyName(t, pending)} · ${context.tr('new_tag')}', overflow: TextOverflow.ellipsis)),
        DropdownMenuItem(
          value: '__new__',
          child: Row(children: [
            const Icon(Icons.add, size: 18, color: C.g700),
            const SizedBox(width: 6),
            Text(context.tr('new_stage_item'), style: T.inter(15, 600, C.g700)),
          ]),
        ),
      ],
      onChanged: (v) async {
        if (v != '__new__') {
          setState(() => stage = v);
          return;
        }
        final k = await askStageKey(context, t);
        if (!mounted) return;
        setState(() {
          _stageRev++;
          if (k != null) stage = k;
        });
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final t = _t(s);
    final f = _fixture(t);
    final mine = s.data.tournaments.where((x) => x.organiser && x.status(DateTime.now()) != 'past').toList();
    final title = widget.resultOnly
        ? context.tr('add_played_result')
        : ex == null
            ? context.tr('schedule_match')
            : context.tr('edit_match');
    var n = 0;
    final nameA = _teamName(s, 'A'), nameB = _teamName(s, 'B');
    final teamsDone = nameA.isNotEmpty && nameB.isNotEmpty;

    // 1. Standalone or in a tournament.
    final typeCard = _section(
      ++n,
      context.tr('match_type'),
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (!_locked)
          Segmented(
            options: [context.tr('standalone'), context.tr('in_tournament')],
            index: inTournament ? 1 : 0,
            onChanged: (i) => setState(() {
              inTournament = i == 1;
              if (inTournament && tournamentId == null && mine.isNotEmpty) {
                tournamentId = mine.first.id;
                stage = defaultStageKey(mine.first);
                overs.text = '${mine.first.overs}';
                ballType = mine.first.ballType;
              }
            }),
          ),
        if (!inTournament) ...[
        ] else if (_locked && t != null) ...[
          Text(t.name, style: T.title),
          if (f != null) Text(fixtureTitle(t, f), style: T.sub),
        ] else if (mine.isEmpty) ...[
          const SizedBox(height: 10),
          Text(context.tr('no_tournaments_to_add'), style: T.sub),
        ] else ...[
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: mine.any((x) => x.id == tournamentId) ? tournamentId : null,
            isExpanded: true,
            decoration: InputDecoration(labelText: context.tr('tournament')),
            items: [for (final x in mine) DropdownMenuItem(value: x.id, child: Text(x.name, overflow: TextOverflow.ellipsis))],
            onChanged: (v) => setState(() {
              tournamentId = v;
              tTeamA = tTeamB = null;
              final nt = s.tournament(v);
              stage = nt == null ? null : defaultStageKey(nt);
              if (nt != null) {
                overs.text = '${nt.overs}';
                ballType = nt.ballType;
              }
            }),
          ),
          if (t != null) ...[
            const SizedBox(height: 10),
            _stageField(t),
          ],
        ],
      ]),
      state: _pill(context.tr('done_tag'), BadgeKind.paid),
    );

    // 2. Teams.
    Widget teamField(String side) {
      if (t != null) {
        final id = side == 'A' ? tTeamA : tTeamB;
        final src = f == null ? '' : (side == 'A' ? f.srcA : f.srcB);
        return PickerField(
          value: id == null ? null : t.teamName(id),
          hint: src.isNotEmpty && id == null ? sourceLabel(context, t, src) : context.tr('not_decided_tap'),
          dashed: id == null,
          onClear: id == null || widget.resultOnly ? null : () => setState(() => side == 'A' ? tTeamA = null : tTeamB = null),
          onTap: () => _pickTournamentTeam(s, t, side),
        );
      }
      return TeamPickerField(
        title: context.tr(side == 'A' ? 'team_a' : 'team_b'),
        value: side == 'A' ? teamA : teamB,
        otherId: (side == 'A' ? teamB : teamA)?.id,
        otherLabel: context.tr(side == 'A' ? 'team_b' : 'team_a'),
        allowNone: !widget.resultOnly,
        onChanged: (v) => setState(() {
          if (side == 'A') {
            teamA = v;
          } else {
            teamB = v;
          }
          xi[side]!.clear();
          captain[side] = keeper[side] = null;
        }),
      );
    }

    final teamsCard = _section(
      ++n,
      context.tr('teams'),
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(context.tr('team_a'), style: T.inter(13, 600, C.muted)),
        const SizedBox(height: 6),
        teamField('A'),
        const SizedBox(height: 12),
        Text(context.tr('team_b'), style: T.inter(13, 600, C.muted)),
        const SizedBox(height: 6),
        teamField('B'),
        if (!widget.resultOnly && !teamsDone) ...[
        ],
      ]),
      state: teamsDone
          ? _pill(context.tr('done_tag'), BadgeKind.paid)
          : _pill(context.tr(widget.resultOnly ? 'needed_tag' : 'later_tag'), widget.resultOnly ? BadgeKind.due : BadgeKind.voided),
    );

    // 3. When and where.
    Widget dateBtn(String label, String value, VoidCallback? onTap, {IconData icon = Icons.calendar_today}) => Expanded(
          child: OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              foregroundColor: C.ink,
              minimumSize: const Size.fromHeight(56),
              side: const BorderSide(color: C.inputBorder, width: 1.5),
              alignment: AlignmentDirectional.centerStart,
              padding: const EdgeInsets.symmetric(horizontal: 12),
            ),
            icon: Icon(icon, size: 18),
            onPressed: onTap,
            label: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(label, style: T.inter(11, 500, C.muted)),
              Text(value, style: T.inter(15, 500, onTap == null ? C.disabledFg : C.ink), overflow: TextOverflow.ellipsis),
            ]),
          ),
        );
    final whenCard = _section(
      ++n,
      context.tr('when_where'),
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          dateBtn(context.tr('date'),
              noDate
                  ? context.tr('not_set')
                  // The year only when it is not this year, so the date fits.
                  : DateFormat(day.year == DateTime.now().year ? 'EEE d MMM' : 'd MMM y', s.lang).format(day),
              noDate ? null : _pickDate),
          const SizedBox(width: 10),
          dateBtn(context.tr('start_time'), noDate ? context.tr('not_set') : '\u200E${time.format(context)}\u200E', noDate ? null : _pickTime,
              icon: Icons.schedule),
        ]),
        if (!widget.resultOnly)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: Text(context.tr('no_date_yet'), style: T.body),
            value: noDate,
            onChanged: withTick((v) => setState(() => noDate = v)),
          ),
        const SizedBox(height: 8),
        TextField(
          controller: ground,
          textCapitalization: TextCapitalization.words,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(labelText: context.tr('ground_optional'), prefixIcon: const Icon(Icons.place_outlined)),
        ),
      ]),
      state: noDate
          ? _pill(context.tr('later_tag'), BadgeKind.voided)
          : _pill(context.tr('done_tag'), BadgeKind.paid),
    );

    // 4. Overs. Free hit and last man are set in Start match; balls per
    // over and ball type are no longer asked (a match keeps what it has).
    final rulesCard = _section(
      ++n,
      context.tr('overs'),
      sub: t != null ? context.tr('rules_from_tournament') : null,
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TextField(
          controller: overs,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(labelText: context.tr('overs_per_side')),
        ),
        if (!widget.resultOnly) ...[
          const SizedBox(height: 8),
          Text(context.tr('rules_at_start_note'), style: T.help),
        ],
      ]),
      state: _pill(context.tr('done_tag'), BadgeKind.paid),
    );

    // 5a. Result (played somewhere else).
    // The team's name on its own line, then runs, wickets and overs in
    // three equal boxes, so the labels have room on a phone.
    Widget scoreRow(String side) => Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(_teamName(s, side).isEmpty ? context.tr(side == 'A' ? 'team_a' : 'team_b') : _teamName(s, side),
                style: T.title, maxLines: 1, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 6),
            Row(children: [
              Expanded(
                  child: TextField(
                      controller: runs[side],
                      keyboardType: TextInputType.number,
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(labelText: context.tr('runs_label')))),
              const SizedBox(width: 8),
              Expanded(
                  child: TextField(
                      controller: wkts[side],
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(labelText: context.tr('wkts_label')))),
              const SizedBox(width: 8),
              Expanded(
                  child: TextField(
                      controller: ov[side],
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: InputDecoration(labelText: context.tr('overs_short')))),
            ]),
          ]),
        );
    final ra = int.tryParse(runs['A']!.text.trim()), rb = int.tryParse(runs['B']!.text.trim());
    final level = ra != null && rb != null && ra == rb;
    final resultCard = _section(
      ++n,
      context.tr('result'),
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ChoiceChips<bool>(
          value: noResult,
          onChanged: (v) => setState(() => noResult = v),
          options: [(false, context.tr('played')), (true, context.tr('no_result'))],
        ),
        if (!noResult) ...[
          const SizedBox(height: 12),
          Text(context.tr('batted_first'), style: T.inter(13, 600, C.muted)),
          const SizedBox(height: 6),
          ChoiceChips<String>(
            value: first,
            onChanged: (v) => setState(() => first = v),
            options: [
              ('A', nameA.isEmpty ? context.tr('team_a') : nameA),
              ('B', nameB.isEmpty ? context.tr('team_b') : nameB),
            ],
          ),
          const SizedBox(height: 12),
          scoreRow(first),
          scoreRow(first == 'A' ? 'B' : 'A'),
          Text(context.tr('overs_blank_note'), style: T.help),
          if (level && f != null && isKnockout(f)) ...[
            const SizedBox(height: 10),
            Text(context.tr('ko_if_level'), style: T.sub),
            const SizedBox(height: 6),
            ChoiceChips<String>(
              value: through,
              onChanged: (v) => setState(() => through = v),
              options: [('A', nameA), ('B', nameB)],
            ),
          ],
        ],
      ]),
      state: _pill(context.tr('needed_tag'), BadgeKind.due),
    );

    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: LayoutBuilder(builder: (context, box) {
        final wide = box.maxWidth >= 720;
        final cards = [
          typeCard,
          teamsCard,
          whenCard,
          rulesCard,
          if (widget.resultOnly) resultCard,
        ];
        final save = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (err != null) ...[
            ClipRRect(borderRadius: BorderRadius.circular(10), child: InfoBanner(err!, kind: BannerKind.error)),
            const SizedBox(height: 10),
          ],
          FilledButton(
            onPressed: _saving ? null : () => once(this, _save),
            child: _saving
                ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.5))
                : Text(context.tr(widget.resultOnly ? 'save_result' : (ex == null ? 'save_scheduled' : 'save_changes'))),
          ),
          if (!widget.resultOnly) ...[
            const SizedBox(height: 6),
            Text(context.tr('start_on_day_note'), style: T.help, textAlign: TextAlign.center),
          ],
        ]);
        if (wide) {
          // Tablets: two columns of cards.
          final half = (cards.length / 2).ceil();
          return ListView(padding: const EdgeInsets.all(16), children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: Column(children: [for (final c in cards.take(half)) Padding(padding: const EdgeInsets.only(bottom: 12), child: c)])),
              const SizedBox(width: 12),
              Expanded(child: Column(children: [for (final c in cards.skip(half)) Padding(padding: const EdgeInsets.only(bottom: 12), child: c)])),
            ]),
            Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 480), child: save)),
          ]);
        }
        return ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 24), children: [
          for (final c in cards) Padding(padding: const EdgeInsets.only(bottom: 12), child: c),
          save,
        ]);
      }),
    );
  }
}
