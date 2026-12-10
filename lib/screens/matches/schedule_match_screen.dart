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
import '../../widgets/search_picker.dart';
import '../../widgets/tap_guard.dart';
import '../teams/team_picker.dart';
import '../tournaments/fixture_sheets.dart' show sourceLabel;
import '../tournaments/stage_name_dialog.dart';
import '../teams/teams_screens.dart';

/// Schedule a match before it is played, change a scheduled one, or type in
/// the result of a match played somewhere else ([resultOnly]).
///
/// It has every setting a real match has (teams, date, ground, overs,
/// balls per over, ball, free hit, last man), so starting it on the day only
/// needs the toss. Playing XI, captain, keeper, umpires, scorer and notes
/// are all optional. A match can stand alone or sit in a tournament stage.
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

  String format = 'T20';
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
    format = e?.format ?? (t == null ? 'T20' : (t.overs == 10 ? 'T10' : t.overs == 20 ? 'T20' : 'Custom'));
    if (format.isEmpty) format = 'Custom';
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

  /// The club team behind a side, for picking its players. In a tournament
  /// the club team of the same name is used, made when it doesn't exist.
  Future<Team?> _clubTeam(AppState s, String side) async {
    if (!inTournament) return side == 'A' ? teamA : teamB;
    final name = _teamName(s, side);
    if (name.isEmpty) return null;
    final same = s.teams.where((x) => x.name.toLowerCase() == name.toLowerCase()).firstOrNull;
    if (same != null) return same;
    final t = Team(id: newId(), name: name, color: teamColors[s.teams.length % teamColors.length]);
    await s.saveTeam(t);
    return t;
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
      ..format = format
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

  Future<void> _pickTime({bool report = false}) async {
    final v = await showTimePicker(context: context, initialTime: report ? (reportAt ?? time) : time);
    if (v != null) setState(() => report ? reportAt = v : time = v);
  }

  Future<void> _pickXI(AppState s, String side) async {
    final team = await _clubTeam(s, side);
    if (team == null || !mounted) return;
    final r = await showAppSheet<_XiResult>(
      context,
      _XiSheet(team: team, picked: xi[side]!, captain: captain[side], keeper: keeper[side]),
    );
    if (r == null || !mounted) return;
    setState(() {
      xi[side]!
        ..clear()
        ..addAll(r.ids);
      captain[side] = r.captain;
      keeper[side] = r.keeper;
      if (!inTournament) {
        if (side == 'A') {
          teamA = team;
        } else {
          teamB = team;
        }
      }
    });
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
          const SizedBox(height: 8),
          Text(context.tr('standalone_sub'), style: T.help),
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
          const SizedBox(height: 8),
          Text(context.tr('teams_later_note'), style: T.help),
        ],
      ]),
      state: teamsDone
          ? _pill(context.tr('done_tag'), BadgeKind.paid)
          : _pill(context.tr(widget.resultOnly ? 'needed_tag' : 'later_tag'), widget.resultOnly ? BadgeKind.due : BadgeKind.voided),
    );

    // 3. When and where.
    final grounds = <String>{
      for (final m in s.data.matches.reversed) if (m.ground.trim().isNotEmpty) m.ground.trim(),
      for (final x in s.data.tournaments) for (final fx in x.fixtures) if (fx.ground.trim().isNotEmpty) fx.ground.trim(),
    }.where((g) => g != ground.text.trim()).take(5).toList();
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
            subtitle: Text(context.tr('no_date_yet_sub'), style: T.help),
            value: noDate,
            onChanged: (v) => setState(() => noDate = v),
          ),
        const SizedBox(height: 8),
        TextField(
          controller: ground,
          textCapitalization: TextCapitalization.words,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(labelText: context.tr('ground'), prefixIcon: const Icon(Icons.place_outlined)),
        ),
        if (grounds.isNotEmpty) ...[
          const SizedBox(height: 8),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final g in grounds)
              ActionChip(
                label: Text(g, style: T.inter(13, 500, C.ink)),
                onPressed: () => setState(() => ground.text = g),
              ),
          ]),
        ],
        if (!widget.resultOnly && !noDate) ...[
          const SizedBox(height: 10),
          Row(children: [
            dateBtn(context.tr('reporting_time'), reportAt == null ? context.tr('optional_tag') : '\u200E${reportAt!.format(context)}\u200E',
                () => _pickTime(report: true),
                icon: Icons.alarm),
            if (reportAt != null)
              IconButton(
                tooltip: context.tr('clear'),
                onPressed: () => setState(() => reportAt = null),
                icon: const Icon(Icons.close),
              ),
          ]),
        ],
      ]),
      state: noDate
          ? _pill(context.tr('later_tag'), BadgeKind.voided)
          : _pill(context.tr('done_tag'), BadgeKind.paid),
    );

    // 4. Rules.
    final rulesCard = _section(
      ++n,
      context.tr('match_rules'),
      sub: t != null ? context.tr('rules_from_tournament') : null,
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ChoiceChips<String>(
          value: format,
          onChanged: (v) => setState(() {
            format = v;
            overs.text = switch (v) { 'T10' => '10', 'T20' => '20', 'ODI 50' => '50', _ => overs.text };
          }),
          options: const [('T10', 'T10'), ('T20', 'T20'), ('ODI 50', 'ODI 50'), ('Custom', 'Custom')],
        ),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
            child: TextField(
              controller: overs,
              keyboardType: TextInputType.number,
              onChanged: (_) => setState(() => format = 'Custom'),
              decoration: InputDecoration(labelText: context.tr('overs')),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: TextField(
              controller: bpo,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(labelText: context.tr('balls_per_over')),
            ),
          ),
        ]),
        const SizedBox(height: 12),
        ChoiceChips<String>(
          value: ballType,
          onChanged: (v) => setState(() => ballType = v),
          options: [('tape', context.tr('tape_ball')), ('hard', context.tr('hard_ball'))],
        ),
        if (!widget.resultOnly) ...[
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: Text(context.tr('free_hit'), style: T.body),
            value: freeHit,
            onChanged: (v) => setState(() => freeHit = v),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: Text(context.tr('last_man'), style: T.body),
            value: lastMan,
            onChanged: (v) => setState(() => lastMan = v),
          ),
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

    // 5b. Players (optional).
    Widget xiRow(String side) {
      final name = _teamName(s, side);
      final ids = xi[side]!;
      String nm(String id) => s.clubPlayer(id)?.name ?? ex?.playerName(id) ?? id;
      final roles = [
        if (captain[side] != null) '${context.tr('captain')} ${nm(captain[side]!)}',
        if (keeper[side] != null) '${context.tr('wicketkeeper')} ${nm(keeper[side]!)}',
      ].join(' · ');
      return ListRow(
        leading: IconCircle(ids.isEmpty ? Icons.group_add_outlined : Icons.groups_outlined),
        title: name.isEmpty ? context.tr(side == 'A' ? 'team_a' : 'team_b') : name,
        subtitle: name.isEmpty
            ? context.tr('pick_team_first')
            : ids.isEmpty
                ? context.tr('xi_not_picked')
                : [context.tr('xi_n_picked', {'n': ids.length}), if (roles.isNotEmpty) roles].join(' · '),
        trailing: Text(ids.isEmpty ? context.tr('add') : context.tr('edit'), style: T.inter(14, 600, name.isEmpty ? C.disabledFg : C.g700)),
        onTap: name.isEmpty ? null : () => _pickXI(s, side),
      );
    }

    final playersCard = _section(
      ++n,
      context.tr('players_roles'),
      sub: context.tr('players_optional_sub'),
      ListGroup(children: [xiRow('A'), xiRow('B')]),
      state: _pill(context.tr('optional_tag'), BadgeKind.voided),
    );

    // 6. Extra details (optional).
    final detailsCard = _section(
      ++n,
      context.tr('match_officials'),
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TextField(
          controller: umpires,
          textCapitalization: TextCapitalization.words,
          decoration: InputDecoration(labelText: context.tr('umpires'), hintText: context.tr('umpires_hint')),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: scorer,
          textCapitalization: TextCapitalization.words,
          decoration: InputDecoration(labelText: context.tr('scorer')),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: notes,
          minLines: 1,
          maxLines: 4,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(labelText: context.tr('notes'), hintText: context.tr('notes_hint')),
        ),
      ]),
      state: _pill(context.tr('optional_tag'), BadgeKind.voided),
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
          if (widget.resultOnly) resultCard else playersCard,
          detailsCard,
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

// ---------------------------------------------------------------- playing XI

class _XiResult {
  final List<String> ids;
  final String? captain, keeper;
  const _XiResult(this.ids, this.captain, this.keeper);
}

/// Pick a playing XI (optional): tick squad players, type a new name to add
/// one, and set captain and keeper if known.
class _XiSheet extends StatefulWidget {
  final Team team;
  final List<String> picked;
  final String? captain, keeper;
  const _XiSheet({required this.team, required this.picked, this.captain, this.keeper});
  @override
  State<_XiSheet> createState() => _XiSheetState();
}

class _XiSheetState extends State<_XiSheet> {
  late final ids = List.of(widget.picked);
  late String? captain = widget.captain, keeper = widget.keeper;
  final q = TextEditingController();

  @override
  void dispose() {
    q.dispose();
    super.dispose();
  }

  Future<void> _add(AppState s) async {
    final name = q.text.trim();
    if (name.isEmpty) return;
    final same = s.squadOf(widget.team.id).where((p) => p.name.toLowerCase() == name.toLowerCase()).firstOrNull;
    final p = same ?? await s.addPlayer(widget.team.id, name);
    if (!mounted) return;
    setState(() {
      if (!ids.contains(p.id)) ids.add(p.id);
      q.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final squad = s.squadOf(widget.team.id);
    final text = q.text.trim().toLowerCase();
    final shown = text.isEmpty ? squad : squad.where((p) => p.name.toLowerCase().contains(text)).toList();
    String nm(String id) => s.clubPlayer(id)?.name ?? id;
    final h = MediaQuery.of(context).size.height;
    return SizedBox(
      height: h * .85,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: Row(children: [
            Expanded(child: Text(widget.team.name, style: T.h2, overflow: TextOverflow.ellipsis)),
            Text(context.tr('xi_count', {'n': ids.length}), style: T.inter(14, 600, ids.length > 11 ? C.warn : C.g700)),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(children: [
            Expanded(
              child: TextField(
                controller: q,
                textCapitalization: TextCapitalization.words,
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) => _add(s),
                decoration: InputDecoration(
                  hintText: context.tr('search_squad_n', {'n': squad.length}),
                  prefixIcon: const Icon(Icons.search),
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(72, 48)),
              onPressed: q.text.trim().isEmpty ? null : () => _add(s),
              child: Text(context.tr('add')),
            ),
          ]),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: ListView(padding: const EdgeInsets.symmetric(horizontal: 16), children: [
            if (squad.isEmpty)
              EmptyState(
                icon: Icons.person_add_alt,
                title: context.tr('no_players_in', {'team': widget.team.name}),
                subtitle: context.tr('type_names_above'),
              )
            else
              ListGroup(children: [
                for (final p in shown)
                  CheckboxListTile(
                    value: ids.contains(p.id),
                    controlAffinity: ListTileControlAffinity.leading,
                    title: Text(p.name, style: T.title, overflow: TextOverflow.ellipsis),
                    subtitle: Text(roleLabel(context, p.role), style: T.sub),
                    onChanged: (v) => setState(() {
                      v == true ? ids.add(p.id) : ids.remove(p.id);
                      if (!ids.contains(captain)) captain = null;
                      if (!ids.contains(keeper)) keeper = null;
                    }),
                  ),
              ]),
            if (ids.isNotEmpty) ...[
              const SizedBox(height: 16),
              SectionLabel(context.tr('captain_keeper')),
              DropdownButtonFormField<String?>(
                initialValue: ids.contains(captain) ? captain : null,
                decoration: InputDecoration(labelText: context.tr('captain')),
                items: [
                  DropdownMenuItem(value: null, child: Text(context.tr('not_set'))),
                  for (final id in ids) DropdownMenuItem(value: id, child: Text(nm(id))),
                ],
                onChanged: (v) => setState(() => captain = v),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String?>(
                initialValue: ids.contains(keeper) ? keeper : null,
                decoration: InputDecoration(labelText: context.tr('wicketkeeper')),
                items: [
                  DropdownMenuItem(value: null, child: Text(context.tr('not_set'))),
                  for (final id in ids) DropdownMenuItem(value: id, child: Text(nm(id))),
                ],
                onChanged: (v) => setState(() => keeper = v),
              ),
            ],
            const SizedBox(height: 12),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: FilledButton(
            onPressed: () => Navigator.pop(context, _XiResult(ids, captain, keeper)),
            child: Text(context.tr('done')),
          ),
        ),
      ]),
    );
  }
}
