import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../data/app_state.dart';
import '../../data/seed.dart' show newId;
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../theme/tokens.dart';
import '../../tournament/bracket.dart';
import '../../tournament/schedule.dart';
import '../../tournament/stages.dart';
import '../../widgets/ds.dart';
import '../../widgets/swipe_row.dart';
import '../../widgets/search_picker.dart';
import '../matches/awards_screens.dart';
import '../matches/new_match_screen.dart';
import '../matches/schedule_match_screen.dart';
import '../matches/scorecard_screen.dart';
import '../matches/scoring_screen.dart';
import 'stage_name_dialog.dart';
import '../../widgets/touch.dart' show withTick;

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
/// ("Group A winner", "Winner of Semi-final 1"), or "TBD".
String sideName(BuildContext context, Tournament t, Fixture f, String side) {
  final id = side == 'A' ? f.teamA : f.teamB;
  final src = side == 'A' ? f.srcA : f.srcB;
  if (id.isNotEmpty) return t.teamName(id);
  if (src.isNotEmpty) return sourceLabel(context, t, src);
  return context.trr('tbd');
}

/// Where a team comes from, in cricket words and the app's language: a
/// team, "Group A winner", "Group B runner-up", "3rd in League",
/// "1st in Super 4", "Winner of Semi-final 1", "Loser of Qualifier 1".
String sourceLabel(BuildContext context, Tournament t, String src) {
  if (src.startsWith('T:')) return t.teamName(src.substring(2));
  if (src.startsWith('G:')) {
    final p = src.split(':');
    if (p.length != 3) return context.trr('tbd');
    final g = p[1], n = int.tryParse(p[2]) ?? 1;
    final args = <String, Object>{'g': g, 'n': n, 'p': ordinal(n), 'table': superName(t, g)};
    if (!t.groups.contains(g)) return context.trr('src_table_place', args);
    if (t.groups.length < 2) return context.trr('src_league_place', args);
    return context.trr(switch (n) { 1 => 'src_group_winner', 2 => 'src_group_runner_up', _ => 'src_group_place' }, args);
  }
  if (src.startsWith('W:') || src.startsWith('L:')) {
    final f = t.fixtures.where((x) => x.id == src.substring(2)).firstOrNull;
    if (f == null) return context.trr('tbd');
    return context.trr(src.startsWith('W:') ? 'src_winner_of' : 'src_loser_of', {'m': fixtureTitle(t, f)});
  }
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
///
/// [only] runs one of those actions (a swipe) without the sheet.
Future<void> openFixture(BuildContext context, Tournament t, Fixture f, {String? only}) async {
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
  // Names only; a line under one is why it can't be used now.
  final acts = <_Act>[
    if (live) ...[
      _Act('scoring', Icons.sports_cricket, context.trr('fx_open_scoring')),
      _Act('scorecard', Icons.list_alt, context.trr('view_scorecard')),
    ] else if (done) ...[
      if (scored) _Act('scorecard', Icons.list_alt, context.trr('view_scorecard')),
      if (m != null && m.isManual) _Act('view_result', Icons.emoji_events_outlined, context.trr('fx_view_result')),
      if (!scored) _Act('edit_result', Icons.edit_note, context.trr('fx_edit_result')),
      if (isKnockout(f) && tied) _Act('decider', Icons.how_to_vote_outlined, context.trr('who_goes_through')),
      _Act('edit', Icons.schedule, context.trr('fx_change_when')),
      if (tied) _Act('replay', Icons.copy_all_outlined, context.trr('fx_replay')),
      if (!scored) _Act('clear', Icons.restart_alt, context.trr('fx_clear_result')),
    ] else ...[
      _Act('start', Icons.play_arrow_rounded, context.trr('fx_start'),
          sub: known ? null : context.trr('fx_needs_teams'), enabled: known),
      _Act('result', Icons.edit_note, context.trr('fx_result_only'),
          sub: known ? null : context.trr('fx_needs_teams'), enabled: known),
      _Act('edit', Icons.schedule, context.trr('fx_change_when')),
      _Act('swap', Icons.swap_vert, context.trr('fx_swap'), sub: context.trr('fx_swap_sub')),
      _Act('teams', Icons.swap_horiz, context.trr('fx_change_teams')),
      _Act('setup', Icons.tune, context.trr('fx_setup')),
      if (!f.noDate) _Act('postpone', Icons.pause_circle_outline, context.trr('fx_postpone')),
      _Act('abandon', Icons.cloud_outlined, context.trr('fx_abandon')),
      _Act('replay', Icons.copy_all_outlined, context.trr('fx_replay')),
    ],
    if (!live && !scored) _Act('delete', Icons.delete_outline, context.trr('fx_delete'), danger: true),
  ];

  final choice = only != null
      ? (acts.any((a) => a.id == only && a.enabled) ? only : null)
      : await showAppSheet<String>(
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
    case 'swap':
      await swapFixture(context, t, f);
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

/// Picks another match not played yet and trades date, time and ground
/// with it. Undo puts both back; a swap that puts a match before one it
/// waits for says so.
Future<void> swapFixture(BuildContext context, Tournament t, Fixture f) async {
  final s = context.read<AppState>();
  final others = swapCandidates(t, f);
  if (others.isEmpty) {
    toast(context, context.trr('fx_swap_none'));
    return;
  }
  final o = await showAppSheet<Fixture>(context, _SwapSheet(t: t, f: f, others: others));
  if (o == null || !context.mounted) return;
  final a = f.copy(), b = o.copy();
  swapSlots(f, o);
  await s.saveTournament(t);
  if (!context.mounted) return;
  final late = [f, o].where((x) => scheduleIssues(t, x).any((i) => i.kind == 'feeds_later')).firstOrNull;
  toast(
      context,
      late != null
          ? context.trr('fx_swap_warn', {'m': fixtureTitle(t, late)})
          : context.trr('fx_swapped', {'m': fixtureTitle(t, o)}),
      action: context.trr('undo'), onAction: () {
    restoreFixture(f, a);
    restoreFixture(o, b);
    s.saveTournament(t);
  });
}

/// The matches a match can swap with, by date: each shows its slot.
class _SwapSheet extends StatelessWidget {
  final Tournament t;
  final Fixture f;
  final List<Fixture> others;
  const _SwapSheet({required this.t, required this.f, required this.others});
  @override
  Widget build(BuildContext context) {
    final lang = context.watch<AppState>().lang;
    String when(Fixture x) => x.noDate
        ? context.tr('date_not_set')
        : '${DateFormat('EEE d MMM', lang).format(x.startsAt)} · ${clockText(lang, x.startsAt)}';
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * .85),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(context.tr('fx_swap_pick'), style: T.h2),
          const SizedBox(height: 2),
          Text(
              context.tr('fx_swap_pick_sub', {
                'm': '${sideName(context, t, f, 'A')} ${context.tr('vs')} ${sideName(context, t, f, 'B')}',
                'when': [when(f), if (f.ground.isNotEmpty) f.ground].join(' · '),
              }),
              style: T.sub),
          const SizedBox(height: 12),
          Flexible(
            child: SingleChildScrollView(
              child: ListGroup(children: [
                for (final o in others)
                  ListRow(
                    key: ValueKey('swap_${o.id}'),
                    leading: IconCircle(Icons.swap_vert, bg: C.g100, fg: C.g700),
                    title: '${sideName(context, t, o, 'A')} ${context.tr('vs')} ${sideName(context, t, o, 'B')}',
                    subtitle: [fixtureTitle(t, o), when(o), if (o.ground.isNotEmpty) o.ground].join(' · '),
                    onTap: () => Navigator.pop(context, o),
                  ),
              ]),
            ),
          ),
        ]),
      ),
    );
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
  String? err;

  Tournament get t => widget.t;
  bool get played => widget.f.status != 'scheduled' || fixtureMatch(context.read<AppState>(), t, widget.f)?.status == MatchStatus.live;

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

  /// One list for a side: the teams, and in a knockout match the places
  /// still to be decided, in cricket words: "Group A winner", "3rd in League",
  /// "Winner of Semi-final 1", "Loser of Qualifier 1".
  Future<void> _pickSide(String side) async {
    final s = context.read<AppState>();
    final other = side == 'A' ? 'B' : 'A';
    final otherTeam = _team(other), otherSrc = _src(other);
    final taken = context.trr('picker_other_side', {'side': context.trr(other == 'A' ? 'team_a' : 'team_b')});
    final ko = isKnockout(d);
    final teamsLabel = ko ? context.trr('teams') : null;
    final teams = [...t.teams]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    // Only matches played before this one, or not dated yet, can send a
    // team into it. The current pick always stays in the list.
    final src = _src(side), team = _team(side);
    bool before(Fixture o) =>
        d.noDate || o.noDate || o.startsAt.isBefore(d.startsAt) || src == 'W:${o.id}' || src == 'L:${o.id}';
    final matches = [...t.fixtures.where((x) => x.id != d.id && isKnockout(x) && before(x))]..sort((a, b) {
        if (a.noDate != b.noDate) return a.noDate ? 1 : -1;
        return a.startsAt.compareTo(b.startsAt);
      });
    String matchSub(Fixture o) => [
          '${sideName(context, t, o, 'A')} ${context.trr('vs')} ${sideName(context, t, o, 'B')}',
          if (!o.noDate) DateFormat('d MMM', s.lang).format(o.startsAt),
        ].join(' · ');
    final items = <PickerItem>[
      for (final tm in teams)
        PickerItem('T:${tm.id}', tm.name,
            section: teamsLabel,
            leading: _initial(tm.name),
            subtitle: t.groups.length > 1 ? '${context.trr('group')} ${tm.group}' : null,
            disabledReason: tm.id == otherTeam ? taken : null),
      if (ko)
        for (final g in tableGroups(t))
          for (var n = 1; n <= _tableSize(g); n++)
            PickerItem('G:$g:$n', sourceLabel(context, t, 'G:$g:$n'),
                section: context.trr('fx_sec_table'),
                leading: const IconCircle(Icons.format_list_numbered),
                subtitle: _placeNow(g, n),
                disabledReason: 'G:$g:$n' == otherSrc ? taken : null),
      if (ko)
        for (final o in matches)
          PickerItem('W:${o.id}', sourceLabel(context, t, 'W:${o.id}'),
              section: context.trr('fx_sec_winners'),
              leading: const IconCircle(Icons.emoji_events_outlined),
              subtitle: matchSub(o),
              disabledReason: 'W:${o.id}' == otherSrc ? taken : null),
      if (ko)
        for (final o in matches)
          PickerItem('L:${o.id}', sourceLabel(context, t, 'L:${o.id}'),
              section: context.trr('fx_sec_losers'),
              leading: const IconCircle(Icons.replay, bg: C.segBg, fg: C.muted),
              subtitle: matchSub(o),
              disabledReason: 'L:${o.id}' == otherSrc ? taken : null),
    ];
    final choice = await showSearchPicker(
      context,
      title: context.trr(side == 'A' ? 'team_a' : 'team_b'),
      items: items,
      selectedId: src.isNotEmpty ? src : (team.isEmpty ? null : 'T:$team'),
      noneLabel: context.trr('not_decided'),
      noneSub: context.trr('not_decided_sub'),
      createKey: 'picker_add_team',
      createSub: context.trr('adds_to_tournament'),
      searchHint: context.trr(ko ? 'fx_search_side' : 'search_or_create'),
      emptyTitle: context.trr('no_teams_yet'),
      allLabel: context.trr('all_teams'),
    );
    if (choice == null || !mounted) return;
    if (choice.none) {
      setState(() => _set(side, team: '', src: ''));
      return;
    }
    var id = choice.id ?? '';
    if (choice.newName != null) {
      final n = choice.newName!.trim();
      final same = t.teams.where((x) => x.name.toLowerCase() == n.toLowerCase()).firstOrNull;
      if (same != null) {
        id = 'T:${same.id}';
      } else {
        final g = d.stage == 'group' ? d.group : (t.groups.isEmpty ? 'A' : t.groups.first);
        final tm = TournamentTeam(id: newId(), name: n, group: g);
        t.teams.add(tm);
        await s.saveTournament(t);
        id = 'T:${tm.id}';
      }
    }
    if (!mounted || id.isEmpty) return;
    setState(() {
      err = null;
      if (id.startsWith('T:')) {
        final tid = id.substring(2);
        _set(side, team: tid, src: ko ? id : '');
      } else {
        _set(side, team: '', src: id);
      }
    });
  }

  /// Places in table [g]: its teams, or the places a Super league takes in.
  int _tableSize(String g) {
    if (t.groups.contains(g)) return t.teams.where((x) => x.group == g).length.clamp(2, 16).toInt();
    final ins = {
      for (final f in t.fixtures.where((f) => f.stage == 'super' && f.group == g)) ...[
        f.srcA.isNotEmpty ? f.srcA : f.teamA,
        f.srcB.isNotEmpty ? f.srcB : f.teamB,
      ]
    }..remove('');
    return ins.length.clamp(2, 16).toInt();
  }

  /// Who holds place [n] of table [g]: the team once the table is done,
  /// "Now: Lions" while it is being played, nothing before it starts.
  String? _placeNow(String g, int n) {
    final rows = standings(t, g);
    if (n > rows.length || rows.every((r) => r.p == 0)) return null;
    final name = rows[n - 1].team.name;
    return groupFinished(t, g) ? name : context.trr('fx_place_now', {'team': name});
  }

  static Widget _initial(String name) => CircleAvatar(
        radius: 18,
        backgroundColor: C.g100,
        child: Text(name.isEmpty ? '?' : name.characters.first.toUpperCase(), style: T.inter(14, 700, C.g700)),
      );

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
    final teamsCard = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final side in ['A', 'B']) ...[
        SectionLabel(context.tr(side == 'A' ? 'team_a' : 'team_b')),
        const SizedBox(height: 6),
        _sideField(side, lock),
        const SizedBox(height: 12),
      ],
      Text(context.tr(lock ? 'fx_played_keeps_teams' : (isKnockout(d) ? 'fx_side_help' : 'fx_side_help_table')), style: T.help),
      const SizedBox(height: 4),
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
      // The tournament's match times, one tap each.
      if (t.schedule != null && !d.noDate) ...[
        const SizedBox(height: 10),
        Text(context.tr('md_slot_chips'), style: T.inter(12.5, 600, C.muted)),
        const SizedBox(height: 6),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final m in t.schedule!.times)
            AppChip(
              key: ValueKey('slot_$m'),
              label: clockText(s.lang, DateTime(2000, 1, 1, m ~/ 60, m % 60)),
              selected: d.startsAt.hour * 60 + d.startsAt.minute == m,
              onTap: () => setState(() =>
                  d.startsAt = DateTime(d.startsAt.year, d.startsAt.month, d.startsAt.day, m ~/ 60, m % 60)),
            ),
        ]),
      ],
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        dense: true,
        title: Text(context.tr('no_date_yet'), style: T.body),
        value: d.noDate,
        onChanged: withTick(lock ? null : (v) => setState(() => d.noDate = v)),
      ),
      TextField(
        controller: ground,
        decoration: InputDecoration(labelText: context.tr('ground_optional'), prefixIcon: const Icon(Icons.place_outlined)),
        onChanged: (_) => setState(() {}),
      ),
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
              if (widget.teamsFirst) ...[teamsCard, const SizedBox(height: 14), whenCard] else ...[whenCard, const SizedBox(height: 14), teamsCard],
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

  /// One side: the team, or where it comes from ("Group A winner",
  /// "Winner of Semi-final 1") with the team once it is known.
  Widget _sideField(String side, bool lock) {
    final src = _src(side), team = _team(side);
    final fromSource = src.isNotEmpty && !src.startsWith('T:');
    final empty = team.isEmpty && !fromSource;
    final icon = !fromSource
        ? Icons.shield_outlined
        : src.startsWith('G:')
            ? Icons.format_list_numbered
            : src.startsWith('W:')
                ? Icons.emoji_events_outlined
                : Icons.replay;
    return PickerField(
      value: empty ? null : (fromSource ? sourceLabel(context, t, src) : t.teamName(team)),
      sub: fromSource && team.isNotEmpty ? t.teamName(team) : null,
      leading: Icon(icon, color: C.g700),
      hint: context.tr('not_decided_tap'),
      dashed: empty,
      onClear: empty || lock ? null : () => setState(() => _set(side, team: '', src: '')),
      onTap: lock ? null : () => _pickSide(side),
    );
  }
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

/// The swipe buttons on a schedule match, for the organiser: change when
/// and where, or delete it while nothing has been scored.
Widget fixtureSwipe(BuildContext context, Tournament t, Fixture f,
    {required Widget child, BorderRadius borderRadius = BorderRadius.zero}) {
  if (!t.organiser) return child;
  final m = fixtureMatch(context.read<AppState>(), t, f);
  final live = m?.status == MatchStatus.live;
  final scored = m != null && !m.isManual && m.innings.isNotEmpty;
  return SwipeRow(
    borderRadius: borderRadius,
    longPress: false,
    start: live || needsDecider(f) ? null : SwipeAction.edit(context, () => openFixture(context, t, f, only: 'edit')),
    end: [
      if (!live && !scored && !needsDecider(f))
        SwipeAction.delete(context, () => openFixture(context, t, f, only: 'delete')),
    ],
    child: child,
  );
}
