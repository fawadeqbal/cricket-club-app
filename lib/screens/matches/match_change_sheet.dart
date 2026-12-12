import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../data/app_state.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../public/share_sheet.dart';
import '../../theme/tokens.dart';
import '../../tournament/stages.dart';
import '../../widgets/ds.dart';
import '../../widgets/swipe_row.dart';
import '../teams/team_picker.dart';
import '../tournaments/fixture_sheets.dart';
import 'availability_screen.dart';
import 'new_match_screen.dart';
import 'schedule_match_screen.dart';

/// "Date not set" matches keep a date for sorting but show none.
bool matchNoDate(MatchRecord m) => m.details['no_date'] == '1';

/// What can be done with a scheduled match before it starts: start it,
/// change it, see who's coming, type in its result, postpone, share or
/// delete it. Tournament matches change through their fixture, so the
/// schedule and the match stay the same.
Future<void> openMatchActions(BuildContext context, MatchRecord m) async {
  final s = context.read<AppState>();
  final t = s.tournament(m.tournamentId);
  final f = t?.fixtures.where((x) => x.id == m.fixtureId).firstOrNull;
  final known = m.teamA.isNotEmpty && m.teamB.isNotEmpty;
  final noDate = matchNoDate(m);
  final choice = await showAppSheet<String>(
    context,
    ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * .85),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(matchTitle(context, m), style: T.h2, maxLines: 2, overflow: TextOverflow.ellipsis),
          Text(
              [
                if (t != null && f != null) '${t.name} · ${fixtureTitle(t, f)}',
                matchWhen(context, m),
                if (m.ground.isNotEmpty) m.ground,
              ].join(' · '),
              style: T.sub),
          const SizedBox(height: 12),
          // Names only; a line under one is a status or why it can't be used.
          ListGroup(children: [
            _row(context, 'start', Icons.play_arrow_rounded, context.trr('fx_start'),
                known ? null : context.trr('fx_needs_teams'),
                enabled: known && m.kind == 'match'),
            _row(context, 'change', Icons.schedule, context.trr('change_match'), null),
            _row(context, 'details', Icons.tune, context.trr('all_details'), null),
            _row(context, 'coming', Icons.how_to_reg_outlined, context.trr('whos_coming'),
                context.trr('n_coming', {'n': m.availability.values.where((v) => v == 'yes').length})),
            _row(context, 'result', Icons.edit_note, context.trr('fx_result_only'),
                known ? null : context.trr('fx_needs_teams'),
                enabled: known),
            if (!noDate)
              _row(context, 'postpone', Icons.pause_circle_outline, context.trr('fx_postpone'), null),
            _row(context, 'share', Icons.share_outlined, context.trr('share_match'), null),
            _row(context, 'delete', Icons.delete_outline, context.trr('fx_delete'),
                t != null && f != null ? context.trr('delete_t_match_sub') : null,
                danger: true),
          ]),
        ]),
      ),
    ),
  );
  if (choice == null || !context.mounted) return;
  void push(Widget w) => Navigator.push(context, MaterialPageRoute(builder: (_) => w));
  switch (choice) {
    case 'start':
      push(NewMatchScreen(existing: m));
    case 'change':
      await changeMatch(context, m);
    case 'details':
      push(ScheduleMatchScreen(existing: m));
    case 'coming':
      push(AvailabilityScreen(matchId: m.id));
    case 'result':
      push(ScheduleMatchScreen(existing: m, resultOnly: true));
    case 'postpone':
      if (t != null && f != null) {
        final snap = f.copy();
        f.noDate = true;
        await s.saveTournament(t);
        if (context.mounted) {
          toast(context, context.trr('fx_postponed'), action: context.trr('undo'), onAction: () {
            restoreFixture(f, snap);
            s.saveTournament(t);
          });
        }
      } else {
        final snap = MatchRecord.fromJson(m.toJson());
        m.details['no_date'] = '1';
        await s.saveMatch(m);
        if (context.mounted) {
          toast(context, context.trr('fx_postponed'), action: context.trr('undo'), onAction: () => s.saveMatch(snap));
        }
      }
    case 'share':
      await showMatchShare(context, m);
    case 'delete':
      await deleteMatchAsking(context, m);
  }
}

/// Asks, then deletes a match. A scheduled tournament match takes its
/// fixture with it; a scored one says how many balls go.
Future<void> deleteMatchAsking(BuildContext context, MatchRecord m) async {
  final s = context.read<AppState>();
  if (m.status == MatchStatus.live) {
    toast(context, context.trr('sw_live_no_delete'));
    return;
  }
  final t = s.tournament(m.tournamentId);
  final f = t?.fixtures.where((x) => x.id == m.fixtureId).firstOrNull;
  final balls = m.innings.fold<int>(0, (n, i) => n + i.length);
  final title = context.trr(m.status == MatchStatus.upcoming ? 'fx_delete_q' : 'sw_del_match_t');
  final body = m.status == MatchStatus.upcoming
      ? context.trr(t != null && f != null ? 'delete_t_match_body' : 'delete_match_body')
      : balls > 0
          ? context.trr('sw_del_match_b', {'name': matchTitle(context, m), 'balls': balls})
          : context.trr('sw_del_match_plain', {'name': matchTitle(context, m)});
  final ok = await confirmDelete(context, title: title, body: body);
  if (!ok || !context.mounted) return;
  undoable(
    context,
    context.trr('sw_deleted', {'name': matchTitle(context, m)}),
    hide: () => s.hideMatch(m.id),
    commit: () async {
      await s.deleteMatch(m);
      if (t != null && f != null && f.status == 'scheduled') {
        deleteFixture(t, f);
        await s.saveTournament(t);
      }
    },
  );
}

/// The swipe buttons for a match card: Edit before it starts (or a typed-in
/// result), Delete unless it is live or a scored tournament match.
Widget matchSwipe(BuildContext context, MatchRecord m, {required Widget child}) {
  final s = context.read<AppState>();
  final upcoming = m.status == MatchStatus.upcoming;
  final scoredInTournament = m.tournamentId != null && m.status == MatchStatus.completed;
  return SwipeRow(
    borderRadius: BorderRadius.circular(R.card + 2),
    // The card's own long press shows the match's actions.
    longPress: false,
    start: upcoming
        ? SwipeAction.edit(context, () => changeMatch(context, m))
        : m.status == MatchStatus.completed && m.isManual
            ? SwipeAction.edit(context, () => Navigator.push(
                context, MaterialPageRoute(builder: (_) => ScheduleMatchScreen(existing: m, resultOnly: true))))
            : null,
    end: [
      if (m.status != MatchStatus.live && !scoredInTournament && s.canDeleteMatches)
        SwipeAction.delete(context, () => deleteMatchAsking(context, m)),
    ],
    child: child,
  );
}

Widget _row(BuildContext context, String id, IconData icon, String title, String? sub,
        {bool enabled = true, bool danger = false}) =>
    Opacity(
      opacity: enabled ? 1 : .55,
      child: ListRow(
        leading: IconCircle(icon, bg: danger ? C.overBg : C.g100, fg: danger ? C.danger : (enabled ? C.g700 : C.muted)),
        title: title,
        subtitle: sub,
        titleStyle: danger ? T.inter(15, 600, C.danger) : null,
        onTap: enabled ? () => Navigator.pop(context, id) : null,
      ),
    );

/// "Kings XI vs Falcons", with "Not decided" for a team still to come.
String matchTitle(BuildContext context, MatchRecord m) =>
    '${m.teamA.isEmpty ? context.trr('not_decided') : m.teamA} ${context.trr('vs')} ${m.teamB.isEmpty ? context.trr('not_decided') : m.teamB}';

/// "Fri 12 Dec, 9:00 PM", or "Date not set".
String matchWhen(BuildContext context, MatchRecord m) => matchNoDate(m)
    ? context.trr('date_not_set')
    : DateFormat('EEE d MMM, h:mm a', context.read<AppState>().lang).format(m.startsAt);

/// Opens the quick change sheet (or the fixture's edit sheet for a
/// tournament match) and offers Undo after saving.
Future<void> changeMatch(BuildContext context, MatchRecord m) async {
  final s = context.read<AppState>();
  final t = s.tournament(m.tournamentId);
  final f = t?.fixtures.where((x) => x.id == m.fixtureId).firstOrNull;
  if (t != null && f != null) {
    final snap = f.copy();
    final ok = await showAppSheet<bool>(context, FixtureEditSheet(t: t, f: f));
    if (ok == true && context.mounted) {
      toast(context, context.trr('match_moved', {'m': matchTitle(context, m), 'when': matchWhen(context, m)}),
          action: context.trr('undo'), onAction: () {
        restoreFixture(f, snap);
        s.saveTournament(t);
      });
    }
    return;
  }
  final snap = MatchRecord.fromJson(m.toJson());
  final ok = await showAppSheet<bool>(context, MatchChangeSheet(m: m));
  if (ok == true && context.mounted) {
    toast(context, context.trr('match_moved', {'m': matchTitle(context, m), 'when': matchWhen(context, m)}),
        action: context.trr('undo'), onAction: () => s.saveMatch(snap));
  }
}

/// Quick changes to a scheduled match: move it (+1 hour, tomorrow, next
/// Saturday, no date yet, or any day and time), swap or change the teams,
/// overs and ground. "All details" opens the full set-up.
class MatchChangeSheet extends StatefulWidget {
  final MatchRecord m;
  const MatchChangeSheet({super.key, required this.m});
  @override
  State<MatchChangeSheet> createState() => _MatchChangeSheetState();
}

class _MatchChangeSheetState extends State<MatchChangeSheet> {
  late DateTime at = widget.m.startsAt;
  late bool noDate = matchNoDate(widget.m);
  Team? teamA, teamB;
  late final overs = TextEditingController(text: '${widget.m.overs}');
  late final ground = TextEditingController(text: widget.m.ground);
  String? quick;
  String? err;

  @override
  void initState() {
    super.initState();
    final s = context.read<AppState>();
    Team? byName(String n) => n.isEmpty ? null : s.teams.where((x) => x.name.toLowerCase() == n.toLowerCase()).firstOrNull;
    teamA = s.team(widget.m.teamAId) ?? byName(widget.m.teamA);
    teamB = s.team(widget.m.teamBId) ?? byName(widget.m.teamB);
  }

  @override
  void dispose() {
    overs.dispose();
    ground.dispose();
    super.dispose();
  }

  void _quick(String k) {
    final now = DateTime.now();
    setState(() {
      quick = k;
      err = null;
      switch (k) {
        case 'hour':
          at = at.add(const Duration(hours: 1));
          noDate = false;
        case 'tomorrow':
          at = DateTime(now.year, now.month, now.day + 1, at.hour, at.minute);
          noDate = false;
        case 'saturday':
          var d = DateTime(now.year, now.month, now.day + 1);
          while (d.weekday != DateTime.saturday) {
            d = d.add(const Duration(days: 1));
          }
          at = DateTime(d.year, d.month, d.day, at.hour, at.minute);
          noDate = false;
        case 'nodate':
          noDate = true;
      }
    });
  }

  /// Other matches the same day with one of these teams.
  List<String> _clashes(AppState s) {
    if (noDate) return [];
    final names = {for (final t in [teamA, teamB]) if (t != null) t.name.toLowerCase()};
    final out = <String>[];
    for (final o in s.data.matches) {
      if (o.id == widget.m.id || o.status == MatchStatus.completed || matchNoDate(o)) continue;
      if (o.startsAt.year != at.year || o.startsAt.month != at.month || o.startsAt.day != at.day) continue;
      for (final n in [o.teamA, o.teamB]) {
        if (names.contains(n.toLowerCase())) {
          out.add(context.tr('team_plays_then', {'team': n, 'time': clockText(s.lang, o.startsAt)}));
        }
      }
    }
    return out;
  }

  Future<void> _save() async {
    final s = context.read<AppState>();
    final o = int.tryParse(overs.text.trim()) ?? 0;
    if (o < 1 || o > 100) {
      setState(() => err = context.tr('overs_1_100'));
      return;
    }
    if (teamA != null && teamB != null && teamA!.id == teamB!.id) {
      setState(() => err = context.tr('same_team_twice'));
      return;
    }
    final m = widget.m;
    for (final side in ['A', 'B']) {
      final t = side == 'A' ? teamA : teamB;
      final name = t?.name ?? '';
      if (m.team(side) == name) continue;
      // A different team: the old side's players and roles go.
      if (side == 'A') {
        m
          ..teamA = name
          ..teamAId = t?.id
          ..squadA = []
          ..captainA = null
          ..keeperA = null;
      } else {
        m
          ..teamB = name
          ..teamBId = t?.id
          ..squadB = []
          ..captainB = null
          ..keeperB = null;
      }
    }
    if (o != m.overs) {
      m
        ..overs = o
        ..format = o == 10 ? 'T10' : o == 20 ? 'T20' : 'Custom';
    }
    m
      ..startsAt = at
      ..ground = ground.text.trim();
    if (noDate) {
      m.details['no_date'] = '1';
    } else {
      m.details.remove('no_date');
    }
    await s.saveMatch(m);
    if (mounted) Navigator.pop(context, true);
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final d = await showDatePicker(
        context: context, initialDate: at, firstDate: now.subtract(const Duration(days: 365)), lastDate: now.add(const Duration(days: 730)));
    if (d == null) return;
    setState(() {
      at = DateTime(d.year, d.month, d.day, at.hour, at.minute);
      noDate = false;
      quick = null;
    });
  }

  Future<void> _pickTime() async {
    final v = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(at));
    if (v == null) return;
    setState(() {
      at = DateTime(at.year, at.month, at.day, v.hour, v.minute);
      noDate = false;
      quick = null;
    });
  }

  Widget _box(String label, String value, IconData icon, VoidCallback onTap) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: InputDecorator(
          decoration: InputDecoration(labelText: label, prefixIcon: Icon(icon, size: 18)),
          child: Text(value, style: T.body, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final m = widget.m;
    final clashes = _clashes(s);
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * .9),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Expanded(child: Text(context.tr('change_match'), style: T.h2)),
                TextButton(
                  onPressed: () {
                    final nav = Navigator.of(context);
                    nav.pop(false);
                    nav.push(MaterialPageRoute(builder: (_) => ScheduleMatchScreen(existing: m)));
                  },
                  child: Text('${context.tr('all_details')} ›'),
                ),
              ]),
              Text('${matchTitle(context, m)} · ${matchWhen(context, m)}', style: T.sub),
              const SizedBox(height: 12),
              SectionLabel(context.tr('quick_move')),
              const SizedBox(height: 6),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final (k, label) in [
                  ('hour', context.tr('plus_1_hour')),
                  ('tomorrow', context.tr('tomorrow')),
                  ('saturday', context.tr('next_saturday')),
                  ('nodate', context.tr('no_date_yet')),
                ])
                  ChoiceChip(
                    label: Text(label),
                    selected: quick == k,
                    selectedColor: C.g100,
                    onSelected: (_) => _quick(k),
                  ),
              ]),
              const SizedBox(height: 12),
              Row(children: [
                Expanded(
                  child: _box(context.tr('date'), noDate ? context.tr('not_set') : DateFormat('EEE d MMM', s.lang).format(at),
                      Icons.calendar_today, _pickDate),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _box(context.tr('start_time'), noDate ? context.tr('not_set') : clockText(s.lang, at),
                      Icons.schedule, _pickTime),
                ),
              ]),
              const SizedBox(height: 12),
              // The two teams one above the other, so names and squad
              // sizes have room on a phone; swap sits beside them.
              Row(children: [
                Expanded(
                  child: Column(children: [
                    TeamPickerField(
                      title: context.tr('team_a'),
                      value: teamA,
                      allowNone: true,
                      otherId: teamB?.id,
                      otherLabel: context.tr('team_b'),
                      onChanged: (v) => setState(() => teamA = v),
                    ),
                    const SizedBox(height: 8),
                    TeamPickerField(
                      title: context.tr('team_b'),
                      value: teamB,
                      allowNone: true,
                      otherId: teamA?.id,
                      otherLabel: context.tr('team_a'),
                      onChanged: (v) => setState(() => teamB = v),
                    ),
                  ]),
                ),
                const SizedBox(width: 4),
                IconButton(
                  tooltip: context.tr('swap_teams'),
                  icon: const Icon(Icons.swap_vert, color: C.g700),
                  onPressed: () => setState(() {
                    final x = teamA;
                    teamA = teamB;
                    teamB = x;
                  }),
                ),
              ]),
              const SizedBox(height: 12),
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(
                  width: 110,
                  child: TextField(
                    controller: overs,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(labelText: context.tr('overs')),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: ground,
                    decoration: InputDecoration(labelText: context.tr('ground_optional'), prefixIcon: const Icon(Icons.place_outlined)),
                  ),
                ),
              ]),
              for (final c in clashes) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: C.dueCardBg,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: C.dueCardLine),
                  ),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Icon(Icons.warning_amber_rounded, size: 18, color: C.warn),
                    const SizedBox(width: 8),
                    Expanded(child: Text(c, style: T.inter(13, 500, C.ink))),
                  ]),
                ),
              ],
              if (err != null) ...[const SizedBox(height: 8), Text(err!, style: T.err)],
            ]),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: Row(children: [
            Expanded(child: OutlinedButton(onPressed: () => Navigator.pop(context, false), child: Text(context.tr('cancel')))),
            const SizedBox(width: 10),
            Expanded(child: FilledButton(onPressed: _save, child: Text(context.tr('save_changes')))),
          ]),
        ),
      ]),
    );
  }
}
