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
import '../../tournament/stages.dart';
import 'match_change_sheet.dart';
import 'new_match_screen.dart';
import 'schedule_match_screen.dart';
import 'scoring_screen.dart';

class MatchesScreen extends StatefulWidget {
  const MatchesScreen({super.key});

  static Future<void> startNew(BuildContext context) async {
    final s = context.read<AppState>();
    // Free: 4 scored matches a month.
    if (!s.isPro && s.scoredThisMonth() >= 4 && !await requirePro(context)) return;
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
              subtitle: context.trr('start_now_match_sub'),
              onTap: () => Navigator.pop(context, 'now'),
            ),
            ListRow(
              leading: const IconCircle(Icons.event_outlined),
              title: context.trr('schedule_match'),
              subtitle: context.trr('schedule_match_sub'),
              onTap: () => Navigator.pop(context, 'schedule'),
            ),
            ListRow(
              leading: const IconCircle(Icons.edit_note),
              title: context.trr('add_played_result'),
              subtitle: context.trr('add_played_result_sub'),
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
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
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
            upcoming.isEmpty ? context.tr('upcoming') : '${context.tr('upcoming')} · ${upcoming.length}',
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
        body: TabBarView(children: [list(live), _upcoming(context, s, upcoming), list(done)]),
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
      if (d.isBefore(weekEnd)) return context.tr('this_week');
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
    return ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 96), children: [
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

/// A scheduled match: date on the left, teams, time, ground and rules, its
/// tournament and stage, what it still needs, Start, and a menu for
/// everything else.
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
    TextStyle team(bool empty) => empty ? T.inter(16, 600, C.muted) : T.inter(16, 700, C.ink);
    final tags = <Widget>[
      if (t != null) _Tag('${t.name}${f == null ? '' : ' · ${fixtureTitle(t, f)}'}', C.dueBg, C.dueFg, icon: Icons.emoji_events_outlined),
      if (m.kind == 'practice') _Tag(context.tr('practice'), const Color(0xFFE3ECFB), C.four),
      if (m.teamA.isEmpty || m.teamB.isEmpty)
        _Tag(context.tr(m.teamA.isEmpty && m.teamB.isEmpty ? 'pick_teams' : 'pick_team_x', {'x': m.teamA.isEmpty ? 'A' : 'B'}),
            C.dueBg, C.dueFg),
      if (noDate) _Tag(context.tr('needs_a_date'), C.dueBg, C.dueFg),
      if (!noDate && m.startsAt.isBefore(DateTime.now().subtract(const Duration(hours: 6))))
        _Tag(context.tr('overdue_tag'), C.overBg, C.overFg),
    ];
    return AppCard(
      padding: const EdgeInsets.fromLTRB(12, 12, 4, 12),
      onTap: () => openMatchActions(context, m),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(
          width: 54,
          child: Column(children: [
            if (noDate) ...[
              Text('—', style: T.grotesk(18, 700, C.muted)),
              Text(context.tr('no_date_short'), style: T.inter(12, 500, C.muted), textAlign: TextAlign.center),
            ] else ...[
              Text(DateFormat.E(s.lang).format(m.startsAt), style: T.inter(13, 600, C.muted)),
              Text(DateFormat.d(s.lang).format(m.startsAt), style: T.grotesk(20, 700, C.ink)),
              Text(DateFormat.MMM(s.lang).format(m.startsAt), style: T.inter(12, 500, C.muted)),
            ],
          ]),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text.rich(
              TextSpan(children: [
                TextSpan(text: m.teamA.isEmpty ? context.tr('not_decided') : m.teamA, style: team(m.teamA.isEmpty)),
                TextSpan(text: '  ${context.tr('vs')}  ', style: T.inter(13, 500, C.muted)),
                TextSpan(text: m.teamB.isEmpty ? context.tr('not_decided') : m.teamB, style: team(m.teamB.isEmpty)),
              ]),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 2),
            Text(
              [
                noDate ? context.tr('time_not_set') : DateFormat.jm(s.lang).format(m.startsAt),
                m.ground.isEmpty ? context.tr('ground_not_set') : m.ground,
                '${m.overs} ${context.tr('ov')}',
                context.tr(m.ballType == 'hard' ? 'hard' : 'tape'),
              ].join(' · '),
              style: T.sub,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            if (tags.isNotEmpty) ...[
              const SizedBox(height: 6),
              Wrap(spacing: 6, runSpacing: 4, children: tags),
            ],
            const SizedBox(height: 8),
            Row(children: [
              Expanded(child: Text(context.tr('n_coming', {'n': coming}), style: T.sub)),
              if (m.kind == 'match')
                FilledButton(
                  style: FilledButton.styleFrom(minimumSize: const Size(80, 38), padding: const EdgeInsets.symmetric(horizontal: 14)),
                  onPressed: known
                      ? () => Navigator.push(context, MaterialPageRoute(builder: (_) => NewMatchScreen(existing: m)))
                      : null,
                  child: Text(context.tr('start')),
                ),
            ]),
          ]),
        ),
        IconButton(
          tooltip: context.tr('more_options'),
          icon: const Icon(Icons.more_vert),
          onPressed: () => openMatchActions(context, m),
        ),
      ]),
    );
  }
}

class _Tag extends StatelessWidget {
  final String text;
  final Color bg, fg;
  final IconData? icon;
  const _Tag(this.text, this.bg, this.fg, {this.icon});
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(8)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (icon != null) ...[Icon(icon, size: 14, color: fg), const SizedBox(width: 4)],
          Flexible(child: Text(text, style: T.inter(12, 600, fg), overflow: TextOverflow.ellipsis)),
        ]),
      );
}

class MatchCard extends StatelessWidget {
  final MatchRecord match;
  const MatchCard({super.key, required this.match});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final m = match;
    String scoreFor(String side) {
      if (m.isManual) return m.manualScore!['winner'] == 'nr' ? '' : m.manualLine(side);
      for (var n = 0; n < m.innings.length; n++) {
        if (m.battingSide(n) == side) {
          final i = m.inningsAt(n);
          return '${i.score}/${i.wickets} (${i.oversText})';
        }
      }
      return m.status == MatchStatus.upcoming ? '' : context.tr('yet_to_bat');
    }

    final when = matchNoDate(m) ? context.tr('date_not_set') : DateFormat('EEE d MMM · h:mm a', s.lang).format(m.startsAt);
    final tag = m.kind == 'practice' ? context.tr('practice') : m.format;
    return AppCard(
      onTap: () {
        final page = switch (m.status) {
          MatchStatus.live => ScoringScreen(matchId: m.id),
          MatchStatus.completed => MatchResultScreen(matchId: m.id),
          MatchStatus.upcoming => null,
        };
        if (page == null) {
          openMatchActions(context, m);
          return;
        }
        Navigator.push(context, MaterialPageRoute(builder: (_) => page));
      },
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
              child: Text([tag, if (m.ground.isNotEmpty) m.ground, when].join(' · '),
                  style: T.sub, maxLines: 1, overflow: TextOverflow.ellipsis)),
          if (m.isManual) Padding(
            padding: const EdgeInsets.only(left: 6),
            child: StatusBadge(context.tr('result_only_tag'), BadgeKind.voided),
          ),
          if (m.status == MatchStatus.live) const StatusBadge.live(),
        ]),
        const SizedBox(height: 8),
        for (final side in ['A', 'B'])
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(children: [
              Expanded(child: Text(m.team(side).isEmpty ? context.tr('not_decided') : m.team(side), style: T.title)),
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
