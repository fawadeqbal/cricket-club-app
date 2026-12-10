import 'package:flutter/material.dart';

import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../theme/tokens.dart';
import '../../tournament/bracket.dart';
import '../../tournament/stages.dart';
import 'fixture_sheets.dart';

/// The knockout rounds side by side, from the first round to the final.
/// A double knockout shows its winners and losers brackets in two rows,
/// then the grand final. Tapping a match opens it.
class BracketScreen extends StatelessWidget {
  final Tournament t;
  const BracketScreen({super.key, required this.t});

  @override
  Widget build(BuildContext context) {
    final rounds = stagesOf(t).where((st) => !st.table && st.fixtures.isNotEmpty).toList();
    // Double knockout: a match fed by a loser, directly or through earlier
    // losers' matches, is in the losers bracket; the final is the grand
    // final. Worked out from the sources, so renamed rounds still sort.
    final lower = <String>{};
    if (t.format == 'double_knockout') {
      bool fromLower(String src) => src.startsWith('L:') || (src.startsWith('W:') && lower.contains(src.substring(2)));
      for (var changed = true; changed;) {
        changed = false;
        for (final f in t.fixtures) {
          if (f.stage == 'final' || lower.contains(f.id) || !(fromLower(f.srcA) || fromLower(f.srcB))) continue;
          lower.add(f.id);
          changed = true;
        }
      }
    }
    bool isGrand(StageInfo st) => st.fixtures.any((f) => f.stage == 'final');
    final losers = rounds.where((st) => st.fixtures.every((f) => lower.contains(f.id))).toList();
    final champ = champion(t), runner = runnerUp(t), third = thirdPlace(t);
    Widget row(List<StageInfo> rs) => SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
            for (final (i, st) in rs.indexed) ...[
              if (i > 0) const SizedBox(width: 20),
              Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                Text(st.name.toUpperCase(), style: T.label),
                for (final f in st.fixtures) _box(context, f),
              ]),
            ],
          ]),
        );
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('knockout_bracket'))),
      body: rounds.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(context.tr('no_knockouts_yet'), style: T.sub, textAlign: TextAlign.center),
              ),
            )
          : ListView(padding: const EdgeInsets.symmetric(vertical: 12), children: [
              if (champ != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: ChampionCard(t: t, champion: champ, runnerUp: runner, third: third),
                ),
              if (losers.isEmpty)
                row(rounds)
              else ...[
                _label(context.tr('winners_bracket')),
                row(rounds.where((st) => !losers.contains(st) && !isGrand(st)).toList()),
                _label(context.tr('losers_bracket')),
                row(losers),
                _label(context.tr('grand_final')),
                row(rounds.where(isGrand).toList()),
              ],
            ]),
    );
  }

  Widget _label(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        child: Text(text, style: T.h2),
      );

  Widget _box(BuildContext context, Fixture f) {
    Widget team(String side) {
      final id = side == 'A' ? f.teamA : f.teamB;
      final won = f.status == 'done' && id.isNotEmpty && f.winner == id;
      final r = side == 'A' ? f.aRuns : f.bRuns, w = side == 'A' ? f.aWkts : f.bWkts;
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        color: won ? C.g100 : Colors.white,
        child: Row(children: [
          Expanded(
            child: Text(sideName(context, t, f, side),
                style: T.inter(13, won ? 700 : 500, id.isEmpty ? C.muted : C.ink), maxLines: 2, overflow: TextOverflow.ellipsis),
          ),
          if (f.status == 'done' && f.winner != 'nr') Text('$r/$w', style: T.grotesk(13, 700, C.ink)),
        ]),
      );
    }

    return GestureDetector(
      onTap: () => openFixture(context, t, f),
      child: Container(
        width: 184,
        margin: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(
          border: Border.all(color: f.stage == 'final' ? C.gold : C.line, width: f.stage == 'final' ? 2 : 1),
          borderRadius: BorderRadius.circular(10),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(children: [
          if (t.fixtures.where((x) => stageKey(x) == stageKey(f)).length > 1)
            Container(
              width: double.infinity,
              color: C.g50,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
              child: Text(fixtureTitle(t, f), maxLines: 1, overflow: TextOverflow.ellipsis, style: T.inter(11, 600, C.muted)),
            ),
          team('A'),
          const Divider(height: 1),
          team('B'),
        ]),
      ),
    );
  }
}

/// Champion, runner up and 3rd place, once the final is played.
class ChampionCard extends StatelessWidget {
  final Tournament t;
  final String champion;
  final String? runnerUp, third;
  const ChampionCard({super.key, required this.t, required this.champion, this.runnerUp, this.third});
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          gradient: const LinearGradient(colors: [C.g900, C.g700]),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(children: [
          const Icon(Icons.emoji_events, color: C.gold, size: 36),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(context.tr('champion').toUpperCase(), style: T.inter(11, 700, C.gold)),
              Text(t.teamName(champion), style: T.grotesk(20, 700, Colors.white)),
              if (runnerUp != null || third != null)
                Text(
                  [
                    if (runnerUp != null) '${context.tr('runner_up')}: ${t.teamName(runnerUp!)}',
                    if (third != null) '${context.tr('third_place')}: ${t.teamName(third!)}',
                  ].join(' · '),
                  style: T.inter(12.5, 500, Colors.white.withValues(alpha: .85)),
                ),
            ]),
          ),
        ]),
      );
}
