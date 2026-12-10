import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../public/share_sheet.dart';
import '../../data/app_state.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../scoring/engine.dart';
import '../../services/export_service.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';
import '../../widgets/pro_gate.dart';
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
            IconButton(
              tooltip: context.tr('share_link'),
              icon: const Icon(Icons.link),
              onPressed: () => showMatchShare(context, m),
            ),
            if (m.status == MatchStatus.live)
              IconButton(
                tooltip: context.tr('open_scorer'),
                icon: const Icon(Icons.sports_cricket),
                onPressed: () => Navigator.pushReplacement(
                    context, MaterialPageRoute(builder: (_) => ScoringScreen(matchId: m.id))),
              ),
            IconButton(
              tooltip: context.tr('share_scorecard'),
              icon: const Icon(Icons.share),
              onPressed: () => shareScorecard(context, m),
            ),
          ],
          bottom: GreenTabs(tabs),
        ),
        body: TabBarView(children: [
          _InningsView(match: m, n: 0),
          _InningsView(match: m, n: 1),
          if (m.superOvers > 0) _SuperOverView(match: m),
          _Commentary(match: m),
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
            trailing: context.read<AppState>().can('exports') ? null : const StatusBadge.pro(),
            onTap: () => Navigator.pop(context, 'pdf'),
          ),
        ]),
      ]),
    ),
  );
  if (!context.mounted) return;
  if (choice == 'wa') {
    await ExportService.whatsapp(text.toString());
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

class _Commentary extends StatelessWidget {
  final MatchRecord match;
  const _Commentary({required this.match});

  @override
  Widget build(BuildContext context) {
    final m = match;
    final rows = <Widget>[];
    for (var n = m.innings.length - 1; n >= 0; n--) {
      final i = m.inningsAt(n);
      final bpo = i.rules.ballsPerOver;
      rows.add(SectionBand('${m.team(m.battingSide(n))} · '
          '${MatchRecord.isSuperOver(n) ? superOverLabel(context, n) : context.tr('innings_n', {'n': n + 1})}'));
      var overRuns = 0;
      final lines = <Widget>[];
      for (final l in i.log) {
        overRuns += l.ball.total;
        final over = l.legalBallsBefore ~/ bpo;
        final ball = l.legalBallsBefore % bpo + (l.ball.legal ? 1 : 0);
        lines.add(ListRow(
          leading: SizedBox(width: 40, child: Text('$over.$ball', style: T.grotesk(14, 600, C.muted))),
          title: '${m.playerName(l.bowler)} to ${m.playerName(l.striker)}',
          subtitle: describeBall(l.ball),
          trailing: BallChip(l.ball.label),
        ));
        if (l.endOfOver) {
          lines.add(Container(
            color: C.g50,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Text(
                context.tr('over_summary', {'n': over + 1, 'r': overRuns, 'score': '${l.score}/${l.wickets}'}),
                style: T.inter(13, 600, C.g700)),
          ));
          overRuns = 0;
        }
      }
      rows.add(Container(color: Colors.white, child: Column(children: lines.reversed.toList())));
    }
    if (rows.isEmpty) {
      return EmptyState(icon: Icons.chat_bubble_outline, title: context.tr('yet_to_start'), subtitle: '');
    }
    return ListView(children: rows);
  }
}
