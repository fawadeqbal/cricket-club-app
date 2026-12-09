import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../data/app_state.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';
import '../matches/availability_screen.dart';
import '../matches/scoring_screen.dart';
import '../money/add_entry_screen.dart';
import '../money/dues_screen.dart';
import '../money/fund_goals_screen.dart';
import '../money/statement_screen.dart';
import '../more/notifications_screen.dart';
import '../shell.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final now = DateTime.now();
    final monthStart = DateTime(now.year, now.month, 1);
    final nextMonth = DateTime(now.year, now.month + 1, 1);
    final dues = s.duesFor(monthStart);
    final owed = dues.fold<int>(0, (a, d) => a + d.owed);
    final live = s.data.matches.where((m) => m.status == MatchStatus.live).toList();
    final upcoming = s.data.matches
        .where((m) => m.status == MatchStatus.upcoming && m.startsAt.isAfter(now.subtract(const Duration(hours: 6))))
        .toList()
      ..sort((a, b) => a.startsAt.compareTo(b.startsAt));
    final month = DateFormat.MMMM(s.lang).format(now);

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 8,
        title: Row(children: [
          Avatar(s.club.initials, bg: Colors.white, size: 36),
          const SizedBox(width: 12),
          Expanded(child: Text(s.club.name, overflow: TextOverflow.ellipsis)),
        ]),
        actions: [
          IconButton(
            tooltip: context.tr('notifications'),
            icon: const Icon(Icons.notifications_outlined),
            onPressed: () => Navigator.push(
                context, MaterialPageRoute(builder: (_) => const NotificationsScreen())),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        heroTag: null,
        tooltip: context.tr('add_entry'),
        backgroundColor: C.g700,
        foregroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        onPressed: () => Navigator.push(
            context, MaterialPageRoute(builder: (_) => const AddEntryScreen())),
        child: const Icon(Icons.add),
      ),
      body: Column(children: [
        if (s.offline)
          InfoBanner(context.tr('offline'),
              action: TextButton(onPressed: s.syncNow, child: Text(context.tr('retry')))),
        Expanded(
          child: RefreshIndicator(
            onRefresh: s.syncNow,
            child: ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 96), children: [
              // Cash in hand
              AppCard(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Expanded(child: SectionLabel(context.tr('cash_in_hand'))),
                    InkWell(
                      onTap: () => Navigator.push(context,
                          MaterialPageRoute(builder: (_) => const StatementScreen())),
                      child: Padding(
                        padding: const EdgeInsets.all(4),
                        child: Text('${context.tr('statement')} ›',
                            style: T.inter(13, 600, C.g700)),
                      ),
                    ),
                  ]),
                  const SizedBox(height: 8),
                  Text('PKR ${pkr(s.balance)}', style: T.big),
                  const SizedBox(height: 8),
                  Wrap(spacing: 20, children: [
                    _kv(context.tr('in'), pkr(s.totalIn(monthStart, nextMonth)), C.success),
                    _kv(context.tr('out'), pkr(s.totalOut(monthStart, nextMonth)), C.danger),
                    Text(DateFormat.yMMM(s.lang).format(now), style: T.sub),
                  ]),
                ]),
              ),
              const SizedBox(height: 12),
              if (dues.isNotEmpty)
                AppCard(
                  color: C.dueCardBg,
                  borderColor: C.dueCardLine,
                  onTap: () => Navigator.push(
                      context, MaterialPageRoute(builder: (_) => const DuesScreen())),
                  child: Row(children: [
                    const IconCircle(Icons.payments_outlined, bg: C.dueBg, fg: C.dueFg),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(context.tr('dues_card_title', {'n': dues.length, 'amt': pkr(owed)}),
                            style: T.title),
                        Text(context.tr('dues_card_sub', {'month': month}), style: T.sub),
                      ]),
                    ),
                    const Icon(Icons.chevron_right, color: C.muted),
                  ]),
                ),
              if (dues.isNotEmpty) const SizedBox(height: 12),
              for (final m in live) ...[
                AppCard(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Expanded(child: SectionLabel(context.tr('live_now'))),
                      const StatusBadge.live(),
                    ]),
                    const SizedBox(height: 10),
                    Row(children: [
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text('${m.teamA} ${context.tr('vs')} ${m.teamB}', style: T.title),
                          Text('${m.format} · ${m.ground}', style: T.sub),
                        ]),
                      ),
                      _liveScore(context, m),
                    ]),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      height: 44,
                      child: OutlinedButton(
                        style: OutlinedButton.styleFrom(minimumSize: const Size(64, 44)),
                        onPressed: () => Navigator.push(context,
                            MaterialPageRoute(builder: (_) => ScoringScreen(matchId: m.id))),
                        child: Text(context.tr('open_scorer')),
                      ),
                    ),
                  ]),
                ),
                const SizedBox(height: 12),
              ],
              if (upcoming.isNotEmpty) ...[
                _NextMatchCard(match: upcoming.first),
                const SizedBox(height: 12),
              ],
              for (final g in s.data.goals)
                AppCard(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                  onTap: () => Navigator.push(
                      context, MaterialPageRoute(builder: (_) => const FundGoalsScreen())),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Expanded(child: Text(g.title, style: T.title)),
                      const StatusBadge.pro(),
                    ]),
                    const SizedBox(height: 8),
                    ProgressBar(s.goalRaised(g) / g.target),
                    const SizedBox(height: 8),
                    Text(
                        context.tr('goal_raised', {
                          'a': pkr(s.goalRaised(g)),
                          'b': pkr(g.target),
                          'n': s.goalSupporters(g)
                        }),
                        style: T.sub),
                  ]),
                ),
              if (live.isEmpty && upcoming.isEmpty)
                AppCard(
                  child: EmptyState(
                    icon: Icons.sports_cricket,
                    title: context.tr('no_matches'),
                    subtitle: context.tr('no_matches_sub'),
                    action: FilledButton(
                      onPressed: () => Shell.go(context, 2),
                      child: Text(context.tr('new_match')),
                    ),
                  ),
                ),
            ]),
          ),
        ),
      ]),
    );
  }

  Widget _kv(String k, String v, Color c) => Text.rich(TextSpan(children: [
        TextSpan(text: '$k ', style: T.sub),
        TextSpan(text: v, style: T.inter(13, 700, c)),
      ]));

  Widget _liveScore(BuildContext context, MatchRecord m) {
    if (m.innings.isEmpty) return const SizedBox();
    final n = m.innings.length - 1;
    final i = m.inningsAt(n);
    return Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
      Text('${i.score}/${i.wickets}', style: T.grotesk(22, 700, C.ink)),
      Text(
          MatchRecord.isSuperOver(n)
              ? '${context.tr('super_over')} · ${i.oversText} ov'
              : '${i.oversText} ov · CRR ${i.runRate.toStringAsFixed(2)}',
          style: T.sub),
    ]);
  }
}

class _NextMatchCard extends StatelessWidget {
  final MatchRecord match;
  const _NextMatchCard({required this.match});
  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final yes = match.availability.values.where((v) => v == 'yes').length;
    final active = s.data.members.where((m) => m.active).length;
    final me = s.data.members.isEmpty ? null : s.data.members.first;
    final mine = me == null ? null : match.availability[me.id];
    final d = DateFormat('EEE d MMM', s.lang).format(match.startsAt);
    final t = DateFormat.jm(s.lang).format(match.startsAt);
    return AppCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      onTap: () => Navigator.push(context,
          MaterialPageRoute(builder: (_) => AvailabilityScreen(matchId: match.id))),
      child: Row(children: [
        const IconCircle(Icons.event),
        Expanded(
          child: Padding(
            padding: const EdgeInsetsDirectional.only(start: 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('$d · ${context.tr('vs')} ${match.teamB}', style: T.title),
              Text(
                  '${match.kind == 'practice' ? context.tr('practice') : match.format} · $t · '
                  '$yes ${context.tr('of')} $active ${context.tr('coming')}',
                  style: T.sub),
            ]),
          ),
        ),
        AppChip(
          label: context.tr('im_in'),
          selected: mine == 'yes',
          onTap: me == null
              ? null
              : () {
                  match.availability[me.id] = mine == 'yes' ? 'no' : 'yes';
                  s.saveMatch(match);
                },
        ),
      ]),
    );
  }
}
