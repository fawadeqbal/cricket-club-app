import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../links.dart' show showPlayerPeek;
import '../../data/app_state.dart';
import '../../data/seed.dart' show newId;
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../public/share_sheet.dart';
import '../../services/export_service.dart';
import '../../stats/stats.dart';
import '../../theme/tokens.dart';
import '../../tournament/bracket.dart';
import '../../tournament/schedule.dart';
import '../../tournament/stages.dart';
import '../../widgets/ds.dart';
import '../../widgets/match_card.dart';
import '../../widgets/picture_sheet.dart';
import '../../widgets/pro_gate.dart';
import '../matches/awards_screens.dart';
import '../matches/schedule_match_screen.dart';
import '../players/player_screens.dart';
import 'bracket_screen.dart';
import 'fixture_sheets.dart';
import 'match_days_editor.dart';
import 'overs_picker.dart';
import 'stages_screen.dart';
import 'tournament_report_screen.dart';

/// One tournament: its schedule (grouped by day, filtered by stage, every
/// match editable while it runs), points tables and bracket, and stats.
class TournamentScreen extends StatefulWidget {
  final String tournamentId;
  const TournamentScreen({super.key, required this.tournamentId});
  @override
  State<TournamentScreen> createState() => _TournamentScreenState();
}

class _TournamentScreenState extends State<TournamentScreen> {
  /// 'all', 'nodate' or a stage key.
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

  void _push(Widget w) => Navigator.push(context, MaterialPageRoute(builder: (_) => w));

  void _addMatch(Tournament t) => _push(ScheduleMatchScreen(
      tournamentId: t.id, stageKey: filter == 'all' || filter == 'nodate' ? null : filter));

  Future<void> _sharePdf(AppState s, Tournament t) async {
    try {
      final f = await ExportService.fixturesPdf(t, clubName: s.club.name, lang: s.lang);
      await ExportService.shareFile(f, text: t.name, mime: 'application/pdf');
    } catch (e) {
      if (mounted) toast(context, context.tr('pdf_failed'));
    }
  }

  /// "Plan full schedule" for a tournament started without one.
  Future<void> _planAll(AppState s, Tournament t) async {
    var start = DateTime.now().add(const Duration(days: 1));
    var days = t.schedule ?? MatchSchedule.standard(2);
    final grounds = TextEditingController(
        text: {for (final f in t.fixtures) if (f.ground.isNotEmpty) f.ground}.join('\n'));
    final ok = await showAppDialog<bool>(
      context,
      icon: Icons.event_note_outlined,
      title: context.tr('plan_full_schedule'),
      body: context.tr('plan_full_schedule_sub', {
        'plan': formatSummary(format: t.format, teams: t.teams.length, groups: t.groupCount, qualify: t.qualify)
      }),
      content: StatefulBuilder(
        builder: (ctx, set) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              foregroundColor: C.ink,
              alignment: AlignmentDirectional.centerStart,
              side: const BorderSide(color: C.inputBorder, width: 1.5),
            ),
            icon: const Icon(Icons.calendar_today, size: 18),
            label: Text('${ctx.trr('start_date')}: ${DateFormat('EEE d MMM', s.lang).format(start)}'),
            onPressed: () async {
              final now = DateTime.now();
              final d = await showDatePicker(
                  context: ctx, initialDate: start, firstDate: now.subtract(const Duration(days: 30)), lastDate: now.add(const Duration(days: 730)));
              if (d != null) set(() => start = d);
            },
          ),
          const SizedBox(height: 12),
          TextField(
            controller: grounds,
            minLines: 2,
            maxLines: 4,
            decoration: InputDecoration(labelText: ctx.trr('grounds_one_per_line')),
          ),
          const SizedBox(height: 16),
          MatchDaysEditor(value: days, onChanged: (v) => set(() => days = v)),
        ]),
      ),
      actions: [
        DialogAction(context.tr('make_schedule'), value: true),
        DialogAction(context.tr('cancel'), value: false, kind: DialogButton.secondary),
      ],
    );
    if (ok != true || !mounted) return;
    final gs = grounds.text.split('\n').map((x) => x.trim()).where((x) => x.isNotEmpty).toList();
    if (t.format == 'double_knockout' && !doubleKnockoutFits(doubleKnockoutEntrants(t))) {
      toast(
          context,
          t.groups.length > 1 && t.qualify > 0
              ? context.tr('t_double_ko_groups', {'n': doubleKnockoutEntrants(t)})
              : context.tr('t_double_ko_sizes', {'n': t.teams.length}));
      return;
    }
    t.schedule = days;
    generateFixtures(t, DateTime(start.year, start.month, start.day), gs, newId: newId);
    t.open = false;
    await s.saveTournament(t);
    if (mounted) toast(context, context.tr('schedule_made', {'n': t.fixtures.length}));
  }

  Future<void> _finish(AppState s, Tournament t) async {
    final ok = await confirmDialog(context,
        title: context.tr('finish_tournament_q'), body: context.tr('finish_tournament_body'), yes: context.tr('finish_tournament'));
    if (!ok) return;
    t.open = false;
    await s.saveTournament(t);
  }

  /// Matches a day, times and days off; then the matches not played yet
  /// move into those slots from a chosen day, or stay where they are.
  Future<void> _matchDays(AppState s, Tournament t) async {
    var days = t.schedule ?? MatchSchedule.standard(2);
    final left = replannable(t, DateTime.now());
    var from = left.from;
    final grounds = groundsOf(t);
    final choice = await showAppSheet<String>(
      context,
      StatefulBuilder(
        builder: (context, set) => ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * .9),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(context.tr('md_settings'), style: T.h2),
              const SizedBox(height: 4),
              Text(context.tr('md_settings_sub'), style: T.sub),
              const SizedBox(height: 14),
              MatchDaysEditor(value: days, grounds: grounds.length, onChanged: (v) => set(() => days = v)),
              const SizedBox(height: 14),
              if (left.count > 0) ...[
                FieldBlock(
                  label: context.tr('md_from'),
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: C.ink,
                      minimumSize: const Size.fromHeight(48),
                      side: const BorderSide(color: C.inputBorder, width: 1.5),
                      alignment: AlignmentDirectional.centerStart,
                    ),
                    icon: const Icon(Icons.calendar_today, size: 18),
                    label: Text(DateFormat('EEE d MMM y', s.lang).format(from)),
                    onPressed: () async {
                      final now = DateTime.now();
                      final d = await showDatePicker(
                          context: context,
                          initialDate: from,
                          firstDate: now.subtract(const Duration(days: 365)),
                          lastDate: now.add(const Duration(days: 730)));
                      if (d != null) set(() => from = d);
                    },
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(context.tr('md_keeps_note'), style: T.help),
                ),
                const SizedBox(height: 16),
                FilledButton(
                  key: const ValueKey('md_replan'),
                  onPressed: () => Navigator.pop(context, 'replan'),
                  child: Text(context.tr('md_replan_n', {'n': left.count})),
                ),
                const SizedBox(height: 8),
                OutlinedButton(onPressed: () => Navigator.pop(context, 'save'), child: Text(context.tr('md_save_only'))),
              ] else ...[
                Text(context.tr('md_nothing_to_move'), style: T.help),
                const SizedBox(height: 16),
                FilledButton(onPressed: () => Navigator.pop(context, 'save'), child: Text(context.tr('save'))),
              ],
            ]),
          ),
        ),
      ),
    );
    if (choice == null || !mounted) return;
    final before = t.schedule;
    final snaps = [for (final f in t.fixtures) f.copy()];
    t.schedule = days;
    final moved = choice == 'replan' ? planMatchDays(t, days, from: from) : 0;
    await s.saveTournament(t);
    if (!mounted) return;
    toast(context, choice == 'replan' ? context.tr('md_replanned', {'n': moved}) : context.tr('md_saved'),
        action: context.tr('undo'), onAction: () {
      t.schedule = before;
      for (final snap in snaps) {
        final f = t.fixtures.where((x) => x.id == snap.id).firstOrNull;
        if (f != null) restoreFixture(f, snap);
      }
      s.saveTournament(t);
    });
  }

  Future<void> _changeOvers(AppState s, Tournament t) async {
    var v = t.overs;
    final ok = await showAppSheet<bool>(
      context,
      StatefulBuilder(
        builder: (context, set) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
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
    final t = s.tournament(widget.tournamentId);
    if (t == null) {
      return Scaffold(
        appBar: AppBar(),
        body: EmptyState(icon: Icons.emoji_events_outlined, title: context.tr('t_not_found'), subtitle: ''),
      );
    }
    final played = t.fixtures.where((f) => f.status == 'done').length;
    final status = t.status(DateTime.now());
    final allDone = t.fixtures.isNotEmpty && played == t.fixtures.length;
    final sub = [
      context.tr('t_status_$status'),
      if (t.fixtures.isNotEmpty) context.tr('n_of_m_played', {'n': played, 'm': t.fixtures.length}),
    ].join(' · ');
    return DefaultTabController(
      length: 3,
      child: Builder(builder: (context) {
        final tabs = DefaultTabController.of(context);
        return Scaffold(
          appBar: AppBar(
            // Two lines of Urdu need more room than the usual bar.
            toolbarHeight: s.isUrdu ? 84 : null,
            title: Row(children: [
              // The tournament's logo: the organiser taps to change it.
              EditableAvatar(initialsOf(t.name),
                  pic: PicRef.tournament(t.id), size: 36, bg: Colors.white, canEdit: t.organiser && s.canEditPictures),
              const SizedBox(width: Sp.m),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(t.name, overflow: TextOverflow.ellipsis),
                  Text(sub, style: T.inter(12.5, 500, Colors.white.withValues(alpha: .8)), overflow: TextOverflow.ellipsis),
                ]),
              ),
            ]),
            actions: [
              AppMenuButton<String>(
                onSelected: (v) => switch (v) {
                  'link' => showTournamentShare(context, t),
                  'pdf' => _sharePdf(s, t),
                  'report' => _push(TournamentReportScreen(tournamentId: t.id)),
                  'awards' => _push(TournamentAwardsScreen(tournamentId: t.id)),
                  'stages' => _push(StagesScreen(tournamentId: t.id)),
                  'teams' => _push(TournamentTeamsScreen(tournamentId: t.id)),
                  'overs' => _changeOvers(s, t),
                  'days' => _matchDays(s, t),
                  'plan' => _planAll(s, t),
                  'finish' => _finish(s, t),
                  _ => null,
                },
                items: [
                  if (t.organiser) ...[
                    AppMenuItem(value: 'stages', icon: Icons.account_tree_outlined, label: context.tr('stages')),
                    AppMenuItem(value: 'teams', icon: Icons.shield_outlined, label: context.tr('teams')),
                    if (t.fixtures.isEmpty && t.teams.length >= 2 && t.format != 'custom')
                      AppMenuItem(value: 'plan', icon: Icons.event_note_outlined, label: context.tr('plan_full_schedule')),
                    if (t.fixtures.isNotEmpty)
                      AppMenuItem(value: 'days', icon: Icons.event_repeat_outlined, label: context.tr('md_settings')),
                    AppMenuItem(value: 'overs', icon: Icons.tune, label: context.tr('change_overs')),
                  ],
                  AppMenuItem(
                      value: 'report', icon: Icons.summarize_outlined, label: context.tr('tournament_report'), dividerAbove: t.organiser),
                  AppMenuItem(value: 'awards', icon: Icons.emoji_events_outlined, label: context.tr('tournament_awards')),
                  AppMenuItem(value: 'link', icon: Icons.link, label: context.tr('share_link'), dividerAbove: true),
                  AppMenuItem(
                      value: 'pdf',
                      icon: Icons.picture_as_pdf_outlined,
                      label: context.tr('fixtures_pdf'),
                      enabled: t.fixtures.isNotEmpty),
                  if (t.organiser && t.open && allDone)
                    AppMenuItem(
                        value: 'finish',
                        icon: Icons.flag_outlined,
                        label: context.tr('finish_tournament'),
                        dividerAbove: true),
                ],
              ),
            ],
            bottom: GreenTabs([context.tr('fixtures'), context.tr('table'), context.tr('stats')]),
          ),
          floatingActionButton: t.organiser
              ? ListenableBuilder(
                  listenable: tabs,
                  builder: (_, _) => tabs.index == 0 && t.fixtures.isNotEmpty
                      ? FloatingActionButton.extended(
                          heroTag: null,
                          backgroundColor: C.g700,
                          foregroundColor: Colors.white,
                          onPressed: () => _addMatch(t),
                          icon: const Icon(Icons.add),
                          label: Text(context.tr('add_match')),
                        )
                      : const SizedBox.shrink(),
                )
              : null,
          body: TabBarView(children: [_schedule(context, s, t), _table(context, s, t), _stats(context, s, t)]),
        );
      }),
    );
  }

  // --------------------------------------------------------------- schedule

  Widget _schedule(BuildContext context, AppState s, Tournament t) {
    final stages = stagesOf(t);
    final noDate = t.fixtures.where((f) => f.noDate).toList();
    if (filter != 'all' && filter != 'nodate' && !stages.any((st) => st.key == filter)) filter = 'all';
    if (filter == 'nodate' && noDate.isEmpty) filter = 'all';
    final list = switch (filter) {
      'all' => [...t.fixtures],
      'nodate' => noDate,
      _ => [...stages.firstWhere((st) => st.key == filter).fixtures],
    }
      ..sort((a, b) {
        if (a.noDate != b.noDate) return a.noDate ? 1 : -1;
        final c = a.startsAt.compareTo(b.startsAt);
        return c != 0 ? c : t.fixtures.indexOf(a).compareTo(t.fixtures.indexOf(b));
      });
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    String dayLabel(DateTime d) {
      final day = DateTime(d.year, d.month, d.day);
      final f = DateFormat('EEE d MMM', s.lang).format(d);
      if (day == today) return '${context.tr('today')} · $f';
      if (day == today.add(const Duration(days: 1))) return '${context.tr('tomorrow')} · $f';
      if (day == today.subtract(const Duration(days: 1))) return '${context.tr('yesterday')} · $f';
      return d.year == now.year ? f : DateFormat('EEE d MMM y', s.lang).format(d);
    }

    final byDay = <String, List<Fixture>>{};
    for (final f in list) {
      byDay.putIfAbsent(f.noDate ? context.tr('date_not_set') : dayLabel(f.startsAt), () => []).add(f);
    }
    // Two matches on the same ground at the same time clash.
    final clashes = <String>{};
    for (final a in t.fixtures) {
      if (a.noDate || a.ground.isEmpty || a.status == 'done') continue;
      for (final b in t.fixtures) {
        if (a.id != b.id && !b.noDate && a.ground == b.ground && a.startsAt == b.startsAt) clashes.add(a.id);
      }
    }
    final live = {
      for (final m in s.data.matches)
        if (m.tournamentId == t.id && m.fixtureId != null && m.status == MatchStatus.live) m.fixtureId!: m
    };
    final champ = champion(t);
    return ListView(padding: Insets.fabListTight, children: [
      if (champ != null) ...[
        ChampionCard(t: t, champion: champ, runnerUp: runnerUp(t), third: thirdPlace(t)),
        const SizedBox(height: 12),
      ],
      if (t.organiser && t.fixtures.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Row(children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => _push(StagesScreen(tournamentId: t.id)),
                icon: const Icon(Icons.account_tree_outlined, size: 18),
                label: Text(context.tr('stages_n', {'n': stages.length})),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => _push(TournamentTeamsScreen(tournamentId: t.id)),
                icon: const Icon(Icons.shield_outlined, size: 18),
                label: Text(context.tr('teams_n', {'n': t.teams.length})),
              ),
            ),
          ]),
        ),
      if (t.fixtures.isNotEmpty && (stages.length > 1 || noDate.isNotEmpty))
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(children: [
            for (final (k, label) in [
              ('all', context.tr('all')),
              for (final st in stages)
                if (st.fixtures.isNotEmpty) (st.key, st.name),
              if (noDate.isNotEmpty) ('nodate', '${context.tr('not_set')} (${noDate.length})'),
            ])
              Padding(
                padding: const EdgeInsetsDirectional.only(end: 8),
                child: AppChip(label: label, selected: filter == k, onTap: () => setState(() => filter = k)),
              ),
          ]),
        ),
      if (t.fixtures.isEmpty)
        _empty(context, s, t)
      else if (list.isEmpty)
        Padding(
          padding: const EdgeInsets.all(24),
          child: Text(context.tr('no_matches_here'), style: T.sub, textAlign: TextAlign.center),
        )
      else
        for (final day in byDay.entries) ...[
          const SizedBox(height: 14),
          Row(children: [
            Expanded(child: SectionLabel(day.key)),
            Text(context.tr(day.value.length == 1 ? 'one_match' : 'n_matches', {'n': day.value.length}), style: T.help),
          ]),
          const SizedBox(height: 8),
          for (final (i, f) in day.value.indexed) ...[
            if (i > 0) const SizedBox(height: 10),
            _fixtureCard(context, s, t, f, clashes.contains(f.id), live[f.id]),
          ],
        ],
    ]);
  }

  Widget _empty(BuildContext context, AppState s, Tournament t) {
    if (!t.organiser) {
      return EmptyState(icon: Icons.event_note_outlined, title: context.tr('t_no_matches'), subtitle: context.tr('no_matches_yet_viewer'));
    }
    final canPlan = t.teams.length >= 2 && t.format != 'custom';
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: C.line),
      ),
      child: Column(children: [
        const IconCircle(Icons.sports_cricket),
        const SizedBox(height: 10),
        Text(context.tr(t.open ? 'add_first_match' : 't_no_matches'), style: T.h2, textAlign: TextAlign.center),
        const SizedBox(height: 4),
        Text(context.tr(t.open ? 'add_first_match_sub' : 'no_matches_plan_sub'), style: T.sub, textAlign: TextAlign.center),
        const SizedBox(height: 16),
        FilledButton.icon(
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          onPressed: () => _addMatch(t),
          icon: const Icon(Icons.add),
          label: Text(context.tr('add_match')),
        ),
        const SizedBox(height: 8),
        if (canPlan)
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            onPressed: () => _planAll(s, t),
            icon: const Icon(Icons.event_note_outlined),
            label: Text(context.tr('plan_full_schedule')),
          ),
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          onPressed: () => showAppSheet(context, AddStageSheet(t: t)),
          icon: const Icon(Icons.account_tree_outlined),
          label: Text(context.tr('add_stage')),
        ),
        const SizedBox(height: 10),
        TextButton.icon(
          onPressed: () => _push(TournamentTeamsScreen(tournamentId: t.id)),
          icon: const Icon(Icons.shield_outlined, size: 18),
          label: Text(context.tr('teams_n', {'n': t.teams.length})),
        ),
      ]),
    );
  }

  /// One fixture on the standard match card. A fixture being scored shows
  /// the club match's live score.
  Widget _fixtureCard(BuildContext context, AppState s, Tournament t, Fixture f, bool clash, MatchRecord? live) {
    final title = fixtureTitle(t, f);
    final top = [if (live?.format.isNotEmpty ?? false) live!.format, title].join(' · ');
    final tags = <MatchTag>[
      if (needsDecider(f)) MatchTag(context.tr('ko_level'), C.dueBg, C.dueFg),
      if (clash) MatchTag(context.tr('ground_clash_line'), C.overBg, C.overFg),
      if ((f.teamA.isEmpty || f.teamB.isEmpty) && f.status == 'scheduled' && (f.srcA.isNotEmpty || f.srcB.isNotEmpty))
        MatchTag(context.tr('ko_waiting'), C.voidBg, C.muted),
    ];
    final MatchCardData data;
    if (live != null) {
      final d = MatchCardData.ofMatch(context, s, live, topLine: top);
      data = d.copyWith(tags: [...d.tags, ...tags]);
    } else {
      final done = f.status == 'done';
      final phase = !done
          ? MatchPhase.upcoming
          : f.winner == 'nr'
              ? MatchPhase.abandoned
              : MatchPhase.result;
      MatchSideView side(String k) {
        final id = k == 'A' ? f.teamA : f.teamB;
        final name = sideName(context, t, f, k);
        final (color, short) = teamBadge(s, null, id.isEmpty ? '' : name);
        final r = k == 'A' ? f.aRuns : f.bRuns, w = k == 'A' ? f.aWkts : f.bWkts, b = k == 'A' ? f.aBalls : f.bBalls;
        final played = done && !(r == 0 && b == 0);
        final won = done && id.isNotEmpty && f.winner == id;
        return MatchSideView(
          name: name,
          short: short,
          color: color,
          score: played ? '$r/$w' : '',
          overs: played ? '${b ~/ 6}${b % 6 == 0 ? '' : '.${b % 6}'} ${context.tr('ov')}' : '',
          note: done && !played && phase == MatchPhase.abandoned ? context.tr('did_not_bat') : '',
          won: won,
          dim: done && f.winner != null && f.winner != 'tie' && f.winner != 'nr' && !won,
          unknown: id.isEmpty,
        );
      }

      data = MatchCardData(
        phase: phase,
        topLine: top,
        sides: [side('A'), side('B')],
        status: !done
            ? ''
            : switch (f.winner) {
                'tie' => context.tr('tie'),
                'nr' => context.tr('no_result'),
                null => '',
                final w => context.tr('mc_won', {'team': t.teamName(w)}),
              },
        startsAt: f.startsAt,
        noDate: f.noDate,
        ground: f.ground,
        overs: t.overs,
        tags: tags,
      );
    }
    return fixtureSwipe(
      context,
      t,
      f,
      borderRadius: BorderRadius.circular(R.card + 2),
      child: StandardMatchCard(
        data: data.copyWith(matchId: f.matchId),
        onTap: () => openFixture(context, t, f),
        onLongPress: () => openFixture(context, t, f),
      ),
    );
  }

  // ------------------------------------------------------------------ table

  Widget _table(BuildContext context, AppState s, Tournament t) {
    final groups = tableGroups(t);
    final hasKo = t.fixtures.any(isKnockout);
    String title(String g) => t.groups.contains(g) ? (t.groups.length > 1 ? '${context.tr('group')} $g' : context.tr('league')) : superName(t, g);
    return ListView(children: [
      if (groups.isEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 24, 16, 8),
          child: Text(context.tr(hasKo ? 'no_table_knockout' : 'no_table_yet'), style: T.sub, textAlign: TextAlign.center),
        ),
      for (final g in groups) ...[
        if (groups.length > 1 || !t.groups.contains(g)) SectionBand(title(g)),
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
      if (groups.isNotEmpty)
        Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
              t.open || t.format == 'custom' || t.qualify <= 0
                  ? context.tr('table_note_updates')
                  : context.tr(t.groups.length > 1 ? 'table_note_top_group' : 'table_note_top', {'n': t.qualify}),
              style: T.sub),
        ),
      if (hasKo)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: AppCard(
            onTap: () async {
              if (await requirePro(context, 'brackets') && context.mounted) _push(BracketScreen(t: t));
            },
            child: Row(children: [
              const IconCircle(Icons.account_tree_outlined),
              const SizedBox(width: 12),
              Expanded(child: Text(context.tr('knockout_bracket'), style: T.title)),
              if (!s.can('brackets')) const ProTag(feature: 'brackets') else const Icon(Icons.chevron_right),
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
              onLongPress: () => showPlayerPeek(context, p.playerId),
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

