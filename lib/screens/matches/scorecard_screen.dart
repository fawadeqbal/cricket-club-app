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
import 'scoring_screen.dart';

/// Team tabs with batting, bowling, fall of wickets and partnerships,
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
              onPressed: () => _share(context, m),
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

  Future<void> _share(BuildContext context, MatchRecord m) async {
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
    return ListView(children: [
      Container(
        color: Colors.white,
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${m.format} · ${m.ground} · ${DateFormat.yMMMd().format(m.startsAt)}', style: T.sub),
          if (m.tossWinner != null)
            Text('${m.team(m.tossWinner!)} ${context.tr('won_toss')} ${context.tr(m.tossDecision ?? 'bat').toLowerCase()}',
                style: T.sub),
          if (m.result.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(m.result, style: T.inter(15, 700, C.g700)),
          ],
        ]),
      ),
      ...inningsTables(context, m, n),
      const SizedBox(height: 24),
    ]);
  }
}

/// "Super Over" or "Super Over 2" for innings [n].
String superOverLabel(BuildContext context, int n) {
  final k = MatchRecord.superOverOf(n);
  return k <= 1 ? context.tr('super_over') : context.tr('super_over_n', {'n': k});
}

/// Batting, extras and total, bowling, fall of wickets and partnerships of
/// innings [n].
List<Widget> inningsTables(BuildContext context, MatchRecord m, int n) {
  final i = m.inningsAt(n);
  final bpo = i.rules.ballsPerOver;
  final side = m.battingSide(n);
  // A Super Over has three batsmen at most: no "did not bat" list.
  final dnb = MatchRecord.isSuperOver(n)
      ? const <String>[]
      : m.squad(side).where((p) => !i.batters.containsKey(p.id)).map((p) => p.name).toList();
  String ov(int balls) => '${balls ~/ bpo}${balls % bpo == 0 ? '' : '.${balls % bpo}'}';
  return [
      DsTable(
        header: const ['Batsman', 'R', 'B', '4s', '6s', 'SR'],
        flex: const [5, 1, 1, 1, 1, 2],
        rows: [
          for (final id in i.battingOrder)
            () {
              final c = i.batters[id]!;
              final live = id == i.striker || id == i.nonStriker;
              return [
                '${m.playerName(id)}${live ? (id == i.striker ? ' *' : '') : ''}',
                '${c.runs}',
                '${c.balls}',
                '${c.fours}',
                '${c.sixes}',
                c.strikeRate.toStringAsFixed(2),
              ];
            }()
        ],
        subtitles: [
          for (final id in i.battingOrder) dismissalText(i.batters[id]!, m.playerName),
        ],
      ),
      Container(
        color: Colors.white,
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${context.tr('extras')} ${i.extras.total} (${i.extras})', style: T.inter(13, 400, C.ink)),
          const SizedBox(height: 4),
          Text('${context.tr('total')} ${i.score}/${i.wickets} (${i.oversText} ov, RR ${i.runRate.toStringAsFixed(2)})',
              style: T.inter(14, 700, C.ink)),
          if (dnb.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text('${context.tr('did_not_bat')}: ${dnb.join(', ')}', style: T.sub),
          ],
        ]),
      ),
      const SizedBox(height: 8),
      DsTable(
        header: const ['Bowler', 'O', 'M', 'R', 'W', 'NB', 'WD', 'Econ'],
        flex: const [4, 1, 1, 1, 1, 1, 1, 2],
        rows: [
          for (final id in i.bowlingOrder)
            () {
              final b = i.bowlers[id]!;
              return [
                m.playerName(id),
                b.overs(bpo),
                '${b.maidens}',
                '${b.runs}',
                '${b.wickets}',
                '${b.noBalls}',
                '${b.wides}',
                b.economy(bpo).toStringAsFixed(2),
              ];
            }()
        ],
      ),
      if (i.fow.isNotEmpty) ...[
        SectionBand(context.tr('fall_wickets')),
        Container(
          color: Colors.white,
          padding: const EdgeInsets.all(12),
          child: Wrap(spacing: 16, runSpacing: 6, children: [
            for (final f in i.fow)
              Text.rich(TextSpan(children: [
                TextSpan(text: '${f.wicket}-${f.score} ', style: T.inter(13, 700, C.ink)),
                TextSpan(text: '${m.playerName(f.player)} ${ov(f.legalBalls)} ov', style: T.sub),
              ])),
          ]),
        ),
      ],
      if (i.partnerships.isNotEmpty) ...[
        SectionBand(context.tr('partnerships')),
        DsTable(
          header: const ['Partnership', 'Runs', 'Balls'],
          flex: const [5, 1, 1],
          rows: [
            for (final p in i.partnerships)
              ['${m.playerName(p.a)}${p.b.isEmpty ? '' : ' & ${m.playerName(p.b)}'}', '${p.runs}', '${p.balls}']
          ],
        ),
      ],
  ];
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
        SectionBand('${superOverLabel(context, n)} · ${m.team(m.battingSide(n))} '
            '${m.inningsAt(n).score}/${m.inningsAt(n).wickets}'),
        ...inningsTables(context, m, n),
        const SizedBox(height: 8),
      ],
      if (m.result.isNotEmpty)
        Padding(
          padding: const EdgeInsets.all(16),
          child: Text(m.result, style: T.inter(15, 700, C.g700)),
        ),
      const SizedBox(height: 24),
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
