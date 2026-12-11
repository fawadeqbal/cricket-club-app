import 'package:flutter/material.dart';

import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../scoring/engine.dart';
import '../../scoring/innings_facts.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';
import '../links.dart' show openPlayer, showPlayerPeek;

/// One button on the bar under an [InningsSummary], such as "Undo ball" or
/// "Start the chase". The [primary] one fills the rest of the row.
class InningsAction {
  final String label;
  final IconData? icon;
  final VoidCallback onPressed;
  final bool primary;
  const InningsAction(this.label, {required this.onPressed, this.icon, this.primary = false});
}

/// The standard way to show one innings, everywhere in the app: a dark green
/// hero with a badge, the team, the big score and a chase or result line,
/// four highlight tiles, then batting, bowling, fall of wickets and
/// partnerships.
///
/// Everything is worked out from the match itself, so it draws the same
/// offline as online. Each piece can be overridden with a prop:
///
/// * [badge]: the gold label ("Innings break", "Super Over"). Defaults to
///   "Innings 1", "Innings 2" or the Super Over's name.
/// * [headline] and [subline]: the box under the score. Defaults to the
///   target, the runs still needed, or the result (see [inningsLine]). Pass
///   [showLine] false to hide it.
/// * [meta]: small lines at the foot of the hero (format, ground, toss).
/// * [actions]: buttons on a bar at the bottom. None by default, so a
///   scorecard shows no scorer buttons.
/// * [scrollable]: false to lay it out as a plain column inside another list
///   (the Super Over tab shows several one under the other).
/// * [topInset]: true on a full screen with no app bar, so the hero runs
///   under the status bar.
class InningsSummary extends StatelessWidget {
  final MatchRecord match;
  final int innings;
  final String? badge;
  final String? headline;
  final String? subline;
  final bool showLine;
  final List<String> meta;
  final bool showHighlights;
  final bool showTables;
  final List<InningsAction> actions;
  final bool scrollable;
  final bool topInset;

  /// Shows a share button in the hero (the PDF scorecard, a link...).
  final VoidCallback? onShare;

  /// A tap on a batter or bowler opens their profile; a long press shows
  /// their numbers. Off where the card is only a picture.
  final bool playerLinks;

  const InningsSummary({
    super.key,
    required this.match,
    required this.innings,
    this.badge,
    this.headline,
    this.subline,
    this.showLine = true,
    this.meta = const [],
    this.showHighlights = true,
    this.showTables = true,
    this.actions = const [],
    this.scrollable = true,
    this.topInset = false,
    this.playerLinks = true,
    this.onShare,
  });

  @override
  Widget build(BuildContext context) {
    final m = match, n = innings;
    final i = m.inningsAt(n);
    final auto = headline == null && showLine ? inningsLine(context, m, n) : null;
    final head = headline ?? auto?.$1;
    final sub = headline != null ? subline : auto?.$2;

    final parts = <Widget>[
      InningsHero(
        team: m.team(m.battingSide(n)),
        innings: i,
        badge: badge ?? inningsBadge(context, n),
        headline: showLine ? head : null,
        subline: showLine ? sub : null,
        meta: meta,
        topInset: topInset ? MediaQuery.of(context).padding.top : 0,
        onShare: onShare,
      ),
      if (showHighlights && i.events.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
          child: InningsHighlights(facts: inningsFacts(context, m, n)),
        ),
      if (showTables) ...[
        const SizedBox(height: 8),
        if (i.events.isEmpty)
          Padding(
            padding: const EdgeInsets.all(24),
            child: Text(context.tr('yet_to_start'), style: T.sub, textAlign: TextAlign.center),
          )
        else
          ...inningsTables(context, m, n, links: playerLinks),
      ],
    ];

    if (!scrollable) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: parts);
    }
    final list = ListView(
      padding: EdgeInsets.only(bottom: actions.isEmpty ? 24 + MediaQuery.of(context).padding.bottom : 16),
      children: parts,
    );
    if (actions.isEmpty) return list;
    return Column(
      children: [
        Expanded(child: list),
        InningsActionBar(actions: actions),
      ],
    );
  }
}

/// The dark green top of an [InningsSummary].
class InningsHero extends StatelessWidget {
  final String team;
  final Innings innings;
  final String badge;
  final String? headline;
  final String? subline;
  final List<String> meta;
  final double topInset;
  final VoidCallback? onShare;

  const InningsHero({
    super.key,
    required this.team,
    required this.innings,
    required this.badge,
    this.headline,
    this.subline,
    this.meta = const [],
    this.topInset = 0,
    this.onShare,
  });

  static const _soft = Color(0xFFCFE7DC);
  static const _dim = Color(0xFF9FC9B7);

  @override
  Widget build(BuildContext context) {
    final i = innings;
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [C.g700, C.g900]),
      ),
      padding: EdgeInsets.fromLTRB(20, topInset + 16, 20, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Flexible(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(color: C.gold, borderRadius: BorderRadius.circular(6)),
                  child: Text(
                    badge.toUpperCase(),
                    style: T.inter(12, 800, C.ink).copyWith(letterSpacing: .8),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              const Spacer(),
              if (onShare != null)
                IconButton(
                  tooltip: context.tr('share_scorecard'),
                  onPressed: onShare,
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.share, color: Colors.white, size: 22),
                ),
            ],
          ),
          SizedBox(height: onShare == null ? 14 : 6),
          Text(team, style: T.inter(16, 600, _soft), maxLines: 1, overflow: TextOverflow.ellipsis),
          const SizedBox(height: 2),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text('${i.score}/${i.wickets}', style: T.grotesk(44, 700, Colors.white)),
              const SizedBox(width: 10),
              Flexible(
                child: Text('(${i.oversText} ov) · RR ${i.runRate.toStringAsFixed(2)}', style: T.inter(15, 500, _soft)),
              ),
            ],
          ),
          if (headline != null) ...[
            const SizedBox(height: 14),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: .12),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(headline!, style: T.grotesk(18, 700, Colors.white)),
                  if (subline != null) ...[const SizedBox(height: 2), Text(subline!, style: T.inter(13, 500, _soft))],
                ],
              ),
            ),
          ],
          if (meta.isNotEmpty) ...[
            const SizedBox(height: 12),
            for (final l in meta) Text(l, style: T.inter(12, 400, _dim), maxLines: 2, overflow: TextOverflow.ellipsis),
          ],
        ],
      ),
    );
  }
}

/// Two-by-two white tiles: label over value.
class InningsHighlights extends StatelessWidget {
  final List<(String, String)> facts;
  const InningsHighlights({super.key, required this.facts});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final w = (box.maxWidth - 8) / 2;
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (k, v) in facts)
              Container(
                width: w,
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 9),
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(10)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(k, style: T.inter(12, 400, C.muted), maxLines: 1, overflow: TextOverflow.ellipsis),
                    const SizedBox(height: 2),
                    Text(v, style: T.inter(14, 700, C.ink), maxLines: 2, overflow: TextOverflow.ellipsis),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}

/// The white bar of buttons under an [InningsSummary].
class InningsActionBar extends StatelessWidget {
  final List<InningsAction> actions;
  const InningsActionBar({super.key, required this.actions});

  @override
  Widget build(BuildContext context) {
    Widget button(InningsAction a) {
      if (a.primary) {
        return Expanded(
          child: FilledButton(
            onPressed: a.onPressed,
            child: FittedBox(fit: BoxFit.scaleDown, child: Text(a.label, maxLines: 1)),
          ),
        );
      }
      return a.icon == null
          ? OutlinedButton(onPressed: a.onPressed, child: Text(a.label))
          : OutlinedButton.icon(onPressed: a.onPressed, icon: Icon(a.icon, size: 18), label: Text(a.label));
    }

    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: C.line)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          child: Row(
            children: [
              for (var k = 0; k < actions.length; k++) ...[if (k > 0) const SizedBox(width: 10), button(actions[k])],
            ],
          ),
        ),
      ),
    );
  }
}

/// "Innings 1", "Innings 2", "Super Over" or "Super Over 2".
String inningsBadge(BuildContext context, int n) {
  if (!MatchRecord.isSuperOver(n)) return context.tr('innings_n', {'n': n + 1});
  final k = MatchRecord.superOverOf(n);
  return k <= 1 ? context.tr('super_over') : context.tr('super_over_n', {'n': k});
}

/// The line under the score of innings [n] in the app's language, or null
/// when there is nothing to say yet (see [InningsLine]).
(String, String?)? inningsLine(BuildContext context, MatchRecord m, int n) {
  final l = InningsLine.of(m, n);
  if (l == null) return null;
  return switch (l.kind) {
    InningsLineKind.target => (
      context.tr('ib_target', {'t': l.runs}),
      l.balls == null ? null : context.tr('ib_target_sub', {'team': l.team, 'b': l.balls!}),
    ),
    InningsLineKind.need => (
      context.tr('ib_need', {'team': l.team, 'r': l.runs}),
      l.balls != null && l.rate != null
          ? context.tr('ib_need_sub', {'b': l.balls!, 'rr': l.rate!.toStringAsFixed(2)})
          : null,
    ),
    InningsLineKind.result => (l.text, null),
    InningsLineKind.level => (context.tr(l.superOver ? 'so_tied' : 'match_tied'), null),
    InningsLineKind.won => (
      '${l.team} ${l.wickets != null ? context.tr('ib_won_wkts', {'n': l.wickets!}) : context.tr('ib_won_runs', {'n': l.runs})}',
      null,
    ),
  };
}

/// Top score, best bowling, boundaries and extras of innings [n].
List<(String, String)> inningsFacts(BuildContext context, MatchRecord m, int n) {
  final f = InningsFacts.of(m, n);
  return [
    (context.tr('ib_top_bat'), f.topScore ?? '-'),
    (context.tr('best_bowling'), f.bestBowling ?? '-'),
    (context.tr('gfx_boundaries'), context.tr('gfx_fours_sixes', {'f': f.fours, 's': f.sixes})),
    (context.tr('extras'), '${f.extras}'),
  ];
}

/// Batting, extras and total, bowling, fall of wickets and partnerships of
/// innings [n].
List<Widget> inningsTables(BuildContext context, MatchRecord m, int n, {bool links = true}) {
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
          }(),
      ],
      subtitles: [for (final id in i.battingOrder) dismissalText(i.batters[id]!, m.playerName)],
      onRowTap: links ? (r) => openPlayer(context, i.battingOrder[r]) : null,
      onRowLongPress: links ? (r) => showPlayerPeek(context, i.battingOrder[r]) : null,
    ),
    Container(
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('${context.tr('extras')} ${i.extras.total} (${i.extras})', style: T.inter(13, 400, C.ink)),
          const SizedBox(height: 4),
          Text(
            '${context.tr('total')} ${i.score}/${i.wickets} (${i.oversText} ov, RR ${i.runRate.toStringAsFixed(2)})',
            style: T.inter(14, 700, C.ink),
          ),
          if (dnb.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text('${context.tr(i.isComplete ? 'did_not_bat' : 'yet_to_bat')}: ${dnb.join(', ')}', style: T.sub),
          ],
        ],
      ),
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
          }(),
      ],
      onRowTap: links ? (r) => openPlayer(context, i.bowlingOrder[r]) : null,
      onRowLongPress: links ? (r) => showPlayerPeek(context, i.bowlingOrder[r]) : null,
    ),
    if (i.fow.isNotEmpty) ...[
      SectionBand(context.tr('fall_wickets')),
      Container(
        color: Colors.white,
        padding: const EdgeInsets.all(12),
        child: Wrap(
          spacing: 16,
          runSpacing: 6,
          children: [
            for (final f in i.fow)
              Text.rich(
                TextSpan(
                  children: [
                    TextSpan(text: '${f.wicket}-${f.score} ', style: T.inter(13, 700, C.ink)),
                    TextSpan(text: '${m.playerName(f.player)} ${ov(f.legalBalls)} ov', style: T.sub),
                  ],
                ),
              ),
          ],
        ),
      ),
    ],
    if (i.partnerships.isNotEmpty) ...[
      SectionBand(context.tr('partnerships')),
      DsTable(
        header: const ['Partnership', 'Runs', 'Balls'],
        flex: const [5, 1, 1],
        rows: [
          for (final p in i.partnerships)
            ['${m.playerName(p.a)}${p.b.isEmpty ? '' : ' & ${m.playerName(p.b)}'}', '${p.runs}', '${p.balls}'],
        ],
      ),
    ],
  ];
}
