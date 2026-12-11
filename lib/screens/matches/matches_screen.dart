import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../data/app_state.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';
import '../../widgets/match_card.dart';
import '../../widgets/pro_gate.dart';
import '../players/player_screens.dart';
import '../teams/teams_screens.dart';
import 'awards_screens.dart';
import '../../tournament/stages.dart';
import 'match_change_sheet.dart';
import 'new_match_screen.dart';
import 'schedule_match_screen.dart';
import 'scoring_screen.dart';

class MatchesScreen extends StatefulWidget {
  const MatchesScreen({super.key});

  static Future<void> startNew(BuildContext context) async {
    final s = context.read<AppState>();
    // Free: a few scored matches a month (the plan's limit).
    final lim = s.plan.maxMatchesMonth;
    if (lim != null && s.scoredThisMonth() >= lim && !await requirePro(context, null, 'matches')) return;
    if (context.mounted) {
      Navigator.push(context, MaterialPageRoute(builder: (_) => const NewMatchScreen()));
    }
  }

  /// "New match": start one now, schedule one, or type in a result.
  static Future<void> add(BuildContext context) async {
    final choice = await showAppSheet<String>(
      context,
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(context.trr('new_match'), style: T.h2),
          const SizedBox(height: 12),
          ListGroup(children: [
            ListRow(
              leading: const IconCircle(Icons.play_arrow_rounded),
              title: context.trr('start_now_match'),
              onTap: () => Navigator.pop(context, 'now'),
            ),
            ListRow(
              leading: const IconCircle(Icons.event_outlined),
              title: context.trr('schedule_match'),
              onTap: () => Navigator.pop(context, 'schedule'),
            ),
            ListRow(
              leading: const IconCircle(Icons.edit_note),
              title: context.trr('add_played_result'),
              onTap: () => Navigator.pop(context, 'result'),
            ),
          ]),
        ]),
      ),
    );
    if (!context.mounted) return;
    switch (choice) {
      case 'now':
        await startNew(context);
      case 'schedule':
        Navigator.push(context, MaterialPageRoute(builder: (_) => const ScheduleMatchScreen()));
      case 'result':
        Navigator.push(context, MaterialPageRoute(builder: (_) => const ScheduleMatchScreen(resultOnly: true)));
    }
  }

  @override
  State<MatchesScreen> createState() => _MatchesScreenState();
}

class _MatchesScreenState extends State<MatchesScreen> {
  /// Upcoming filter: all, standalone, tournament or needs teams.
  String filter = 'all';

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final all = List.of(s.data.matches)..sort((a, b) => b.startsAt.compareTo(a.startsAt));
    final live = all.where((m) => m.status == MatchStatus.live).toList();
    final upcoming = all.where((m) => m.status == MatchStatus.upcoming).toList().reversed.toList();
    final done = all.where((m) => m.status == MatchStatus.completed).toList();

    Widget empty() => ListView(children: [
          EmptyState(
            icon: Icons.sports_cricket,
            title: context.tr('no_matches'),
            subtitle: context.tr('no_matches_sub'),
            action: FilledButton(onPressed: () => MatchesScreen.add(context), child: Text(context.tr('new_match'))),
          )
        ]);

    Widget list(List<MatchRecord> ms) => ms.isEmpty
        ? empty()
        : ListView.separated(
            padding: Insets.fabList,
            itemCount: ms.length,
            separatorBuilder: (_, _) => const SizedBox(height: 12),
            itemBuilder: (_, i) => MatchCard(match: ms[i]),
          );

    return DefaultTabController(
      length: 3,
      initialIndex: live.isEmpty && upcoming.isNotEmpty ? 1 : 0,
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
          bottom: GreenTabs([
            context.tr('live'),
            context.tr('upcoming'),
            context.tr('completed'),
          ]),
        ),
        floatingActionButton: FloatingActionButton(
          heroTag: null,
          tooltip: context.tr('new_match'),
          backgroundColor: C.g700,
          foregroundColor: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          onPressed: () => MatchesScreen.add(context),
          child: const Icon(Icons.add),
        ),
        body: Column(children: [
          LimitMeter(
            used: s.scoredThisMonth(),
            limit: s.plan.maxMatchesMonth,
            label: 'lim_matches',
            resets: context.tr('lim_resets', {
              'd': DateFormat('d MMM').format(DateTime(DateTime.now().year, DateTime.now().month + 1, 1)),
            }),
            margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          ),
          Expanded(child: TabBarView(children: [list(live), _upcoming(context, s, upcoming), list(done)])),
        ]),
      ),
    );
  }

  /// Scheduled matches by week (no date last), with filters.
  Widget _upcoming(BuildContext context, AppState s, List<MatchRecord> all) {
    if (all.isEmpty) {
      return ListView(children: [
        EmptyState(
          icon: Icons.event_outlined,
          title: context.tr('no_upcoming'),
          subtitle: context.tr('no_upcoming_sub'),
          action: FilledButton(
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ScheduleMatchScreen())),
            child: Text(context.tr('schedule_match')),
          ),
        ),
      ]);
    }
    bool needsTeams(MatchRecord m) => m.teamA.isEmpty || m.teamB.isEmpty;
    final ms = all.where((m) => switch (filter) {
          'standalone' => m.tournamentId == null,
          'tournament' => m.tournamentId != null,
          'teams' => needsTeams(m),
          _ => true,
        });
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final weekEnd = today.add(Duration(days: 8 - today.weekday)); // next Monday
    String section(MatchRecord m) {
      if (matchNoDate(m)) return context.tr('date_not_set');
      final d = DateTime(m.startsAt.year, m.startsAt.month, m.startsAt.day);
      if (d.isBefore(today)) return context.tr('overdue');
      if (d == today) return context.tr('today');
      if (d.isBefore(weekEnd)) return context.tr('section_this_week');
      if (d.isBefore(weekEnd.add(const Duration(days: 7)))) return context.tr('next_week');
      return context.tr('later');
    }

    final sorted = ms.toList()
      ..sort((a, b) {
        if (matchNoDate(a) != matchNoDate(b)) return matchNoDate(a) ? 1 : -1;
        return a.startsAt.compareTo(b.startsAt);
      });
    final groups = <String, List<MatchRecord>>{};
    for (final m in sorted) {
      groups.putIfAbsent(section(m), () => []).add(m);
    }
    return ListView(padding: Insets.fabListTight, children: [
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: [
          for (final (k, label) in [
            ('all', context.tr('all')),
            ('standalone', context.tr('standalone')),
            ('tournament', context.tr('tournament')),
            ('teams', '${context.tr('needs_teams')} (${all.where(needsTeams).length})'),
          ])
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 8),
              child: AppChip(label: label, selected: filter == k, onTap: () => setState(() => filter = k)),
            ),
        ]),
      ),
      if (groups.isEmpty)
        Padding(
          padding: const EdgeInsets.all(24),
          child: Text(context.tr('no_matches_here'), style: T.sub, textAlign: TextAlign.center),
        ),
      for (final g in groups.entries) ...[
        const SizedBox(height: 14),
        SectionLabel(g.key),
        const SizedBox(height: 8),
        for (final m in g.value) ...[
          UpcomingMatchCard(match: m),
          const SizedBox(height: 10),
        ],
      ],
      const SizedBox(height: 4),
      OutlinedButton.icon(
        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
        onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ScheduleMatchScreen())),
        icon: const Icon(Icons.add),
        label: Text(context.tr('schedule_match')),
      ),
    ]);
  }
}

/// A scheduled match on the standard card: what it still needs as tags,
/// who is coming, Start, and a menu for everything else.
class UpcomingMatchCard extends StatelessWidget {
  final MatchRecord match;
  const UpcomingMatchCard({super.key, required this.match});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final m = match;
    final noDate = matchNoDate(m);
    final t = s.tournament(m.tournamentId);
    final f = t?.fixtures.where((x) => x.id == m.fixtureId).firstOrNull;
    final coming = m.availability.values.where((v) => v == 'yes').length;
    final known = m.teamA.isNotEmpty && m.teamB.isNotEmpty;
    final kind = m.kind == 'practice' ? context.tr('practice') : m.format;
    final data = MatchCardData.ofMatch(context, s, m,
        topLine: [kind, if (t != null) t.name, if (t != null && f != null) fixtureTitle(t, f)].join(' · '));
    final tags = <MatchTag>[
      if (m.teamA.isEmpty || m.teamB.isEmpty)
        MatchTag(context.tr(m.teamA.isEmpty && m.teamB.isEmpty ? 'pick_teams' : 'pick_team_x', {'x': m.teamA.isEmpty ? 'A' : 'B'}),
            C.dueBg, C.dueFg),
      if (noDate) MatchTag(context.tr('needs_a_date'), C.dueBg, C.dueFg),
      if (!noDate && m.startsAt.isBefore(DateTime.now().subtract(const Duration(hours: 6))))
        MatchTag(context.tr('overdue_tag'), C.overBg, C.overFg),
      MatchTag('${m.overs} ${context.tr('ov')}', C.voidBg, C.muted),
    ];
    return matchSwipe(
      context,
      m,
      child: StandardMatchCard(
        data: data.copyWith(tags: [...data.tags, ...tags]),
        onTap: () => openMatchActions(context, m),
        action: Row(children: [
          Expanded(child: Text(context.tr('n_coming', {'n': coming}), style: T.sub)),
          IconButton(
            tooltip: context.tr('more_options'),
            icon: const Icon(Icons.more_vert, color: C.muted),
            onPressed: () => openMatchActions(context, m),
          ),
          if (m.kind == 'match')
            FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(80, 38), padding: const EdgeInsets.symmetric(horizontal: 14)),
              onPressed: known
                  ? () => Navigator.push(context, MaterialPageRoute(builder: (_) => NewMatchScreen(existing: m)))
                  : null,
              child: Text(context.tr('start')),
            ),
        ]),
      ),
    );
  }
}

/// A live or finished match on the standard card. Tap: the scorer while
/// live, the result once done.
class MatchCard extends StatelessWidget {
  final MatchRecord match;
  const MatchCard({super.key, required this.match});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final m = match;
    if (m.status == MatchStatus.upcoming) return UpcomingMatchCard(match: m);
    return matchSwipe(
      context,
      m,
      child: StandardMatchCard(
        data: MatchCardData.ofMatch(context, s, m),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => m.status == MatchStatus.live ? ScoringScreen(matchId: m.id) : MatchResultScreen(matchId: m.id),
          ),
        ),
      ),
    );
  }
}
