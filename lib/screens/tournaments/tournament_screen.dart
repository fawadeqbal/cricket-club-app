import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../data/app_state.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../theme/tokens.dart';
import '../../public/share_sheet.dart';
import '../../widgets/ds.dart';
import '../../widgets/pro_gate.dart';
import '../matches/new_match_screen.dart';
import '../../stats/stats.dart';
import '../matches/awards_screens.dart';
import '../matches/scorecard_screen.dart';
import '../players/player_screens.dart';
import '../../data/seed.dart' show newId;
import '../../tournament/bracket.dart';
import 'overs_picker.dart';
import 'tournament_report_screen.dart';

class TournamentScreen extends StatefulWidget {
  final String tournamentId;
  const TournamentScreen({super.key, required this.tournamentId});
  @override
  State<TournamentScreen> createState() => _TournamentScreenState();
}

class _TournamentScreenState extends State<TournamentScreen> {
  String filter = 'all';

  @override
  void initState() {
    super.initState();
    // Older tournaments get their missing knockout rounds, and teams that
    // have qualified are filled in.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final s = context.read<AppState>();
      final t = s.tournament(widget.tournamentId);
      if (t != null && t.organiser && (upgradeBracket(t, newId: newId) | resolveBracket(t))) s.saveTournament(t);
    });
  }

  Future<void> _changeOvers(AppState s, Tournament t) async {
    var v = t.overs;
    final ok = await showAppSheet<bool>(
      context,
      StatefulBuilder(
        builder: (context, set) => Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 24 + MediaQuery.of(context).viewInsets.bottom),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(context.tr('change_overs'), style: T.h2),
            const SizedBox(height: 4),
            Text(context.tr('change_overs_sub'), style: T.sub),
            const SizedBox(height: 12),
            OversPicker(value: v, onChanged: (x) => set(() => v = x)),
            const SizedBox(height: 16),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(context.tr('save'))),
          ]),
        ),
      ),
    );
    if (ok == true && v >= 1 && v <= 50 && v != t.overs) {
      t.overs = v;
      await s.saveTournament(t);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final t = s.data.tournaments.firstWhere((x) => x.id == widget.tournamentId);
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: Text(t.name),
          actions: [
            IconButton(
              tooltip: context.tr('tournament_report'),
              icon: const Icon(Icons.summarize_outlined),
              onPressed: () => Navigator.push(
                  context, MaterialPageRoute(builder: (_) => TournamentReportScreen(tournamentId: t.id))),
            ),
            IconButton(
              tooltip: context.tr('share_link'),
              icon: const Icon(Icons.link),
              onPressed: () => showTournamentShare(context, t),
            ),
            IconButton(
              tooltip: context.tr('tournament_awards'),
              icon: const Icon(Icons.emoji_events_outlined),
              onPressed: () => Navigator.push(
                  context, MaterialPageRoute(builder: (_) => TournamentAwardsScreen(tournamentId: t.id))),
            ),
            if (t.organiser)
              AppMenuButton<String>(
                onSelected: (v) {
                  if (v == 'overs') _changeOvers(s, t);
                },
                items: [
                  AppMenuItem(value: 'overs', icon: Icons.tune, label: context.tr('change_overs')),
                ],
              ),
          ],
          bottom: GreenTabs([context.tr('fixtures'), context.tr('table'), context.tr('stats')]),
        ),
        body: TabBarView(children: [_fixtures(context, s, t), _table(context, s, t), _stats(context, s, t)]),
      ),
    );
  }

  Widget _fixtures(BuildContext context, AppState s, Tournament t) {
    final filters = [
      ('all', context.tr('all')),
      for (final g in t.groups) (g, '${context.tr('group')} $g'),
      if (t.fixtures.any((f) => f.stage != 'group')) ('ko', context.tr('knockout')),
    ];
    final list = t.fixtures.where((f) {
      if (filter == 'all') return true;
      if (filter == 'ko') return f.stage != 'group';
      return f.stage == 'group' && f.group == filter;
    }).toList()
      ..sort((a, b) => a.startsAt.compareTo(b.startsAt));
    final byDay = <String, List<Fixture>>{};
    for (final f in list) {
      byDay.putIfAbsent(DateFormat('EEE d MMM', s.lang).format(f.startsAt), () => []).add(f);
    }
    // Two matches on the same ground at the same time clash.
    final clashes = <String>{};
    for (final a in t.fixtures) {
      for (final b in t.fixtures) {
        if (a.id != b.id && a.ground.isNotEmpty && a.ground == b.ground && a.startsAt == b.startsAt) {
          clashes.add(a.id);
        }
      }
    }
    return ListView(padding: const EdgeInsets.all(16), children: [
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: [
          for (final (k, label) in filters)
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 8),
              child: AppChip(label: label, selected: filter == k, onTap: () => setState(() => filter = k)),
            ),
        ]),
      ),
      for (final day in byDay.entries) ...[
        const SizedBox(height: 14),
        SectionLabel(day.key),
        const SizedBox(height: 8),
        ListGroup(children: [
          for (final f in day.value) _fixtureRow(context, s, t, f, clashes.contains(f.id)),
        ]),
      ],
    ]);
  }

  Widget _fixtureRow(BuildContext context, AppState s, Tournament t, Fixture f, bool clash) {
    final a = f.teamA.isNotEmpty ? t.teamName(f.teamA) : f.srcA.isNotEmpty ? describeSource(t, f.srcA) : context.tr('tbd');
    final b = f.teamB.isNotEmpty ? t.teamName(f.teamB) : f.srcB.isNotEmpty ? describeSource(t, f.srcB) : context.tr('tbd');
    final pending = f.teamA.isEmpty || f.teamB.isEmpty;
    final stage = stageName(context, t, f);
    String sc(int r, int w, int balls) => balls == 0 && r == 0 ? '' : '$r/$w (${balls ~/ 6}${balls % 6 == 0 ? '' : '.${balls % 6}'})';
    String? sub;
    if (needsDecider(f)) {
      sub = '${context.tr('ko_level')} · $stage';
    } else if (f.status == 'done') {
      sub = f.winner == 'tie'
          ? context.tr('tie')
          : f.winner == 'nr'
              ? context.tr('no_result')
              : '${t.teamName(f.winner ?? '')} ${context.tr('won_by')} · $stage';
    } else {
      sub = '${f.ground.isEmpty ? '' : '${f.ground} · '}$stage';
    }
    return InkWell(
      onTap: () => _open(context, s, t, f),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
              width: 64,
              child: Text(DateFormat.jm(s.lang).format(f.startsAt), style: T.inter(13, 600, C.muted))),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: Text(a, style: f.teamA.isEmpty ? T.inter(15, 500, C.muted) : T.title)),
                Text(sc(f.aRuns, f.aWkts, f.aBalls), style: T.grotesk(14, 700, C.ink)),
              ]),
              Row(children: [
                Expanded(child: Text(b, style: f.teamB.isEmpty ? T.inter(15, 500, C.muted) : T.title)),
                Text(sc(f.bRuns, f.bWkts, f.bBalls), style: T.grotesk(14, 700, C.ink)),
              ]),
              Text(sub, style: needsDecider(f) ? T.inter(13, 600, C.warn) : T.sub),
              if (pending && f.stage != 'group' && f.status == 'scheduled')
                Text(context.tr('ko_waiting'), style: T.help),
              if (clash) Text('Ground clash: two matches at the same time', style: T.err),
            ]),
          ),
          const SizedBox(width: 8),
          if (needsDecider(f))
            const StatusBadge('PICK', BadgeKind.due)
          else if (f.status == 'done')
            const StatusBadge('DONE', BadgeKind.paid)
          else if (f.status == 'live')
            const StatusBadge.live()
          else if (clash)
            const StatusBadge('CLASH', BadgeKind.over),
        ]),
      ),
    );
  }

  Future<void> _open(BuildContext context, AppState s, Tournament t, Fixture f) async {
    if (needsDecider(f) && t.organiser) {
      await showAppSheet(context, _DeciderSheet(t: t, f: f));
      return;
    }
    if (f.matchId != null && s.data.matches.any((m) => m.id == f.matchId)) {
      Navigator.push(context, MaterialPageRoute(builder: (_) => ScorecardScreen(matchId: f.matchId!)));
      return;
    }
    if (f.teamA.isEmpty || f.teamB.isEmpty) return;
    final choice = await showAppSheet<String>(
      context,
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('${t.teamName(f.teamA)} ${context.tr('vs')} ${t.teamName(f.teamB)}', style: T.h2),
          const SizedBox(height: 12),
          ListGroup(children: [
            ListRow(
                leading: const IconCircle(Icons.sports_cricket),
                title: context.tr('score_this'),
                onTap: () => Navigator.pop(context, 'score')),
            ListRow(
                leading: const IconCircle(Icons.edit_note),
                title: context.tr('enter_result'),
                onTap: () => Navigator.pop(context, 'result')),
            ListRow(
                leading: const IconCircle(Icons.schedule),
                title: 'Reschedule',
                onTap: () => Navigator.pop(context, 'move')),
          ]),
        ]),
      ),
    );
    if (!context.mounted) return;
    if (choice == 'score') {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => NewMatchScreen(
            tournamentId: t.id,
            fixtureId: f.id,
            teamA: t.teamName(f.teamA),
            teamB: t.teamName(f.teamB),
            overs: t.overs,
          ),
        ),
      );
    } else if (choice == 'result') {
      await showAppSheet(context, _ResultSheet(t: t, f: f));
    } else if (choice == 'move') {
      final d = await showDatePicker(
          context: context,
          initialDate: f.startsAt,
          firstDate: DateTime.now().subtract(const Duration(days: 365)),
          lastDate: DateTime.now().add(const Duration(days: 365)));
      if (d == null || !context.mounted) return;
      final tm = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(f.startsAt));
      f.startsAt = DateTime(d.year, d.month, d.day, tm?.hour ?? f.startsAt.hour, tm?.minute ?? f.startsAt.minute);
      await s.saveTournament(t);
    }
  }

  Widget _table(BuildContext context, AppState s, Tournament t) {
    final hasKo = t.fixtures.any((f) => f.stage != 'group');
    return ListView(children: [
      for (final g in t.groups) ...[
        if (t.groups.length > 1) SectionBand('${context.tr('group')} $g'),
        DsTable(
          header: const ['Team', 'P', 'W', 'L', 'NR', 'Pts', 'NRR'],
          flex: const [4, 1, 1, 1, 1, 1, 2],
          rows: [
            for (final (i, r) in standings(t, g).indexed)
              [
                '${i + 1}  ${r.team.name}',
                '${r.p}',
                '${r.w}',
                '${r.l}',
                '${r.nr + r.t}',
                '${r.pts}',
                '${r.tally.nrr >= 0 ? '+' : '−'}${r.tally.nrr.abs().toStringAsFixed(3)}',
              ]
          ],
        ),
      ],
      Padding(
        padding: const EdgeInsets.all(16),
        child: Text(context.tr('points_note'), style: T.sub),
      ),
      if (hasKo)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: AppCard(
            onTap: () async {
              if (await requirePro(context, 'brackets') && context.mounted) {
                Navigator.push(context, MaterialPageRoute(builder: (_) => _BracketScreen(t: t)));
              }
            },
            child: Row(children: [
              const IconCircle(Icons.account_tree_outlined),
              const SizedBox(width: 12),
              Expanded(child: Text(context.tr('knockout_bracket'), style: T.title)),
              if (!s.can('brackets')) const StatusBadge.pro() else const Icon(Icons.chevron_right),
            ]),
          ),
        ),
      const SizedBox(height: 24),
    ]);
  }

  Widget _stats(BuildContext context, AppState s, Tournament t) {
    final st = s.stats(StatsScope.tournament(t.id));
    void open(Widget w) => Navigator.push(context, MaterialPageRoute(builder: (_) => w));
    final reportCard = Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: AppCard(
        onTap: () => open(TournamentReportScreen(tournamentId: t.id)),
        child: Row(children: [
          const Icon(Icons.summarize_outlined, color: C.g700),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(context.tr('tournament_report'), style: T.title),
              Text(context.tr('tournament_report_sub'), style: T.sub),
            ]),
          ),
          const Icon(Icons.chevron_right, color: C.muted),
        ]),
      ),
    );
    if (st.isEmpty) {
      return ListView(children: [
        reportCard,
        EmptyState(icon: Icons.bar_chart, title: context.tr('stats'), subtitle: context.tr('tour_stats_empty')),
      ]);
    }
    Widget board(String title, Board b, String Function(PlayerStats) value) {
      final rows = leaderboard(st, b).take(5).toList();
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SectionBand(title),
        if (rows.isEmpty)
          Padding(padding: const EdgeInsets.all(16), child: Text(context.tr('no_data_yet'), style: T.sub))
        else
          for (final (i, p) in rows.indexed)
            ListRow(
              leading: SizedBox(width: 24, child: Text('${i + 1}', style: T.grotesk(15, 700, C.g700))),
              title: s.playerName(p.playerId),
              subtitle: s.teamNameOf(p.playerId),
              trailing: Text(value(p), style: T.grotesk(15, 700, C.ink)),
              onTap: () => open(PlayerProfileScreen(playerId: p.playerId)),
            ),
      ]);
    }

    return ListView(padding: const EdgeInsets.only(bottom: 24), children: [
      reportCard,
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
        child: AppCard(
          onTap: () => open(TournamentAwardsScreen(tournamentId: t.id)),
          child: Row(children: [
            const Icon(Icons.emoji_events, color: C.g700),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(context.tr('tournament_awards'), style: T.title),
                Text(t.awardsPublished ? context.tr('awards_published') : context.tr('awards_draft'), style: T.sub),
              ]),
            ),
            const Icon(Icons.chevron_right, color: C.muted),
          ]),
        ),
      ),
      board(context.tr('top_run_scorers'), Board.runs, (p) => '${p.runs}'),
      board(context.tr('top_wicket_takers'), Board.wickets, (p) => '${p.wickets}'),
      board(context.tr('most_sixes'), Board.sixes, (p) => '${p.sixes}'),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        child: OutlinedButton.icon(
          icon: const Icon(Icons.leaderboard_outlined),
          label: Text(context.tr('all_leaderboards')),
          onPressed: () => open(LeaderboardsScreen(initial: StatsScope.tournament(t.id))),
        ),
      ),
    ]);
  }
}

class _ResultSheet extends StatefulWidget {
  final Tournament t;
  final Fixture f;
  const _ResultSheet({required this.t, required this.f});
  @override
  State<_ResultSheet> createState() => _ResultSheetState();
}

class _ResultSheetState extends State<_ResultSheet> {
  late final ar = TextEditingController(text: '${widget.f.aRuns}');
  late final aw = TextEditingController(text: '${widget.f.aWkts}');
  late final ao = TextEditingController(text: _ov(widget.f.aBalls, widget.t.overs));
  late final br = TextEditingController(text: '${widget.f.bRuns}');
  late final bw = TextEditingController(text: '${widget.f.bWkts}');
  late final bo = TextEditingController(text: _ov(widget.f.bBalls, widget.t.overs));
  String outcome = 'normal';
  String? through;

  static String _ov(int balls, int overs) =>
      balls == 0 ? '$overs' : '${balls ~/ 6}${balls % 6 == 0 ? '' : '.${balls % 6}'}';

  int _balls(String s) {
    final p = s.trim().split('.');
    return (int.tryParse(p[0]) ?? 0) * 6 + (p.length > 1 ? int.tryParse(p[1]) ?? 0 : 0);
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.t, f = widget.f;
    Widget line(String team, TextEditingController r, TextEditingController w, TextEditingController o) =>
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Row(children: [
            Expanded(flex: 3, child: Text(team, style: T.title)),
            Expanded(flex: 2, child: TextField(controller: r, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Runs'))),
            const SizedBox(width: 6),
            Expanded(flex: 2, child: TextField(controller: w, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Wkts'))),
            const SizedBox(width: 6),
            Expanded(flex: 2, child: TextField(controller: o, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Ov'))),
          ]),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(context.tr('enter_result'), style: T.h2),
        const SizedBox(height: 12),
        ChoiceChips<String>(
          value: outcome,
          onChanged: (v) => setState(() => outcome = v),
          options: [('normal', 'Played'), ('nr', context.tr('no_result'))],
        ),
        const SizedBox(height: 12),
        if (outcome == 'normal') ...[
          line(t.teamName(f.teamA), ar, aw, ao),
          line(t.teamName(f.teamB), br, bw, bo),
        ],
        if (isKnockout(f)) ...[
          Text(context.tr('ko_if_level'), style: T.sub),
          const SizedBox(height: 8),
          ChoiceChips<String>(
            value: through,
            onChanged: (v) => setState(() => through = v),
            options: [(f.teamA, t.teamName(f.teamA)), (f.teamB, t.teamName(f.teamB))],
          ),
          const SizedBox(height: 12),
        ],
        FilledButton(
          onPressed: () {
            if (outcome == 'nr') {
              f
                ..status = 'done'
                ..winner = 'nr';
            } else {
              f
                ..aRuns = int.tryParse(ar.text) ?? 0
                ..aWkts = int.tryParse(aw.text) ?? 0
                ..aBalls = _balls(ao.text)
                ..aAllOut = (int.tryParse(aw.text) ?? 0) >= 10
                ..bRuns = int.tryParse(br.text) ?? 0
                ..bWkts = int.tryParse(bw.text) ?? 0
                ..bBalls = _balls(bo.text)
                ..bAllOut = (int.tryParse(bw.text) ?? 0) >= 10
                ..status = 'done';
              f.winner = f.aRuns > f.bRuns ? f.teamA : f.bRuns > f.aRuns ? f.teamB : 'tie';
            }
            if (isKnockout(f) && (f.winner == 'tie' || f.winner == 'nr') && through != null) f.winner = through;
            context.read<AppState>().saveTournament(t);
            Navigator.pop(context);
          },
          child: Text(context.tr('save')),
        ),
      ]),
    );
  }
}

class _BracketScreen extends StatelessWidget {
  final Tournament t;
  const _BracketScreen({required this.t});
  @override
  Widget build(BuildContext context) {
    final ko = t.fixtures.where((f) => f.stage != 'group').toList();
    final rounds = knockoutStages.where((r) => ko.any((f) => f.stage == r)).toList();
    Widget box(Fixture f) {
      Widget team(String id, int r, int w) => Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            color: f.winner == id && id.isNotEmpty ? C.g100 : Colors.white,
            child: Row(children: [
              Expanded(
                  child: Text(id.isNotEmpty ? t.teamName(id) : describeSource(t, id == f.teamA ? f.srcA : f.srcB),
                      style: T.inter(13, f.winner == id ? 700 : 500, C.ink), overflow: TextOverflow.ellipsis)),
              if (f.status == 'done') Text('$r/$w', style: T.grotesk(13, 700, C.ink)),
            ]),
          );
      return Container(
        width: 180,
        margin: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(border: Border.all(color: C.line), borderRadius: BorderRadius.circular(10)),
        clipBehavior: Clip.antiAlias,
        child: Column(children: [
          team(f.teamA, f.aRuns, f.aWkts),
          const Divider(height: 1),
          team(f.teamB, f.bRuns, f.bWkts),
        ]),
      );
    }

    return Scaffold(
      appBar: AppBar(title: Text(context.tr('knockout_bracket'))),
      body: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.all(16),
        child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
          for (final r in rounds)
            Padding(
              padding: const EdgeInsets.only(right: 24),
              child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                Text(roundName(context, r), style: T.label),
                for (final f in ko.where((f) => f.stage == r)) box(f),
              ]),
            ),
        ]),
      ),
    );
  }
}

/// "Semi-final", "Quarter-final", "Round of 16".
String roundName(BuildContext context, String stage) => switch (stage) {
      'final' => context.tr('final'),
      'semi' => context.tr('semi_final'),
      'quarter' => context.tr('quarter_final'),
      'r16' => context.tr('round_of_16'),
      'r32' => context.tr('round_of_32'),
      _ => stage,
    };

/// Where a fixture sits: "Group A", "Semi-final 2", "Final".
String stageName(BuildContext context, Tournament t, Fixture f) {
  if (f.stage == 'group') return t.groups.length > 1 ? '${context.tr('group')} ${f.group}' : context.tr('league');
  if (f.stage == 'final') return context.tr('final');
  final n = shortStage(t, f).split(' ').last;
  return '${roundName(context, f.stage)} $n';
}

/// A knockout match that ended level: who goes through (super over,
/// bowl-out or toss)?
class _DeciderSheet extends StatefulWidget {
  final Tournament t;
  final Fixture f;
  const _DeciderSheet({required this.t, required this.f});
  @override
  State<_DeciderSheet> createState() => _DeciderSheetState();
}

class _DeciderSheetState extends State<_DeciderSheet> {
  String? through;
  @override
  Widget build(BuildContext context) {
    final t = widget.t, f = widget.f;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(context.tr('who_goes_through'), style: T.h2),
        const SizedBox(height: 4),
        Text(context.tr('who_goes_through_sub'), style: T.sub),
        const SizedBox(height: 12),
        ChoiceChips<String>(
          value: through,
          onChanged: (v) => setState(() => through = v),
          options: [(f.teamA, t.teamName(f.teamA)), (f.teamB, t.teamName(f.teamB))],
        ),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: through == null
              ? null
              : () {
                  f.winner = through;
                  context.read<AppState>().saveTournament(t);
                  Navigator.pop(context);
                },
          child: Text(context.tr('save')),
        ),
        if (f.matchId != null) ...[
          const SizedBox(height: 8),
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              Navigator.push(context, MaterialPageRoute(builder: (_) => ScorecardScreen(matchId: f.matchId!)));
            },
            child: Text(context.tr('view_scorecard')),
          ),
        ],
      ]),
    );
  }
}
