import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../data/app_state.dart';
import '../../data/seed.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';
import '../../widgets/pro_gate.dart';
import 'tournament_screen.dart';

class TournamentsScreen extends StatelessWidget {
  const TournamentsScreen({super.key});

  static Future<void> create(BuildContext context) async {
    final s = context.read<AppState>();
    final now = DateTime.now();
    final active = s.data.tournaments.where((t) => t.organiser && t.status(now) != 'past').length;
    // Free: 1 active tournament.
    if (!s.isPro && active >= 1 && !await requirePro(context)) return;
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
            '${t.teams.length} ${context.tr('teams').toLowerCase()} · $fmt · T${t.overs} ${t.ballType == 'tape' ? 'tape ball' : 'hard ball'}',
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
  String format = 'groups_knockout';
  int overs = 20;
  String ball = 'tape';
  DateTime start = DateTime.now().add(const Duration(days: 7));
  String? err;

  Future<void> _create() async {
    final s = context.read<AppState>();
    final names = teams.text.split('\n').map((x) => x.trim()).where((x) => x.isNotEmpty).toSet().toList();
    if (name.text.trim().isEmpty || names.length < 2) {
      setState(() => err = 'Add a name and at least 2 teams.');
      return;
    }
    if (!s.isPro && names.length > 8 && !await requirePro(context)) return;
    final groups = format == 'groups_knockout' && names.length >= 6 ? 2 : 1;
    final t = Tournament(
      id: newId(),
      name: name.text.trim(),
      format: format,
      overs: overs,
      ballType: ball,
      startsOn: start,
      organiser: true,
      organiserName: s.club.name,
      entryFee: int.tryParse(fee.text) ?? 0,
      teams: [
        for (var i = 0; i < names.length; i++)
          TournamentTeam(id: newId(), name: names[i], group: groups == 2 ? (i.isEven ? 'A' : 'B') : 'A')
      ],
    );
    final gs = grounds.text.split('\n').map((x) => x.trim()).where((x) => x.isNotEmpty).toList();
    if (format == 'knockout') {
      final ids = t.teams.map((x) => x.id).toList();
      for (var i = 0; i + 1 < ids.length; i += 2) {
        t.fixtures.add(Fixture(
          id: newId(),
          teamA: ids[i],
          teamB: ids[i + 1],
          stage: ids.length <= 4 ? 'semi' : 'quarter',
          group: '',
          startsAt: DateTime(start.year, start.month, start.day, i.isEven ? 9 : 13),
          ground: gs.isEmpty ? '' : gs[i ~/ 2 % gs.length],
        ));
      }
    } else {
      t.fixtures = roundRobin(t, start, gs, newId: newId);
      if (format == 'groups_knockout') addKnockoutSlots(t);
    }
    await s.saveTournament(t);
    if (!mounted) return;
    Navigator.pushReplacement(
        context, MaterialPageRoute(builder: (_) => TournamentScreen(tournamentId: t.id)));
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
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
        FieldBlock(
          label: context.tr('overs'),
          child: ChoiceChips<int>(
            value: overs,
            onChanged: (v) => setState(() => overs = v),
            options: const [(6, '6'), (8, '8'), (10, 'T10'), (15, '15'), (20, 'T20')],
          ),
        ),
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
            maxLines: 12,
            decoration: const InputDecoration(hintText: 'Lions\nEagles\nFalcons\nTigers'),
          ),
        ),
        if (!s.isPro) Padding(padding: const EdgeInsets.only(top: 4), child: Text('Free: up to 8 teams', style: T.help)),
        const SizedBox(height: 16),
        FieldBlock(
          label: '${context.tr('ground')} (one per line)',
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
          label: 'Entry fee (PKR)',
          child: TextField(controller: fee, keyboardType: TextInputType.number),
        ),
        if (err != null) ...[const SizedBox(height: 8), Text(err!, style: T.err)],
        const SizedBox(height: 24),
        FilledButton(onPressed: _create, child: Text(context.tr('generate_fixtures'))),
      ]),
    );
  }
}

/// Adds semi-final and final slots after the group stage.
void addKnockoutSlots(Tournament t) {
  final last = t.fixtures.isEmpty
      ? t.startsOn
      : t.fixtures.map((f) => f.startsAt).reduce((a, b) => a.isAfter(b) ? a : b);
  final d = DateTime(last.year, last.month, last.day + 2);
  t.fixtures.addAll([
    Fixture(id: newId(), teamA: '', teamB: '', stage: 'semi', group: '', startsAt: DateTime(d.year, d.month, d.day, 9)),
    Fixture(id: newId(), teamA: '', teamB: '', stage: 'semi', group: '', startsAt: DateTime(d.year, d.month, d.day, 13, 30)),
    Fixture(id: newId(), teamA: '', teamB: '', stage: 'final', group: '', startsAt: DateTime(d.year, d.month, d.day + 1, 14)),
  ]);
}

/// Fills knockout slots from the points table and earlier results.
void fillKnockouts(Tournament t) {
  final group = t.fixtures.where((f) => f.stage == 'group');
  final semis = t.fixtures.where((f) => f.stage == 'semi').toList();
  if (semis.length == 2 && group.isNotEmpty && group.every((f) => f.status == 'done')) {
    final gs = t.groups;
    List<String> top(String g) => standings(t, g).take(2).map((r) => r.team.id).toList();
    if (gs.length >= 2) {
      final a = top(gs[0]), b = top(gs[1]);
      if (a.length == 2 && b.length == 2) {
        if (semis[0].teamA.isEmpty) semis[0]..teamA = a[0]..teamB = b[1];
        if (semis[1].teamA.isEmpty) semis[1]..teamA = b[0]..teamB = a[1];
      }
    } else if (gs.length == 1) {
      final r = standings(t, gs[0]).map((x) => x.team.id).toList();
      if (r.length >= 4) {
        if (semis[0].teamA.isEmpty) semis[0]..teamA = r[0]..teamB = r[3];
        if (semis[1].teamA.isEmpty) semis[1]..teamA = r[1]..teamB = r[2];
      }
    }
  }
  final fin = t.fixtures.where((f) => f.stage == 'final').firstOrNull;
  if (fin != null && fin.teamA.isEmpty && semis.length == 2 && semis.every((f) => f.status == 'done')) {
    fin
      ..teamA = semis[0].winner ?? ''
      ..teamB = semis[1].winner ?? '';
  }
}
