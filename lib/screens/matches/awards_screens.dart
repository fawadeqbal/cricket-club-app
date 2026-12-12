import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../data/app_state.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../public/share_sheet.dart';
import '../../services/app_links.dart';
import '../../services/export_service.dart';
import '../../stats/stats.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';
import '../players/player_screens.dart';
import '../teams/teams_screens.dart';
import 'live_setup_card.dart' show MatchVideos;
import 'schedule_match_screen.dart';
import 'scorecard_screen.dart';

String _scoreLine(MatchRecord m, int n) {
  if (n >= m.innings.length) return '';
  final i = m.inningsAt(n);
  final all = i.wickets >= i.wicketLimit;
  return '${m.team(m.battingSide(n))} ${i.score}${all ? '' : '/${i.wickets}'} (${i.oversText})';
}

// ------------------------------------------------------- player of the match

/// Shown when a match ends: the player of the match suggested by points,
/// with optional extra awards. Saves to the match, then opens the result.
class PlayerOfMatchScreen extends StatefulWidget {
  final String matchId;
  const PlayerOfMatchScreen({super.key, required this.matchId});
  @override
  State<PlayerOfMatchScreen> createState() => _PlayerOfMatchScreenState();
}

class _PlayerOfMatchScreenState extends State<PlayerOfMatchScreen> {
  String? pom;
  final extra = <String, String>{};
  bool showAll = false;

  @override
  void initState() {
    super.initState();
    final m = context.read<AppState>().data.matches.firstWhere((x) => x.id == widget.matchId);
    final rank = pomRanking(m);
    pom = m.awards['pom'] ?? (rank.isEmpty ? null : rank.first.playerId);
    extra.addAll(Map.of(m.awards)..remove('pom'));
    if (extra.isEmpty) {
      final bat = List.of(rank)..sort((a, b) => b.runs.compareTo(a.runs));
      final bowl = List.of(rank)
        ..sort((a, b) {
          final w = b.wickets.compareTo(a.wickets);
          return w != 0 ? w : a.bowlRuns.compareTo(b.bowlRuns);
        });
      if (bat.isNotEmpty && bat.first.runs > 0) extra['best_batter'] = bat.first.playerId;
      if (bowl.isNotEmpty && bowl.first.wickets > 0) extra['best_bowler'] = bowl.first.playerId;
    }
  }

  Future<void> _pickFor(String key, MatchRecord m, List<PlayerMatch> rank) async {
    final id = await showAppSheet<String>(
      context,
      ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * .7),
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 0, 16, 24), children: [
          Text(awardTitle(context, key), style: T.h2),
          const SizedBox(height: 12),
          ListGroup(children: [
            for (final l in rank)
              ListRow(
                leading: Avatar(initialsOf(m.playerName(l.playerId)), size: 36,
                    pic: context.read<AppState>().personPic(l.playerId)),
                title: m.playerName(l.playerId),
                subtitle: '${m.team(l.side)} · ${l.summary}',
                onTap: () => Navigator.pop(context, l.playerId),
              ),
            if (extra.containsKey(key))
              ListRow(
                leading: const IconCircle(Icons.close),
                title: context.tr('remove_award'),
                onTap: () => Navigator.pop(context, ''),
              ),
          ]),
        ]),
      ),
    );
    if (id == null) return;
    setState(() => id.isEmpty ? extra.remove(key) : extra[key] = id);
  }

  Future<void> _custom(MatchRecord m, List<PlayerMatch> rank) async {
    final title = TextEditingController();
    final ok = await confirmDialog(
      context,
      icon: Icons.emoji_events_outlined,
      title: context.tr('custom_award'),
      content: TextField(
        controller: title,
        autofocus: true,
        textCapitalization: TextCapitalization.sentences,
        decoration: InputDecoration(hintText: context.tr('custom_award_hint')),
      ),
      yes: context.tr('next'),
    );
    if (ok && title.text.trim().isNotEmpty) await _pickFor(title.text.trim(), m, rank);
  }

  Future<void> _save(MatchRecord m) async {
    final s = context.read<AppState>();
    m.awards = {'pom': ?pom, ...extra};
    await s.saveMatch(m);
    if (!mounted) return;
    Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => MatchResultScreen(matchId: m.id)));
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final m = s.data.matches.firstWhere((x) => x.id == widget.matchId);
    final rank = pomRanking(m);
    final shown = showAll ? rank : rank.take(4).toList();
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('match_awards'))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        AppCard(
          color: C.g700,
          borderColor: C.g700,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(m.result.isEmpty ? m.computeResult() : m.result, style: T.inter(18, 700, Colors.white)),
            const SizedBox(height: 4),
            Text('${_scoreLine(m, 0)} · ${_scoreLine(m, 1)}', style: T.inter(13, 500, C.tabInactive)),
          ]),
        ),
        const SizedBox(height: 16),
        SectionLabel(context.tr('player_of_match')),
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(context.tr('suggested_by_points'), style: T.help),
        ),
        if (rank.isEmpty)
          Text(context.tr('no_player_data'), style: T.sub)
        else
          ListGroup(children: [
            for (final l in shown)
              InkWell(
                onTap: () => setState(() => pom = l.playerId),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  child: Row(children: [
                    Icon(pom == l.playerId ? Icons.radio_button_checked : Icons.radio_button_off,
                        color: pom == l.playerId ? C.g700 : C.muted),
                    const SizedBox(width: 12),
                    Avatar(initialsOf(m.playerName(l.playerId)), size: 40,
                        pic: context.read<AppState>().personPic(l.playerId)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(m.playerName(l.playerId), style: T.title),
                        Text('${m.team(l.side)} · ${l.summary}', style: T.sub),
                      ]),
                    ),
                    Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                      NumText('${l.points}', size: 20),
                      Text(context.tr('points'), style: T.inter(11, 500, C.muted)),
                    ]),
                  ]),
                ),
              ),
            if (rank.length > 4 && !showAll)
              ListRow(title: context.tr('show_all_players'), onTap: () => setState(() => showAll = true)),
          ]),
        const SizedBox(height: 8),
        AppCard(
          color: C.g50,
          borderColor: C.g100,
          padding: const EdgeInsets.all(12),
          child: Text(context.tr('points_how'), style: T.inter(13, 400, C.ink)),
        ),
        const SizedBox(height: 20),
        SectionLabel(context.tr('more_awards')),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final k in ['best_batter', 'best_bowler', 'best_catch'])
            AppChip(
              label: extra[k] == null ? awardTitle(context, k) : '${awardTitle(context, k)} · ${m.playerName(extra[k]!)}',
              selected: extra[k] != null,
              onTap: () => _pickFor(k, m, rank),
            ),
          for (final e in extra.entries.where((e) => !['best_batter', 'best_bowler', 'best_catch'].contains(e.key)))
            AppChip(label: '${e.key} · ${m.playerName(e.value)}', selected: true, onTap: () => _pickFor(e.key, m, rank)),
          AppChip(label: '+ ${context.tr('custom')}', onTap: () => _custom(m, rank)),
        ]),
        const SizedBox(height: 24),
        FilledButton(onPressed: () => _save(m), child: Text(context.tr('save_awards'))),
        TextButton(
          onPressed: () => Navigator.pushReplacement(
              context, MaterialPageRoute(builder: (_) => MatchResultScreen(matchId: m.id))),
          child: Text(context.tr('skip_for_now')),
        ),
      ]),
    );
  }
}

// --------------------------------------------------------------- result

class MatchResultScreen extends StatelessWidget {
  final String matchId;
  const MatchResultScreen({super.key, required this.matchId});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final found = s.data.matches.where((x) => x.id == matchId).firstOrNull;
    if (found == null) return Scaffold(appBar: AppBar(title: Text(context.tr('result'))));
    final m = found;
    if (m.isManual) return _manual(context, m);
    final pomId = m.awards['pom'];
    final pomLine = pomId == null ? null : matchLines(m).where((l) => l.playerId == pomId).firstOrNull;
    final fresh = s.data.players.where((p) => p.addedInMatch == m.id && !p.isMerged).toList();
    final byTeam = <String, List<ClubPlayer>>{};
    for (final p in fresh) {
      byTeam.putIfAbsent(p.teamId, () => []).add(p);
    }
    var dups = 0;
    for (final p in fresh) {
      if (s.squadOf(p.teamId).any((x) => x.id != p.id && namesLookSame(x.name, p.name))) dups++;
    }
    final otherTeam = m.teamBId == null ? null : s.team(m.teamBId);
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('result')), actions: [
        AppMenuButton<String>(
          onSelected: (_) => showMatchShare(context, m),
          items: [AppMenuItem(value: 'link', icon: Icons.link, label: context.tr('share_link'))],
        ),
      ]),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        AppCard(
          color: C.g700,
          borderColor: C.g700,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(m.result.isEmpty ? m.computeResult() : m.result, style: T.inter(20, 700, Colors.white)),
            const SizedBox(height: 4),
            Text(
              [m.format, if (m.ground.isNotEmpty) m.ground, DateFormat('d MMM y').format(m.startsAt)].join(' · '),
              style: T.inter(13, 500, C.tabInactive),
            ),
            const SizedBox(height: 12),
            for (var n = 0; n < m.innings.length; n++)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: MatchRecord.isSuperOver(n)
                    ? Text('${superOverLabel(context, n)} · ${_scoreLine(m, n)}', style: T.inter(14, 600, C.tabInactive))
                    : Text(_scoreLine(m, n), style: T.grotesk(18, 600, Colors.white)),
              ),
          ]),
        ),
        // Each Facebook live from this match, one post per place.
        MatchVideos(matchId: m.id),
        if (pomId != null) ...[
          const SizedBox(height: 16),
          SectionLabel(context.tr('player_of_match')),
          AppCard(
            onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => AwardCardScreen(matchId: m.id))),
            child: Row(children: [
              const IconCircle(Icons.emoji_events_outlined, bg: C.dueBg, fg: C.dueFg),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(m.playerName(pomId), style: T.title),
                  if (pomLine != null) Text(pomLine.summary, style: T.sub),
                ]),
              ),
              const Icon(Icons.share_outlined, color: C.g700),
            ]),
          ),
          if (m.awards.length > 1) ...[
            const SizedBox(height: 8),
            Text(
              m.awards.entries
                  .where((e) => e.key != 'pom')
                  .map((e) => '${awardTitle(context, e.key)} · ${m.playerName(e.value)}')
                  .join('   '),
              style: T.sub,
            ),
          ],
        ] else ...[
          const SizedBox(height: 12),
          OutlinedButton.icon(
            icon: const Icon(Icons.emoji_events_outlined),
            onPressed: () => Navigator.push(
                context, MaterialPageRoute(builder: (_) => PlayerOfMatchScreen(matchId: m.id))),
            label: Text(context.tr('choose_pom')),
          ),
        ],
        if (fresh.isNotEmpty) ...[
          const SizedBox(height: 16),
          AppCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                const IconCircle(Icons.person_add_alt),
                const SizedBox(width: 12),
                Expanded(child: Text(context.tr('n_new_players_saved', {'n': fresh.length}), style: T.title)),
              ]),
              const SizedBox(height: 8),
              for (final e in byTeam.entries)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text('${s.team(e.key)?.name ?? ''}: ${e.value.map((p) => p.name).join(', ')}',
                      style: T.body),
                ),
              const SizedBox(height: 8),
              Row(children: [
                TextButton(
                  onPressed: () => Navigator.push(context,
                      MaterialPageRoute(builder: (_) => TeamSquadScreen(teamId: byTeam.keys.first))),
                  child: Text(context.tr('review_squads')),
                ),
                if (dups > 0) Tag.warn(context.tr('n_possible_dups', {'n': dups})),
              ]),
            ]),
          ),
        ],
        if (otherTeam != null && !otherTeam.isOwn && s.squadOf(otherTeam.id).isNotEmpty) ...[
          const SizedBox(height: 12),
          AppCard(
            color: C.g50,
            borderColor: C.g100,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(context.tr('next_time_vs', {'team': otherTeam.name}), style: T.title),
              Text(context.tr('players_load_auto', {'n': s.squadOf(otherTeam.id).length}), style: T.sub),
            ]),
          ),
        ],
        const SizedBox(height: 20),
        FilledButton(
          onPressed: () =>
              Navigator.push(context, MaterialPageRoute(builder: (_) => ScorecardScreen(matchId: m.id))),
          child: Text(context.tr('full_scorecard')),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          icon: const Icon(Icons.image_outlined),
          onPressed: () =>
              Navigator.push(context, MaterialPageRoute(builder: (_) => AwardCardScreen(matchId: m.id))),
          label: Text(context.tr('share_result_card')),
        ),
      ]),
    );
  }
}

/// A result typed in for a match played without ball-by-ball scoring:
/// the two totals and the result, with a way to correct them.
Widget _manual(BuildContext context, MatchRecord m) {
  final first = m.manualScore?['first'] == 'B' ? 'B' : 'A';
  final nr = m.manualScore?['winner'] == 'nr';
  return Scaffold(
    appBar: AppBar(title: Text(context.tr('result')), actions: [
      AppMenuButton<String>(
        onSelected: (_) => showMatchShare(context, m),
        items: [AppMenuItem(value: 'link', icon: Icons.link, label: context.tr('share_link'))],
      ),
    ]),
    body: ListView(padding: const EdgeInsets.all(16), children: [
      AppCard(
        color: C.g700,
        borderColor: C.g700,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(m.result.isEmpty ? context.tr('no_result') : m.result, style: T.inter(20, 700, Colors.white)),
          const SizedBox(height: 4),
          Text(
            [m.format, if (m.ground.isNotEmpty) m.ground, DateFormat('d MMM y').format(m.startsAt)].join(' · '),
            style: T.inter(13, 500, C.tabInactive),
          ),
          if (!nr) ...[
            const SizedBox(height: 12),
            for (final side in [first, first == 'A' ? 'B' : 'A'])
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text('${m.team(side)}  ${m.manualLine(side)}', style: T.grotesk(18, 600, Colors.white)),
              ),
          ],
        ]),
      ),
      const SizedBox(height: 12),
      AppCard(
        color: C.g50,
        borderColor: C.g100,
        child: Row(children: [
          const Icon(Icons.edit_note, color: C.g700),
          const SizedBox(width: 10),
          Expanded(child: Text(context.tr('typed_result_note'), style: T.sub)),
        ]),
      ),
      const SizedBox(height: 16),
      OutlinedButton.icon(
        icon: const Icon(Icons.edit_outlined),
        onPressed: () => Navigator.push(
            context, MaterialPageRoute(builder: (_) => ScheduleMatchScreen(existing: m, resultOnly: true))),
        label: Text(context.tr('fx_edit_result')),
      ),
    ]),
  );
}

// ----------------------------------------------------------- share card

/// Player of the match card to save as PNG or send on WhatsApp.
class AwardCardScreen extends StatelessWidget {
  final String matchId;
  AwardCardScreen({super.key, required this.matchId});
  final cardKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final m = s.data.matches.firstWhere((x) => x.id == matchId);
    final pomId = m.awards['pom'];
    final l = pomId == null ? null : matchLines(m).where((x) => x.playerId == pomId).firstOrNull;
    final name = pomId == null ? '' : m.playerName(pomId);
    final stats = <(String, String)>[
      if (l != null && l.batted) ('${l.runs}${l.out ? '' : '*'}', context.tr('runs_balls', {'b': l.balls})),
      if (l != null && l.batted && (l.fours + l.sixes) > 0) ('${l.fours} / ${l.sixes}', '4s / 6s'),
      if (l != null && l.bowled) ('${l.wickets}/${l.bowlRuns}', context.tr('overs_n', {'n': l.oversText})),
      if (l != null && l.catches > 0) ('${l.catches}', context.tr(l.catches == 1 ? 'catch' : 'catches')),
      if (l != null && l.stumpings > 0) ('${l.stumpings}', context.tr('stumpings')),
    ];
    final file = 'award-${DateFormat('yyyyMMdd').format(m.startsAt)}.png';
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('share_award'))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        RepaintBoundary(
          key: cardKey,
          child: Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              gradient: const LinearGradient(colors: [C.g900, C.g700], begin: Alignment.topLeft, end: Alignment.bottomRight),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(children: [
              Row(children: [
                Container(
                  width: 36,
                  height: 36,
                  alignment: Alignment.center,
                  decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                  child: Text(s.club.initials, style: T.inter(13, 700, C.g700)),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '${m.teamA} vs ${m.teamB} · ${DateFormat('d MMM y').format(m.startsAt)}',
                    style: T.inter(13, 500, C.tabInactive),
                  ),
                ),
              ]),
              const SizedBox(height: 20),
              Text(pomId == null ? context.tr('result') : context.tr('player_of_match').toUpperCase(),
                  style: T.inter(12, 700, C.gold).copyWith(letterSpacing: 1.2)),
              const SizedBox(height: 12),
              if (pomId != null) ...[
                Avatar(initialsOf(name), size: 72, bg: Colors.white, fg: C.g700,
                    pic: context.read<AppState>().personPic(pomId)),
                const SizedBox(height: 10),
                Text(name, style: T.grotesk(26, 700, Colors.white), textAlign: TextAlign.center),
                const SizedBox(height: 16),
                Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                  for (final (v, k) in stats.take(4))
                    Column(children: [
                      Text(v, style: T.grotesk(24, 700, Colors.white)),
                      Text(k, style: T.inter(12, 500, C.tabInactive)),
                    ]),
                ]),
                const SizedBox(height: 16),
              ],
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
                decoration: BoxDecoration(color: Colors.white.withValues(alpha: .12), borderRadius: BorderRadius.circular(10)),
                child: Column(children: [
                  Text(m.result, style: T.inter(15, 700, Colors.white), textAlign: TextAlign.center),
                  const SizedBox(height: 2),
                  Text('${_scoreLine(m, 0)} · ${_scoreLine(m, 1)}',
                      style: T.inter(12, 500, C.tabInactive), textAlign: TextAlign.center),
                ]),
              ),
            ]),
          ),
        ),
        const SizedBox(height: 20),
        Row(children: [
          Expanded(
            child: OutlinedButton.icon(
              icon: const Icon(Icons.download_outlined),
              onPressed: () async {
                await ExportService.save(await ExportService.widgetPng(cardKey), file);
                if (context.mounted) toast(context, context.trr('saved_to_exports'));
              },
              label: Text(context.tr('save_png')),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: FilledButton.icon(
              icon: const Icon(Icons.share),
              onPressed: () async {
                final text = withAppLink(context.read<AppState>().lang,
                    pomId == null ? m.result : '${context.trr('player_of_match')}: $name · ${m.result}', 'result_card');
                final f = await ExportService.save(await ExportService.widgetPng(cardKey), file);
                await ExportService.shareFile(f, mime: 'image/png', text: text);
              },
              label: const Text('WhatsApp'),
            ),
          ),
        ]),
      ]),
    );
  }
}

// ------------------------------------------------------ tournament awards

class TournamentAwardsScreen extends StatefulWidget {
  final String tournamentId;
  const TournamentAwardsScreen({super.key, required this.tournamentId});
  @override
  State<TournamentAwardsScreen> createState() => _TournamentAwardsScreenState();
}

class _TournamentAwardsScreenState extends State<TournamentAwardsScreen> {
  bool editing = false;

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final t = s.data.tournaments.firstWhere((x) => x.id == widget.tournamentId);
    final stats = s.stats(StatsScope.tournament(t.id));
    final picks = tournamentAwards(stats);
    final finalF = t.fixtures.where((f) => f.stage == 'final' && f.status == 'done').firstOrNull;
    final champion = finalF == null || finalF.winner == null || finalF.winner == 'tie' ? null : t.teamName(finalF.winner!);

    String? idFor(String key) => t.awards[key] ?? switch (key) {
          'pot' => picks.playerOfTournament?.playerId,
          'top_runs' => picks.topRuns?.playerId,
          'top_wickets' => picks.topWickets?.playerId,
          'best_bowling' => picks.bestBowling == null ? null : s.resolve(picks.bestBowling!.playerId),
          'most_sixes' => picks.mostSixes?.playerId,
          _ => null,
        };

    String detail(String key, String id) {
      final p = stats[id];
      if (p == null) return '';
      return switch (key) {
        'pot' => [
            context.tr('n_runs', {'n': p.runs}),
            if (p.wickets > 0) context.tr('n_wickets', {'n': p.wickets}),
            if (p.catches > 0) context.tr('n_catches', {'n': p.catches}),
            if (p.stumpings > 0) context.tr('n_stumpings', {'n': p.stumpings}),
          ].join(', '),
        'top_runs' => '${context.tr('n_runs', {'n': p.runs})} · avg ${fmt1(p.average)} · SR ${p.strikeRate.toStringAsFixed(1)}',
        'top_wickets' => '${context.tr('n_wickets', {'n': p.wickets})} · econ ${fmt2(p.economy)}',
        'best_bowling' => () {
            final b = t.awards['best_bowling'] == null ? picks.bestBowling : p.bestSpell;
            if (b == null) return '';
            return '${b.wickets}/${b.bowlRuns} vs ${b.match.team(b.match.other(b.side))}';
          }(),
        'most_sixes' => context.tr('n_sixes', {'n': p.sixes}),
        _ => '',
      };
    }

    const keys = ['pot', 'top_runs', 'top_wickets', 'best_bowling', 'most_sixes'];
    final titles = {
      'pot': context.tr('player_of_tournament'),
      'top_runs': context.tr('top_run_scorer'),
      'top_wickets': context.tr('top_wicket_taker'),
      'best_bowling': context.tr('best_bowling'),
      'most_sixes': context.tr('most_sixes'),
    };

    Future<void> change(String key) async {
      final ranked = stats.values.toList()..sort((a, b) => b.points.compareTo(a.points));
      final id = await showAppSheet<String>(
        context,
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * .7),
          child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 0, 16, 24), children: [
            Text(titles[key]!, style: T.h2),
            const SizedBox(height: 12),
            ListGroup(children: [
              if (t.awards.containsKey(key))
                ListRow(
                  leading: const IconCircle(Icons.auto_awesome),
                  title: context.tr('use_suggestion'),
                  onTap: () => Navigator.pop(context, ''),
                ),
              for (final p in ranked)
                ListRow(
                  leading: Avatar(initialsOf(s.playerName(p.playerId)), size: 36, pic: s.personPic(p.playerId)),
                  title: s.playerName(p.playerId),
                  subtitle: '${s.teamNameOf(p.playerId)} · ${detail(key, p.playerId)}',
                  onTap: () => Navigator.pop(context, p.playerId),
                ),
            ]),
          ]),
        ),
      );
      if (id == null) return;
      id.isEmpty ? t.awards.remove(key) : t.awards[key] = id;
      await s.saveTournament(t);
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(context.tr('awards_of', {'name': t.name})),
        actions: [
          if (stats.isNotEmpty)
            AppMenuButton<String>(
              onSelected: (_) => setState(() => editing = !editing),
              items: [
                AppMenuItem(
                  value: 'edit',
                  icon: editing ? Icons.check : Icons.edit_outlined,
                  label: context.tr(editing ? 'hdr_done_editing' : 'hdr_edit_awards'),
                ),
              ],
            ),
        ],
      ),
      body: stats.isEmpty
          ? ListView(children: [
              EmptyState(
                icon: Icons.emoji_events_outlined,
                title: context.tr('no_scored_matches'),
                subtitle: context.tr('awards_from_scored'),
              ),
            ])
          : ListView(padding: const EdgeInsets.all(16), children: [
              if (champion != null)
                AppCard(
                  color: C.g700,
                  borderColor: C.g700,
                  child: Row(children: [
                    const Icon(Icons.emoji_events, color: C.gold, size: 36),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(context.tr('are_champions', {'team': champion}), style: T.inter(18, 700, Colors.white)),
                        Text(DateFormat('d MMM').format(finalF!.startsAt), style: T.inter(13, 500, C.tabInactive)),
                      ]),
                    ),
                  ]),
                ),
              if (t.awardsPublished)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(R.card),
                    child: InfoBanner(context.tr('awards_published'), kind: BannerKind.ok),
                  ),
                ),
              const SizedBox(height: 12),
              for (final k in keys)
                if (idFor(k) != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: AppCard(
                      onTap: editing ? () => change(k) : null,
                      color: k == 'pot' ? C.g50 : Colors.white,
                      borderColor: k == 'pot' ? C.g100 : C.line,
                      child: Row(children: [
                        IconCircle(k == 'pot' ? Icons.emoji_events_outlined : Icons.star_outline,
                            bg: k == 'pot' ? C.dueBg : C.g100, fg: k == 'pot' ? C.dueFg : C.g700),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(titles[k]!.toUpperCase(), style: T.label),
                            Text('${s.playerName(idFor(k)!)} · ${s.teamNameOf(idFor(k)!)}', style: T.title),
                            Text(detail(k, idFor(k)!), style: T.sub),
                          ]),
                        ),
                        if (editing) const Icon(Icons.edit_outlined, color: C.g700),
                        if (!editing && t.awards.containsKey(k)) Tag(context.tr('edited')),
                      ]),
                    ),
                  ),
              const SizedBox(height: 8),
              Text(context.tr('awards_note'), style: T.help),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: t.awardsPublished
                    ? null
                    : () async {
                        final msg = context.trr('awards_published');
                        t.awardsPublished = true;
                        await s.saveTournament(t);
                        if (context.mounted) toast(context, msg);
                      },
                child: Text(t.awardsPublished ? context.tr('published') : context.tr('publish_awards')),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                icon: const Icon(Icons.leaderboard_outlined),
                onPressed: () => Navigator.push(context,
                    MaterialPageRoute(builder: (_) => LeaderboardsScreen(initial: StatsScope.tournament(t.id)))),
                label: Text(context.tr('tournament_stats')),
              ),
            ]),
    );
  }
}
