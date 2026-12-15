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
import '../../widgets/ds.dart';
import '../../widgets/motion.dart';
import '../../widgets/pro_gate.dart';
import '../../widgets/search_picker.dart';
import '../../widgets/tap_guard.dart';
import 'match_days_editor.dart';
import 'overs_picker.dart';
import 'team_picker.dart';
import 'tournament_screen.dart';

/// A new tournament in three steps: format and how to run it, the teams
/// and their groups, then rules and dates. Every format can be played in
/// groups or without them.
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

  /// Teams moved to another group by hand: name (lower case) to group.
  final moved = <String, String>{};
  String format = 'league';
  bool plan = true;
  int overs = 20;

  /// The groups asked for; 1 is no groups. [_groups] is what the teams allow.
  int groupCount = 1;
  int perGroup = 2;
  int leagueTop = 4;
  int superSize = 4;
  // Ball type is no longer asked; kept for the saved field.
  final String ball = 'tape';
  DateTime start = DateTime.now().add(const Duration(days: 7));

  /// Matches a day, their times and days off: the plan fills these slots.
  MatchSchedule days = MatchSchedule.standard(2);
  String? err;

  /// One tournament per screen, however many times the button is tapped.
  late final String _id = newId();

  bool get _custom => format == 'custom';
  bool get _planning => plan && !_custom;

  /// Most groups the teams allow: two teams or more in each once every
  /// match is planned (up to 8), and up to 4 while teams can still join.
  /// IPL style has at most two.
  int get _maxGroups {
    final n = teams.length;
    final byTeams = (n ~/ 2).clamp(1, 8);
    final most = n == 0 || !_planning ? (byTeams < 4 ? 4 : byTeams) : byTeams;
    return format == 'ipl' ? most.clamp(1, 2) : most;
  }

  /// No groups, or 2 up to [_maxGroups]. A double knockout takes 2, 4 or 8
  /// groups, so 4, 8 or 16 teams can go through.
  List<int> get _groupOptions => [
        1,
        for (var g = 2; g <= _maxGroups; g++)
          if (format != 'double_knockout' || g == 2 || g == 4 || g == 8) g,
      ];

  int get _groups => _groupOptions.lastWhere((g) => g <= groupCount, orElse: () => 1);
  bool get _split => _groups > 1;
  List<String> get _letters => [for (var i = 0; i < _groups; i++) String.fromCharCode(65 + i)];

  /// The group of the team at [i]: A, B, A, B down the list, unless moved.
  String _groupOf(int i) {
    final l = _letters;
    final m = moved[teams[i].toLowerCase()];
    return m != null && l.contains(m) ? m : l[i % l.length];
  }

  /// Teams in each group, in group order.
  List<int> get _groupSizes {
    final l = _letters;
    final out = List.filled(l.length, 0);
    for (var i = 0; i < teams.length; i++) {
      out[l.indexOf(_groupOf(i))]++;
    }
    return out;
  }

  /// How many of each group go through: no more than the smallest group
  /// has, and for a double knockout only counts that make 4, 8 or 16.
  List<int> get _perOptions {
    final sizes = _groupSizes;
    final small = teams.isEmpty ? 4 : sizes.reduce((a, b) => a < b ? a : b);
    final all = [for (final q in const [1, 2, 3, 4]) if (q <= small || small == 0) q];
    if (format != 'double_knockout') return all;
    final fit = [for (final q in all) if (doubleKnockoutFits(_groups * q)) q];
    return fit.isEmpty ? all : fit;
  }

  int get _per => _closest(_perOptions, perGroup);

  /// Super league sizes, smaller than the number of teams.
  List<int> get _superOptions {
    final n = teams.length;
    final o = [for (final q in const [3, 4, 6, 8]) if (n == 0 || !_planning || q < n) q];
    return o.isEmpty ? const [3] : o;
  }

  int get _superSize => _closest(_superOptions, superSize);

  static int _closest(List<int> options, int v) =>
      options.contains(v) ? v : options.lastWhere((o) => o <= v, orElse: () => options.first);

  int get _qualify => switch (format) {
        'league' || 'double_league' => _split ? _per : leagueTop,
        'knockout' || 'double_knockout' => _split ? _per : 0,
        'super' => _split ? _per : _superSize,
        'ipl' => _split ? 2 : 4,
        _ => 0,
      };

  /// Groups, knockouts and the formats built on them come with the plan's
  /// brackets; a league (once or twice, without groups) is on every plan.
  bool get _needsBrackets => _split || !_leagueOnly(format);
  static bool _leagueOnly(String f) => f == 'league' || f == 'double_league';

  /// The plan allows the format and the number of teams, or the person
  /// takes Pro now.
  Future<bool> _planAllows({required bool teamsToo}) async {
    final s = context.read<AppState>();
    final most = s.plan.maxTournamentTeams;
    if (teamsToo && most != null && teams.length > most && !await requirePro(context, null, 'teams')) return false;
    if (!mounted) return false;
    if (_needsBrackets && !await requirePro(context, 'brackets')) return false;
    return mounted;
  }

  /// A league or a knockout in groups is the groups + knockout format.
  String get _savedFormat => _split && (format == 'league' || format == 'knockout') ? 'groups_knockout' : format;

  @override
  void dispose() {
    name.dispose();
    teamInput.dispose();
    grounds.dispose();
    fee.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------------ teams

  /// Adds team names, skipping any already in.
  void _addNames(Iterable<String> names) {
    var dup = 0;
    for (final n in names) {
      final cut = n.length > 40 ? n.substring(0, 40).trim() : n;
      if (cut.isEmpty) continue;
      if (teams.any((x) => x.toLowerCase() == cut.toLowerCase())) {
        dup++;
      } else {
        teams.add(cut);
      }
    }
    setState(() => err = dup > 0 ? context.tr('t_dup_teams', {'n': dup}) : null);
  }

  /// Adds one or more names (a pasted list works: one per line or comma).
  void _addTeams(String raw) {
    teamInput.clear();
    _addNames(raw.split(RegExp(r'[\n,]')).map((x) => x.trim()).where((x) => x.isNotEmpty));
  }

  /// Club teams ticked from the list, and new names, all at once.
  Future<void> _pickTeams() async {
    final names = await pickTeamNames(context, teams);
    if (names == null || names.isEmpty || !mounted) return;
    _addNames(names);
  }

  void _remove(int i) => setState(() {
        moved.remove(teams[i].toLowerCase());
        teams.removeAt(i);
      });

  // -------------------------------------------------------------- checking

  /// What stops the current step from going on, if anything.
  String? _problem(int at) {
    if (at >= 0 && name.text.trim().isEmpty) return context.tr('t_need_name');
    if (at >= 1 && _planning) {
      final n = teams.length;
      if (n < 2) return context.tr('t_need_2_teams');
      if (format == 'ipl' && n < 4) return context.tr('t_ipl_needs_4');
      if (format == 'super' && n < 4) return context.tr('t_super_needs_4');
      if (_split) {
        final sizes = _groupSizes;
        final empty = sizes.indexOf(0);
        if (empty >= 0) return context.tr('t_group_empty', {'g': _letters[empty]});
        if (format == 'double_knockout' && !doubleKnockoutFits(_groups * _per)) {
          return context.tr('t_double_ko_groups', {'n': _groups * _per});
        }
      } else if (format == 'double_knockout' && !doubleKnockoutFits(n)) {
        return context.tr('t_double_ko_sizes', {'n': n});
      }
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
    if (!await _planAllows(teamsToo: step == 1)) return;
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
    if (!await _planAllows(teamsToo: true)) return;
    final t = _tournament(s.club.name, _id, newId);
    await s.saveTournament(t);
    if (!mounted) return;
    showSavedTick(context, label: translate(s.lang, 'mo_saved'), sub: t.name);
    Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => TournamentScreen(tournamentId: t.id)));
  }

  List<String> get _groundList => grounds.text.split('\n').map((x) => x.trim()).where((x) => x.isNotEmpty).toList();

  /// The tournament as set up so far, with every match planned when
  /// planning. Also builds the preview of the match days.
  Tournament _tournament(String clubName, String id, String Function() makeId) {
    final t = Tournament(
      id: id,
      name: name.text.trim(),
      format: _savedFormat,
      overs: overs,
      ballType: ball,
      startsOn: start,
      organiser: true,
      organiserName: clubName,
      entryFee: int.tryParse(fee.text.trim()) ?? 0,
      groupCount: _groups,
      qualify: _qualify,
      // Teams go into their groups now, as shown; the plan keeps them.
      teams: [for (var i = 0; i < teams.length; i++) TournamentTeam(id: makeId(), name: teams[i], group: _groupOf(i))],
      open: !_planning,
      schedule: days,
    );
    if (_planning) generateFixtures(t, DateTime(start.year, start.month, start.day), _groundList, newId: makeId);
    return t;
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
              // The last step saves: it spins while it does, so a second
              // tap can't make two tournaments.
              if (step < 2)
                FilledButton(
                  onPressed: _next,
                  child: Text(context.tr(step == 0 ? 't_next_teams' : 't_next_rules')),
                )
              else
                BusyButton(
                  onPressed: _create,
                  label: context.tr(_planning ? 'generate_fixtures' : 't_create_start'),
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
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Icon(Icons.grid_view_outlined, size: 18, color: C.g700),
          const SizedBox(width: 8),
          Expanded(child: Text(context.tr('t_groups_next'), style: T.inter(13, 500, C.ink))),
        ]),
        const SizedBox(height: 18),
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
    final pro = !_leagueOnly(f) && !context.watch<AppState>().can('brackets');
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
              if (on) const Icon(Icons.check_circle, color: C.g700, size: 22) else if (pro) const ProTag(feature: 'brackets'),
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
    return [
      Text(fmtName(context, format), style: T.h2),
      Text(context.tr(_planning ? 't_plan_all' : (_custom ? 'fmt_custom' : 't_start_now')), style: T.sub),
      const SizedBox(height: 14),
      ..._groupFields(context),
      const SizedBox(height: 18),
      SectionLabel(context.tr('add_teams')),
      const SizedBox(height: 8),
      PickerField(hint: context.tr('pick_or_add_teams'), onTap: _pickTeams),
      const SizedBox(height: 10),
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
      const SizedBox(height: 16),
      Row(children: [
        Expanded(child: SectionLabel('${context.tr('teams')} ($n)')),
        if (s.plan.maxTournamentTeams != null) Text(context.tr('free_n_teams', {'n': s.plan.maxTournamentTeams!}), style: T.help),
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
                  if (_split) _groupChip(i),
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
                    onPressed: () => _remove(i),
                  ),
                ]),
              ),
            ),
          ),
        ),
      if (n > 1 && _split)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(context.tr('t_groups_tap'), style: T.help),
        )
      else if (n > 1 && (format == 'knockout' || format == 'double_knockout'))
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(context.tr('t_seed_order'), style: T.help),
        ),
      const SizedBox(height: 14),
      _summary(context),
    ];
  }

  /// Groups or none, and what follows them: how many of each group go
  /// through, how many play on after a league, or the Super league size.
  List<Widget> _groupFields(BuildContext context) {
    final groups = _drop<int>(
        context.tr('groups_n'),
        _groups,
        [for (final g in _groupOptions) (g, g == 1 ? context.tr('no_groups') : context.tr('n_groups', {'n': g}))],
        (v) => groupCount = v);
    final Widget? next = _split && !_custom && format != 'ipl'
        ? _drop<int>(context.tr('through_per_group'), _per,
            [for (final q in _perOptions) (q, q == 1 ? context.tr('top_1') : context.tr('top_n', {'n': q}))], (v) => perGroup = v)
        : !_split && format == 'super'
            ? _drop<int>(context.tr('super_size'), _superSize,
                [for (final q in _superOptions) (q, context.tr('super_n', {'n': q}))], (v) => superSize = v)
            : null;
    return [
      // Fields line up even when one label takes two lines.
      Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        Expanded(child: groups),
        if (next != null) ...[const SizedBox(width: 12), Expanded(child: next)],
      ]),
      if (_needsBrackets && !context.watch<AppState>().can('brackets'))
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Row(children: [
            const ProTag(feature: 'brackets'),
            const SizedBox(width: 8),
            Expanded(child: Text(context.tr('t_groups_pro'), style: T.help)),
          ]),
        ),
      if (!_split && _leagueOnly(format)) ...[
        const SizedBox(height: 12),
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
    ];
  }

  /// The group letter of a team; tap to move it to another group.
  Widget _groupChip(int i) {
    final g = _groupOf(i);
    return PopupMenuButton<String>(
      tooltip: context.tr('t_move_group'),
      initialValue: g,
      onSelected: (v) => setState(() {
        moved[teams[i].toLowerCase()] = v;
        err = null;
      }),
      itemBuilder: (_) => [for (final x in _letters) PopupMenuItem(value: x, child: Text('${context.tr('group')} $x'))],
      child: Container(
        width: 34,
        height: 30,
        margin: const EdgeInsetsDirectional.only(end: 2),
        alignment: Alignment.center,
        decoration: BoxDecoration(color: C.g100, borderRadius: BorderRadius.circular(8)),
        child: Text(g, style: T.inter(14, 800, C.g700)),
      ),
    );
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
                : formatSummary(format: _savedFormat, teams: n, groups: _groups, qualify: _qualify);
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

  /// "28 matches over 14 match days, Mon 22 Dec to Sun 4 Jan", from a
  /// plan made the same way the button makes it.
  List<Widget> _matchDaysPreview(BuildContext context, String lang) {
    if (!_planning || teams.length < 2 || _problem(1) != null) return const [];
    var k = 0;
    final t = _tournament('', 'preview', () => 'p${k++}');
    final dated = t.fixtures.where((f) => !f.noDate).toList();
    if (dated.isEmpty) return const [];
    final first = dated.map((f) => f.startsAt).reduce((a, b) => a.isBefore(b) ? a : b);
    final last = lastMatchDay(t)!;
    final fmt = DateFormat('EEE d MMM', lang);
    final d = matchDayCount(t);
    final text = d == 1
        ? context.tr('md_preview_one', {'n': t.fixtures.length, 'from': fmt.format(first)})
        : context.tr('md_preview', {'n': t.fixtures.length, 'd': d, 'from': fmt.format(first), 'to': fmt.format(last)});
    return [
      const SizedBox(height: 12),
      Container(
        key: const ValueKey('md_preview'),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: C.g100, borderRadius: BorderRadius.circular(12)),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Icon(Icons.event_available_outlined, size: 20, color: C.g700),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: T.inter(13, 600, C.ink))),
        ]),
      ),
    ];
  }

  Widget _drop<V>(String label, V value, List<(V, String)> options, ValueChanged<V> onChanged) => FieldBlock(
        label: label,
        child: DropdownButtonFormField<V>(
          // A new field whenever the choices or the value change (more
          // teams, another format), so it never holds a value not listed.
          key: ValueKey('$label|${options.map((o) => o.$1).join(',')}|$value'),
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
          // The match days note counts the grounds.
          onChanged: (_) => setState(() {}),
        ),
      ),
      Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text(context.tr(_planning ? 't_grounds_plan' : 't_grounds_later'), style: T.help),
      ),
      const SizedBox(height: 20),
      SectionLabel(context.tr('md_title')),
      const SizedBox(height: 10),
      MatchDaysEditor(value: days, grounds: _groundList.length, onChanged: (v) => setState(() => days = v)),
      ..._matchDaysPreview(context, s.lang),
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

/// The name of a tournament format, for cards and lists.
String fmtName(BuildContext context, String format) => context.tr('fmt_$format');
