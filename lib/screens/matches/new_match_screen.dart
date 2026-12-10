import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../data/app_state.dart';
import '../../data/seed.dart';
import '../../l10n/strings.dart';
import '../../live/live_plan.dart';
import '../../live/overlay.dart';
import '../../models/models.dart';
import '../../public/share_sheet.dart' show publicLink;
import '../../scoring/engine.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';
import '../../widgets/tap_guard.dart';
import '../../widgets/player_picker.dart';
import '../teams/team_picker.dart';
import '../teams/teams_screens.dart';
import 'live_setup_card.dart';
import 'scoring_screen.dart';

/// Four steps: teams and format, playing XIs, captain/keeper/order, toss and openers.
class NewMatchScreen extends StatefulWidget {
  final MatchRecord? existing;
  final String? tournamentId, fixtureId;
  final String? teamA, teamB;
  final int? overs;
  const NewMatchScreen({
    super.key,
    this.existing,
    this.tournamentId,
    this.fixtureId,
    this.teamA,
    this.teamB,
    this.overs,
  });
  @override
  State<NewMatchScreen> createState() => _NewMatchScreenState();
}

class _NewMatchScreenState extends State<NewMatchScreen> {
  int step = 0;
  Team? teamA, teamB;
  // Step 1: teams and match rules. A scheduled match brings its own.
  late final ground = TextEditingController(text: widget.existing?.ground ?? '');
  late String format = widget.existing?.format ?? (widget.overs == 10 ? 'T10' : 'T20');
  late final overs = TextEditingController(text: '${widget.existing?.overs ?? widget.overs ?? 20}');
  late final bpo = TextEditingController(text: '${widget.existing?.ballsPerOver ?? 6}');
  late String ballType = widget.existing?.ballType ?? 'tape';
  late bool freeHit = widget.existing?.freeHit ?? true, lastMan = widget.existing?.lastManBats ?? false;

  // Step 2: picked player ids per side, in batting order.
  final picked = {'A': <String>[], 'B': <String>[]};
  final planned = <String, int?>{'A': null, 'B': null};
  String xiSide = 'A';
  final xiSearch = TextEditingController();

  // Step 3
  final captain = <String, String?>{'A': null, 'B': null};
  final keeper = <String, String?>{'A': null, 'B': null};
  String roleSide = 'A';

  // Step 4
  String tossWinner = 'A', decision = 'bat';
  String? striker, nonStriker, bowler;
  final newNames = <String, String>{}; // temp id -> name typed at the toss
  final livePlan = LivePlan(); // Live on Facebook, when the club set it up

  @override
  void initState() {
    super.initState();
    final s = context.read<AppState>();
    final ex = widget.existing;
    Team? byName(String? n) => n == null || n.isEmpty
        ? null
        : s.teams.where((t) => t.name.toLowerCase() == n.toLowerCase()).firstOrNull;
    // No team is picked by default: both sides start empty unless the match
    // (or tournament fixture) already names them.
    teamA = s.team(ex?.teamAId) ?? byName(ex?.teamA ?? widget.teamA);
    teamB = s.team(ex?.teamBId) ?? byName(ex?.teamB ?? widget.teamB);
    final nameA = ex?.teamA ?? widget.teamA ?? '', nameB = ex?.teamB ?? widget.teamB ?? '';
    if (teamA == null && nameA.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _createTeam('A', nameA));
    }
    if (teamB == null && nameB.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _createTeam('B', nameB));
    }
    for (final side in ['A', 'B']) {
      _defaultXI(side);
    }
    // A scheduled match may already have its XI, captain and keeper.
    if (ex != null) {
      for (final side in ['A', 'B']) {
        final named = [for (final p in ex.squad(side)) if (s.clubPlayer(p.id) != null) p.id];
        if (named.isNotEmpty) {
          picked[side]!
            ..clear()
            ..addAll(named);
        }
        captain[side] = ex.captain(side) ?? captain[side];
        keeper[side] = ex.keeper(side) ?? keeper[side];
        planned[side] = side == 'A' ? ex.xiSizeA : ex.xiSizeB;
      }
    }
  }

  /// Quick start: players are added as they come in to bat or bowl.
  void _skipPlayers() {
    for (final side in ['A', 'B']) {
      if (picked[side]!.length < 11 && planned[side] == null) planned[side] = 11;
    }
    setState(() => step = 3);
  }

  Team? _team(String side) => side == 'A' ? teamA : teamB;

  /// Last XI a team played with, if any.
  List<String> _lastXI(String teamId) {
    final s = context.read<AppState>();
    final ms = s.data.matches
        .where((m) => (m.teamAId == teamId || m.teamBId == teamId) && m.id != widget.existing?.id && m.innings.isNotEmpty)
        .toList()
      ..sort((a, b) => b.startsAt.compareTo(a.startsAt));
    if (ms.isEmpty) return [];
    final m = ms.first;
    final side = m.teamAId == teamId ? 'A' : 'B';
    final squad = s.squadOf(teamId).map((p) => p.id).toSet();
    return [for (final p in m.eleven(side)) if (squad.contains(s.resolve(p.id))) s.resolve(p.id)];
  }

  void _defaultXI(String side) {
    final s = context.read<AppState>();
    final t = _team(side);
    picked[side]!.clear();
    if (t == null) return;
    final squad = s.squadOf(t.id);
    final ex = widget.existing;
    if (t.isOwn && ex != null && ex.availability.values.any((v) => v == 'yes')) {
      final yes = ex.availability.entries.where((e) => e.value == 'yes').map((e) => e.key).toSet();
      picked[side]!.addAll(squad.where((p) => yes.contains(p.memberId)).map((p) => p.id).take(11));
    } else {
      final last = _lastXI(t.id);
      picked[side]!.addAll(last.isNotEmpty ? last : squad.take(11).map((p) => p.id));
    }
    final ids = picked[side]!;
    final lastM = _lastMatchOf(t.id);
    captain[side] = lastM?.$1 != null && ids.contains(lastM!.$1) ? lastM.$1 : null;
    keeper[side] = lastM?.$2 != null && ids.contains(lastM!.$2)
        ? lastM.$2
        : squad.where((p) => p.role == PlayerRole.keeper && ids.contains(p.id)).firstOrNull?.id;
  }

  (String?, String?)? _lastMatchOf(String teamId) {
    final s = context.read<AppState>();
    final ms = s.data.matches.where((m) => m.teamAId == teamId || m.teamBId == teamId).toList()
      ..sort((a, b) => b.startsAt.compareTo(a.startsAt));
    if (ms.isEmpty) return null;
    final side = ms.first.teamAId == teamId ? 'A' : 'B';
    return (ms.first.captain(side), ms.first.keeper(side));
  }

  Future<void> _createTeam(String side, String name) => once(this, () => _doCreateTeam(side, name));

  Future<void> _doCreateTeam(String side, String name) async {
    final s = context.read<AppState>();
    final t = Team(id: newId(), name: name.trim(), color: teamColors[(s.teams.length) % teamColors.length]);
    await s.saveTeam(t);
    if (!mounted) return;
    _setTeam(side, t);
  }

  void _setTeam(String side, Team? t) => setState(() {
        if (side == 'A') {
          teamA = t;
        } else {
          teamB = t;
        }
        _defaultXI(side);
      });

  @override
  void dispose() {
    livePlan.dispose();
    super.dispose();
  }

  void _setFormat(String f) => setState(() {
        format = f;
        overs.text = switch (f) { 'T10' => '10', 'T20' => '20', 'ODI 50' => '50', _ => overs.text };
      });

  // ------------------------------------------------------------------ start

  /// Made once per screen: tapping Start twice can't make two matches.
  late final String _matchId = widget.existing?.id ?? newId();
  bool _starting = false;

  Future<void> _start() async {
    if (_starting) return;
    setState(() => _starting = true);
    try {
      await _doStart();
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  Future<void> _doStart() async {
    final s = context.read<AppState>();
    final ex = widget.existing;
    Player toPlayer(String id) {
      final cp = s.clubPlayer(id)!;
      return Player(cp.id, cp.name, memberId: cp.memberId);
    }

    final m = MatchRecord(
      id: _matchId,
      teamAId: teamA!.id,
      teamBId: teamB!.id,
      teamA: teamA!.name,
      teamB: teamB!.name,
      format: format,
      overs: int.tryParse(overs.text) ?? 20,
      ballsPerOver: int.tryParse(bpo.text) ?? 6,
      ballType: ballType,
      ground: ground.text.trim(),
      startsAt: ex?.startsAt ?? DateTime.now(),
      status: MatchStatus.live,
      squadA: [for (final id in picked['A']!) toPlayer(id)],
      squadB: [for (final id in picked['B']!) toPlayer(id)],
      captainA: captain['A'],
      keeperA: keeper['A'],
      captainB: captain['B'],
      keeperB: keeper['B'],
      xiSizeA: planned['A'],
      xiSizeB: planned['B'],
      tossWinner: tossWinner,
      tossDecision: decision,
      battingFirst: _batFirst,
      freeHit: freeHit,
      lastManBats: lastMan,
      innings: [[]],
      tournamentId: widget.tournamentId ?? ex?.tournamentId,
      fixtureId: widget.fixtureId ?? ex?.fixtureId,
      availability: ex?.availability,
      kind: ex?.kind ?? 'match',
      isPublic: ex?.isPublic ?? true,
      publicHide: ex?.publicHide,
      details: ex?.details,
    );
    // Openers typed as new names at the toss join the XI and the squad.
    Future<String?> resolveId(String? id, String side) async {
      if (id == null) return null;
      final n = newNames[id];
      if (n == null) return id;
      final p = await s.addMatchPlayer(m, side, n);
      return p.id;
    }

    final bat = _batFirst, bowl = bat == 'A' ? 'B' : 'A';
    final st = await resolveId(striker, bat);
    final ns = await resolveId(nonStriker, bat);
    final bw = await resolveId(bowler, bowl);
    final evs = <ScoreEvent>[
      if (st != null) NewBatter(st),
      if (st != null && ns != null) NewBatter(ns, striker: false),
      if (bw != null) NewBowler(bw),
    ];
    m.innings = [evs];
    await s.saveMatch(m);
    final repo = s.repo;
    LiveStart? next;
    if (livePlan.ready && repo != null) {
      final tour = s.tournament(m.tournamentId)?.name ?? '';
      final ok = await livePlan.start(repo, m.id,
          overlay: OverlayData.fromMatch(m, 0,
                  club: s.club.name,
                  event: tour.isEmpty ? null : tour,
                  link: m.isPublic ? publicLink('m', m.id) : null)
              .toJson(),
          subtitle: [if (tour.isNotEmpty) tour, m.format, if (m.ground.isNotEmpty) m.ground].join(' · '));
      if (!ok && mounted) toast(context, context.tr('gl_start_failed'));
      next = livePlan.next;
    }
    if (!mounted) return;
    Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => ScoringScreen(matchId: m.id, start: next)));
  }

  String get _batFirst => decision == 'bat' ? tossWinner : (tossWinner == 'A' ? 'B' : 'A');

  // ------------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    context.watch<AppState>();
    final titles = [context.tr('teams'), context.tr('players'), context.tr('roles'), context.tr('toss_openers')];
    return Scaffold(
      appBar: AppBar(
        title: Text(context.tr(widget.existing != null ? 'start_match' : 'new_match')),
        leading: BackButton(onPressed: () => step == 0 ? Navigator.pop(context) : setState(() => step--)),
      ),
      body: Column(children: [
        Container(
          color: Colors.white,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${context.tr('step_of', {'a': step + 1, 'b': 4})} · ${titles[step]}', style: T.sub),
            const SizedBox(height: 8),
            StepBar(steps: 4, current: step),
          ]),
        ),
        // A fresh subtree per step, so each step opens scrolled to the top.
        Expanded(child: KeyedSubtree(key: ValueKey(step), child: [_teams, _xi, _roles, _toss][step](context))),
      ]),
    );
  }

  Widget _bottom(String label, VoidCallback? onTap, {bool busy = false}) => Padding(
        padding: const EdgeInsets.only(top: 24, bottom: 16),
        child: FilledButton(
          onPressed: onTap,
          child: busy
              ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.5))
              : Text(label),
        ),
      );

  // ---------------------------------------------------------------- step 1

  Widget _teams(BuildContext context) {
    return ListView(padding: const EdgeInsets.all(16), children: [
      SectionLabel(context.tr('team_a')),
      TeamPickerField(
        title: context.tr('team_a'),
        value: teamA,
        otherId: teamB?.id,
        otherLabel: context.tr('team_b'),
        onChanged: (t) => _setTeam('A', t),
      ),
      const SizedBox(height: 16),
      SectionLabel(context.tr('team_b')),
      TeamPickerField(
        title: context.tr('team_b'),
        value: teamB,
        otherId: teamA?.id,
        otherLabel: context.tr('team_a'),
        onChanged: (t) => _setTeam('B', t),
      ),
      if (teamA == null || teamB == null) ...[
        const SizedBox(height: 8),
        Text(context.tr('teams_saved_note'), style: T.help),
      ],
      const SizedBox(height: 20),
      FieldBlock(
        label: context.tr('format'),
        child: ChoiceChips<String>(
          value: format,
          onChanged: _setFormat,
          options: const [('T10', 'T10'), ('T20', 'T20'), ('ODI 50', 'ODI 50'), ('Custom', 'Custom')],
        ),
      ),
      const SizedBox(height: 16),
      Row(children: [
        Expanded(
          child: FieldBlock(
            label: context.tr('overs'),
            child: TextField(
                controller: overs,
                keyboardType: TextInputType.number,
                onChanged: (_) => setState(() => format = 'Custom')),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: FieldBlock(
            label: context.tr('balls_per_over'),
            child: TextField(controller: bpo, keyboardType: TextInputType.number),
          ),
        ),
      ]),
      const SizedBox(height: 16),
      FieldBlock(
        label: context.tr('ball'),
        child: ChoiceChips<String>(
          value: ballType,
          onChanged: (v) => setState(() => ballType = v),
          options: [('tape', context.tr('tape_ball')), ('hard', context.tr('hard_ball'))],
        ),
      ),
      const SizedBox(height: 16),
      FieldBlock(label: context.tr('ground'), child: TextField(controller: ground)),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(context.tr('free_hit'), style: T.body),
        value: freeHit,
        onChanged: (v) => setState(() => freeHit = v),
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(context.tr('last_man'), style: T.body),
        value: lastMan,
        onChanged: (v) => setState(() => lastMan = v),
      ),
      _bottom(
          context.tr('next_players'),
          teamA == null || teamB == null || (int.tryParse(overs.text) ?? 0) <= 0
              ? null
              : () => setState(() => step = 1)),
      // Playing XI, captain and keeper are optional: skip straight to the
      // toss and add players as they come in to bat or bowl.
      TextButton.icon(
        icon: const Icon(Icons.fast_forward_outlined, size: 20),
        onPressed: teamA == null || teamB == null || (int.tryParse(overs.text) ?? 0) <= 0 ? null : _skipPlayers,
        label: Text(context.tr('skip_players')),
      ),
      if (teamA == null || teamB == null)
        Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 16),
          child: Text(context.tr('pick_both_teams'), style: T.help, textAlign: TextAlign.center),
        )
      else
        Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 16),
          child: Text(context.tr('skip_players_sub'), style: T.help, textAlign: TextAlign.center),
        ),
    ]);
  }

  // ---------------------------------------------------------------- step 2

  Future<void> _addToXI(String side, String name) => once(this, () => _doAddToXI(side, name));

  Future<void> _doAddToXI(String side, String name) async {
    final s = context.read<AppState>();
    final t = _team(side)!;
    final same = s.squadOf(t.id).where((p) => p.name.toLowerCase() == name.toLowerCase()).firstOrNull;
    final p = same ?? await s.addPlayer(t.id, name);
    setState(() {
      if (!picked[side]!.contains(p.id)) picked[side]!.add(p.id);
      xiSearch.clear();
    });
  }

  Widget _xi(BuildContext context) {
    final s = context.watch<AppState>();
    final t = _team(xiSide)!;
    final squad = s.squadOf(t.id);
    final q = xiSearch.text.trim().toLowerCase();
    final shown = q.isEmpty ? squad : squad.where((p) => p.name.toLowerCase().contains(q)).toList();
    final ids = picked[xiSide]!;
    final last = _lastXI(t.id);
    final avail = widget.existing?.availability ?? {};
    String? said(ClubPlayer p) {
      final a = p.memberId == null ? null : avail[p.memberId];
      return a == null ? null : context.tr('said_$a');
    }

    return ListView(padding: const EdgeInsets.all(16), children: [
      Segmented(
        options: [
          '${teamA!.name} ${picked['A']!.length}/11',
          '${teamB!.name} ${picked['B']!.length}/11',
        ],
        index: xiSide == 'A' ? 0 : 1,
        onChanged: (i) => setState(() {
          xiSide = i == 0 ? 'A' : 'B';
          xiSearch.clear();
        }),
      ),
      const SizedBox(height: 12),
      Row(children: [
        Expanded(
          child: TextField(
            controller: xiSearch,
            textCapitalization: TextCapitalization.words,
            onChanged: (_) => setState(() {}),
            onSubmitted: (v) => v.trim().isEmpty ? null : _addToXI(xiSide, v.trim()),
            decoration: InputDecoration(
              hintText: context.tr('search_squad_n', {'n': squad.length}),
              prefixIcon: const Icon(Icons.search),
            ),
          ),
        ),
        const SizedBox(width: 8),
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size(72, 48)),
          onPressed: xiSearch.text.trim().isEmpty ? null : () => _addToXI(xiSide, xiSearch.text.trim()),
          child: Text(context.tr('add')),
        ),
      ]),
      const SizedBox(height: 8),
      Wrap(spacing: 8, runSpacing: 8, children: [
        if (last.isNotEmpty)
          AppChip(
            label: context.tr('last_match_xi'),
            icon: const Icon(Icons.history, size: 16),
            onTap: () => setState(() => picked[xiSide]!
              ..clear()
              ..addAll(last)),
          ),
        AppChip(
          label: context.tr('paste_list'),
          icon: const Icon(Icons.content_paste, size: 16),
          onTap: () async {
            final r = await Navigator.push<AddedPlayers>(
                context, MaterialPageRoute(builder: (_) => PastePlayersScreen(teamId: t.id)));
            if (r == null) return;
            setState(() {
              for (final p in r.players) {
                if (!ids.contains(p.id)) ids.add(p.id);
              }
              captain[xiSide] = r.captainId ?? captain[xiSide];
              keeper[xiSide] = r.keeperId ?? keeper[xiSide];
            });
          },
        ),
        if (ids.isNotEmpty)
          AppChip(label: context.tr('clear'), onTap: () => setState(ids.clear)),
      ]),
      const SizedBox(height: 12),
      if (squad.isEmpty)
        EmptyState(
          icon: Icons.person_add_alt,
          title: context.tr('no_players_in', {'team': t.name}),
          subtitle: context.tr('type_names_above'),
        )
      else
        ListGroup(children: [
          for (final p in shown)
            CheckboxListTile(
              value: ids.contains(p.id),
              controlAffinity: ListTileControlAffinity.leading,
              title: Row(children: [
                Flexible(child: Text(p.name, style: T.title, overflow: TextOverflow.ellipsis)),
                if (captain[xiSide] == p.id) const Tag('C'),
                if (keeper[xiSide] == p.id) const Tag('WK'),
                if (DateTime.now().difference(p.createdAt).inHours < 12 && p.isGuest) const Tag('NEW'),
              ]),
              subtitle: Text(
                [
                  roleLabel(context, p.role),
                  ?said(p),
                ].join(' · '),
                style: T.sub,
              ),
              onChanged: (v) => setState(() => v == true ? ids.add(p.id) : ids.remove(p.id)),
            ),
        ]),
      _bottom(context.tr('next_roles'), () => _checkShort()),
    ]);
  }

  Future<void> _checkShort() async {
    for (final side in ['A', 'B']) {
      final n = picked[side]!.length;
      if (n >= 11 || planned[side] != null) continue;
      final choice = await showAppSheet<String>(
        context,
        SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(context.tr('only_n_picked', {'n': n, 'team': _team(side)!.name}), style: T.h2),
            const SizedBox(height: 4),
            Text(context.tr('short_sub'), style: T.sub),
            const SizedBox(height: 12),
            ListGroup(children: [
              ListRow(
                leading: const IconCircle(Icons.person_add_alt),
                title: context.tr('add_players_now'),
                onTap: () => Navigator.pop(context, 'add'),
              ),
              ListRow(
                leading: const IconCircle(Icons.schedule),
                title: context.tr('add_when_arrive'),
                subtitle: context.tr('add_when_arrive_sub'),
                onTap: () => Navigator.pop(context, 'later'),
              ),
              if (n >= 2)
                ListRow(
                  leading: const IconCircle(Icons.group_outlined),
                  title: context.tr('play_with_n', {'n': n}),
                  subtitle: context.tr('all_out_at', {'n': n - 1}),
                  onTap: () => Navigator.pop(context, 'short'),
                ),
            ]),
          ]),
        ),
      );
      if (!mounted || choice == null) return;
      if (choice == 'add') {
        setState(() => xiSide = side);
        return;
      }
      planned[side] = choice == 'later' ? 11 : null;
      if (choice == 'short') planned[side] = n;
    }
    setState(() => step = 2);
  }

  // ---------------------------------------------------------------- step 3

  Widget _roles(BuildContext context) {
    final s = context.watch<AppState>();
    final ids = picked[roleSide]!;
    String nm(String id) => s.clubPlayer(id)?.name ?? id;
    DropdownButtonFormField<String?> pick(String label, Map<String, String?> map) => DropdownButtonFormField<String?>(
          initialValue: ids.contains(map[roleSide]) ? map[roleSide] : null,
          decoration: InputDecoration(labelText: label),
          items: [
            DropdownMenuItem(value: null, child: Text(context.tr('not_set'))),
            for (final id in ids) DropdownMenuItem(value: id, child: Text(nm(id))),
          ],
          onChanged: (v) => setState(() => map[roleSide] = v),
        );
    return ListView(padding: const EdgeInsets.all(16), children: [
      Segmented(
        options: [teamA!.name, teamB!.name],
        index: roleSide == 'A' ? 0 : 1,
        onChanged: (i) => setState(() => roleSide = i == 0 ? 'A' : 'B'),
      ),
      const SizedBox(height: 16),
      SectionLabel(context.tr('captain_keeper')),
      KeyedSubtree(key: ValueKey('c$roleSide'), child: pick(context.tr('captain'), captain)),
      const SizedBox(height: 12),
      KeyedSubtree(key: ValueKey('k$roleSide'), child: pick(context.tr('wicketkeeper'), keeper)),
      const SizedBox(height: 20),
      Row(children: [
        Expanded(child: SectionLabel(context.tr('batting_order_opt'))),
        Text(context.tr('drag_to_reorder'), style: T.help),
      ]),
      if (ids.isEmpty)
        Text(context.tr('no_xi_yet'), style: T.sub)
      else
        ClipRRect(
          borderRadius: BorderRadius.circular(R.card),
          child: ReorderableListView(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: false,
            onReorder: (a, b) => setState(() {
              if (b > a) b--;
              ids.insert(b, ids.removeAt(a));
            }),
            children: [
              for (var i = 0; i < ids.length; i++)
                Material(
                  key: ValueKey(ids[i]),
                  color: Colors.white,
                  child: ListTile(
                    leading: Avatar('${i + 1}', size: 32),
                    title: Row(children: [
                      Flexible(child: Text(nm(ids[i]), style: T.title)),
                      if (keeper[roleSide] == ids[i]) const Tag('WK'),
                      if (captain[roleSide] == ids[i]) const Tag('C'),
                      if ((s.clubPlayer(ids[i])?.isGuest ?? false) &&
                          DateTime.now().difference(s.clubPlayer(ids[i])!.createdAt).inHours < 12)
                        const Tag('NEW'),
                    ]),
                    trailing: ReorderableDragStartListener(index: i, child: const Icon(Icons.drag_handle)),
                  ),
                ),
            ],
          ),
        ),
      const SizedBox(height: 8),
      Text(context.tr('any_batter_ok'), style: T.help),
      _bottom(context.tr('next_toss'), () => setState(() => step = 3)),
    ]);
  }

  // ---------------------------------------------------------------- step 4

  Future<void> _pickOpener(String which) async {
    final s = context.read<AppState>();
    final side = which == 'bowler' ? (_batFirst == 'A' ? 'B' : 'A') : _batFirst;
    final team = _team(side)!;
    final taken = {striker, nonStriker}..remove(which == 'striker' ? striker : which == 'non' ? nonStriker : null);
    final opts = <PickOption>[
      for (final id in picked[side]!)
        PickOption(id, s.clubPlayer(id)?.name ?? id,
            disabled: which != 'bowler' && taken.contains(id) ? context.trr('already_picked') : null),
      for (final e in newNames.entries)
        if (_newSide[e.key] == side) PickOption(e.key, e.value, tags: const ['NEW']),
    ];
    final r = await showPlayerPicker(
      context,
      title: switch (which) {
        'striker' => context.trr('striker_of', {'team': team.name}),
        'non' => context.trr('non_striker'),
        _ => context.trr('opening_bowler_of', {'team': team.name}),
      },
      options: opts,
      addNote: context.trr('new_joins_squad', {'team': team.name}),
      suggest: (typed) => [
        for (final p in s.similarIn(team.id, typed).where((p) => !picked[side]!.contains(p.id)))
          PickOption(p.id, p.name, subtitle: context.trr('in_squad_use', {'name': p.name})),
      ],
    );
    if (r == null) return;
    String id;
    if (r.id != null) {
      id = r.id!;
      if (s.clubPlayer(id) != null && !picked[side]!.contains(id)) picked[side]!.add(id);
    } else {
      id = 'new_${newId()}';
      newNames[id] = r.newName!;
      _newSide[id] = side;
    }
    setState(() {
      switch (which) {
        case 'striker':
          striker = id;
        case 'non':
          nonStriker = id;
        default:
          bowler = id;
      }
    });
  }

  final _newSide = <String, String>{};

  Widget _toss(BuildContext context) {
    final s = context.watch<AppState>();
    String nm(String? id) => id == null ? '' : newNames[id] ?? s.clubPlayer(id)?.name ?? id;
    Widget field(String label, String which, String? value) => FieldBlock(
          label: label,
          child: InkWell(
            onTap: () => _pickOpener(which),
            child: InputDecorator(
              decoration: const InputDecoration(suffixIcon: Icon(Icons.arrow_drop_down)),
              child: Row(children: [
                Flexible(
                  child: Text(value == null ? context.tr('tap_to_pick') : nm(value),
                      style: value == null ? T.sub : T.body),
                ),
                if (value != null && newNames.containsKey(value)) const Tag('NEW'),
              ]),
            ),
          ),
        );
    final batTeam = _team(_batFirst)!.name;
    final bowlTeam = _team(_batFirst == 'A' ? 'B' : 'A')!.name;
    final tour = s.tournament(widget.tournamentId ?? widget.existing?.tournamentId)?.name ?? '';
    // What the Facebook post is made from.
    final info = LivePostInfo(
      teamA: teamA!.name,
      teamB: teamB!.name,
      format: format,
      ground: ground.text.trim(),
      tournament: tour,
      toss: context.tr(decision == 'bat' ? 'gl_toss_bat' : 'gl_toss_bowl', {'team': _team(tossWinner)!.name}),
      xiA: [for (final id in picked['A']!) nm(id)],
      xiB: [for (final id in picked['B']!) nm(id)],
      link: (widget.existing?.isPublic ?? true) ? publicLink('m', _matchId) : null,
    );
    return ListView(padding: const EdgeInsets.all(16), children: [
      // A tournament match says which, as the post will.
      if (tour.isNotEmpty) ...[
        AppCard(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tour, style: T.sub),
            Text('${teamA!.name} ${context.tr('vs')} ${teamB!.name}', style: T.title),
          ]),
        ),
        const SizedBox(height: 16),
      ],
      FieldBlock(
        label: context.tr('toss_won_by'),
        child: Segmented(
          options: [teamA!.name, teamB!.name],
          index: tossWinner == 'A' ? 0 : 1,
          onChanged: (i) => setState(() {
            tossWinner = i == 0 ? 'A' : 'B';
            striker = nonStriker = bowler = null;
          }),
        ),
      ),
      const SizedBox(height: 16),
      FieldBlock(
        label: context.tr('chose_to', {'team': _team(tossWinner)!.name}),
        child: Segmented(
          options: [context.tr('bat'), context.tr('bowl')],
          index: decision == 'bat' ? 0 : 1,
          onChanged: (i) => setState(() {
            decision = i == 0 ? 'bat' : 'bowl';
            striker = nonStriker = bowler = null;
          }),
        ),
      ),
      const SizedBox(height: 12),
      AppCard(
        color: C.g50,
        borderColor: C.g100,
        child: Text(context.tr('bats_first', {'team': batTeam}), style: T.title),
      ),
      const SizedBox(height: 16),
      field('${context.tr('striker')} ($batTeam)', 'striker', striker),
      const SizedBox(height: 12),
      field(context.tr('non_striker'), 'non', nonStriker),
      const SizedBox(height: 12),
      field('${context.tr('opening_bowler')} ($bowlTeam)', 'bowler', bowler),
      const SizedBox(height: 8),
      Text(context.tr('openers_optional'), style: T.help),
      LiveSetupCard(plan: livePlan, info: info),
      _bottom(context.tr('start_scoring'), _starting ? null : _start, busy: _starting),
    ]);
  }
}
