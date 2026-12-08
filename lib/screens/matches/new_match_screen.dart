import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../data/app_state.dart';
import '../../data/seed.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';
import 'scoring_screen.dart';

/// Step by step: teams and format, playing XI, toss.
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
  late final teamA = TextEditingController(text: widget.existing?.teamA ?? widget.teamA);
  late final teamB = TextEditingController(text: widget.existing?.teamB ?? widget.teamB ?? '');
  late final ground = TextEditingController(text: widget.existing?.ground ?? '');
  late String format = widget.existing?.format ?? (widget.overs == 10 ? 'T10' : 'T20');
  late final overs = TextEditingController(text: '${widget.existing?.overs ?? widget.overs ?? 20}');
  final bpo = TextEditingController(text: '6');
  String ballType = 'tape';
  bool freeHit = true, lastMan = false;
  List<Player> squadA = [], squadB = [];
  final Set<String> pickedA = {};
  String tossWinner = 'A', decision = 'bat';
  final newPlayer = TextEditingController();

  @override
  void initState() {
    super.initState();
    final s = context.read<AppState>();
    teamA.text = teamA.text.isEmpty ? s.club.name.split(' ').first : teamA.text;
    squadA = [
      for (final m in s.data.members.where((m) => m.active)) Player('a_${m.id}', m.name, memberId: m.id)
    ];
    final ex = widget.existing;
    final yes = ex?.availability.entries.where((e) => e.value == 'yes').map((e) => e.key).toSet() ?? {};
    for (final p in squadA) {
      if (yes.isEmpty ? pickedA.length < 11 : yes.contains(p.memberId)) pickedA.add(p.id);
    }
    if (ex != null && ex.squadB.isNotEmpty) squadB = List.of(ex.squadB);
  }

  void _setFormat(String f) => setState(() {
        format = f;
        overs.text = switch (f) { 'T10' => '10', 'T20' => '20', 'ODI 50' => '50', _ => overs.text };
      });

  List<Player> get _xiA => squadA.where((p) => pickedA.contains(p.id)).toList();

  List<Player> get _xiB {
    if (squadB.length >= 2) return squadB;
    final n = _xiA.length.clamp(2, 11);
    final name = teamB.text.trim().isEmpty ? 'Opponent' : teamB.text.trim();
    return [for (var i = 0; i < n; i++) Player('b_${newId().substring(0, 8)}', '$name ${i + 1}')];
  }

  Future<void> _start() async {
    final s = context.read<AppState>();
    final xiB = _xiB;
    final ex = widget.existing;
    final m = MatchRecord(
      id: ex?.id ?? newId(),
      teamA: teamA.text.trim(),
      teamB: teamB.text.trim(),
      format: format,
      overs: int.tryParse(overs.text) ?? 20,
      ballsPerOver: int.tryParse(bpo.text) ?? 6,
      ballType: ballType,
      ground: ground.text.trim(),
      startsAt: ex?.startsAt ?? DateTime.now(),
      status: MatchStatus.live,
      squadA: _xiA,
      squadB: xiB,
      tossWinner: tossWinner,
      tossDecision: decision,
      battingFirst: decision == 'bat' ? tossWinner : (tossWinner == 'A' ? 'B' : 'A'),
      freeHit: freeHit,
      lastManBats: lastMan,
      innings: [[]],
      tournamentId: widget.tournamentId ?? ex?.tournamentId,
      fixtureId: widget.fixtureId ?? ex?.fixtureId,
      availability: ex?.availability,
      kind: 'match',
    );
    await s.saveMatch(m);
    if (!mounted) return;
    Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => ScoringScreen(matchId: m.id)));
  }

  @override
  Widget build(BuildContext context) {
    final titles = [context.tr('teams_format'), context.tr('playing_xi'), context.tr('toss')];
    return Scaffold(
      appBar: AppBar(
        title: Text(context.tr('new_match')),
        leading: BackButton(onPressed: () => step == 0 ? Navigator.pop(context) : setState(() => step--)),
      ),
      body: Column(children: [
        Container(
          color: Colors.white,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${context.tr('step_of', {'a': step + 1, 'b': 3})} · ${titles[step]}', style: T.sub),
            const SizedBox(height: 8),
            StepBar(steps: 3, current: step),
          ]),
        ),
        Expanded(child: [_teams, _xi, _toss][step](context)),
      ]),
    );
  }

  Widget _bottom(String label, VoidCallback? onTap) => Padding(
        padding: const EdgeInsets.only(top: 24),
        child: FilledButton(onPressed: onTap, child: Text(label)),
      );

  Widget _teams(BuildContext context) => ListView(padding: const EdgeInsets.all(16), children: [
        Row(children: [
          Expanded(
              child: FieldBlock(label: context.tr('your_team'), child: TextField(controller: teamA))),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 28, 8, 0),
            child: Text(context.tr('vs'), style: T.sub),
          ),
          Expanded(
              child: FieldBlock(
                  label: context.tr('opponent'),
                  child: TextField(controller: teamB, onChanged: (_) => setState(() {})))),
        ]),
        const SizedBox(height: 16),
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
            context.tr('next_xi'),
            teamA.text.trim().isEmpty || teamB.text.trim().isEmpty || (int.tryParse(overs.text) ?? 0) <= 0
                ? null
                : () => setState(() => step = 1)),
      ]);

  Widget _xi(BuildContext context) => ListView(padding: const EdgeInsets.all(16), children: [
        Row(children: [
          Expanded(child: Text(teamA.text, style: T.h2)),
          Text(context.tr('selected_n', {'n': pickedA.length}), style: T.sub),
        ]),
        const SizedBox(height: 8),
        ListGroup(children: [
          for (final p in squadA)
            CheckboxListTile(
              value: pickedA.contains(p.id),
              title: Text(p.name, style: T.title),
              onChanged: (v) => setState(() => v == true ? pickedA.add(p.id) : pickedA.remove(p.id)),
            ),
        ]),
        const SizedBox(height: 20),
        Row(children: [
          Expanded(child: Text(teamB.text, style: T.h2)),
          Text(context.tr('selected_n', {'n': squadB.length}), style: T.sub),
        ]),
        const SizedBox(height: 4),
        Text(context.tr('opponent'), style: T.sub),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
            child: TextField(
              controller: newPlayer,
              decoration: InputDecoration(hintText: context.tr('player_name')),
              onSubmitted: (_) => _addB(),
            ),
          ),
          const SizedBox(width: 8),
          IconButton.filled(
            style: IconButton.styleFrom(backgroundColor: C.g700),
            onPressed: _addB,
            icon: const Icon(Icons.add),
          ),
        ]),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final p in squadB)
            InputChip(
              label: Text(p.name),
              onDeleted: () => setState(() => squadB.remove(p)),
            ),
        ]),
        if (squadB.length < 2)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text('Leave empty to use numbered players (${teamB.text} 1, 2, …).', style: T.help),
          ),
        _bottom(context.tr('next_toss'), pickedA.length < 2 ? null : () => setState(() => step = 2)),
      ]);

  void _addB() {
    final n = newPlayer.text.trim();
    if (n.isEmpty) return;
    setState(() {
      squadB.add(Player('b_${newId().substring(0, 8)}', n));
      newPlayer.clear();
    });
  }

  Widget _toss(BuildContext context) => ListView(padding: const EdgeInsets.all(16), children: [
        FieldBlock(
          label: context.tr('toss_won_by'),
          child: Segmented(
            options: [teamA.text, teamB.text],
            index: tossWinner == 'A' ? 0 : 1,
            onChanged: (i) => setState(() => tossWinner = i == 0 ? 'A' : 'B'),
          ),
        ),
        const SizedBox(height: 16),
        FieldBlock(
          label: context.tr('elected_to'),
          child: Segmented(
            options: [context.tr('bat'), context.tr('bowl')],
            index: decision == 'bat' ? 0 : 1,
            onChanged: (i) => setState(() => decision = i == 0 ? 'bat' : 'bowl'),
          ),
        ),
        const SizedBox(height: 16),
        AppCard(
          color: C.g50,
          borderColor: C.g100,
          child: Text(
            '${tossWinner == 'A' ? teamA.text : teamB.text} ${context.tr('won_toss')} '
            '${context.tr(decision).toLowerCase()}.',
            style: T.title,
          ),
        ),
        _bottom(context.tr('start_scoring'), _start),
      ]);
}
