import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../public/share_sheet.dart';
import '../../data/app_state.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../services/app_links.dart';
import '../../services/export_service.dart';
import '../../services/live_follow.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';
import '../../widgets/pro_gate.dart';
import 'commentary_view.dart';
import 'follow_match.dart';
import 'innings_summary.dart';
import 'scoring_screen.dart';

/// Team tabs, each innings drawn by [InningsSummary] (hero, highlights,
/// batting, bowling, fall of wickets and partnerships),
/// plus ball-by-ball commentary.
class ScorecardScreen extends StatelessWidget {
  final String matchId;
  final int initialTab;
  const ScorecardScreen({super.key, required this.matchId, this.initialTab = 0});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final m = s.data.matches.firstWhere((x) => x.id == matchId);
    final tabs = [
      for (var n = 0; n < 2; n++)
        () {
          final side = m.battingSide(n);
          if (n < m.innings.length) {
            final i = m.inningsAt(n);
            return '${m.team(side)} ${i.score}/${i.wickets}';
          }
          return m.team(side);
        }(),
      if (m.superOvers > 0) context.tr('super_over'),
      context.tr('commentary'),
    ];
    return DefaultTabController(
      length: tabs.length,
      initialIndex: initialTab,
      child: Scaffold(
        appBar: AppBar(
          title: Text(context.tr('scorecard')),
          actions: [
            ListenableBuilder(
              listenable: LiveFollow.instance,
              builder: (context, _) {
                final code = shortCode(m.id);
                final live = m.status == MatchStatus.live;
                final follow = m.isPublic && m.status != MatchStatus.completed && s.connected;
                return AppMenuButton<String>(
                  onSelected: (v) => switch (v) {
                    'scorer' => Navigator.pushReplacement(
                        context, MaterialPageRoute(builder: (_) => ScoringScreen(matchId: m.id))),
                    'follow' => toggleFollow(context, code, card: m.publicCard, live: live),
                    'link' => showMatchShare(context, m),
                    'share' => shareScorecard(context, m),
                    _ => null,
                  },
                  items: [
                    if (live)
                      AppMenuItem(value: 'scorer', icon: Icons.sports_cricket, label: context.tr('open_scorer')),
                    if (follow) followMenuItem(context, code),
                    AppMenuItem(
                        value: 'share',
                        icon: Icons.share,
                        label: context.tr('share_scorecard'),
                        dividerAbove: live || follow),
                    AppMenuItem(value: 'link', icon: Icons.public, label: context.tr('web_score_link'), sub: context.tr('web_score_sub')),
                  ],
                );
              },
            ),
          ],
          bottom: GreenTabs(tabs),
        ),
        body: TabBarView(children: [
          _InningsView(match: m, n: 0),
          _InningsView(match: m, n: 1),
          if (m.superOvers > 0) _SuperOverView(match: m),
          CommentaryView(
            match: m,
            inningsLabel: (c, n) =>
                MatchRecord.isSuperOver(n) ? superOverLabel(c, n) : c.tr('innings_n', {'n': n + 1}),
          ),
        ]),
      ),
    );
  }
}

class _InningsView extends StatelessWidget {
  final MatchRecord match;
  final int n;
  const _InningsView({required this.match, required this.n});

  @override
  Widget build(BuildContext context) {
    final m = match;
    if (n >= m.innings.length) {
      return EmptyState(icon: Icons.hourglass_empty, title: context.tr('yet_to_start'), subtitle: '');
    }
    return InningsSummary(match: m, innings: n, meta: matchMeta(context, m));
  }
}

/// "Custom · Ghazan Star Stadium · Dec 9, 2026" and the toss.
List<String> matchMeta(BuildContext context, MatchRecord m) => [
      '${m.format} · ${m.ground} · ${DateFormat.yMMMd().format(m.startsAt)}',
      if (m.tossWinner != null)
        '${m.team(m.tossWinner!)} ${context.tr('won_toss')} ${context.tr(m.tossDecision ?? 'bat').toLowerCase()}',
    ];

/// Share sheet for the whole match: a WhatsApp summary, or the full PDF
/// scorecard (Pro).
Future<void> shareScorecard(BuildContext context, MatchRecord m) async {
  final text = StringBuffer('*${m.teamA} v ${m.teamB}* · ${m.format}\n');
  for (var n = 0; n < m.innings.length; n++) {
    final i = m.inningsAt(n);
    final so = MatchRecord.isSuperOver(n) ? '${superOverLabel(context, n)}: ' : '';
    text.writeln('$so${m.team(m.battingSide(n))} ${i.score}/${i.wickets} (${i.oversText} ov)');
  }
  if (m.result.isNotEmpty) text.writeln(m.result);
  final choice = await showAppSheet<String>(
    context,
    Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(context.tr('share_scorecard'), style: T.h2),
        const SizedBox(height: 12),
        ListGroup(children: [
          ListRow(
            leading: const IconCircle(Icons.chat),
            title: context.tr('send_whatsapp'),
            onTap: () => Navigator.pop(context, 'wa'),
          ),
          ListRow(
            leading: const IconCircle(Icons.picture_as_pdf_outlined),
            title: context.tr('pdf_doc'),
            trailing: context.read<AppState>().can('exports') ? null : const ProTag(feature: 'exports'),
            onTap: () => Navigator.pop(context, 'pdf'),
          ),
        ]),
      ]),
    ),
  );
  if (!context.mounted) return;
  if (choice == 'wa') {
    await ExportService.whatsapp(withAppLink(context.read<AppState>().lang, text.toString(), 'scorecard'));
  } else if (choice == 'pdf' && await requirePro(context, 'exports')) {
    final f = await ExportService.save(
        await ExportService.scorecardPdf(m), 'scorecard_${m.teamA}_v_${m.teamB}.pdf'.replaceAll(' ', '_'));
    await ExportService.shareFile(f, mime: 'application/pdf');
  }
}

/// "Super Over" or "Super Over 2" for innings [n].
String superOverLabel(BuildContext context, int n) {
  final k = MatchRecord.superOverOf(n);
  return k <= 1 ? context.tr('super_over') : context.tr('super_over_n', {'n': k});
}

/// Every Super Over, each side's innings one under the other.
class _SuperOverView extends StatelessWidget {
  final MatchRecord match;
  const _SuperOverView({required this.match});

  @override
  Widget build(BuildContext context) {
    final m = match;
    return ListView(children: [
      for (var n = 2; n < m.innings.length; n++) ...[
        InningsSummary(match: m, innings: n, scrollable: false),
        const SizedBox(height: 16),
      ],
      const SizedBox(height: 8),
    ]);
  }
}

