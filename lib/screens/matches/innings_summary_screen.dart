import 'package:flutter/material.dart';

import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../theme/tokens.dart';
import 'scorecard_screen.dart';

/// The full scorecard of an innings that just ended, shown by the scorer at
/// the innings break (and at the end of a Super Over's first innings, or of
/// the match). Pops true to go on, false to undo the last ball.
class InningsSummaryScreen extends StatelessWidget {
  final MatchRecord match;
  final int innings;

  /// Over the score: "Innings break", "Super Over", "Match over".
  final String title;

  /// Under the score: the target, or the result.
  final String? headline;
  final String? subline;

  /// The main button: "Start 2nd innings", "Finish match".
  final String go;

  const InningsSummaryScreen({
    super.key,
    required this.match,
    required this.innings,
    required this.title,
    required this.go,
    this.headline,
    this.subline,
  });

  @override
  Widget build(BuildContext context) {
    final m = match, n = innings;
    final i = m.inningsAt(n);
    final bpo = i.rules.ballsPerOver;
    final team = m.team(m.battingSide(n));

    // Highlights: top score, best bowling, boundaries, extras.
    String? top, best;
    if (i.batters.isNotEmpty) {
      final c = i.batters.values.reduce((a, b) => b.runs > a.runs || (b.runs == a.runs && b.balls < a.balls) ? b : a);
      final out = c.isOut ? '' : '*';
      top = '${m.playerName(c.id)} ${c.runs}$out (${c.balls})';
    }
    if (i.bowlers.isNotEmpty) {
      final b = i.bowlers.values
          .reduce((a, b) => b.wickets > a.wickets || (b.wickets == a.wickets && b.runs < a.runs) ? b : a);
      best = '${m.playerName(b.id)} ${b.wickets}-${b.runs} (${b.overs(bpo)})';
    }
    final fours = i.batters.values.fold<int>(0, (a, b) => a + b.fours);
    final sixes = i.batters.values.fold<int>(0, (a, b) => a + b.sixes);
    final facts = <(String, String)>[
      if (top != null) (context.tr('ib_top_bat'), top),
      if (best != null) (context.tr('best_bowling'), best),
      (context.tr('gfx_boundaries'), context.tr('gfx_fours_sixes', {'f': fours, 's': sixes})),
      (context.tr('extras'), '${i.extras.total}'),
    ];

    return PopScope(
      // Back means "not yet": the same as undo would be too easy to hit, so
      // the scorer chooses with the buttons.
      canPop: false,
      child: Scaffold(
        backgroundColor: C.ground,
        body: CustomScrollView(slivers: [
          SliverToBoxAdapter(
            child: Container(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [C.g700, C.g900],
                ),
              ),
              padding: EdgeInsets.fromLTRB(20, MediaQuery.of(context).padding.top + 16, 20, 20),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(color: C.gold, borderRadius: BorderRadius.circular(6)),
                  child: Text(title.toUpperCase(), style: T.inter(12, 800, C.ink).copyWith(letterSpacing: .8)),
                ),
                const SizedBox(height: 14),
                Text(team, style: T.inter(16, 600, const Color(0xFFCFE7DC))),
                const SizedBox(height: 2),
                Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
                  Text('${i.score}/${i.wickets}', style: T.grotesk(44, 700, Colors.white)),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text('(${i.oversText} ov) · RR ${i.runRate.toStringAsFixed(2)}',
                        style: T.inter(15, 500, const Color(0xFFCFE7DC))),
                  ),
                ]),
                if (headline != null) ...[
                  const SizedBox(height: 14),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: .12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(headline!, style: T.grotesk(18, 700, Colors.white)),
                      if (subline != null) ...[
                        const SizedBox(height: 2),
                        Text(subline!, style: T.inter(13, 500, const Color(0xFFCFE7DC))),
                      ],
                    ]),
                  ),
                ],
              ]),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
            sliver: SliverToBoxAdapter(
              child: LayoutBuilder(builder: (context, box) {
                final w = (box.maxWidth - 8) / 2;
                return Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final (k, v) in facts)
                    Container(
                      width: w,
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 9),
                      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(10)),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(k, style: T.inter(12, 400, C.muted), maxLines: 1, overflow: TextOverflow.ellipsis),
                        const SizedBox(height: 2),
                        Text(v, style: T.inter(14, 700, C.ink), maxLines: 2, overflow: TextOverflow.ellipsis),
                      ]),
                    ),
                ]);
              }),
            ),
          ),
          const SliverToBoxAdapter(child: SizedBox(height: 8)),
          SliverList.list(children: inningsTables(context, m, n)),
          const SliverToBoxAdapter(child: SizedBox(height: 16)),
        ]),
        bottomNavigationBar: SafeArea(
          child: Container(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
            decoration: const BoxDecoration(
              color: Colors.white,
              border: Border(top: BorderSide(color: C.line)),
            ),
            child: Row(children: [
              OutlinedButton.icon(
                onPressed: () => Navigator.pop(context, false),
                icon: const Icon(Icons.undo, size: 18),
                label: Text(context.tr('ib_undo')),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: FittedBox(fit: BoxFit.scaleDown, child: Text(go, maxLines: 1)),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
