import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../data/app_state.dart';
import '../../data/seed.dart' show newId;
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../theme/tokens.dart';
import '../../tournament/bracket.dart';
import '../../widgets/ds.dart';
import '../../widgets/pro_gate.dart';
import '../../widgets/search_picker.dart';
import '../../widgets/tap_guard.dart';
import '../teams/teams_screens.dart';
import 'overs_picker.dart';
import 'tournament_screen.dart';

/// A new tournament in three steps: format and how to run it, the teams,
/// then rules and dates.
///
/// "Plan everything" makes every match now, and all of it can still be
/// changed. "Start now" makes no matches: the organiser adds each one as it
/// is played, and the stages, points table and bracket build from them.
class CreateTournamentScreen extends StatefulWidget {
  const CreateTournamentScreen({super.key});
  @override
  State<CreateTournamentScreen> createState() => _CreateTournamentScreenState();
}

const _formatIcons = {
  'knockout': Icons.account_tree_outlined,
  'double_knockout': Icons.alt_route,
  'league': Icons.format_list_numbered,
  'double_league': Icons.repeat,
  'groups_knockout': Icons.grid_view_outlined,
  'ipl': Icons.emoji_events_outlined,
  'super': Icons.stars_outlined,
  'custom': Icons.dashboard_customize_outlined,
};

class _CreateTournamentScreenState extends State<CreateTournamentScreen> {
  int step = 0;
  final name = TextEditingController();
  final teamInput = TextEditingController();
  final grounds = TextEditingController();
  final fee = TextEditingController(text: '0');
  final teams = <String>[];
  String format = 'groups_knockout';
  bool plan = true;
  int overs = 20;
  int groupCount = 2;
  int perGroup = 2;
  int leagueTop = 4;
  String ball = 'tape';
  DateTime start = DateTime.now().add(const Duration(days: 7));
  String? err;

  /// One tournament per screen, however many times the button is tapped.
  late final String _id = newId();

  bool get _custom => format == 'custom';
  bool get _planning => plan && !_custom;
  bool get _hasGroups => format == 'groups_knockout' || format == 'super';
  bool get _isLeague => format == 'league' || format == 'double_league';
  int get _qualify => switch (format) {
        'league' || 'double_league' => leagueTop,
        'groups_knockout' || 'super' => perGroup,
        'ipl' => 4,
        _ => 0,
      };
  int get _maxGroups => (teams.length ~/ 2).clamp(2, 8);

  @override
  void dispose() {
    name.dispose();
    teamInput.dispose();
    grounds.dispose();
    fee.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------------ teams

  /// Adds one or more names (a pasted list works: one per line or comma).
  void _addTeams(String raw) {
    var dup = 0;
    for (final n in raw.split(RegExp(r'[\n,]')).map((x) => x.trim()).where((x) => x.isNotEmpty)) {
      final cut = n.length > 40 ? n.substring(0, 40).trim() : n;
      if (teams.any((x) => x.toLowerCase() == cut.toLowerCase())) {
        dup++;
      } else {
        teams.add(cut);
      }
    }
    teamInput.clear();
    setState(() => err = dup > 0 ? context.tr('t_dup_teams', {'n': dup}) : null);
  }

  Future<void> _fromClub() async {
    final s = context.read<AppState>();
    final have = {for (final n in teams) n.toLowerCase()};
    final choice = await showSearchPicker(
      context,
      title: context.tr('add_team'),
      items: [
        for (final t in s.teams)
          PickerItem(t.id, t.name,
              leading: TeamBadge(t, size: 36),
              tag: t.isOwn ? context.trr('your_club') : null,
              disabledReason: have.contains(t.name.toLowerCase()) ? context.trr('t_already_in') : null),
      ],
      createKey: 'picker_add_team',
      createSub: context.trr('t_adds_name_only'),
      searchHint: context.trr('search_or_create'),
      emptyTitle: context.trr('no_teams_yet'),
      emptySub: context.trr('no_teams_yet_sub'),
      allLabel: context.trr('all_teams'),
    );
    if (choice == null || !mounted) return;
    final n = choice.newName ?? s.team(choice.id)?.name;
    if (n != null) _addTeams(n);
  }

  // -------------------------------------------------------------- checking

  /// What stops the current step from going on, if anything.
  String? _problem(int at) {
    if (at >= 0 && name.text.trim().isEmpty) return context.tr('t_need_name');
    if (at >= 1 && _planning) {
      final n = teams.length;
      if (n < 2) return context.tr('t_need_2_teams');
      if (format == 'ipl' && n < 4) return context.tr('t_ipl_needs_4');
      if (format == 'double_knockout' && !doubleKnockoutFits(n)) return context.tr('t_double_ko_sizes', {'n': n});
      if (format == 'super' && n < 4) return context.tr('t_super_needs_4');
    }
    if (at >= 2 && (overs < 1 || overs > 50)) return context.tr('overs_range');
    return null;
  }

  Future<void> _next() async {
    final p = _problem(step);
    if (p != null) {
      setState(() => err = p);
      return;
    }
    if (step == 1 && !context.read<AppState>().isPro && teams.length > 8 && !await requirePro(context)) return;
    if (!mounted) return;
    setState(() {
      err = null;
      step++;
    });
  }

  Future<void> _create() => once(this, _doCreate);

  Future<void> _doCreate() async {
    final s = context.read<AppState>();
    final p = _problem(2);
    if (p != null) {
      setState(() => err = p);
      return;
    }
    if (!s.isPro && teams.length > 8 && !await requirePro(context)) return;
    if (!mounted) return;
    final groups = _hasGroups ? groupCount.clamp(1, _maxGroups) : 1;
    final t = Tournament(
      id: _id,
      name: name.text.trim(),
      format: format,
      overs: overs,
      ballType: ball,
      startsOn: start,
      organiser: true,
      organiserName: s.club.name,
      entryFee: int.tryParse(fee.text.trim()) ?? 0,
      groupCount: groups,
      qualify: _qualify,
      teams: [for (final n in teams) TournamentTeam(id: newId(), name: n)],
      open: !_planning,
    );
    final gs = grounds.text.split('\n').map((x) => x.trim()).where((x) => x.isNotEmpty).toList();
    if (_planning) {
      generateFixtures(t, DateTime(start.year, start.month, start.day), gs, newId: newId);
    } else {
      // Teams go into their groups now; matches come one at a time.
      assignGroups(t, formatHasGroups(format) ? groups : 1);
    }
    await s.saveTournament(t);
    if (!mounted) return;
    Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => TournamentScreen(tournamentId: t.id)));
  }

  // ------------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    final titles = [context.tr('format'), context.tr('teams'), context.tr('t_rules_dates')];
    return PopScope(
      canPop: step == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(() => step--);
      },
      child: Scaffold(
        appBar: AppBar(
          // Two lines of Urdu need more room than the usual bar.
          toolbarHeight: context.watch<AppState>().isUrdu ? 84 : null,
          leading: IconButton(
            tooltip: context.tr(step == 0 ? 'close' : 'back'),
            icon: Icon(step == 0 ? Icons.close : Icons.arrow_back),
            onPressed: () => step == 0 ? Navigator.maybePop(context) : setState(() => step--),
          ),
          title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(context.tr('create_tournament')),
            Text(context.tr('t_step_of', {'n': step + 1, 'of': 3, 'name': titles[step]}),
                style: T.inter(13, 500, Colors.white.withValues(alpha: .8))),
          ]),
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(4),
            child: LinearProgressIndicator(
              value: (step + 1) / 3,
              minHeight: 4,
              backgroundColor: C.g900,
              color: C.gold,
            ),
          ),
        ),
        body: SafeArea(
          top: false,
          child: Column(children: [
            Expanded(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 760),
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                    children: switch (step) {
                      0 => _formatStep(context),
                      1 => _teamsStep(context),
                      _ => _rulesStep(context),
                    },
                  ),
                ),
              ),
            ),
            _footer(context),
          ]),
        ),
      ),
    );
  }

  Widget _footer(BuildContext context) => Container(
        decoration: const BoxDecoration(color: Colors.white, border: Border(top: BorderSide(color: C.line))),
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 728),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (err != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(children: [
                    const Icon(Icons.error_outline, size: 18, color: C.danger),
                    const SizedBox(width: 6),
                    Expanded(child: Text(err!, style: T.inter(13, 500, C.danger))),
                  ]),
                ),
              FilledButton(
                onPressed: step < 2 ? _next : _create,
                child: Text(switch (step) {
                  0 => context.tr('t_next_teams'),
                  1 => context.tr('t_next_rules'),
                  _ => context.tr(_planning ? 'generate_fixtures' : 't_create_start'),
                }),
              ),
            ]),
          ),
        ),
      );

  // ----------------------------------------------------------- 1. format

  List<Widget> _formatStep(BuildContext context) => [
        TextField(
          controller: name,
          textCapitalization: TextCapitalization.words,
          maxLength: 60,
          decoration: InputDecoration(labelText: context.tr('tournament_name'), hintText: context.tr('t_name_hint'), counterText: ''),
          onChanged: (_) {
            if (err != null) setState(() => err = null);
          },
        ),
        const SizedBox(height: 18),
        SectionLabel(context.tr('t_pick_format')),
        const SizedBox(height: 8),
        LayoutBuilder(builder: (context, box) {
          final cols = box.maxWidth >= 640 ? 4 : 2;
          final rows = <Widget>[];
          for (var i = 0; i < tournamentFormats.length; i += cols) {
            rows.add(IntrinsicHeight(
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                for (var j = i; j < i + cols; j++) ...[
                  if (j > i) const SizedBox(width: 10),
                  Expanded(child: j < tournamentFormats.length ? _formatCard(tournamentFormats[j]) : const SizedBox()),
                ],
              ]),
            ));
            rows.add(const SizedBox(height: 10));
          }
          return Column(children: rows);
        }),
        const SizedBox(height: 8),
        SectionLabel(context.tr('t_how_run')),
        const SizedBox(height: 8),
        if (_custom)
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: C.g100, borderRadius: BorderRadius.circular(12)),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Icon(Icons.dashboard_customize_outlined, size: 20, color: C.g700),
              const SizedBox(width: 10),
              Expanded(child: Text(context.tr('t_custom_note'), style: T.inter(13, 500, C.ink))),
            ]),
          )
        else
          IntrinsicHeight(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Expanded(child: _runCard(true, Icons.event_note_outlined, 't_plan_all', 't_plan_all_sub')),
              const SizedBox(width: 10),
              Expanded(child: _runCard(false, Icons.bolt_outlined, 't_start_now', 't_start_now_sub')),
            ]),
          ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: C.g50, borderRadius: BorderRadius.circular(12)),
          child: Text(context.tr('t_change_any_time'), style: T.inter(13, 400, C.muted)),
        ),
      ];

  Widget _formatCard(String f) {
    final on = format == f;
    return Material(
      color: on ? C.g50 : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: on ? C.g700 : C.line, width: on ? 2 : 1),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => setState(() {
          format = f;
          err = null;
        }),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 10, 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(_formatIcons[f], color: on ? C.g700 : C.g600, size: 26),
              const Spacer(),
              if (on) const Icon(Icons.check_circle, color: C.g700, size: 22),
            ]),
            const SizedBox(height: 8),
            Text(context.tr('fmt_$f'), style: T.inter(15, 700, C.ink)),
            const SizedBox(height: 2),
            Text(context.tr('fmt_${f}_sub'), style: T.inter(12.5, 400, C.muted).copyWith(height: 1.35)),
          ]),
        ),
      ),
    );
  }

  Widget _runCard(bool value, IconData icon, String title, String sub) {
    final on = plan == value;
    return Material(
      color: on ? Colors.white : C.segBg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: on ? C.g700 : Colors.transparent, width: 2),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => setState(() {
          plan = value;
          err = null;
        }),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(icon, size: 20, color: on ? C.g700 : C.muted),
              const SizedBox(width: 6),
              Expanded(child: Text(context.tr(title), style: T.inter(15, 700, on ? C.ink : C.muted))),
              if (on) const Icon(Icons.check_circle, color: C.g700, size: 20),
            ]),
            const SizedBox(height: 4),
            Text(context.tr(sub), style: T.inter(12.5, 400, C.muted).copyWith(height: 1.35)),
          ]),
        ),
      ),
    );
  }

  // ------------------------------------------------------------ 2. teams

  List<Widget> _teamsStep(BuildContext context) {
    final s = context.watch<AppState>();
    final n = teams.length;
    if (groupCount > _maxGroups) groupCount = _maxGroups;
    final smallest = n == 0 ? 0 : n ~/ (groupCount < 1 ? 1 : groupCount);
    return [
      Text(fmtName(context, format), style: T.h2),
      Text(context.tr(_planning ? 't_plan_all' : (_custom ? 'fmt_custom' : 't_start_now')), style: T.sub),
      const SizedBox(height: 14),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: TextField(
            controller: teamInput,
            textCapitalization: TextCapitalization.words,
            // Multi-line so a pasted list keeps its line breaks (a one-line
            // field drops them). Enter adds the name typed so far.
            keyboardType: TextInputType.multiline,
            textInputAction: TextInputAction.newline,
            minLines: 1,
            maxLines: 3,
            decoration: InputDecoration(
              labelText: context.tr('t_team_name'),
              hintText: context.tr('t_team_name_hint'),
            ),
            onChanged: (v) {
              // A pasted list adds every name at once.
              if (v.contains('\n')) _addTeams(v);
            },
            onSubmitted: (v) {
              if (v.trim().isNotEmpty) _addTeams(v);
            },
          ),
        ),
        const SizedBox(width: 8),
        SizedBox(
          height: 56,
          child: FilledButton(
            onPressed: () {
              if (teamInput.text.trim().isNotEmpty) _addTeams(teamInput.text);
            },
            child: Text(context.tr('add')),
          ),
        ),
      ]),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: TextButton.icon(
          onPressed: _fromClub,
          icon: const Icon(Icons.groups_outlined, size: 20),
          label: Text(context.tr('t_pick_club_teams')),
        ),
      ),
      const SizedBox(height: 4),
      Row(children: [
        Expanded(child: SectionLabel('${context.tr('teams')} ($n)')),
        if (!s.isPro) Text(context.tr('free_8_teams'), style: T.help),
      ]),
      const SizedBox(height: 6),
      if (n == 0)
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: C.line),
          ),
          child: Column(children: [
            const Icon(Icons.shield_outlined, color: C.muted, size: 28),
            const SizedBox(height: 6),
            Text(context.tr('t_no_teams_added'), style: T.title, textAlign: TextAlign.center),
            const SizedBox(height: 2),
            Text(context.tr(_planning ? 't_no_teams_plan' : 't_no_teams_later'), style: T.sub, textAlign: TextAlign.center),
          ]),
        )
      else
        Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: C.line),
          ),
          child: ReorderableListView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: false,
            itemCount: n,
            onReorder: (a, b) => setState(() {
              if (b > a) b--;
              teams.insert(b, teams.removeAt(a));
            }),
            itemBuilder: (_, i) => Container(
              key: ValueKey(teams[i]),
              decoration: BoxDecoration(
                border: i == 0 ? null : const Border(top: BorderSide(color: C.line)),
              ),
              child: ListTile(
                dense: true,
                contentPadding: const EdgeInsetsDirectional.only(start: 4, end: 0),
                leading: ReorderableDragStartListener(
                  index: i,
                  child: Container(
                    width: 40,
                    height: 40,
                    alignment: Alignment.center,
                    child: Text('${i + 1}', style: T.inter(14, 700, C.muted)),
                  ),
                ),
                title: Text(teams[i], style: T.body, overflow: TextOverflow.ellipsis),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  ReorderableDragStartListener(
                    index: i,
                    child: const Padding(
                      padding: EdgeInsets.all(8),
                      child: Icon(Icons.drag_indicator, color: C.muted),
                    ),
                  ),
                  IconButton(
                    tooltip: context.tr('remove'),
                    icon: const Icon(Icons.close, size: 20),
                    onPressed: () => setState(() => teams.removeAt(i)),
                  ),
                ]),
              ),
            ),
          ),
        ),
      if (n > 1 && (format == 'knockout' || format == 'double_knockout'))
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(context.tr('t_seed_order'), style: T.help),
        ),
      if (!_custom && _hasGroups) ...[
        const SizedBox(height: 16),
        Row(children: [
          Expanded(
            child: _drop<int>(context.tr('groups_n'), groupCount, [for (var g = 2; g <= _maxGroups; g++) (g, '$g')],
                (v) => groupCount = v),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: _drop<int>(
                context.tr('through_per_group'),
                perGroup,
                [
                  for (final q in const [1, 2, 3, 4])
                    if (q == 1 || smallest == 0 || q <= smallest)
                      (q, q == 1 ? context.tr('top_1') : context.tr('top_n', {'n': q}))
                ],
                (v) => perGroup = v),
          ),
        ]),
      ],
      if (!_custom && _isLeague) ...[
        const SizedBox(height: 16),
        _drop<int>(
            context.tr('after_league'),
            leagueTop,
            [
              (0, context.tr('no_knockouts')),
              (2, context.tr('final_top2')),
              (4, context.tr('semis_top4')),
              (8, context.tr('quarters_top8')),
            ],
            (v) => leagueTop = v),
      ],
      const SizedBox(height: 14),
      _summary(context),
    ];
  }

  Widget _summary(BuildContext context) {
    final n = teams.length;
    final warn = _planning ? _problem(1) : null;
    final text = _custom
        ? context.tr('t_custom_note')
        : !_planning
            ? context.tr('t_start_now_note')
            : n < 2
                ? ''
                : formatSummary(format: format, teams: n, groups: groupCount, qualify: _qualify);
    if (text.isEmpty && warn == null) return const SizedBox();
    final bad = warn != null && n >= 2;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: bad ? C.dueCardBg : C.g100, borderRadius: BorderRadius.circular(12)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(bad ? Icons.warning_amber_rounded : Icons.account_tree_outlined, size: 20, color: bad ? C.warn : C.g700),
        const SizedBox(width: 10),
        Expanded(child: Text(bad ? warn : (text.isEmpty ? warn! : text), style: T.inter(13, 500, C.ink))),
      ]),
    );
  }

  Widget _drop<V>(String label, V value, List<(V, String)> options, ValueChanged<V> onChanged) => FieldBlock(
        label: label,
        child: DropdownButtonFormField<V>(
          initialValue: options.any((o) => o.$1 == value) ? value : options.first.$1,
          isExpanded: true,
          items: [for (final o in options) DropdownMenuItem(value: o.$1, child: Text(o.$2))],
          onChanged: (v) {
            if (v != null) setState(() => onChanged(v));
          },
        ),
      );

  // ------------------------------------------------------ 3. rules, dates

  List<Widget> _rulesStep(BuildContext context) {
    final s = context.watch<AppState>();
    return [
      OversPicker(value: overs, onChanged: (v) => setState(() => overs = v)),
      const SizedBox(height: 16),
      FieldBlock(
        label: context.tr('ball'),
        child: ChoiceChips<String>(
          value: ball,
          onChanged: (v) => setState(() => ball = v),
          options: [('tape', context.tr('tape_ball')), ('hard', context.tr('hard_ball'))],
        ),
      ),
      const SizedBox(height: 16),
      FieldBlock(
        label: context.tr(_planning ? 'start_date' : 't_starts_on'),
        child: OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            foregroundColor: C.ink,
            minimumSize: const Size.fromHeight(52),
            side: const BorderSide(color: C.inputBorder, width: 1.5),
            alignment: AlignmentDirectional.centerStart,
          ),
          icon: const Icon(Icons.calendar_today, size: 18),
          label: Text(DateFormat('EEE d MMM y', s.lang).format(start)),
          onPressed: () async {
            final now = DateTime.now();
            final d = await showDatePicker(
                context: context,
                initialDate: start,
                firstDate: now.subtract(const Duration(days: 365)),
                lastDate: now.add(const Duration(days: 730)));
            if (d != null) setState(() => start = d);
          },
        ),
      ),
      const SizedBox(height: 16),
      FieldBlock(
        label: context.tr('grounds_one_per_line'),
        child: TextField(
          controller: grounds,
          minLines: 2,
          maxLines: 4,
          decoration: InputDecoration(hintText: context.tr('t_grounds_hint')),
        ),
      ),
      Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text(context.tr(_planning ? 't_grounds_plan' : 't_grounds_later'), style: T.help),
      ),
      const SizedBox(height: 16),
      FieldBlock(
        label: context.tr('entry_fee_pkr'),
        child: TextField(controller: fee, keyboardType: TextInputType.number),
      ),
      const SizedBox(height: 16),
      _summary(context),
    ];
  }
}

/// True when the format splits teams into groups.
bool formatHasGroups(String format) => format == 'groups_knockout' || format == 'super';

/// The name of a tournament format, for cards and lists.
String fmtName(BuildContext context, String format) => context.tr('fmt_$format');
