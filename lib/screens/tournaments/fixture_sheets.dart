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
import '../matches/awards_screens.dart';
import '../matches/new_match_screen.dart';
import '../matches/schedule_match_screen.dart';
import '../matches/scorecard_screen.dart';
import '../matches/scoring_screen.dart';
import 'stage_name_dialog.dart';

/// The match made for [f]: the one it was scored or typed in as, else a
/// live or scheduled match set up for it.
MatchRecord? fixtureMatch(AppState s, Tournament t, Fixture f) {
  if (f.matchId != null) {
    final m = s.data.matches.where((x) => x.id == f.matchId).firstOrNull;
    if (m != null) return m;
  }
  final linked = s.data.matches.where((x) => x.tournamentId == t.id && x.fixtureId == f.id).toList();
  return linked.where((x) => x.status == MatchStatus.live).firstOrNull ??
      linked.where((x) => x.status == MatchStatus.upcoming).firstOrNull ??
      linked.firstOrNull;
}

/// One side of a fixture as people read it: the team, where it comes from
/// ("Winner SF 1", "2nd Group A"), or "TBD".
String sideName(BuildContext context, Tournament t, Fixture f, String side) {
  final id = side == 'A' ? f.teamA : f.teamB;
  final src = side == 'A' ? f.srcA : f.srcB;
  if (id.isNotEmpty) return t.teamName(id);
  if (src.isNotEmpty) return describeSource(t, src);
  return context.trr('tbd');
}

/// "Sat 13 Dec, 9:00 PM", or "Date not set".
String fixtureWhen(BuildContext context, Fixture f) => f.noDate
    ? context.trr('date_not_set')
    : DateFormat('EEE d MMM, h:mm a', context.read<AppState>().lang).format(f.startsAt);

class _Act {
  final String id;
  final IconData icon;
  final String title;
  final String? sub;
  final bool danger, enabled;
  const _Act(this.id, this.icon, this.title, {this.sub, this.danger = false, this.enabled = true});
}

/// Everything the organiser can do with one match of the schedule: start
/// it, type in its result, move it, change its teams, postpone it, call it
/// off, replay it or delete it. Viewers go straight to the scorecard.
Future<void> openFixture(BuildContext context, Tournament t, Fixture f) async {
  final s = context.read<AppState>();
  final m = fixtureMatch(s, t, f);
  final live = m?.status == MatchStatus.live;
  final done = f.status == 'done';
  final known = f.teamA.isNotEmpty && f.teamB.isNotEmpty;
  void push(Widget w) => Navigator.push(context, MaterialPageRoute(builder: (_) => w));

  if (!t.organiser) {
    if (m != null && m.isManual) {
      push(MatchResultScreen(matchId: m.id));
    } else if (m != null && (live || done)) {
      push(ScorecardScreen(matchId: m.id));
    }
    return;
  }
  if (needsDecider(f)) {
    await showAppSheet(context, DeciderSheet(t: t, f: f));
    return;
  }

  final tied = done && (f.winner == 'tie' || f.winner == 'nr');
  final scored = m != null && !m.isManual && m.innings.isNotEmpty;
  final acts = <_Act>[
    if (live) ...[
      _Act('scoring', Icons.sports_cricket, context.trr('fx_open_scoring'), sub: context.trr('fx_open_scoring_sub')),
      _Act('scorecard', Icons.list_alt, context.trr('view_scorecard')),
    ] else if (done) ...[
      if (scored) _Act('scorecard', Icons.list_alt, context.trr('view_scorecard')),
      if (m != null && m.isManual) _Act('view_result', Icons.emoji_events_outlined, context.trr('fx_view_result')),
      if (!scored) _Act('edit_result', Icons.edit_note, context.trr('fx_edit_result'), sub: context.trr('fx_edit_result_sub')),
      if (isKnockout(f) && tied) _Act('decider', Icons.how_to_vote_outlined, context.trr('who_goes_through')),
      _Act('edit', Icons.schedule, context.trr('fx_change_when')),
      if (tied) _Act('replay', Icons.copy_all_outlined, context.trr('fx_replay'), sub: context.trr('fx_replay_sub')),
      if (!scored) _Act('clear', Icons.restart_alt, context.trr('fx_clear_result'), sub: context.trr('fx_clear_result_sub')),
    ] else ...[
      _Act('start', Icons.play_arrow_rounded, context.trr('fx_start'),
          sub: context.trr(known ? 'fx_start_sub' : 'fx_needs_teams'), enabled: known),
      _Act('result', Icons.edit_note, context.trr('fx_result_only'),
          sub: context.trr(known ? 'fx_result_only_sub' : 'fx_needs_teams'), enabled: known),
      _Act('edit', Icons.schedule, context.trr('fx_change_when')),
      _Act('teams', Icons.swap_horiz, context.trr('fx_change_teams'), sub: context.trr('fx_change_teams_sub')),
      _Act('setup', Icons.tune, context.trr('fx_setup'), sub: context.trr('fx_setup_sub')),
      if (!f.noDate) _Act('postpone', Icons.pause_circle_outline, context.trr('fx_postpone'), sub: context.trr('fx_postpone_sub')),
      _Act('abandon', Icons.cloud_outlined, context.trr('fx_abandon'), sub: context.trr('fx_abandon_sub')),
      _Act('replay', Icons.copy_all_outlined, context.trr('fx_replay'), sub: context.trr('fx_replay_sub')),
    ],
    if (!live && !scored) _Act('delete', Icons.delete_outline, context.trr('fx_delete'), danger: true),
  ];

  final choice = await showAppSheet<String>(
    context,
    _ActionsSheet(
      title: '${sideName(context, t, f, 'A')} ${context.trr('vs')} ${sideName(context, t, f, 'B')}',
      sub: [fixtureTitle(t, f), fixtureWhen(context, f), if (f.ground.isNotEmpty) f.ground].join(' · '),
      acts: acts,
    ),
  );
  if (choice == null || !context.mounted) return;
  final snap = f.copy();
  Future<void> save([String? msg, bool undo = true]) async {
    await s.saveTournament(t);
    if (!context.mounted || msg == null) return;
    toast(context, msg,
        action: undo ? context.trr('undo') : null,
        onAction: undo
            ? () {
                restoreFixture(f, snap);
                s.saveTournament(t);
              }
            : null);
  }

  switch (choice) {
    case 'scoring':
      push(ScoringScreen(matchId: m!.id));
    case 'scorecard':
      push(ScorecardScreen(matchId: m!.id));
    case 'view_result':
      push(MatchResultScreen(matchId: m!.id));
    case 'start':
      push(NewMatchScreen(existing: m != null && m.status == MatchStatus.upcoming ? m : _draftMatch(context, t, f)));
    case 'result':
      push(ScheduleMatchScreen(
          tournamentId: t.id, fixtureId: f.id, existing: m?.status == MatchStatus.upcoming ? m : null, resultOnly: true));
    case 'edit_result':
      if (m != null && m.isManual) {
        push(ScheduleMatchScreen(tournamentId: t.id, fixtureId: f.id, existing: m, resultOnly: true));
      } else {
        await showAppSheet(context, FixtureResultSheet(t: t, f: f));
      }
    case 'decider':
      await showAppSheet(context, DeciderSheet(t: t, f: f));
    case 'edit' || 'teams':
      final ok = await showAppSheet<bool>(context, FixtureEditSheet(t: t, f: f, teamsFirst: choice == 'teams'));
      if (ok == true && context.mounted) {
        toast(context, context.trr('fx_saved'), action: context.trr('undo'), onAction: () {
          restoreFixture(f, snap);
          s.saveTournament(t);
        });
      }
    case 'setup':
      push(ScheduleMatchScreen(tournamentId: t.id, fixtureId: f.id, existing: m?.status == MatchStatus.upcoming ? m : null));
    case 'postpone':
      f.noDate = true;
      await save(context.trr('fx_postponed'));
    case 'abandon':
      f
        ..status = 'done'
        ..winner = 'nr'
        ..aRuns = 0
        ..aWkts = 0
        ..aBalls = 0
        ..bRuns = 0
        ..bWkts = 0
        ..bBalls = 0;
      if (m != null && m.status == MatchStatus.upcoming) {
        // The scheduled match becomes a no result too.
        m
          ..status = MatchStatus.completed
          ..scoredByUs = false
          ..result = 'No result'
          ..manualScore = {'a_runs': 0, 'a_wkts': 0, 'a_balls': 0, 'b_runs': 0, 'b_wkts': 0, 'b_balls': 0, 'first': 'A', 'winner': 'nr'};
        f.matchId = m.id;
        await s.saveMatch(m);
      }
      await save(context.mounted ? context.trr('fx_abandoned') : null, false);
    case 'replay':
      final r = replayOf(f, newId: newId);
      t.fixtures.add(r);
      await s.saveTournament(t);
      if (context.mounted) {
        toast(context, context.trr('fx_replay_added'), action: context.trr('edit'), onAction: () {
          if (context.mounted) showAppSheet<bool>(context, FixtureEditSheet(t: t, f: r));
        });
      }
    case 'clear':
      final ok = await confirmDialog(context,
          title: context.trr('fx_clear_result'), body: context.trr('fx_clear_result_body'), yes: context.trr('fx_clear_yes'));
      if (!ok || !context.mounted) return;
      f
        ..status = 'scheduled'
        ..winner = null
        ..matchId = null
        ..aRuns = 0
        ..aWkts = 0
        ..aBalls = 0
        ..aAllOut = false
        ..bRuns = 0
        ..bWkts = 0
        ..bBalls = 0
        ..bAllOut = false;
      if (m != null && m.isManual) {
        // Back to a scheduled match with the same set-up.
        m
          ..status = MatchStatus.upcoming
          ..manualScore = null
          ..result = ''
          ..battingFirst = null
          ..scoredByUs = true;
        await s.saveMatch(m);
      }
      await save(context.mounted ? context.trr('fx_result_cleared') : null, false);
    case 'delete':
      final ok = await confirmDialog(context,
          title: context.trr('fx_delete_q'),
          body: context.trr('fx_delete_body'),
          yes: context.trr('fx_delete'),
          danger: true);
      if (!ok || !context.mounted) return;
      if (m != null && m.status == MatchStatus.upcoming) await s.deleteMatch(m);
      if (m != null && m.isManual) await s.deleteMatch(m);
      deleteFixture(t, f);
      await save(context.mounted ? context.trr('fx_deleted') : null, false);
  }
}

/// Puts back what [snap] had (for Undo).
void restoreFixture(Fixture f, Fixture snap) {
  f
    ..teamA = snap.teamA
    ..teamB = snap.teamB
    ..srcA = snap.srcA
    ..srcB = snap.srcB
    ..startsAt = snap.startsAt
    ..noDate = snap.noDate
    ..ground = snap.ground
    ..stage = snap.stage
    ..group = snap.group
    ..round = snap.round
    ..status = snap.status
    ..winner = snap.winner
    ..matchId = snap.matchId
    ..aRuns = snap.aRuns
    ..aWkts = snap.aWkts
    ..aBalls = snap.aBalls
    ..aAllOut = snap.aAllOut
    ..bRuns = snap.bRuns
    ..bWkts = snap.bWkts
    ..bBalls = snap.bBalls
    ..bAllOut = snap.bAllOut;
}

/// A match for the start screen with the fixture's teams, date, ground and
/// the tournament's rules, so nothing has to be typed again.
MatchRecord _draftMatch(BuildContext context, Tournament t, Fixture f) {
  final s = context.read<AppState>();
  final a = t.teamName(f.teamA), b = t.teamName(f.teamB);
  Team? club(String n) => s.teams.where((x) => x.name.toLowerCase() == n.toLowerCase()).firstOrNull;
  return MatchRecord(
    id: newId(),
    teamA: a,
    teamB: b,
    teamAId: club(a)?.id,
    teamBId: club(b)?.id,
    format: t.overs == 10 ? 'T10' : t.overs == 20 ? 'T20' : 'Custom',
    overs: t.overs,
    ballType: t.ballType,
    ground: f.ground,
    startsAt: f.noDate ? DateTime.now() : f.startsAt,
    tournamentId: t.id,
    fixtureId: f.id,
  );
}

class _ActionsSheet extends StatelessWidget {
  final String title, sub;
  final List<_Act> acts;
  const _ActionsSheet({required this.title, required this.sub, required this.acts});
  @override
  Widget build(BuildContext context) => ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * .85),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(title, style: T.h2, maxLines: 2, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 2),
            Text(sub, style: T.sub),
            const SizedBox(height: 12),
            ListGroup(children: [
              for (final a in acts)
                Opacity(
                  opacity: a.enabled ? 1 : .55,
                  child: ListRow(
                    leading: IconCircle(a.icon,
                        bg: a.danger ? C.overBg : C.g100, fg: a.danger ? C.danger : (a.enabled ? C.g700 : C.muted)),
                    title: a.title,
                    subtitle: a.sub,
                    titleStyle: a.danger ? T.inter(15, 600, C.danger) : null,
                    onTap: a.enabled ? () => Navigator.pop(context, a.id) : null,
                  ),
                ),
            ]),
          ]),
        ),
      );
}

// ------------------------------------------------------------- edit sheet

/// Change a match of the schedule: its stage, where each team comes from
/// (a team, a table place, the winner or loser of another match), date,
/// time and ground. Warns about clashes before saving; saving closes with
/// true and the caller offers Undo.
class FixtureEditSheet extends StatefulWidget {
  final Tournament t;
  final Fixture f;
  final bool teamsFirst;
  const FixtureEditSheet({super.key, required this.t, required this.f, this.teamsFirst = false});
  @override
  State<FixtureEditSheet> createState() => _FixtureEditSheetState();
}

class _FixtureEditSheetState extends State<FixtureEditSheet> {
  late final Fixture d = widget.f.copy();
  late final ground = TextEditingController(text: widget.f.ground);
  late String stage = stageKey(widget.f);
  final mode = <String, String>{};
  String? err;

  Tournament get t => widget.t;
  bool get played => widget.f.status != 'scheduled' || fixtureMatch(context.read<AppState>(), t, widget.f)?.status == MatchStatus.live;

  @override
  void initState() {
    super.initState();
    for (final side in ['A', 'B']) {
      final src = side == 'A' ? d.srcA : d.srcB;
      mode[side] = src.startsWith('G:')
          ? 'table'
          : src.startsWith('W:')
              ? 'winner'
              : src.startsWith('L:')
                  ? 'loser'
                  : 'team';
    }
  }

  @override
  void dispose() {
    ground.dispose();
    super.dispose();
  }

  String _src(String side) => side == 'A' ? d.srcA : d.srcB;
  String _team(String side) => side == 'A' ? d.teamA : d.teamB;

  void _set(String side, {required String team, required String src}) {
    if (side == 'A') {
      d
        ..teamA = team
        ..srcA = src;
    } else {
      d
        ..teamB = team
        ..srcB = src;
    }
    // Teams from a table, a winner or a loser fill in from their source.
    if (src.isNotEmpty && !src.startsWith('T:')) {
      final id = resolveSource(t, src);
      if (side == 'A') {
        d.teamA = id;
      } else {
        d.teamB = id;
      }
    }
  }

  Future<void> _pickTeam(String side) async {
    final s = context.read<AppState>();
    final other = _team(side == 'A' ? 'B' : 'A');
    final choice = await showSearchPicker(
      context,
      title: context.tr(side == 'A' ? 'team_a' : 'team_b'),
      items: [
        for (final tm in t.teams)
          PickerItem(tm.id, tm.name,
              subtitle: t.groups.length > 1 ? '${context.trr('group')} ${tm.group}' : null,
              disabledReason: tm.id == other ? context.trr('picker_other_side', {'side': context.trr(side == 'A' ? 'team_b' : 'team_a')}) : null),
      ],
      selectedId: _team(side).isEmpty ? null : _team(side),
      noneLabel: context.trr('not_decided'),
      noneSub: context.trr('not_decided_sub'),
      createKey: 'picker_add_team',
      createSub: context.trr('adds_to_tournament'),
      emptyTitle: context.trr('no_teams_yet'),
      allLabel: context.trr('all_teams'),
    );
    if (choice == null || !mounted) return;
    var id = choice.id ?? '';
    if (choice.newName != null) {
      final n = choice.newName!.trim();
      final same = t.teams.where((x) => x.name.toLowerCase() == n.toLowerCase()).firstOrNull;
      if (same != null) {
        id = same.id;
      } else {
        final g = d.stage == 'group' ? d.group : (t.groups.isEmpty ? 'A' : t.groups.first);
        final tm = TournamentTeam(id: newId(), name: n, group: g);
        t.teams.add(tm);
        await s.saveTournament(t);
        id = tm.id;
      }
    }
    setState(() => _set(side, team: choice.none ? '' : id, src: choice.none || id.isEmpty || !isKnockout(d) ? '' : 'T:$id'));
  }

  void _moveStage(String key) {
    final st = stagesOf(t).where((x) => x.key == key).firstOrNull;
    final name = key.substring(key.indexOf(':') + 1);
    if (key.startsWith('group:')) {
      d
        ..stage = 'group'
        ..group = name
        ..round = '';
    } else if (key.startsWith('super:')) {
      d
        ..stage = 'super'
        ..group = name
        ..round = st?.fixtures.firstOrNull?.round ?? name;
    } else if (key.startsWith('round:')) {
      final like = st?.fixtures.where((x) => x.id != d.id).firstOrNull;
      d
        ..stage = like?.stage ?? fixtureForNewStage(name, at: d.startsAt, newId: newId).stage
        ..group = ''
        ..round = name;
    } else {
      d
        ..stage = name
        ..group = ''
        ..round = '';
    }
    // Table matches take teams as they are; knockout slots keep sources.
    if (isTableMatch(d)) {
      for (final side in ['A', 'B']) {
        if (mode[side] != 'team') mode[side] = 'team';
        _set(side, team: _team(side), src: '');
      }
    }
    stage = key;
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final v = await showDatePicker(
        context: context,
        initialDate: d.startsAt,
        firstDate: now.subtract(const Duration(days: 365)),
        lastDate: now.add(const Duration(days: 730)));
    if (v == null) return;
    setState(() {
      d
        ..startsAt = DateTime(v.year, v.month, v.day, d.startsAt.hour, d.startsAt.minute)
        ..noDate = false;
    });
  }

  Future<void> _pickTime() async {
    final v = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(d.startsAt));
    if (v == null) return;
    setState(() {
      d
        ..startsAt = DateTime(d.startsAt.year, d.startsAt.month, d.startsAt.day, v.hour, v.minute)
        ..noDate = false;
    });
  }

  Future<void> _save() async {
    if (d.teamA.isNotEmpty && d.teamA == d.teamB || d.srcA.isNotEmpty && d.srcA == d.srcB) {
      setState(() => err = context.tr('same_team_twice'));
      return;
    }
    if (d.srcA == 'W:${d.id}' || d.srcA == 'L:${d.id}' || d.srcB == 'W:${d.id}' || d.srcB == 'L:${d.id}') {
      setState(() => err = context.tr('fx_feeds_itself'));
      return;
    }
    d.ground = ground.text.trim();
    final f = widget.f;
    f
      ..teamA = d.teamA
      ..teamB = d.teamB
      ..srcA = d.srcA
      ..srcB = d.srcB
      ..startsAt = d.startsAt
      ..noDate = d.noDate
      ..ground = d.ground
      ..stage = d.stage
      ..group = d.group
      ..round = d.round;
    await context.read<AppState>().saveTournament(t);
    if (mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    d.ground = ground.text.trim();
    final issues = scheduleIssues(t, d);
    final lock = played;
    final grounds = {for (final x in t.fixtures) if (x.ground.isNotEmpty) x.ground}.toList()..sort();
    final teamsCard = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final side in ['A', 'B']) ...[
        SectionLabel(context.tr(side == 'A' ? 'team_a' : 'team_b')),
        const SizedBox(height: 6),
        if (isKnockout(d))
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final (k, label) in [
              ('team', context.tr('fx_mode_team')),
              ('table', context.tr('fx_mode_table')),
              ('winner', context.tr('fx_mode_winner')),
              ('loser', context.tr('fx_mode_loser')),
            ])
              if (k != 'table' || tableGroups(t).isNotEmpty)
                ChoiceChip(
                  label: Text(label),
                  selected: mode[side] == k,
                  selectedColor: C.g100,
                  onSelected: lock
                      ? null
                      : (_) => setState(() {
                            mode[side] = k;
                            err = null;
                          }),
                ),
          ]),
        const SizedBox(height: 8),
        _sourceField(side, lock),
        const SizedBox(height: 14),
      ],
      if (lock) Text(context.tr('fx_played_keeps_teams'), style: T.help),
    ]);
    final whenCard = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(
          child: _box(context.tr('date'), d.noDate ? context.tr('not_set') : DateFormat('EEE d MMM', s.lang).format(d.startsAt),
              Icons.calendar_today, _pickDate),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _box(context.tr('start_time'), d.noDate ? context.tr('not_set') : clockText(s.lang, d.startsAt),
              Icons.schedule, _pickTime),
        ),
      ]),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        dense: true,
        title: Text(context.tr('no_date_yet'), style: T.body),
        value: d.noDate,
        onChanged: lock ? null : (v) => setState(() => d.noDate = v),
      ),
      TextField(
        controller: ground,
        decoration: InputDecoration(labelText: context.tr('ground'), prefixIcon: const Icon(Icons.place_outlined)),
        onChanged: (_) => setState(() {}),
      ),
      if (grounds.isNotEmpty) ...[
        const SizedBox(height: 6),
        Wrap(spacing: 6, runSpacing: 4, children: [
          for (final g in grounds.take(6))
            ActionChip(
              label: Text(g),
              onPressed: () => setState(() => ground.text = g),
            ),
        ]),
      ],
    ]);
    final sts = stagesOf(t);
    final keys = {for (final x in sts) x.key};
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * .9),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Expanded(child: Text(context.tr('edit_match'), style: T.h2)),
                Text(fixtureTitle(t, widget.f), style: T.sub),
              ]),
              const SizedBox(height: 12),
              if (!lock) ...[
                DropdownButtonFormField<String>(
                  key: ValueKey('fx-stage-$stage'),
                  initialValue: keys.contains(stage) || stage.startsWith('round:') ? stage : null,
                  isExpanded: true,
                  decoration: InputDecoration(labelText: context.tr('stage')),
                  items: [
                    for (final x in sts) DropdownMenuItem(value: x.key, child: Text(x.name, overflow: TextOverflow.ellipsis)),
                    if (!keys.contains(stage) && stage.startsWith('round:'))
                      DropdownMenuItem(value: stage, child: Text(stageKeyName(t, stage))),
                    DropdownMenuItem(
                        value: '__new__',
                        child: Text('+ ${context.tr('new_stage_item')}', style: T.inter(15, 600, C.g700))),
                  ],
                  onChanged: (v) async {
                    if (v == null) return;
                    if (v == '__new__') {
                      final k = await askStageKey(context, t);
                      if (!mounted) return;
                      setState(() {
                        if (k != null) _moveStage(k);
                      });
                      return;
                    }
                    setState(() => _moveStage(v));
                  },
                ),
                const SizedBox(height: 14),
              ],
              if (widget.teamsFirst) ...[teamsCard, whenCard] else ...[whenCard, const SizedBox(height: 14), teamsCard],
              for (final i in issues) ...[
                const SizedBox(height: 8),
                _warn(context, i),
              ],
              if (err != null) ...[const SizedBox(height: 8), Text(err!, style: T.err)],
            ]),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: Row(children: [
            Expanded(
              child: OutlinedButton(onPressed: () => Navigator.pop(context, false), child: Text(context.tr('cancel'))),
            ),
            const SizedBox(width: 10),
            Expanded(child: FilledButton(onPressed: _save, child: Text(context.tr('save_changes')))),
          ]),
        ),
      ]),
    );
  }

  Widget _warn(BuildContext context, ScheduleIssue i) {
    final text = context.tr('issue_${i.kind}', i.args);
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: C.dueCardBg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: C.dueCardLine),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Icon(Icons.warning_amber_rounded, size: 18, color: C.warn),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: T.inter(13, 500, C.ink))),
      ]),
    );
  }

  Widget _box(String label, String value, IconData icon, VoidCallback? onTap) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: InputDecorator(
          decoration: InputDecoration(labelText: label, prefixIcon: Icon(icon, size: 18)),
          child: Text(value, style: T.body, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
      );

  Widget _sourceField(String side, bool lock) {
    final src = _src(side);
    switch (mode[side]) {
      case 'table':
        final groups = tableGroups(t);
        final p = src.startsWith('G:') ? src.split(':') : <String>[];
        final g = p.length == 3 && groups.contains(p[1]) ? p[1] : (groups.isEmpty ? null : groups.first);
        final pos = p.length == 3 ? int.tryParse(p[2]) ?? 1 : 1;
        final size = g == null ? 2 : standings(t, g).length.clamp(2, 32);
        String gName(String x) => t.groups.contains(x) ? (t.groups.length > 1 ? 'Group $x' : 'League') : superName(t, x);
        return Row(children: [
          Expanded(
            flex: 3,
            child: DropdownButtonFormField<String>(
              initialValue: g,
              isExpanded: true,
              decoration: InputDecoration(labelText: context.tr('fx_from_table')),
              items: [for (final x in groups) DropdownMenuItem(value: x, child: Text(gName(x)))],
              onChanged: lock ? null : (v) => setState(() => _set(side, team: '', src: 'G:$v:$pos')),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            flex: 2,
            child: DropdownButtonFormField<int>(
              initialValue: pos <= size ? pos : 1,
              isExpanded: true,
              decoration: InputDecoration(labelText: context.tr('fx_place')),
              items: [for (var i = 1; i <= size; i++) DropdownMenuItem(value: i, child: Text(_ordinal(i)))],
              onChanged: lock || g == null ? null : (v) => setState(() => _set(side, team: '', src: 'G:$g:$v')),
            ),
          ),
        ]);
      case 'winner' || 'loser':
        final w = mode[side] == 'winner';
        final others = [...t.fixtures.where((x) => x.id != d.id)]..sort((a, b) {
            if (a.noDate != b.noDate) return a.noDate ? 1 : -1;
            return a.startsAt.compareTo(b.startsAt);
          });
        final cur = src.length > 2 && (src.startsWith('W:') || src.startsWith('L:')) ? src.substring(2) : null;
        return DropdownButtonFormField<String>(
          initialValue: others.any((x) => x.id == cur) ? cur : null,
          isExpanded: true,
          decoration: InputDecoration(labelText: context.tr(w ? 'fx_mode_winner' : 'fx_mode_loser')),
          items: [
            for (final o in others)
              DropdownMenuItem(
                value: o.id,
                child: Text(
                    '${isKnockout(o) ? shortStage(t, o) : fixtureTitle(t, o)} · ${o.noDate ? context.tr('not_set') : DateFormat('d MMM').format(o.startsAt)}',
                    overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: lock ? null : (v) => setState(() => _set(side, team: '', src: '${w ? 'W' : 'L'}:$v')),
        );
      default:
        final id = _team(side);
        return PickerField(
          value: id.isEmpty ? null : t.teamName(id),
          hint: context.tr('not_decided_tap'),
          dashed: id.isEmpty,
          onClear: id.isEmpty || lock ? null : () => setState(() => _set(side, team: '', src: '')),
          onTap: lock ? null : () => _pickTeam(side),
        );
    }
  }

  static String _ordinal(int n) => switch (n) { 1 => '1st', 2 => '2nd', 3 => '3rd', _ => '${n}th' };
}

// ------------------------------------------------------------ result sheet

/// Typed-in result for a fixture with no match behind it (tournaments from
/// older versions).
class FixtureResultSheet extends StatefulWidget {
  final Tournament t;
  final Fixture f;
  const FixtureResultSheet({super.key, required this.t, required this.f});
  @override
  State<FixtureResultSheet> createState() => _FixtureResultSheetState();
}

class _FixtureResultSheetState extends State<FixtureResultSheet> {
  late final ar = TextEditingController(text: '${widget.f.aRuns}');
  late final aw = TextEditingController(text: '${widget.f.aWkts}');
  late final ao = TextEditingController(text: _ov(widget.f.aBalls, widget.t.overs));
  late final br = TextEditingController(text: '${widget.f.bRuns}');
  late final bw = TextEditingController(text: '${widget.f.bWkts}');
  late final bo = TextEditingController(text: _ov(widget.f.bBalls, widget.t.overs));
  late String outcome = widget.f.winner == 'nr' ? 'nr' : 'normal';
  String? through;

  static String _ov(int balls, int overs) =>
      balls == 0 ? '$overs' : '${balls ~/ 6}${balls % 6 == 0 ? '' : '.${balls % 6}'}';

  int _balls(String s) {
    final p = s.trim().split('.');
    return (int.tryParse(p[0]) ?? 0) * 6 + (p.length > 1 ? int.tryParse(p[1]) ?? 0 : 0);
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.t, f = widget.f;
    Widget line(String team, TextEditingController r, TextEditingController w, TextEditingController o) => Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(team, style: T.title, maxLines: 1, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 6),
            Row(children: [
              Expanded(
                  child: TextField(
                      controller: r,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(labelText: context.tr('runs_label')))),
              const SizedBox(width: 8),
              Expanded(
                  child: TextField(
                      controller: w,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(labelText: context.tr('wkts_label')))),
              const SizedBox(width: 8),
              Expanded(
                  child: TextField(
                      controller: o,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: InputDecoration(labelText: context.tr('overs_short')))),
            ]),
          ]),
        );
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(context.tr('enter_result'), style: T.h2),
        const SizedBox(height: 12),
        ChoiceChips<String>(
          value: outcome,
          onChanged: (v) => setState(() => outcome = v),
          options: [('normal', context.tr('played')), ('nr', context.tr('no_result'))],
        ),
        const SizedBox(height: 12),
        if (outcome == 'normal') ...[
          line(t.teamName(f.teamA), ar, aw, ao),
          line(t.teamName(f.teamB), br, bw, bo),
        ],
        if (isKnockout(f)) ...[
          Text(context.tr('ko_if_level'), style: T.sub),
          const SizedBox(height: 8),
          ChoiceChips<String>(
            value: through,
            onChanged: (v) => setState(() => through = v),
            options: [(f.teamA, t.teamName(f.teamA)), (f.teamB, t.teamName(f.teamB))],
          ),
          const SizedBox(height: 12),
        ],
        FilledButton(
          onPressed: () {
            if (outcome == 'nr') {
              f
                ..status = 'done'
                ..winner = 'nr';
            } else {
              f
                ..aRuns = int.tryParse(ar.text) ?? 0
                ..aWkts = (int.tryParse(aw.text) ?? 0).clamp(0, 10)
                ..aBalls = _balls(ao.text)
                ..aAllOut = (int.tryParse(aw.text) ?? 0) >= 10
                ..bRuns = int.tryParse(br.text) ?? 0
                ..bWkts = (int.tryParse(bw.text) ?? 0).clamp(0, 10)
                ..bBalls = _balls(bo.text)
                ..bAllOut = (int.tryParse(bw.text) ?? 0) >= 10
                ..status = 'done';
              f.winner = f.aRuns > f.bRuns ? f.teamA : f.bRuns > f.aRuns ? f.teamB : 'tie';
            }
            if (isKnockout(f) && (f.winner == 'tie' || f.winner == 'nr') && through != null) f.winner = through;
            context.read<AppState>().saveTournament(t);
            Navigator.pop(context);
          },
          child: Text(context.tr('save')),
        ),
      ]),
    );
  }
}

/// A knockout match that ended level: who goes through (super over,
/// bowl-out or toss)?
class DeciderSheet extends StatefulWidget {
  final Tournament t;
  final Fixture f;
  const DeciderSheet({super.key, required this.t, required this.f});
  @override
  State<DeciderSheet> createState() => _DeciderSheetState();
}

class _DeciderSheetState extends State<DeciderSheet> {
  String? through;
  @override
  Widget build(BuildContext context) {
    final t = widget.t, f = widget.f;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(context.tr('who_goes_through'), style: T.h2),
        const SizedBox(height: 4),
        Text(context.tr('who_goes_through_sub'), style: T.sub),
        const SizedBox(height: 12),
        ChoiceChips<String>(
          value: through,
          onChanged: (v) => setState(() => through = v),
          options: [(f.teamA, t.teamName(f.teamA)), (f.teamB, t.teamName(f.teamB))],
        ),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: through == null
              ? null
              : () {
                  f.winner = through;
                  context.read<AppState>().saveTournament(t);
                  Navigator.pop(context);
                },
          child: Text(context.tr('save')),
        ),
        if (f.matchId != null) ...[
          const SizedBox(height: 8),
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              Navigator.push(context, MaterialPageRoute(builder: (_) => ScorecardScreen(matchId: f.matchId!)));
            },
            child: Text(context.tr('view_scorecard')),
          ),
        ],
      ]),
    );
  }
}
