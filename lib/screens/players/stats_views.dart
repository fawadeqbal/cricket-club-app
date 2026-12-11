import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../data/app_state.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../scoring/engine.dart';
import '../../stats/stats.dart';
import '../../theme/tokens.dart';
import '../../widgets/charts.dart';
import '../../widgets/ds.dart';

/// Short opponent label for chart axes: "Eag", "Haw".
String oppShort(PlayerMatch l) {
  final t = l.match.team(l.match.other(l.side)).trim();
  return t.length <= 3 ? t : t.substring(0, 3);
}

/// Matches oldest first, so charts read left to right.
List<PlayerMatch> chrono(Iterable<PlayerMatch> l) => l.toList()..sort((a, b) => a.match.startsAt.compareTo(b.match.startsAt));

List<E> lastN<E>(List<E> l, int n) => l.length <= n ? l : l.sublist(l.length - n);

String dismissalLabel(BuildContext context, Dismissal d) => switch (d) {
      Dismissal.caught => context.tr('d_caught'),
      Dismissal.bowled => context.tr('d_bowled'),
      Dismissal.lbw => context.tr('d_lbw'),
      Dismissal.runOut => context.tr('d_run_out'),
      Dismissal.stumped => context.tr('d_stumped'),
      Dismissal.hitWicket => context.tr('d_hit_wicket'),
      _ => context.tr('d_other'),
    };

/// Slices for a "how out" donut, biggest first, small kinds folded into Other.
List<Slice> dismissalSlices(BuildContext context, Map<Dismissal, int> m) {
  final order = [Dismissal.caught, Dismissal.bowled, Dismissal.lbw, Dismissal.runOut, Dismissal.stumped];
  final out = <Slice>[];
  var other = 0;
  m.forEach((k, v) {
    if (!order.contains(k)) other += v;
  });
  for (var i = 0; i < order.length; i++) {
    final v = m[order[i]] ?? 0;
    if (v > 0) out.add(Slice(dismissalLabel(context, order[i]), v, ChartColors.series[i]));
  }
  if (other > 0) out.add(Slice(context.tr('d_other'), other, ChartColors.grey));
  return out;
}

/// Four tiles in a row: value, label and an optional coloured note.
class StatTiles extends StatelessWidget {
  final List<(String, String, String?)> items; // value, label, note ("+4.1" / "-2")
  final int perRow;
  const StatTiles(this.items, {super.key, this.perRow = 4});
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
        final w = (c.maxWidth - 8 * (perRow - 1)) / perRow;
        return Wrap(spacing: 8, runSpacing: 8, children: [
          for (final (v, label, note) in items)
            Container(
              width: w,
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
              decoration: BoxDecoration(
                  color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: C.line)),
              child: Column(children: [
                FittedBox(child: NumText(v, size: 21)),
                const SizedBox(height: 2),
                Text(label,
                    style: T.inter(11, 500, C.muted), maxLines: 1, overflow: TextOverflow.ellipsis),
                if (note != null && note.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      '${note.startsWith('-') ? '▼' : '▲'} ${note.replaceFirst(RegExp(r'^[+-]'), '')}',
                      style: T.inter(10.5, 600, note.startsWith('-') ? C.danger : C.success),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ]),
            ),
        ]);
      });
}

class _Kv extends StatelessWidget {
  final List<(String, String)> rows;
  const _Kv(this.rows);
  @override
  Widget build(BuildContext context) => Column(children: [
        for (var i = 0; i < rows.length; i++)
          Container(
            padding: const EdgeInsets.symmetric(vertical: 7),
            decoration: BoxDecoration(
                border: i == 0 ? null : const Border(top: BorderSide(color: ChartColors.grid))),
            child: Row(children: [
              Expanded(child: Text(rows[i].$1, style: T.inter(13, 400, C.ink), overflow: TextOverflow.ellipsis)),
              Text(rows[i].$2, style: T.inter(13, 700, C.ink)),
            ]),
          ),
      ]);
}

Widget _gap([double h = 12]) => SizedBox(height: h);

Widget _none(BuildContext context, String key) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 24),
      child: Center(child: Text(context.tr(key), style: T.sub)),
    );

// ---------------------------------------------------------------- overview

class PlayerOverviewTab extends StatelessWidget {
  final PlayerStats st;
  final Map<String, PlayerStats> all;
  final Map<String, int> awards;
  final String Function(String key) awardName;
  const PlayerOverviewTab(
      {super.key, required this.st, required this.all, required this.awards, required this.awardName});

  @override
  Widget build(BuildContext context) {
    final bat = chrono(st.lines.where((l) => l.batted));
    final last5 = lastN(bat, 5);
    final recentRuns = last5.fold<int>(0, (a, l) => a + l.runs);
    final recentAvg = () {
      final outs = last5.where((l) => l.out).length;
      return outs == 0 ? null : recentRuns / outs;
    }();
    String? diff(double? now, double? before, {int digits = 1}) {
      if (now == null || before == null || last5.length < 3) return null;
      final d = now - before;
      if (d.abs() < 0.05) return null;
      return '${d > 0 ? '+' : '-'}${d.abs().toStringAsFixed(digits)}';
    }

    final r = ratingsFor(st, all.values);
    final pct = [for (final v in r.values) '${(v * 100).round()}'];
    final shown = lastN(bat, 12);
    final avg = st.average;
    return ListView(padding: const EdgeInsets.all(14), children: [
      StatTiles([
        ('${st.runs}', context.tr('runs_label'), last5.isEmpty ? null : '+$recentRuns ${context.trr('last_5')}'),
        (fmt1(avg), context.tr('average'), diff(recentAvg, avg)),
        (st.balls == 0 ? '-' : st.strikeRate.toStringAsFixed(0), context.tr('strike_rate'), null),
        ('${st.wickets}', context.tr('wickets_label'), null),
      ]),
      _gap(),
      ChartCard(
        title: context.tr('current_form'),
        trailing: context.tr('last_n_innings', {'n': 5}),
        child: last5.isEmpty
            ? _none(context, 'no_batting_yet')
            : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  for (final l in last5.reversed)
                    Expanded(
                      child: Container(
                        margin: const EdgeInsets.symmetric(horizontal: 3),
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        decoration: BoxDecoration(
                          color: l.runs >= 50
                              ? C.gold
                              : l.runs >= 30
                                  ? C.g100
                                  : const Color(0xFFF1F4F2),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Column(children: [
                          Text('${l.runs}${l.out ? '' : '*'}',
                              style: T.grotesk(16, 700, l.runs >= 50 ? C.g900 : l.runs >= 30 ? C.g700 : C.muted)),
                          Text(oppShort(l), style: T.inter(10, 500, C.muted)),
                        ]),
                      ),
                    ),
                ]),
                const SizedBox(height: 8),
                Wrap(spacing: 12, runSpacing: 4, children: [
                  LegendDot(C.gold, '50+'),
                  LegendDot(C.g100, '30–49'),
                  LegendDot(const Color(0xFFE1E8E4), context.tr('under_30')),
                  Text(context.tr('newest_left'), style: T.inter(11.5, 500, C.muted)),
                ]),
              ]),
      ),
      _gap(),
      ChartCard(
        title: context.tr('runs_per_innings'),
        trailing: context.tr('last_n', {'n': shown.length}),
        child: shown.isEmpty
            ? _none(context, 'no_batting_yet')
            : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                BarChart(
                  values: [for (final l in shown) l.runs.toDouble()],
                  labels: [for (final l in shown) oppShort(l)],
                  color: const Color(0xFF157A5C),
                  highlight: (i) => shown[i].runs >= 50,
                  valueLabel: (i) => shown[i].runs >= 50 || i == shown.length - 1
                      ? '${shown[i].runs}${shown[i].out ? '' : '*'}'
                      : '',
                  reference: avg == null ? null : (avg, '${context.trr('average')} ${avg.toStringAsFixed(1)}'),
                ),
                const SizedBox(height: 6),
                Wrap(spacing: 14, runSpacing: 4, children: [
                  LegendDot(const Color(0xFF157A5C), context.tr('innings_label')),
                  LegendDot(ChartColors.gold, context.tr('fifty_plus')),
                  if (avg != null) LegendDot(C.ink, context.tr('career_avg'), line: true),
                ]),
              ]),
      ),
      _gap(),
      ChartCard(
        title: context.tr('player_profile'),
        trailing: context.tr('vs_club'),
        child: Column(children: [
          RadarChart(
            axes: [
              context.tr('r_batting'),
              context.tr('r_bowling'),
              context.tr('r_fielding'),
              context.tr('r_consistency'),
              context.tr('r_power'),
              context.tr('r_experience'),
            ],
            sub: pct,
            series: [(r.values, const Color(0xFF157A5C))],
          ),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(color: C.g50, borderRadius: BorderRadius.circular(8)),
            child: Text(context.tr('profile_note'), style: T.inter(11.5, 400, C.muted)),
          ),
        ]),
      ),
      _gap(),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: ChartCard(
            title: context.tr('milestones'),
            child: _Kv([
              (context.tr('highest'), st.best),
              ('50s / 100s', '${st.fifties} / ${st.hundreds}'),
              (context.tr('best_bowling'), st.bestBowling),
              (context.tr('catches'), '${st.catches}'),
              if (st.stumpings > 0) (context.tr('stumpings'), '${st.stumpings}'),
              if (st.runOuts > 0) (context.tr('run_outs'), '${st.runOuts}'),
            ]),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: ChartCard(
            title: context.tr('awards'),
            child: _Kv([
              for (final e in awards.entries) (awardName(e.key), '${e.value}'),
              (context.tr('matches'), '${st.matches}'),
              if (st.winRate != null) (context.tr('win_rate'), '${(st.winRate! * 100).round()}%'),
            ]),
          ),
        ),
      ]),
    ]);
  }
}

// ---------------------------------------------------------------- batting

class PlayerBattingTab extends StatelessWidget {
  final PlayerStats st;
  final Widget? byCompetition;
  const PlayerBattingTab({super.key, required this.st, this.byCompetition});

  @override
  Widget build(BuildContext context) {
    final bat = chrono(st.lines.where((l) => l.batted && l.balls > 0));
    final shown = lastN(bat, 12);
    final boundaryRuns = st.fours * 4 + st.sixes * 6;
    final pb = st.phaseBalls, pr = st.phaseRuns;
    double? sr(int i) => pb[i] == 0 ? null : pr[i] * 100 / pb[i];
    final outs = dismissalSlices(context, st.outs);
    return ListView(padding: const EdgeInsets.all(14), children: [
      StatTiles([
        ('${st.innings}', context.tr('innings_label'), null),
        ('${st.runs}', context.tr('runs_label'), null),
        (fmt1(st.average), context.tr('average'), null),
        (st.balls == 0 ? '-' : st.strikeRate.toStringAsFixed(1), context.tr('strike_rate'), null),
        (st.best, context.tr('best'), null),
        ('${st.fifties}', '50s', null),
        ('${st.fours}', '4s', null),
        ('${st.sixes}', '6s', null),
      ]),
      _gap(),
      ChartCard(
        title: context.tr('sr_trend'),
        trailing: context.tr('last_n_innings', {'n': shown.length}),
        sub: context.tr('sr_trend_sub'),
        child: shown.length < 2
            ? _none(context, 'not_enough_data')
            : LineChart(
                series: [
                  LineSeries([for (final l in shown) l.strikeRate], ChartColors.blue,
                      area: true, endLabel: shown.last.strikeRate.toStringAsFixed(0)),
                ],
                labels: [for (final l in shown) oppShort(l)],
                reference: (st.strikeRate, '${context.trr('career')} ${st.strikeRate.toStringAsFixed(0)}'),
                height: 180,
              ),
      ),
      if (st.shots.isNotEmpty) ...[
        _gap(),
        ChartCard(
          title: context.tr('wagon_wheel'),
          sub: context.tr('wagon_sub', {'n': st.shots.length}),
          child: Row(children: [
            Expanded(child: Center(child: WagonWheel(shots: st.shots, size: 200))),
            const SizedBox(width: 12),
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (final (label, col, shots) in [
                (context.tr('singles_to_threes'), const Color(0xFFB9C6C0), st.shots.where((s) => s.$2 < 4)),
                (context.tr('fours'), ChartColors.blue, st.shots.where((s) => s.$2 == 4 || s.$2 == 5)),
                (context.tr('sixes'), ChartColors.orange, st.shots.where((s) => s.$2 >= 6)),
              ])
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: LegendDot(col, '$label ${shots.length}'), // shots, matching the sub line
                ),
            ]),
          ]),
        ),
      ],
      _gap(),
      ChartCard(
        title: context.tr('runs_from'),
        sub: context.tr('runs_from_sub', {'n': st.runs}),
        child: Column(children: [
          StackBar(parts: [
            Slice(context.tr('singles'), st.ones, ChartColors.green),
            Slice(context.tr('twos_threes'), st.twos * 2 + st.threes * 3, ChartColors.purple),
            Slice(context.tr('fours'), st.fours * 4, ChartColors.blue),
            Slice(context.tr('sixes'), st.sixes * 6, ChartColors.orange),
          ]),
          const SizedBox(height: 12),
          StatTiles(perRow: 3, [
            (st.balls == 0 ? '-' : '${(st.dots * 100 / st.balls).round()}%', context.tr('dot_balls'), null),
            (st.runs == 0 ? '-' : '${(boundaryRuns * 100 / st.runs).round()}%', context.tr('runs_in_boundaries'), null),
            (st.fours + st.sixes == 0 ? '-' : (st.balls / (st.fours + st.sixes)).toStringAsFixed(1),
                context.tr('balls_per_boundary'), null),
          ]),
        ]),
      ),
      _gap(),
      ChartCard(
        title: context.tr('how_out'),
        trailing: context.tr('n_dismissals', {'n': st.innings - st.notOuts}),
        child: outs.isEmpty
            ? _none(context, 'never_out')
            : DonutChart(slices: outs, center: '${st.innings - st.notOuts}', sub: context.tr('outs')),
      ),
      _gap(),
      ChartCard(
        title: context.tr('sr_by_phase'),
        sub: context.tr('phase_note'),
        child: pb.every((b) => b == 0)
            ? _none(context, 'not_enough_data')
            : BarChart(
                height: 160,
                values: [for (var i = 0; i < 3; i++) sr(i) ?? 0],
                labels: [context.tr('powerplay'), context.tr('middle'), context.tr('death')],
                valueLabel: (i) => sr(i) == null ? '-' : sr(i)!.toStringAsFixed(0),
                color: const Color(0xFF157A5C),
                highlight: (i) => i == 2,
                highlightColor: ChartColors.orange,
              ),
      ),
      if (byCompetition != null) ...[_gap(), byCompetition!],
    ]);
  }
}

// ---------------------------------------------------------------- bowling

class PlayerBowlingTab extends StatelessWidget {
  final PlayerStats st;
  final Widget? spells;
  const PlayerBowlingTab({super.key, required this.st, this.spells});

  @override
  Widget build(BuildContext context) {
    if (st.bowlBalls == 0) {
      return ListView(padding: const EdgeInsets.all(14), children: [
        EmptyState(icon: Icons.sports_baseball_outlined, title: context.tr('no_bowling_yet'), subtitle: ''),
      ]);
    }
    final bowl = chrono(st.lines.where((l) => l.bowled));
    final shown = lastN(bowl, 10);
    final econShown = shown.where((l) => l.bowlBalls > 0).toList();
    final pb = st.bowlPhaseBalls, pr = st.bowlPhaseRuns;
    double? ec(int i) => pb[i] == 0 ? null : pr[i] * st.bpo / pb[i];
    final econ = st.economy ?? 0;
    final kinds = dismissalSlices(context, st.wicketKinds);
    return ListView(padding: const EdgeInsets.all(14), children: [
      StatTiles([
        (st.oversText, context.tr('overs'), null),
        ('${st.wickets}', context.tr('wickets_label'), null),
        (fmt2(st.economy), context.tr('econ'), null),
        (fmt1(st.bowlAverage), context.tr('average'), null),
        (fmt1(st.bowlStrikeRate), 'SR', null),
        (st.bestBowling, context.tr('best'), null),
        ('${st.maidens}', context.tr('maidens'), null),
        ('${(st.bowlDots * 100 / st.bowlBalls).round()}%', context.tr('dot_balls'), null),
      ]),
      _gap(),
      ChartCard(
        title: context.tr('wickets_per_match'),
        trailing: context.tr('last_n', {'n': shown.length}),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          BarChart(
            height: 150,
            values: [for (final l in shown) l.wickets.toDouble()],
            labels: [for (final l in shown) oppShort(l)],
            maxY: math.max(4, shown.fold<int>(0, (a, l) => math.max(a, l.wickets))).toDouble(),
            valueLabel: (i) => '${shown[i].wickets}',
            highlight: (i) => shown[i].wickets >= 3,
          ),
          const SizedBox(height: 6),
          Wrap(spacing: 14, children: [
            LegendDot(ChartColors.green, context.tr('wickets_label')),
            LegendDot(ChartColors.gold, context.tr('three_plus')),
          ]),
        ]),
      ),
      _gap(),
      ChartCard(
        title: context.tr('econ_trend'),
        trailing: context.tr('lower_better'),
        child: econShown.length < 2
            ? _none(context, 'not_enough_data')
            : LineChart(
                series: [
                  LineSeries([for (final l in econShown) l.economy], ChartColors.orange,
                      endLabel: econShown.last.economy.toStringAsFixed(1)),
                ],
                labels: [for (final l in econShown) oppShort(l)],
                reference: (econ, '${context.trr('career')} ${econ.toStringAsFixed(1)}'),
              ),
      ),
      _gap(),
      ChartCard(
        title: context.tr('how_wickets'),
        trailing: context.tr('n_wickets', {'n': st.wickets}),
        child: kinds.isEmpty
            ? _none(context, 'no_wickets_yet')
            : DonutChart(slices: kinds, center: '${st.wickets}', sub: context.tr('wickets_label')),
      ),
      _gap(),
      ChartCard(
        title: context.tr('ball_outcomes'),
        sub: context.tr('n_balls_bowled', {'n': st.bowlBalls + st.bowlExtras}),
        child: StackBar(parts: [
          Slice(context.tr('dots'), st.bowlDots, ChartColors.green),
          Slice(context.tr('ones_threes'), st.bowlSingles, ChartColors.purple),
          Slice(context.tr('boundaries'), st.bowlBoundaries, ChartColors.orange),
          Slice(context.tr('extras'), st.bowlExtras, ChartColors.gold),
        ]),
      ),
      _gap(),
      ChartCard(
        title: context.tr('econ_by_phase'),
        child: HBars(
          rows: [
            for (var i = 0; i < 3; i++)
              if (ec(i) != null)
                (
                  [context.tr('powerplay'), context.tr('middle'), context.tr('death')][i],
                  context.tr('n_overs_short', {'n': (pb[i] / st.bpo).toStringAsFixed(pb[i] % st.bpo == 0 ? 0 : 1)}),
                  ec(i)!,
                  ec(i)! > econ + 1.5 ? ChartColors.orange : null,
                ),
          ],
          max: 14,
          fmt: (v) => v.toStringAsFixed(1),
        ),
      ),
      if (spells != null) ...[_gap(), spells!],
    ]);
  }
}

// ---------------------------------------------------------------- compare

class ComparePlayersScreen extends StatefulWidget {
  final String a;
  final String? b;
  const ComparePlayersScreen({super.key, required this.a, this.b});
  @override
  State<ComparePlayersScreen> createState() => _ComparePlayersScreenState();
}

class _ComparePlayersScreenState extends State<ComparePlayersScreen> {
  late String a = widget.a;
  String? b;
  StatsScope scope = const StatsScope.all();

  @override
  void initState() {
    super.initState();
    b = widget.b;
  }

  Future<void> _pick(bool first) async {
    final s = context.read<AppState>();
    final stats = s.stats(scope);
    final ids = stats.values.where((p) => p.matches > 0).toList()..sort((x, y) => y.points.compareTo(x.points));
    final picked = await showAppSheet<String>(
      context,
      ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * .7),
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 0, 16, 24), children: [
          Text(context.tr('pick_player'), style: T.h2),
          const SizedBox(height: 12),
          ListGroup(children: [
            for (final p in ids)
              if (p.playerId != (first ? b : a))
                ListRow(
                  leading: Avatar(initialsOf(s.playerName(p.playerId)), size: 34, pic: s.personPic(p.playerId)),
                  title: s.playerName(p.playerId),
                  subtitle: '${s.teamNameOf(p.playerId)} · ${p.matches} M · ${p.runs} R · ${p.wickets} W',
                  onTap: () => Navigator.pop(context, p.playerId),
                ),
          ]),
        ]),
      ),
    );
    if (picked != null) setState(() => first ? a = picked : b = picked);
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final stats = s.stats(scope);
    final pa = stats[a] ?? PlayerStats(a);
    final pbs = b == null ? null : stats[b] ?? PlayerStats(b!);
    const ca = Color(0xFF157A5C), cb = ChartColors.blue;
    Widget who(String? id, Color c, bool first) => Expanded(
          child: InkWell(
            onTap: () => _pick(first),
            borderRadius: BorderRadius.circular(12),
            child: Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(12)),
              child: Row(children: [
                Container(
                  decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: c, width: 2)),
                  child: Avatar(id == null ? '+' : initialsOf(s.playerName(id)), size: 38,
                      pic: id == null ? null : s.personPic(id)),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(id == null ? context.tr('pick_player') : s.playerName(id),
                        style: T.grotesk(14, 600, Colors.white), maxLines: 1, overflow: TextOverflow.ellipsis),
                    Text(id == null ? '' : s.teamNameOf(id),
                        style: T.inter(11, 400, C.tabInactive), maxLines: 1, overflow: TextOverflow.ellipsis),
                  ]),
                ),
              ]),
            ),
          ),
        );
    final axes = [
      context.tr('r_batting'),
      context.tr('r_bowling'),
      context.tr('r_fielding'),
      context.tr('r_consistency'),
      context.tr('r_power'),
      context.tr('r_experience'),
    ];
    List<double> runsOf(PlayerStats p) => [for (final l in lastN(chrono(p.lines), 10)) l.runs.toDouble()];
    List<double> wktsOf(PlayerStats p) => [for (final l in lastN(chrono(p.lines), 10)) l.wickets.toDouble()];
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('compare_players'))),
      body: ListView(children: [
        Container(
          color: C.g700,
          padding: const EdgeInsets.fromLTRB(14, 6, 14, 14),
          child: Column(children: [
            Row(children: [
              who(a, ca, true),
              Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text('VS', style: T.grotesk(13, 700, C.gold))),
              who(b, cb, false),
            ]),
            const SizedBox(height: 10),
            Theme(
              data: Theme.of(context),
              child: _ScopeRow(value: scope, onChanged: (v) => setState(() => scope = v)),
            ),
          ]),
        ),
        if (pbs == null)
          Padding(
            padding: const EdgeInsets.all(24),
            child: Column(children: [
              Text(context.tr('compare_pick_sub'), style: T.sub, textAlign: TextAlign.center),
              const SizedBox(height: 12),
              FilledButton(onPressed: () => _pick(false), child: Text(context.tr('pick_player'))),
            ]),
          )
        else
          Padding(
            padding: const EdgeInsets.all(14),
            child: Column(children: [
              ChartCard(
                title: context.tr('overall_profile'),
                child: Column(children: [
                  RadarChart(axes: axes, series: [
                    (ratingsFor(pbs, stats.values).values, cb),
                    (ratingsFor(pa, stats.values).values, ca),
                  ]),
                  Wrap(spacing: 16, children: [
                    LegendDot(ca, s.playerName(a)),
                    LegendDot(cb, s.playerName(b!)),
                  ]),
                ]),
              ),
              _gap(),
              ChartCard(
                title: context.tr('head_to_head'),
                child: Column(children: [
                  for (final (label, va, vb, low, fmt) in <(String, double?, double?, bool, String Function(double))>[
                    (context.tr('matches'), pa.matches.toDouble(), pbs.matches.toDouble(), false, (v) => '${v.round()}'),
                    (context.tr('runs_label'), pa.runs.toDouble(), pbs.runs.toDouble(), false, (v) => '${v.round()}'),
                    (context.tr('average'), pa.average, pbs.average, false, (v) => v.toStringAsFixed(1)),
                    (context.tr('strike_rate'), pa.balls == 0 ? null : pa.strikeRate, pbs.balls == 0 ? null : pbs.strikeRate,
                        false, (v) => v.toStringAsFixed(0)),
                    ('50s', pa.fifties.toDouble(), pbs.fifties.toDouble(), false, (v) => '${v.round()}'),
                    (context.tr('wickets_label'), pa.wickets.toDouble(), pbs.wickets.toDouble(), false, (v) => '${v.round()}'),
                    (context.tr('econ'), pa.economy, pbs.economy, true, (v) => v.toStringAsFixed(1)),
                    (context.tr('catches'), pa.catches.toDouble(), pbs.catches.toDouble(), false, (v) => '${v.round()}'),
                  ])
                    _H2hRow(label: label, a: va, b: vb, lowerWins: low, fmt: fmt, ca: ca, cb: cb),
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(color: C.g50, borderRadius: BorderRadius.circular(8)),
                    child: Text(context.tr('h2h_note'), style: T.inter(11.5, 400, C.muted)),
                  ),
                ]),
              ),
              _gap(),
              ChartCard(
                title: context.tr('runs_last_n', {'n': 10}),
                child: LineChart(series: [
                  LineSeries(runsOf(pbs), cb, endLabel: s.playerName(b!).split(' ').first),
                  LineSeries(runsOf(pa), ca, endLabel: s.playerName(a).split(' ').first),
                ]),
              ),
              _gap(),
              ChartCard(
                title: context.tr('wickets_last_n', {'n': 10}),
                child: LineChart(
                  height: 140,
                  series: [
                    LineSeries(wktsOf(pbs), cb, endLabel: s.playerName(b!).split(' ').first),
                    LineSeries(wktsOf(pa), ca, endLabel: s.playerName(a).split(' ').first),
                  ],
                ),
              ),
            ]),
          ),
      ]),
    );
  }
}

class _ScopeRow extends StatelessWidget {
  final StatsScope value;
  final ValueChanged<StatsScope> onChanged;
  const _ScopeRow({required this.value, required this.onChanged});
  @override
  Widget build(BuildContext context) {
    final y = DateTime.now().year;
    final opts = [(const StatsScope.all(), context.tr('all_cricket')), (StatsScope.all(year: y), '$y')];
    return Row(children: [
      for (final o in opts)
        Padding(
          padding: const EdgeInsetsDirectional.only(end: 8),
          child: InkWell(
            onTap: () => onChanged(o.$1),
            borderRadius: BorderRadius.circular(18),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
              decoration: BoxDecoration(
                color: o.$1 == value ? Colors.white : Colors.white.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(18),
              ),
              child: Text(o.$2, style: T.inter(13, o.$1 == value ? 600 : 500, o.$1 == value ? C.g700 : C.g100)),
            ),
          ),
        ),
    ]);
  }
}

class _H2hRow extends StatelessWidget {
  final String label;
  final double? a, b;
  final bool lowerWins;
  final String Function(double) fmt;
  final Color ca, cb;
  const _H2hRow(
      {required this.label,
      required this.a,
      required this.b,
      required this.lowerWins,
      required this.fmt,
      required this.ca,
      required this.cb});

  @override
  Widget build(BuildContext context) {
    final mx = math.max(a ?? 0, b ?? 0);
    final aw = a != null && (b == null || (lowerWins ? a! < b! : a! > b!));
    final bw = b != null && (a == null || (lowerWins ? b! < a! : b! > a!));
    Widget bar(double? v, Color c, bool win, bool right) => Expanded(
          child: Row(mainAxisAlignment: right ? MainAxisAlignment.start : MainAxisAlignment.end, children: [
            if (right) ...[
              Flexible(
                child: FractionallySizedBox(
                  widthFactor: mx == 0 || v == null ? 0.02 : (v / mx).clamp(0.02, 1.0) * 0.8,
                  child: Container(
                      height: 12,
                      decoration: BoxDecoration(
                          color: c.withValues(alpha: win ? 1 : 0.35), borderRadius: BorderRadius.circular(4))),
                ),
              ),
              const SizedBox(width: 6),
              Text(v == null ? '-' : fmt(v), style: T.inter(13, win ? 700 : 400, C.ink)),
            ] else ...[
              Text(v == null ? '-' : fmt(v), style: T.inter(13, win ? 700 : 400, C.ink)),
              const SizedBox(width: 6),
              Flexible(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: FractionallySizedBox(
                    widthFactor: mx == 0 || v == null ? 0.02 : (v / mx).clamp(0.02, 1.0) * 0.8,
                    child: Container(
                        height: 12,
                        decoration: BoxDecoration(
                            color: c.withValues(alpha: win ? 1 : 0.35), borderRadius: BorderRadius.circular(4))),
                  ),
                ),
              ),
            ],
          ]),
        );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(children: [
        bar(a, ca, aw, false),
        SizedBox(
            width: 78,
            child: Text(label,
                textAlign: TextAlign.center, style: T.inter(11.5, 500, C.muted), overflow: TextOverflow.ellipsis)),
        bar(b, cb, bw, true),
      ]),
    );
  }
}

// ---------------------------------------------------------------- leaderboard extras

/// Top three on steps: second, first, third.
class Podium extends StatelessWidget {
  final List<(String, String, String)> top; // name, value, id
  final void Function(String id)? onTap;
  const Podium({super.key, required this.top, this.onTap});
  @override
  Widget build(BuildContext context) {
    final order = [if (top.length > 1) 1, 0, if (top.length > 2) 2];
    const colors = [C.gold, Color(0xFFDCE3E0), Color(0xFFF0D9C6)];
    const ring = [C.gold, Color(0xFFB8C2BE), Color(0xFFD49A6A)];
    const heights = [118.0, 88.0, 70.0];
    return Row(crossAxisAlignment: CrossAxisAlignment.end, mainAxisAlignment: MainAxisAlignment.center, children: [
      for (final i in order)
        Expanded(
          child: GestureDetector(
            onTap: onTap == null ? null : () => onTap!(top[i].$3),
            child: Column(children: [
              Container(
                decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: ring[i], width: 3)),
                child: Avatar(initialsOf(top[i].$1), size: i == 0 ? 54 : 44,
                    pic: context.read<AppState>().personPic(top[i].$3)),
              ),
              const SizedBox(height: 4),
              Text(top[i].$1,
                  style: T.inter(12.5, 600, C.ink), maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center),
              NumText(top[i].$2, size: 18),
              const SizedBox(height: 4),
              Container(
                height: heights[i],
                margin: const EdgeInsets.symmetric(horizontal: 6),
                decoration: BoxDecoration(
                    color: colors[i], borderRadius: const BorderRadius.vertical(top: Radius.circular(10))),
                alignment: Alignment.topCenter,
                padding: const EdgeInsets.only(top: 8),
                child: Text('${i + 1}', style: T.grotesk(26, 700, C.g900)),
              ),
            ]),
          ),
        ),
    ]);
  }
}

/// Runs added up month by month for the top players of the season.
Widget seasonRace(BuildContext context, List<PlayerStats> top, String Function(String) name) {
  final all = top.expand((p) => p.lines).map((l) => DateTime(l.match.startsAt.year, l.match.startsAt.month)).toSet().toList()
    ..sort();
  if (all.length < 2) return const SizedBox.shrink();
  final months = lastN(all, 8);
  final series = <LineSeries>[];
  for (var k = 0; k < top.length && k < 3; k++) {
    final p = top[k];
    final vals = <double>[];
    for (final mth in months) {
      final upto = p.lines
          .where((l) => l.batted && !DateTime(l.match.startsAt.year, l.match.startsAt.month).isAfter(mth))
          .fold<int>(0, (a, l) => a + l.runs);
      vals.add(upto.toDouble());
    }
    series.add(LineSeries(vals, [const Color(0xFF157A5C), ChartColors.blue, ChartColors.purple][k],
        endLabel: '${name(p.playerId).split(' ').first} ${vals.last.round()}', width: 2.2));
  }
  return ChartCard(
    title: context.tr('season_race'),
    trailing: context.tr('top_three'),
    child: LineChart(series: series, labels: [for (final m in months) DateFormat('MMM').format(m)], dots: false),
  );
}

// ---------------------------------------------------------------- team stats

class TeamStatsScreen extends StatefulWidget {
  final String teamId;
  const TeamStatsScreen({super.key, required this.teamId});
  @override
  State<TeamStatsScreen> createState() => _TeamStatsScreenState();
}

class _TeamStatsScreenState extends State<TeamStatsScreen> {
  StatsScope scope = const StatsScope.all();

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final t = s.team(widget.teamId);
    if (t == null) return const Scaffold();
    final ts = teamStats(s.data.matches, t.id, t.name, scope: scope);
    final squad = {for (final p in s.squadOf(t.id, includeInactive: true)) p.id};
    final pstats = s.stats(scope).values.where((p) => squad.contains(p.playerId)).toList()
      ..sort((a, b) => b.runs.compareTo(a.runs));
    final teamRuns = pstats.fold<int>(0, (a, p) => a + p.runs);
    final top4 = pstats.take(4).toList();
    final others = teamRuns - top4.fold<int>(0, (a, p) => a + p.runs);
    final totals = lastN(ts.totals, 10);
    final (bfW, bfP) = ts.battingFirst;
    final (chW, chP) = ts.chasing;
    final hi = ts.best(true), lo = ts.best(false), big = ts.biggestWinByRuns;
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('team_stats_of', {'team': t.name}))),
      body: ListView(children: [
        Container(
          color: C.g700,
          padding: const EdgeInsets.fromLTRB(14, 4, 14, 14),
          child: _ScopeRow(value: scope, onChanged: (v) => setState(() => scope = v)),
        ),
        if (ts.played == 0)
          EmptyState(icon: Icons.insights_outlined, title: context.tr('no_stats_yet'), subtitle: context.tr('no_stats_sub'))
        else
          Padding(
            padding: const EdgeInsets.all(14),
            child: Column(children: [
              ChartCard(
                title: context.tr('results'),
                trailing: context.tr('n_matches', {'n': ts.played}),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  DonutChart(
                    slices: [
                      Slice(context.tr('won'), ts.won, ChartColors.green),
                      Slice(context.tr('lost'), ts.lost, ChartColors.orange),
                      if (ts.other > 0) Slice(context.tr('tie_nr'), ts.other, ChartColors.purple),
                    ],
                    center: '${((ts.winRate ?? 0) * 100).round()}%',
                    sub: context.tr('win_rate'),
                  ),
                  const SizedBox(height: 10),
                  Row(children: [
                    for (final r in ts.form.take(10))
                      Expanded(
                        child: Container(
                          margin: const EdgeInsets.symmetric(horizontal: 2),
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          decoration: BoxDecoration(
                            color: r == 'W' ? C.g100 : r == 'L' ? C.overBg : C.voidBg,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          alignment: Alignment.center,
                          child: Text(r, style: T.grotesk(13, 700, r == 'W' ? C.g700 : r == 'L' ? C.overFg : C.muted)),
                        ),
                      ),
                  ]),
                  const SizedBox(height: 6),
                  Text(context.tr('newest_left'), style: T.inter(11.5, 500, C.muted)),
                ]),
              ),
              _gap(),
              ChartCard(
                title: context.tr('bat_first_vs_chase'),
                sub: context.tr('win_rate'),
                child: HBars(
                  labelWidth: 100,
                  rows: [
                    (context.tr('batting_first'), context.tr('n_matches', {'n': bfP}), bfP == 0 ? 0 : bfW * 100 / bfP, null),
                    (context.tr('chasing'), context.tr('n_matches', {'n': chP}), chP == 0 ? 0 : chW * 100 / chP, ChartColors.blue),
                  ],
                  max: 100,
                  fmt: (v) => '${v.round()}%',
                ),
              ),
              if (totals.isNotEmpty) ...[
                _gap(),
                ChartCard(
                  title: context.tr('runs_per_match'),
                  trailing: context.tr('last_n', {'n': totals.length}),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    BarChart(
                      values: [for (final x in totals) x.$2.toDouble()],
                      labels: [
                        for (final x in totals)
                          () {
                            final side = x.$1.teamAId == t.id || x.$1.teamA == t.name ? 'A' : 'B';
                            final o = x.$1.team(x.$1.other(side));
                            return o.length <= 3 ? o : o.substring(0, 3);
                          }(),
                      ],
                      highlight: (i) => !totals[i].$3,
                      highlightColor: ChartColors.orange,
                    ),
                    const SizedBox(height: 6),
                    Wrap(spacing: 14, children: [
                      LegendDot(ChartColors.green, context.tr('won')),
                      LegendDot(ChartColors.orange, context.tr('lost')),
                    ]),
                  ]),
                ),
              ],
              if (teamRuns > 0) ...[
                _gap(),
                ChartCard(
                  title: context.tr('who_scores'),
                  sub: context.tr('share_of_runs', {'n': teamRuns}),
                  child: StackBar(parts: [
                    for (var i = 0; i < top4.length; i++)
                      Slice(s.playerName(top4[i].playerId).split(' ').first, top4[i].runs, ChartColors.series[i]),
                    if (others > 0) Slice(context.tr('others'), others, ChartColors.grey),
                  ]),
                ),
              ],
              _gap(),
              ChartCard(
                title: context.tr('team_records'),
                child: _Kv([
                  if (hi != null) (context.tr('highest_total'), '${hi.$1} vs ${hi.$2}'),
                  if (lo != null) (context.tr('lowest_total'), '${lo.$1} vs ${lo.$2}'),
                  if (big != null && big > 0) (context.tr('biggest_win'), context.tr('by_n_runs', {'n': big})),
                  (context.tr('won'), '${ts.won} / ${ts.played}'),
                ]),
              ),
            ]),
          ),
      ]),
    );
  }
}
