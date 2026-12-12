import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../data/app_state.dart';
import '../../data/seed.dart' show newId;
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../theme/tokens.dart';
import '../../tournament/stages.dart';
import '../../widgets/ds.dart';
import '../matches/schedule_match_screen.dart';
import 'fixture_sheets.dart';
import 'team_picker.dart';

/// Every stage of a tournament as cards, in order: the league or groups,
/// Super leagues and each knockout round, with who plays whom. Stages can
/// be added, renamed or deleted at any time, even mid-tournament.
class StagesScreen extends StatelessWidget {
  final String tournamentId;
  const StagesScreen({super.key, required this.tournamentId});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final t = s.tournament(tournamentId);
    if (t == null) {
      return Scaffold(
        appBar: AppBar(),
        body: EmptyState(icon: Icons.emoji_events_outlined, title: context.tr('t_not_found'), subtitle: ''),
      );
    }
    final stages = stagesOf(t);
    final total = t.fixtures.length, played = t.fixtures.where((f) => f.status == 'done').length;
    final fin = t.fixtures.where((f) => f.stage == 'final' && !f.noDate).toList()
      ..sort((a, b) => b.startsAt.compareTo(a.startsAt));
    return Scaffold(
      appBar: AppBar(
        // Two lines of Urdu need more room than the usual bar.
        toolbarHeight: s.isUrdu ? 84 : null,
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(context.tr('stages')),
          Text('${t.name} · ${context.tr('n_teams_listed', {'n': t.teams.length})}',
              style: T.inter(13, 500, Colors.white.withValues(alpha: .8)), overflow: TextOverflow.ellipsis),
        ]),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 32), children: [
            if (stages.isEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Column(children: [
                  const Icon(Icons.account_tree_outlined, size: 40, color: C.muted),
                  const SizedBox(height: 8),
                  Text(context.tr('no_stages'), style: T.h2, textAlign: TextAlign.center),
                  const SizedBox(height: 4),
                  Text(context.tr('no_stages_sub'), style: T.sub, textAlign: TextAlign.center),
                ]),
              ),
            for (final (i, st) in stages.indexed) ...[
              if (i > 0)
                Center(child: Container(width: 2, height: 14, color: C.line)),
              _StageCard(t: t, st: st, n: i + 1),
            ],
            const SizedBox(height: 14),
            _DashedButton(
              icon: Icons.add,
              label: context.tr('add_stage'),
              onTap: () => showAppSheet(context, AddStageSheet(t: t)),
            ),
            if (total > 0) ...[
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: C.paidBg,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: C.g100),
                ),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Icon(Icons.check, size: 18, color: C.paidFg),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      [
                        context.tr('stages_total', {'n': total, 'p': played}),
                        if (fin.isNotEmpty)
                          context.tr('final_on', {'d': DateFormat('EEE d MMM', s.lang).format(fin.first.startsAt)}),
                      ].join(' '),
                      style: T.inter(13, 500, C.paidFg),
                    ),
                  ),
                ]),
              ),
            ],
          ]),
        ),
      ),
    );
  }
}

class _StageCard extends StatelessWidget {
  final Tournament t;
  final StageInfo st;
  final int n;
  const _StageCard({required this.t, required this.st, required this.n});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final isFinal = st.fixtures.any((f) => f.stage == 'final');
    final group = st.key.startsWith('group:') ? st.key.substring(6) : null;
    final teamsIn = group == null ? <TournamentTeam>[] : t.teams.where((x) => x.group == group).toList();
    final sub = [
      if (st.table && group != null) context.tr('round_robin_n', {'t': teamsIn.length}),
      context.tr(st.fixtures.length == 1 ? 'one_match' : 'n_matches', {'n': st.fixtures.length}),
      if (st.played > 0) context.tr('n_played', {'n': st.played}),
      if (isFinal) context.tr('decides_champion'),
    ].join(' · ');
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: C.line),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
          child: Row(children: [
            Container(
              width: 32,
              height: 32,
              alignment: Alignment.center,
              decoration: const BoxDecoration(color: C.g700, shape: BoxShape.circle),
              child: Text('$n', style: T.inter(14, 700, Colors.white)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(st.name, style: T.h2, overflow: TextOverflow.ellipsis),
                Text(sub, style: T.sub),
              ]),
            ),
            if (isFinal) const Padding(padding: EdgeInsets.only(right: 4), child: Icon(Icons.emoji_events, color: C.gold)),
            if (t.organiser)
              AppMenuButton<String>(
                onSelected: (v) => _menu(context, s, v),
                items: [
                  AppMenuItem(value: 'add', icon: Icons.add, label: context.tr('add_match')),
                  if (group == null) AppMenuItem(value: 'rename', icon: Icons.edit_outlined, label: context.tr('rename_stage')),
                  AppMenuItem(
                    value: 'delete',
                    icon: Icons.delete_outline,
                    label: context.tr('delete_stage'),
                    danger: true,
                    dividerAbove: true,
                    sub: playedIn(st) > 0 ? context.tr('stage_has_results') : null,
                  ),
                ],
              ),
          ]),
        ),
        if (st.table && group != null && teamsIn.isNotEmpty) ...[
          const Divider(height: 1, color: C.line),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
            child: Text(
              teamsIn.length <= 8
                  ? teamsIn.map((x) => x.name).join(', ')
                  : '${teamsIn.take(8).map((x) => x.name).join(', ')} ${context.tr('and_n_more', {'n': teamsIn.length - 8})}',
              style: T.sub,
            ),
          ),
        ],
        if (!st.table && st.fixtures.isNotEmpty) ...[
          const Divider(height: 1, color: C.line),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
            child: Column(children: [
              for (final f in st.fixtures.take(8))
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => openFixture(context, t, f),
                    // Both sides as tall as the longer name ("Winner of
                    // Semi-final 1" can take two lines).
                    child: IntrinsicHeight(
                      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        Expanded(child: _slot(context, t, f, 'A')),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          child: Center(child: Text(context.tr('vs'), style: T.inter(12, 600, C.muted))),
                        ),
                        Expanded(child: _slot(context, t, f, 'B')),
                      ]),
                    ),
                  ),
                ),
              if (st.fixtures.length > 8)
                Text(context.tr('and_n_more', {'n': st.fixtures.length - 8}), style: T.help),
            ]),
          ),
        ],
      ]),
    );
  }

  Widget _slot(BuildContext context, Tournament t, Fixture f, String side) {
    final id = side == 'A' ? f.teamA : f.teamB;
    final won = f.status == 'done' && id.isNotEmpty && f.winner == id;
    return Container(
      alignment: AlignmentDirectional.centerStart,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: id.isEmpty ? C.g50 : (won ? C.g100 : Colors.white),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: id.isEmpty ? C.inputBorder : C.line),
      ),
      child: Text(sideName(context, t, f, side),
          style: T.inter(13, won ? 700 : 500, id.isEmpty ? C.muted : C.ink), maxLines: 2, overflow: TextOverflow.ellipsis),
    );
  }

  Future<void> _menu(BuildContext context, AppState s, String v) async {
    switch (v) {
      case 'add':
        Navigator.push(context,
            MaterialPageRoute(builder: (_) => ScheduleMatchScreen(tournamentId: t.id, stageKey: st.key)));
      case 'rename':
        final c = TextEditingController(text: st.name);
        final name = await showAppDialog<String>(
          context,
          title: context.trr('rename_stage'),
          content: TextField(
            controller: c,
            autofocus: true,
            maxLength: 30,
            decoration: InputDecoration(labelText: context.trr('stage_name')),
          ),
          actions: [
            DialogAction(context.trr('save'), onPressed: () {
              if (c.text.trim().isNotEmpty) Navigator.of(context, rootNavigator: true).pop(c.text.trim());
            }),
            DialogAction(context.trr('cancel'), kind: DialogButton.secondary),
          ],
        );
        if (name == null || name == st.name) return;
        renameStage(t, st, name);
        await s.saveTournament(t);
      case 'delete':
        if (playedIn(st) > 0) {
          await showAppDialog<void>(
            context,
            icon: Icons.lock_outline,
            title: context.trr('cant_delete_stage'),
            body: context.trr('cant_delete_stage_body', {'n': playedIn(st)}),
            actions: [DialogAction(context.trr('ok'))],
          );
          return;
        }
        final ok = await confirmDialog(context,
            title: context.trr('delete_stage_q', {'name': st.name}),
            body: context.trr('delete_stage_body', {'n': st.fixtures.length}),
            yes: context.trr('delete_stage'),
            danger: true);
        if (!ok) return;
        final ids = {for (final f in st.fixtures) f.id};
        for (final m in [...s.data.matches]) {
          if (m.tournamentId == t.id && ids.contains(m.fixtureId) && m.status == MatchStatus.upcoming) {
            await s.deleteMatch(m);
          }
        }
        deleteStage(t, st);
        await s.saveTournament(t);
        if (context.mounted) toast(context, context.trr('stage_deleted', {'name': st.name}));
    }
  }
}

class _DashedButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  const _DashedButton({required this.icon, required this.label, required this.onTap});
  @override
  Widget build(BuildContext context) => Material(
        color: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: C.inputBorder, width: 1.5),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: SizedBox(
            height: 56,
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(icon, color: C.g700),
              const SizedBox(width: 6),
              Text(label, style: T.inter(16, 600, C.g700)),
            ]),
          ),
        ),
      );
}

// ------------------------------------------------------------ add a stage

/// Add a stage: a ready one (pre quarter, quarter, pre semi, semi, final,
/// 3rd place, qualifier, eliminator, IPL playoffs, Super league, league)
/// or one named by the organiser, with how many matches, which stage it
/// follows and when it starts. Teams are wired where the numbers fit.
class AddStageSheet extends StatefulWidget {
  final Tournament t;
  const AddStageSheet({super.key, required this.t});
  @override
  State<AddStageSheet> createState() => _AddStageSheetState();
}

class _AddStageSheetState extends State<AddStageSheet> {
  StagePreset preset = stagePresets.firstWhere((p) => p.id == 'semi');
  final name = TextEditingController(text: 'Semi-final');
  int matches = 2;
  String? after;
  late DateTime from;
  String? err;
  bool _busy = false;

  Tournament get t => widget.t;
  bool get _hasLeague => t.fixtures.any((f) => f.stage == 'group');

  @override
  void initState() {
    super.initState();
    after = defaultAfter(t, preset);
    from = _dayAfter(after);
  }

  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  DateTime _dayAfter(String? key) {
    final st = stagesOf(t).where((x) => x.key == key).firstOrNull;
    final dated = [for (final f in st?.fixtures ?? <Fixture>[]) if (!f.noDate) f.startsAt];
    final now = DateTime.now();
    if (dated.isEmpty) return DateTime(now.year, now.month, now.day + 1);
    final last = dated.reduce((a, b) => a.isAfter(b) ? a : b);
    final d = DateTime(last.year, last.month, last.day + 1);
    return d.isBefore(DateTime(now.year, now.month, now.day)) ? DateTime(now.year, now.month, now.day + 1) : d;
  }

  void _pick(StagePreset p) => setState(() {
        preset = p;
        name.text = p.name;
        matches = p.matches < 1 ? 1 : p.matches;
        after = defaultAfter(t, p);
        from = _dayAfter(after);
        err = null;
      });

  /// The stage the new one goes in front of, if any.
  StageInfo? _next(List<StageInfo> st) {
    final i = after == null ? 0 : st.indexWhere((x) => x.key == after) + 1;
    return i > 0 || after == null ? (i < st.length ? st[i] : null) : null;
  }

  Future<void> _add() async {
    if (_busy) return;
    final s = context.read<AppState>();
    final n = name.text.trim();
    if (n.isEmpty) {
      setState(() => err = context.tr('stage_needs_name'));
      return;
    }
    if (preset.id == 'league' && t.groups.isEmpty) {
      setState(() => err = context.tr('stage_needs_teams'));
      return;
    }
    _busy = true;
    final grounds = {for (final f in t.fixtures) if (f.ground.isNotEmpty) f.ground}.toList();
    final st = stagesOf(t).where((x) => x.key == after).firstOrNull;
    final made = addStage(t,
        preset: preset,
        name: n,
        matches: matches,
        from: DateTime(from.year, from.month, from.day, 9),
        after: st,
        atStart: after == null,
        grounds: grounds,
        newId: newId);
    if (made.isEmpty) {
      _busy = false;
      setState(() => err = context.tr('stage_made_nothing'));
      return;
    }
    await s.saveTournament(t);
    if (!mounted) return;
    Navigator.pop(context);
    toast(context, context.tr('stage_added', {'name': n, 'n': made.length}));
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final stages = stagesOf(t);
    Widget chips(List<String> ids) => Wrap(spacing: 8, runSpacing: 8, children: [
          for (final id in ids)
            if (stagePresets.any((p) => p.id == id))
              ChoiceChip(
                label: Text(context.tr('preset_$id')),
                selected: preset.id == id,
                selectedColor: C.g100,
                onSelected: (_) => _pick(stagePresets.firstWhere((p) => p.id == id)),
              ),
        ]);
    final next = _next(stages);
    final nd = next?.first;
    final clash = nd != null && !DateTime(from.year, from.month, from.day, 9).isBefore(nd) ? next : null;
    final countLabel = preset.table ? context.tr('teams_in_it') : context.tr('matches');
    final counts = preset.table ? [for (var i = 3; i <= 8; i++) i] : [for (var i = 1; i <= 16; i++) i];
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * .9),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(context.tr('add_a_stage'), style: T.h2),
          const SizedBox(height: 2),
          Text(context.tr('add_a_stage_sub'), style: T.sub),
          const SizedBox(height: 14),
          SectionLabel(context.tr('knockout_rounds')),
          const SizedBox(height: 8),
          chips(const ['r32', 'pre_quarter', 'quarter', 'pre_semi', 'semi', 'final', 'third']),
          const SizedBox(height: 14),
          SectionLabel(context.tr('playoffs')),
          const SizedBox(height: 8),
          chips(const ['qualifier', 'eliminator', 'ipl', 'super']),
          const SizedBox(height: 14),
          SectionLabel(context.tr('your_own')),
          const SizedBox(height: 8),
          chips([if (!_hasLeague && (hasTables(t) || t.format == 'custom')) 'league', 'match']),
          const SizedBox(height: 16),
          TextField(
            controller: name,
            maxLength: 30,
            decoration: InputDecoration(labelText: context.tr('stage_name'), counterText: ''),
            onChanged: (_) => setState(() => err = null),
          ),
          const SizedBox(height: 12),
          Row(children: [
            if (preset.id != 'league' && preset.id != 'ipl') ...[
              Expanded(
                child: DropdownButtonFormField<int>(
                  key: ValueKey('count-${preset.id}'),
                  initialValue: counts.contains(matches) ? matches : counts.first,
                  isExpanded: true,
                  decoration: InputDecoration(labelText: countLabel),
                  items: [for (final i in counts) DropdownMenuItem(value: i, child: Text('$i'))],
                  onChanged: (v) => setState(() => matches = v ?? matches),
                ),
              ),
              const SizedBox(width: 10),
            ],
            Expanded(
              child: DropdownButtonFormField<String?>(
                key: ValueKey('after-${preset.id}'),
                initialValue: after,
                isExpanded: true,
                decoration: InputDecoration(labelText: context.tr('goes_after')),
                items: [
                  DropdownMenuItem<String?>(value: null, child: Text(context.tr('at_the_start'))),
                  for (final x in stages) DropdownMenuItem<String?>(value: x.key, child: Text(x.name, overflow: TextOverflow.ellipsis)),
                ],
                onChanged: (v) => setState(() {
                  after = v;
                  from = _dayAfter(v);
                }),
              ),
            ),
          ]),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              foregroundColor: C.ink,
              minimumSize: const Size.fromHeight(52),
              side: const BorderSide(color: C.inputBorder, width: 1.5),
              alignment: AlignmentDirectional.centerStart,
            ),
            icon: const Icon(Icons.calendar_today, size: 18),
            label: Text('${context.tr('stage_starts')} ${DateFormat('EEE d MMM', s.lang).format(from)}'),
            onPressed: () async {
              final now = DateTime.now();
              final d = await showDatePicker(
                  context: context,
                  initialDate: from,
                  firstDate: now.subtract(const Duration(days: 365)),
                  lastDate: now.add(const Duration(days: 730)));
              if (d != null) setState(() => from = d);
            },
          ),
          if (clash != null) ...[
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
                Expanded(child: Text(context.tr('stage_date_clash', {'name': clash.name}), style: T.inter(13, 500, C.ink))),
              ]),
            ),
          ],
          const SizedBox(height: 8),
          Text(context.tr('stage_wiring_note'), style: T.help),
          if (err != null) ...[const SizedBox(height: 8), Text(err!, style: T.err)],
          const SizedBox(height: 14),
          FilledButton(
            onPressed: _add,
            child: Text(context.tr('add_named_stage', {'name': name.text.trim().isEmpty ? context.tr('stage') : name.text.trim()})),
          ),
        ]),
      ),
    );
  }
}

// ---------------------------------------------------------------- teams

/// The teams of a tournament: add one, rename it, move it to another
/// group, or take it out while it has no matches.
class TournamentTeamsScreen extends StatelessWidget {
  final String tournamentId;
  const TournamentTeamsScreen({super.key, required this.tournamentId});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final t = s.tournament(tournamentId);
    if (t == null) {
      return Scaffold(appBar: AppBar(), body: EmptyState(icon: Icons.emoji_events_outlined, title: context.tr('t_not_found'), subtitle: ''));
    }
    final grouped = _grouped(t);
    final teams = [...t.teams];
    if (grouped) {
      teams.sort((a, b) {
        final g = a.group.compareTo(b.group);
        return g != 0 ? g : a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
    }
    return Scaffold(
      appBar: AppBar(title: Text('${context.tr('teams')} (${t.teams.length})')),
      floatingActionButton: t.organiser
          ? FloatingActionButton.extended(
              heroTag: null,
              backgroundColor: C.g700,
              foregroundColor: Colors.white,
              onPressed: () => _add(context, s, t),
              icon: const Icon(Icons.add),
              label: Text(context.tr('add_teams')),
            )
          : null,
      body: t.teams.isEmpty
          ? EmptyState(icon: Icons.shield_outlined, title: context.tr('no_teams_yet'), subtitle: context.tr('t_teams_empty_sub'))
          : ListView(padding: Insets.fabList, children: [
              ListGroup(children: [
                for (final tm in teams)
                  ListRow(
                    leading: CircleAvatar(
                      radius: 18,
                      backgroundColor: C.g100,
                      child: Text(tm.name.isEmpty ? '?' : tm.name.characters.first.toUpperCase(), style: T.inter(14, 700, C.g700)),
                    ),
                    title: tm.name,
                    subtitle: [
                      if (grouped) '${context.tr('group')} ${tm.group}',
                      context.tr('n_matches', {'n': t.fixtures.where((f) => f.teamA == tm.id || f.teamB == tm.id).length}),
                    ].join(' · '),
                    trailing: t.organiser ? const Icon(Icons.edit_outlined, size: 20, color: C.muted) : null,
                    onTap: t.organiser ? () => _edit(context, s, t, tm) : null,
                  ),
              ]),
            ]),
    );
  }

  /// True when the tournament plays in groups.
  static bool _grouped(Tournament t) => t.groups.length > 1 || t.groupCount > 1;

  /// Its groups: the ones teams are in, and the ones it was made with.
  static List<String> _groupNames(Tournament t) => {
        ...t.groups,
        if (t.groups.isEmpty) 'A',
        if (_grouped(t))
          for (var i = 0; i < t.groupCount.clamp(1, 8); i++) String.fromCharCode(65 + i),
      }.toList()
        ..sort();

  /// Club teams or new names, several at once. With groups, each joins the
  /// group with the fewest teams.
  Future<void> _add(BuildContext context, AppState s, Tournament t) async {
    final names = await pickTeamNames(context, t.teams.map((x) => x.name));
    if (names == null || names.isEmpty || !context.mounted) return;
    final groups = _groupNames(t);
    for (final n in names) {
      int size(String g) => t.teams.where((x) => x.group == g).length;
      final g = _grouped(t) ? groups.reduce((a, b) => size(b) < size(a) ? b : a) : groups.first;
      t.teams.add(TournamentTeam(id: newId(), name: n, group: g));
    }
    await s.saveTournament(t);
  }

  Future<void> _edit(BuildContext context, AppState s, Tournament t, TournamentTeam? tm) async {
    final c = TextEditingController(text: tm?.name ?? '');
    final groups = _groupNames(t);
    final canGroup = _grouped(t);
    var group = tm?.group ?? (groups.isEmpty ? 'A' : groups.first);
    final used = tm != null &&
        t.fixtures.any((f) => f.teamA == tm.id || f.teamB == tm.id || f.srcA == 'T:${tm.id}' || f.srcB == 'T:${tm.id}');
    final r = await showAppDialog<String>(
      context,
      title: context.trr(tm == null ? 'add_team' : 'edit_team'),
      content: StatefulBuilder(
        builder: (ctx, set) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TextField(
            controller: c,
            autofocus: tm == null,
            maxLength: 40,
            textCapitalization: TextCapitalization.words,
            decoration: InputDecoration(labelText: ctx.trr('t_team_name'), counterText: ''),
          ),
          if (canGroup) ...[
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: group,
              decoration: InputDecoration(labelText: ctx.trr('group')),
              items: [
                for (final g in {...groups, 'A', 'B', 'C', 'D'}.toList()..sort())
                  DropdownMenuItem(value: g, child: Text('${ctx.trr('group')} $g')),
              ],
              onChanged: (v) => set(() => group = v ?? group),
            ),
          ],
          if (used) ...[
            const SizedBox(height: 10),
            Text(ctx.trr('t_team_has_matches'), style: T.help),
          ],
        ]),
      ),
      actions: [
        DialogAction(context.trr('save'), onPressed: () {
          final n = c.text.trim();
          if (n.isEmpty) return;
          Navigator.of(context, rootNavigator: true).pop('save');
        }),
        if (tm != null)
          DialogAction(context.trr('remove'),
              kind: DialogButton.secondary, danger: true, enabled: !used, value: used ? null : 'remove'),
        DialogAction(context.trr('cancel'), kind: DialogButton.secondary),
      ],
    );
    if (r == null || !context.mounted) return;
    if (r == 'remove' && tm != null) {
      t.teams.removeWhere((x) => x.id == tm.id);
    } else if (r == 'save') {
      final n = c.text.trim();
      final dup = t.teams.any((x) => x.id != tm?.id && x.name.toLowerCase() == n.toLowerCase());
      if (dup) {
        toast(context, context.trr('t_team_exists', {'name': n}));
        return;
      }
      if (tm == null) {
        t.teams.add(TournamentTeam(id: newId(), name: n, group: group));
      } else {
        if (tm.name != n) await s.renameUnusedTeam(tm.name, n);
        tm
          ..name = n
          ..group = group;
      }
    }
    await s.saveTournament(t);
  }
}
