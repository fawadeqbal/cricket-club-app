import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../data/app_state.dart';
import '../../data/repository.dart' show DeleteKind;
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';
import '../../widgets/pro_gate.dart';
import '../../public/share_sheet.dart' show showTournamentShare;
import '../../widgets/swipe_row.dart';
import 'create_tournament_screen.dart';
import 'tournament_screen.dart';

export 'create_tournament_screen.dart' show CreateTournamentScreen;

class TournamentsScreen extends StatelessWidget {
  const TournamentsScreen({super.key});

  static Future<void> create(BuildContext context) async {
    final s = context.read<AppState>();
    final now = DateTime.now();
    final active = s.data.tournaments.where((t) => t.organiser && t.status(now) != 'past').length;
    // Free: the plan's number of active tournaments.
    final lim = s.plan.maxActiveTournaments;
    if (lim != null && active >= lim && !await requirePro(context, null, 'tournaments')) return;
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
            padding: Insets.fabList,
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
        body: Column(children: [
          LimitMeter(
            used: s.data.tournaments.where((t) => t.organiser && t.status(now) != 'past').length,
            limit: s.plan.maxActiveTournaments,
            label: 'lim_tours',
            margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          ),
          Expanded(child: TabBarView(children: [list(by('active')), list(by('upcoming')), list(by('past'))])),
        ]),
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
    final fmt = fmtName(context, t.format);
    final ourName = s.club.name.split(' ').first;
    String? ourPos;
    for (final g in t.groups) {
      final rows = standings(t, g);
      final idx = rows.indexWhere((r) => r.team.name == ourName);
      if (idx >= 0) ourPos = '$ourName: #${idx + 1} ${context.tr('group')} $g';
    }
    void open() => Navigator.push(context, MaterialPageRoute(builder: (_) => TournamentScreen(tournamentId: t.id)));
    return SwipeRow(
      borderRadius: BorderRadius.circular(R.card),
      title: t.name,
      subtitle: '${t.teams.length} ${context.tr('teams').toLowerCase()} · $fmt',
      leading: Avatar(initialsOf(t.name), pic: PicRef.tournament(t.id), size: 40),
      quick: [
        QuickAction.open(context, open),
        QuickAction.share(context, () => showTournamentShare(context, t)),
      ],
      start: t.organiser ? SwipeAction.edit(context, () => renameTournament(context, t), label: context.tr('sw_rename')) : null,
      end: [
        if (s.canDelete(DeleteKind.tournament)) SwipeAction.delete(context, () => deleteTournament(context, t)),
      ],
      child: AppCard(
        onTap: open,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Avatar(initialsOf(t.name), pic: PicRef.tournament(t.id), size: 36),
            const SizedBox(width: Sp.m),
            Expanded(child: Text(t.name, style: T.h2)),
            if (!t.organiser && t.entryFee > 0) StatusBadge('ENTRY DUE', BadgeKind.due),
          ]),
          const SizedBox(height: 4),
          Text(
              '${t.teams.length} ${context.tr('teams').toLowerCase()} · $fmt · ${context.tr('n_overs', {'n': t.overs})}',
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
      ),
    );
  }
}

/// Changes a tournament's name.
Future<void> renameTournament(BuildContext context, Tournament t) async {
  final name = TextEditingController(text: t.name);
  final ok = await showAppSheet<bool>(
    context,
    Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, 24 + MediaQuery.of(context).viewInsets.bottom),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(context.trr('sw_rename'), style: T.h2),
        const SizedBox(height: 12),
        TextField(controller: name, autofocus: true, textCapitalization: TextCapitalization.words),
        const SizedBox(height: 16),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(context.trr('save'))),
      ]),
    ),
  );
  if (ok == true && name.text.trim().isNotEmpty && context.mounted) {
    t.name = name.text.trim();
    await context.read<AppState>().saveTournament(t);
  }
}

/// Asks, then deletes a tournament with its fixtures and the matches not
/// yet played. Played matches stay, as friendlies.
Future<void> deleteTournament(BuildContext context, Tournament t) async {
  final ok = await confirmDelete(context,
      title: context.trr('sw_del_tour_t'), body: context.trr('sw_del_tour_b', {'name': t.name}));
  if (!ok || !context.mounted) return;
  final s = context.read<AppState>();
  for (final m in s.data.matches.where((m) => m.tournamentId == t.id && m.status == MatchStatus.upcoming).toList()) {
    await s.deleteMatch(m);
  }
  await s.commitDelete(DeleteKind.tournament, t.id);
}
