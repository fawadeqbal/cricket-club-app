import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../data/app_state.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../services/app_links.dart';
import '../../services/export_service.dart';
import '../../stats/stats.dart';
import '../../stats/tournament_report.dart';
import '../../theme/tokens.dart';
import '../../tournament/bracket.dart';
import '../../widgets/ds.dart';
import '../../widgets/pro_gate.dart';
import '../matches/scorecard_screen.dart';

TournamentReport _report(AppState s, Tournament t) => TournamentReport(t, s.stats(StatsScope.tournament(t.id)),
    playerName: s.playerName, teamOf: s.teamNameOf);

/// Share sheet used by both reports: WhatsApp text or a PDF (Pro).
Future<void> _share(BuildContext context, String title, String Function() text, Future<(Uint8List, String)> Function() pdf) async {
  final choice = await showAppSheet<String>(
    context,
    Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(title, style: T.h2),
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
    await ExportService.whatsapp(withAppLink(context.read<AppState>().lang, text(), 'tournament_report'));
  } else if (choice == 'pdf' && await requirePro(context, 'exports')) {
    final (bytes, name) = await pdf();
    final f = await ExportService.save(bytes, name);
    await ExportService.shareFile(f, mime: 'application/pdf');
  }
}

String _file(String s) => s.replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_');

/// Whole-tournament report: summary, points table, results, batting,
/// bowling and every player's numbers. Exports to PDF and WhatsApp.
class TournamentReportScreen extends StatelessWidget {
  final String tournamentId;
  const TournamentReportScreen({super.key, required this.tournamentId});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final t = s.data.tournaments.firstWhere((x) => x.id == tournamentId);
    final r = _report(s, t);
    return DefaultTabController(
      length: 4,
      child: Scaffold(
        appBar: AppBar(
          title: Text(context.tr('tournament_report')),
          actions: [
            AppMenuButton<String>(
              onSelected: (_) => _share(context, context.tr('share_report'), r.whatsappText,
                  () async => (await ExportService.tournamentPdf(r), '${_file(t.name)}_report.pdf')),
              items: [AppMenuItem(value: 'share', icon: Icons.ios_share, label: context.tr('share_report'))],
            ),
          ],
          bottom: GreenTabs([
            context.tr('tab_summary'),
            context.tr('tab_batting'),
            context.tr('tab_bowling'),
            context.tr('tab_players'),
          ]),
        ),
        body: TabBarView(children: [
          _Summary(r: r),
          _Batting(r: r),
          _Bowling(r: r),
          _Players(r: r),
        ]),
      ),
    );
  }
}

Widget _noPlayerStats(BuildContext context) =>
    EmptyState(icon: Icons.bar_chart, title: context.tr('no_data_yet'), subtitle: context.tr('tour_stats_empty'));

class _Summary extends StatelessWidget {
  final TournamentReport r;
  const _Summary({required this.r});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final t = r.t;
    final ch = r.championId, ru = r.runnerUpId;
    final hs = r.highestTotal, ls = r.lowestTotal, hi = r.highestScore, bf = r.bestFigures;
    String vs(PlayerMatch l) => '${context.tr('vs')} ${l.match.team(l.match.other(l.side))}';

    Widget tile(String label, String value) => Expanded(
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: C.line)),
            child: Column(children: [
              Text(value, style: T.grotesk(22, 700, C.ink)),
              const SizedBox(height: 2),
              Text(label, style: T.inter(12, 500, C.muted), textAlign: TextAlign.center),
            ]),
          ),
        );

    final records = <(String, String, String)>[
      if (hs != null) (context.tr('highest_total'), '${hs.score} (${hs.overs})', '${t.teamName(hs.teamId)} ${context.tr('vs')} ${t.teamName(hs.oppId)}'),
      if (ls != null && ls != hs) (context.tr('lowest_total'), '${ls.score} (${ls.overs})', '${t.teamName(ls.teamId)} ${context.tr('vs')} ${t.teamName(ls.oppId)}'),
      if (hi != null) (context.tr('highest_score'), hi.battingLine, '${s.playerName(hi.playerId)} ${vs(hi)}'),
      if (bf != null) (context.tr('best_bowling'), '${bf.wickets}/${bf.bowlRuns}', '${s.playerName(bf.playerId)} ${vs(bf)}'),
    ];

    final results = List.of(r.done)..sort((a, b) => b.startsAt.compareTo(a.startsAt));

    return ListView(padding: const EdgeInsets.only(bottom: 32), children: [
      if (ch != null)
        Container(
          margin: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: C.g900, borderRadius: BorderRadius.circular(12)),
          child: Row(children: [
            const Icon(Icons.emoji_events, color: C.gold, size: 36),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(context.tr('champions'), style: T.inter(12, 600, C.tabInactive)),
                Text(t.teamName(ch), style: T.grotesk(22, 700, Colors.white)),
                if (ru != null) Text('${context.tr('runners_up')}: ${t.teamName(ru)}', style: T.inter(13, 500, C.tabInactive)),
              ]),
            ),
          ]),
        ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
        child: Column(children: [
          Row(children: [
            tile(context.tr('matches'), '${r.matchesPlayed}/${r.matchesTotal}'),
            const SizedBox(width: 8),
            tile(context.tr('runs_total'), '${r.totalRuns}'),
            const SizedBox(width: 8),
            tile(context.tr('wickets_total'), '${r.totalWickets}'),
          ]),
          if (r.hasPlayerStats) ...[
            const SizedBox(height: 8),
            Row(children: [
              tile('4s', '${r.totalFours}'),
              const SizedBox(width: 8),
              tile('6s', '${r.totalSixes}'),
              const SizedBox(width: 8),
              tile('50s / 100s', '${r.fifties} / ${r.hundreds}'),
            ]),
          ],
        ]),
      ),
      if (records.isNotEmpty) ...[
        const SizedBox(height: 16),
        SectionBand(context.tr('records')),
        for (final (label, value, who) in records)
          ListRow(title: label, subtitle: who, trailing: Text(value, style: T.grotesk(15, 700, C.ink))),
      ],
      if (r.hasPlayerStats) ...[
        SectionBand(context.tr('tournament_awards')),
        for (final (key, label) in [
          ('pot', context.tr('player_of_tournament')),
          ('top_runs', context.tr('top_run_scorer')),
          ('top_wickets', context.tr('top_wicket_taker')),
          ('most_sixes', context.tr('most_sixes')),
        ])
          if (r.awardPlayer(key) != null)
            ListRow(
              leading: const Icon(Icons.emoji_events_outlined, color: C.g700),
              title: s.playerName(r.awardPlayer(key)!),
              subtitle: label,
              onTap: () => _openPlayer(context, t, r.awardPlayer(key)!),
            ),
      ],
      for (final g in t.groups)
        if (t.fixtures.any((f) => f.stage == 'group' && f.group == g)) ...[
          SectionBand(t.groups.length > 1 ? '${context.tr('points_table')} · ${context.tr('group')} $g' : context.tr('points_table')),
          DsTable(
            header: const ['Team', 'P', 'W', 'L', 'Pts', 'NRR'],
            flex: const [4, 1, 1, 1, 1, 2],
            rows: [
              for (final (i, x) in standings(t, g).indexed)
                [
                  '${i + 1}  ${x.team.name}',
                  '${x.p}',
                  '${x.w}',
                  '${x.l}',
                  '${x.pts}',
                  '${x.tally.nrr >= 0 ? '+' : '−'}${x.tally.nrr.abs().toStringAsFixed(3)}',
                ]
            ],
          ),
        ],
      SectionBand(context.tr('results')),
      if (results.isEmpty)
        Padding(padding: const EdgeInsets.all(16), child: Text(context.tr('no_data_yet'), style: T.sub)),
      for (final f in results)
        ListRow(
          title: r.resultLine(f),
          subtitle:
              '${f.stage == 'group' ? (t.groups.length > 1 ? '${context.tr('group')} ${f.group}' : context.tr('league')) : shortStage(t, f)} · ${DateFormat('d MMM', s.lang).format(f.startsAt)}',
          titleStyle: T.inter(14, 500, C.ink),
          onTap: f.matchId != null && s.data.matches.any((m) => m.id == f.matchId)
              ? () => Navigator.push(context, MaterialPageRoute(builder: (_) => ScorecardScreen(matchId: f.matchId!)))
              : null,
        ),
    ]);
  }
}

void _openPlayer(BuildContext context, Tournament t, String playerId) => Navigator.push(context,
    MaterialPageRoute(builder: (_) => PlayerTournamentReportScreen(tournamentId: t.id, playerId: playerId)));

class _Batting extends StatelessWidget {
  final TournamentReport r;
  const _Batting({required this.r});
  @override
  Widget build(BuildContext context) {
    final l = r.batting;
    if (l.isEmpty) return _noPlayerStats(context);
    return ListView(padding: const EdgeInsets.only(bottom: 32), children: [
      DsTable(
        header: const ['Batsman', 'Inn', 'R', 'HS', 'Avg', 'SR'],
        flex: const [4, 1, 1, 1, 2, 2],
        subtitles: [for (final p in l) r.teamOf(p.playerId)],
        rows: [
          for (final p in l)
            [r.playerName(p.playerId), '${p.innings}', '${p.runs}', p.best, fmt1(p.average), p.strikeRate.toStringAsFixed(1)]
        ],
      ),
      Padding(
        padding: const EdgeInsets.all(16),
        child: Text(context.tr('report_tap_players'), style: T.sub),
      ),
    ]);
  }
}

class _Bowling extends StatelessWidget {
  final TournamentReport r;
  const _Bowling({required this.r});
  @override
  Widget build(BuildContext context) {
    final l = r.bowling;
    if (l.isEmpty) return _noPlayerStats(context);
    return ListView(padding: const EdgeInsets.only(bottom: 32), children: [
      DsTable(
        header: const ['Bowler', 'O', 'W', 'Best', 'Avg', 'Econ'],
        flex: const [4, 1, 1, 2, 2, 2],
        subtitles: [for (final p in l) r.teamOf(p.playerId)],
        rows: [
          for (final p in l)
            [r.playerName(p.playerId), p.oversText, '${p.wickets}', p.bestBowling, fmt1(p.bowlAverage), fmt2(p.economy)]
        ],
      ),
      if (r.fielding.isNotEmpty) ...[
        SectionBand(context.tr('fielding')),
        DsTable(
          header: const ['Fielder', 'Ct', 'St', 'RO'],
          flex: const [4, 1, 1, 1],
          rows: [
            for (final p in r.fielding) [r.playerName(p.playerId), '${p.catches}', '${p.stumpings}', '${p.runOuts}']
          ],
        ),
      ],
    ]);
  }
}

class _Players extends StatefulWidget {
  final TournamentReport r;
  const _Players({required this.r});
  @override
  State<_Players> createState() => _PlayersState();
}

class _PlayersState extends State<_Players> {
  String q = '';
  @override
  Widget build(BuildContext context) {
    final r = widget.r;
    final all = r.stats.values.toList()..sort((a, b) => b.points.compareTo(a.points));
    if (all.isEmpty) return _noPlayerStats(context);
    final l = all.where((p) => q.isEmpty || r.playerName(p.playerId).toLowerCase().contains(q.toLowerCase())).toList();
    return ListView(padding: const EdgeInsets.only(bottom: 32), children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
        child: TextField(
          decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: context.tr('search_player')),
          onChanged: (v) => setState(() => q = v),
        ),
      ),
      for (final p in l)
        ListRow(
          leading: Avatar(initialsOf(r.playerName(p.playerId)), pic: context.read<AppState>().personPic(p.playerId)),
          title: r.playerName(p.playerId),
          subtitle: [
            r.teamOf(p.playerId),
            if (p.innings > 0) '${p.runs} runs',
            if (p.wickets > 0) '${p.wickets} wkts',
          ].where((x) => x.isNotEmpty).join(' · '),
          trailing: const Icon(Icons.chevron_right, color: C.muted),
          onTap: () => _openPlayer(context, r.t, p.playerId),
        ),
    ]);
  }
}

/// One player's tournament: batting, bowling, fielding and match by match.
class PlayerTournamentReportScreen extends StatelessWidget {
  final String tournamentId, playerId;
  const PlayerTournamentReportScreen({super.key, required this.tournamentId, required this.playerId});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final t = s.data.tournaments.firstWhere((x) => x.id == tournamentId);
    final stats = s.stats(StatsScope.tournament(t.id));
    final id = s.resolve(playerId);
    final p = stats[id];
    final name = s.playerName(id);
    if (p == null) {
      return Scaffold(appBar: AppBar(title: Text(name)), body: _noPlayerStats(context));
    }
    final r = PlayerTournamentReport(t, p, name: name, team: s.teamNameOf(id));

    Widget grid(List<(String, String)> cells) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: LayoutBuilder(builder: (context, c) {
            final w = (c.maxWidth - 24) / 4;
            return Wrap(spacing: 8, runSpacing: 8, children: [
              for (final (label, value) in cells)
                Container(
                  width: w,
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(10), border: Border.all(color: C.line)),
                  child: Column(children: [
                    Text(value, style: T.grotesk(17, 700, C.ink)),
                    Text(label, style: T.inter(11, 500, C.muted)),
                  ]),
                ),
            ]);
          }),
        );

    return Scaffold(
      appBar: AppBar(
        title: Text(name),
        actions: [
          AppMenuButton<String>(
            onSelected: (_) => _share(context, context.tr('share_report'), r.whatsappText,
                () async => (await ExportService.playerTournamentPdf(r), '${_file(name)}_${_file(t.name)}.pdf')),
            items: [AppMenuItem(value: 'share', icon: Icons.ios_share, label: context.tr('share_report'))],
          ),
        ],
      ),
      body: ListView(padding: const EdgeInsets.only(bottom: 32), children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Row(children: [
            Avatar(initialsOf(name), size: 48, pic: s.personPic(playerId)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(name, style: T.h2),
                Text('${r.team.isEmpty ? '' : '${r.team} · '}${t.name}', style: T.sub),
              ]),
            ),
          ]),
        ),
        SectionBand(context.tr('batting')),
        grid([
          ('M', '${p.matches}'),
          ('Inn', '${p.innings}'),
          ('Runs', '${p.runs}'),
          ('HS', p.best),
          ('Avg', fmt1(p.average)),
          ('SR', p.strikeRate.toStringAsFixed(1)),
          ('4s', '${p.fours}'),
          ('6s', '${p.sixes}'),
        ]),
        SectionBand(context.tr('bowling')),
        grid([
          ('Overs', p.oversText),
          ('Wkts', '${p.wickets}'),
          ('Best', p.bestBowling),
          ('Econ', fmt2(p.economy)),
          ('Avg', fmt1(p.bowlAverage)),
          ('SR', fmt1(p.bowlStrikeRate)),
          ('Mdns', '${p.maidens}'),
          ('Runs', '${p.bowlRuns}'),
        ]),
        SectionBand(context.tr('fielding')),
        grid([
          ('Catches', '${p.catches}'),
          ('Stumpings', '${p.stumpings}'),
          ('Run outs', '${p.runOuts}'),
          ('Points', '${p.points}'),
        ]),
        SectionBand(context.tr('match_by_match')),
        for (final l in r.matches)
          ListRow(
            title: '${context.tr('vs')} ${l.match.team(l.match.other(l.side))}',
            subtitle: '${DateFormat('d MMM', s.lang).format(l.match.startsAt)} · ${l.summary}',
            trailing: const Icon(Icons.chevron_right, color: C.muted),
            onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ScorecardScreen(matchId: l.match.id))),
          ),
      ]),
    );
  }
}
