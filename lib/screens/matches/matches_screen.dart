import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../data/app_state.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';
import '../../widgets/pro_gate.dart';
import '../players/player_screens.dart';
import '../teams/teams_screens.dart';
import 'awards_screens.dart';
import 'availability_screen.dart';
import 'new_match_screen.dart';
import 'scoring_screen.dart';

class MatchesScreen extends StatelessWidget {
  const MatchesScreen({super.key});

  static Future<void> startNew(BuildContext context) async {
    final s = context.read<AppState>();
    // Free: a few scored matches a month (the plan's limit).
    final lim = s.plan.maxMatchesMonth;
    if (lim != null && s.scoredThisMonth() >= lim && !await requirePro(context)) return;
    if (context.mounted) {
      Navigator.push(context, MaterialPageRoute(builder: (_) => const NewMatchScreen()));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final all = List.of(s.data.matches)..sort((a, b) => b.startsAt.compareTo(a.startsAt));
    final live = all.where((m) => m.status == MatchStatus.live).toList();
    final upcoming = all.where((m) => m.status == MatchStatus.upcoming).toList().reversed.toList();
    final done = all.where((m) => m.status == MatchStatus.completed).toList();

    Widget list(List<MatchRecord> ms) => ms.isEmpty
        ? ListView(children: [
            EmptyState(
              icon: Icons.sports_cricket,
              title: context.tr('no_matches'),
              subtitle: context.tr('no_matches_sub'),
              action: FilledButton(onPressed: () => startNew(context), child: Text(context.tr('new_match'))),
            )
          ])
        : ListView.separated(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
            itemCount: ms.length,
            separatorBuilder: (_, _) => const SizedBox(height: 12),
            itemBuilder: (_, i) => MatchCard(match: ms[i]),
          );

    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: Text(context.tr('matches')),
          actions: [
            IconButton(
              tooltip: context.tr('teams_players'),
              icon: const Icon(Icons.shield_outlined),
              onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const TeamsScreen())),
            ),
            IconButton(
              tooltip: context.tr('stats_leaderboards'),
              icon: const Icon(Icons.leaderboard_outlined),
              onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const LeaderboardsScreen())),
            ),
          ],
          bottom: GreenTabs([context.tr('live'), context.tr('upcoming'), context.tr('completed')]),
        ),
        floatingActionButton: FloatingActionButton(
        heroTag: null,
          tooltip: context.tr('new_match'),
          backgroundColor: C.g700,
          foregroundColor: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          onPressed: () => startNew(context),
          child: const Icon(Icons.add),
        ),
        body: TabBarView(children: [list(live), list(upcoming), list(done)]),
      ),
    );
  }
}

class MatchCard extends StatelessWidget {
  final MatchRecord match;
  const MatchCard({super.key, required this.match});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final m = match;
    String scoreFor(String side) {
      for (var n = 0; n < m.innings.length; n++) {
        if (m.battingSide(n) == side) {
          final i = m.inningsAt(n);
          return '${i.score}/${i.wickets} (${i.oversText})';
        }
      }
      return m.status == MatchStatus.upcoming ? '' : context.tr('yet_to_bat');
    }

    final when = DateFormat('EEE d MMM · h:mm a', s.lang).format(m.startsAt);
    final tag = m.kind == 'practice' ? context.tr('practice') : m.format;
    return AppCard(
      onTap: () {
        final page = switch (m.status) {
          MatchStatus.live => ScoringScreen(matchId: m.id),
          MatchStatus.completed => MatchResultScreen(matchId: m.id),
          MatchStatus.upcoming => AvailabilityScreen(matchId: m.id),
        };
        Navigator.push(context, MaterialPageRoute(builder: (_) => page));
      },
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text('$tag · ${m.ground} · $when', style: T.sub, maxLines: 1, overflow: TextOverflow.ellipsis)),
          if (m.status == MatchStatus.live) const StatusBadge.live(),
        ]),
        const SizedBox(height: 8),
        for (final side in ['A', 'B'])
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(children: [
              Expanded(child: Text(m.team(side), style: T.title)),
              Text(scoreFor(side), style: T.grotesk(15, 700, C.ink)),
            ]),
          ),
        if (m.result.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(m.result, style: T.inter(13, 600, C.g700)),
        ] else if (m.status == MatchStatus.live && m.innings.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(_liveLine(context, m), style: T.sub),
        ] else if (m.status == MatchStatus.upcoming) ...[
          const SizedBox(height: 8),
          Row(children: [
            Expanded(
              child: Text(
                  '${m.availability.values.where((v) => v == 'yes').length} ${context.tr('coming')}',
                  style: T.sub),
            ),
            if (m.kind == 'match')
              FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size(80, 40)),
                onPressed: () => Navigator.push(
                    context, MaterialPageRoute(builder: (_) => NewMatchScreen(existing: m))),
                child: Text(context.tr('start')),
              ),
          ]),
        ],
      ]),
    );
  }

  String _liveLine(BuildContext context, MatchRecord m) {
    final n = m.innings.length - 1;
    final i = m.inningsAt(n);
    final so = MatchRecord.isSuperOver(n) ? '${context.tr('super_over')} · ' : '';
    if (n.isOdd && i.runsNeeded != null && i.ballsLeft != null) {
      return '$so${m.team(m.battingSide(n))} ${context.tr('need', {'r': i.runsNeeded!, 'b': i.ballsLeft!})}';
    }
    if (so.isNotEmpty) return '$so${m.team(m.battingSide(n))} ${i.score}/${i.wickets} (${i.oversText})';
    final parts = <String>[];
    for (final id in [i.striker, i.nonStriker]) {
      if (id == null) continue;
      final c = i.batters[id]!;
      parts.add('${m.playerName(id)} ${c.runs}*');
    }
    return parts.join(', ');
  }
}
