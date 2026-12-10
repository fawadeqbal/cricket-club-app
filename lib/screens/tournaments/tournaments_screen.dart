import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../data/app_state.dart';
import '../../data/seed.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';
import '../../widgets/tap_guard.dart';
import '../../widgets/pro_gate.dart';
import '../../tournament/bracket.dart';
import 'overs_picker.dart';
import 'tournament_screen.dart';

class TournamentsScreen extends StatelessWidget {
  const TournamentsScreen({super.key});

  static Future<void> create(BuildContext context) async {
    final s = context.read<AppState>();
    final now = DateTime.now();
    final active = s.data.tournaments.where((t) => t.organiser && t.status(now) != 'past').length;
    // Free: the plan's number of active tournaments.
    final lim = s.plan.maxActiveTournaments;
    if (lim != null && active >= lim && !await requirePro(context)) return;
    if (context.mounted) {
      Navigator.push(context, MaterialPageRoute(builder: (_) => const CreateTournamentScreen()));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final now = DateTime.now();
    List<Tournament> by(String st) => s.data.tournaments.where((t) => t.status(now) == st).toList();

    Widget list(List<Tournament> ts) => ts.isEmpty
        ? ListView(children: [
            EmptyState(
              icon: Icons.emoji_events_outlined,
              title: context.tr('no_tournaments'),
              subtitle: context.tr('no_tournaments_sub'),
              action: FilledButton(onPressed: () => create(context), child: Text(context.tr('create_tournament'))),
            )
          ])
        : ListView.separated(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
            itemCount: ts.length,
            separatorBuilder: (_, _) => const SizedBox(height: 12),
            itemBuilder: (_, i) => _TournamentCard(t: ts[i]),
          );

    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: Text(context.tr('tournaments')),
          bottom: GreenTabs([context.tr('active_t'), context.tr('upcoming'), context.tr('past')]),
        ),
        floatingActionButton: FloatingActionButton(
        heroTag: null,
          tooltip: context.tr('create_tournament'),
          backgroundColor: C.g700,
          foregroundColor: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          onPressed: () => create(context),
          child: const Icon(Icons.add),
        ),
        body: TabBarView(children: [list(by('active')), list(by('upcoming')), list(by('past'))]),
      ),
    );
  }
}

class _TournamentCard extends StatelessWidget {
  final Tournament t;
  const _TournamentCard({required this.t});
  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final played = t.fixtures.where((f) => f.status == 'done').length;
    final fmt = switch (t.format) {
      'league' => context.tr('league'),
      'knockout' => context.tr('knockout'),
      _ => context.tr('groups_ko'),
    };
    final ourName = s.club.name.split(' ').first;
    String? ourPos;
    for (final g in t.groups) {
      final rows = standings(t, g);
      final idx = rows.indexWhere((r) => r.team.name == ourName);
      if (idx >= 0) ourPos = '$ourName: #${idx + 1} ${context.tr('group')} $g';
    }
    return AppCard(
      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => TournamentScreen(tournamentId: t.id))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(t.name, style: T.h2)),
          if (!t.organiser && t.entryFee > 0) StatusBadge('ENTRY DUE', BadgeKind.due),
        ]),
        const SizedBox(height: 4),
        Text(
            '${t.teams.length} ${context.tr('teams').toLowerCase()} · $fmt · ${context.tr('n_overs', {'n': t.overs})} ${t.ballType == 'tape' ? 'tape ball' : 'hard ball'}',
            style: T.sub),
        Text(t.organiser ? context.tr('organiser') : 'Organised by ${t.organiserName}', style: T.sub),
        if (ourPos != null) ...[const SizedBox(height: 6), Text(ourPos, style: T.inter(13, 600, C.g700))],
        if (t.fixtures.isNotEmpty) ...[
          const SizedBox(height: 8),
          ProgressBar(played / t.fixtures.length),
          const SizedBox(height: 4),
          Text('$played ${context.tr('of')} ${t.fixtures.length} ${context.tr('matches').toLowerCase()}', style: T.sub),
        ] else if (t.entryFee > 0)
          Text('Entry fee PKR ${pkr(t.entryFee)} · ${DateFormat.yMMMd(s.lang).format(t.startsOn)}', style: T.sub),
      ]),
    );
  }
}

class CreateTournamentScreen extends StatefulWidget {
  const CreateTournamentScreen({super.key});
  @override
  State<CreateTournamentScreen> createState() => _CreateTournamentScreenState();
}

class _CreateTournamentScreenState extends State<CreateTournamentScreen> {
  final name = TextEditingController();
  final teams = TextEditingController();
  final grounds = TextEditingController();
  final fee = TextEditingController(text: '0');
  // Groups and knockouts are Pro: Free starts on a league.
  late String format = context.read<AppState>().can('brackets') ? 'groups_knockout' : 'league';
  int overs = 20;
  int groupCount = 2;
  int perGroup = 2;
  int leagueTop = 4;
  String ball = 'tape';
  DateTime start = DateTime.now().add(const Duration(days: 7));
  String? err;

  List<String> get _names =>
      teams.text.split('\n').map((x) => x.trim()).where((x) => x.isNotEmpty).toSet().toList();

  @override
  void initState() {
    super.initState();
    teams.addListener(() => setState(() {}));
  }

  int get _qualify => format == 'league' ? leagueTop : perGroup;

  /// One tournament per screen, however many times the button is tapped.
  late final String _id = newId();

  Future<void> _create() => once(this, _doCreate);

  Future<void> _doCreate() async {
    final s = context.read<AppState>();
    final names = _names;
    if (name.text.trim().isEmpty || names.length < 2) {
      setState(() => err = context.tr('t_need_teams'));
      return;
    }
    if (overs < 1 || overs > 50) {
      setState(() => err = context.tr('overs_range'));
      return;
    }
    final maxTeams = s.plan.maxTournamentTeams;
    if (maxTeams != null && names.length > maxTeams && !await requirePro(context)) return;
    if (!mounted) return;
    if (format != 'league' && !await requirePro(context, 'brackets')) return;
    if (!mounted) return;
    final t = Tournament(
      id: _id,
      name: name.text.trim(),
      format: format,
      overs: overs,
      ballType: ball,
      startsOn: start,
      organiser: true,
      organiserName: s.club.name,
      entryFee: int.tryParse(fee.text) ?? 0,
      groupCount: format == 'groups_knockout' ? groupCount : 1,
      qualify: format == 'knockout' ? 0 : _qualify,
      teams: [for (final n in names) TournamentTeam(id: newId(), name: n)],
    );
    final gs = grounds.text.split('\n').map((x) => x.trim()).where((x) => x.isNotEmpty).toList();
    generateFixtures(t, start, gs, newId: newId);
    await s.saveTournament(t);
    if (!mounted) return;
    Navigator.pushReplacement(
        context, MaterialPageRoute(builder: (_) => TournamentScreen(tournamentId: t.id)));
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

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final n = _names.length;
    final maxGroups = (n ~/ 2).clamp(2, 8);
    if (groupCount > maxGroups) groupCount = maxGroups;
    final groupSize = n == 0 ? 0 : n ~/ groupCount;
    final plan = planSummary(
        format: format, teams: n, groups: groupCount, qualify: format == 'knockout' ? 0 : _qualify);
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('create_tournament'))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        FieldBlock(label: context.tr('tournament_name'), child: TextField(controller: name)),
        const SizedBox(height: 16),
        FieldBlock(
          label: context.tr('format'),
          child: ChoiceChips<String>(
            value: format,
            onChanged: (v) => setState(() => format = v),
            options: [
              ('league', context.tr('league')),
              ('groups_knockout', context.tr('groups_ko')),
              ('knockout', context.tr('knockout')),
            ],
          ),
        ),
        const SizedBox(height: 16),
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
          label: context.tr('team_names'),
          child: TextField(
            controller: teams,
            minLines: 4,
            maxLines: 16,
            decoration: const InputDecoration(hintText: 'Lions\nEagles\nFalcons\nTigers'),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
              [
                context.tr('n_teams_listed', {'n': n}),
                if (format == 'knockout') context.tr('seeded_note'),
                if (s.plan.maxTournamentTeams != null) context.tr('free_n_teams', {'n': s.plan.maxTournamentTeams!}),
              ].join(' · '),
              style: T.help),
        ),
        if (format == 'groups_knockout') ...[
          const SizedBox(height: 16),
          Row(children: [
            Expanded(
              child: _drop<int>(context.tr('groups_n'), groupCount,
                  [for (var g = 2; g <= maxGroups; g++) (g, '$g')], (v) => groupCount = v),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _drop<int>(
                  context.tr('through_per_group'),
                  perGroup,
                  [
                    for (final q in const [1, 2, 3, 4])
                      if (q == 1 || groupSize == 0 || q <= groupSize) (q, q == 1 ? context.tr('top_1') : context.tr('top_n', {'n': q}))
                  ],
                  (v) => perGroup = v),
            ),
          ]),
        ],
        if (format == 'league') ...[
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
        if (plan.isNotEmpty) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: C.g100, borderRadius: BorderRadius.circular(12)),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Icon(Icons.account_tree_outlined, size: 20, color: C.g700),
              const SizedBox(width: 10),
              Expanded(child: Text(plan, style: T.inter(13, 500, C.ink))),
            ]),
          ),
        ],
        const SizedBox(height: 16),
        FieldBlock(
          label: context.tr('grounds_one_per_line'),
          child: TextField(controller: grounds, minLines: 2, maxLines: 4),
        ),
        const SizedBox(height: 16),
        FieldBlock(
          label: context.tr('start_date'),
          child: OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              foregroundColor: C.ink,
              side: const BorderSide(color: C.inputBorder, width: 1.5),
              alignment: AlignmentDirectional.centerStart,
            ),
            icon: const Icon(Icons.calendar_today, size: 18),
            label: Text(DateFormat.yMMMd(s.lang).format(start)),
            onPressed: () async {
              final d = await showDatePicker(
                  context: context,
                  initialDate: start,
                  firstDate: DateTime.now().subtract(const Duration(days: 60)),
                  lastDate: DateTime.now().add(const Duration(days: 365)));
              if (d != null) setState(() => start = d);
            },
          ),
        ),
        const SizedBox(height: 16),
        FieldBlock(
          label: context.tr('entry_fee_pkr'),
          child: TextField(controller: fee, keyboardType: TextInputType.number),
        ),
        if (err != null) ...[const SizedBox(height: 8), Text(err!, style: T.err)],
        const SizedBox(height: 24),
        FilledButton(onPressed: _create, child: Text(context.tr('generate_fixtures'))),
      ]),
    );
  }
}
