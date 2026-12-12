import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../links.dart' show showPlayerPeek;
import '../../data/app_state.dart';
import '../../data/repository.dart' show DeleteKind;
import '../../data/seed.dart' show newId;
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';
import '../../widgets/motion.dart';
import '../../widgets/picture_sheet.dart';
import '../../widgets/pro_gate.dart';
import '../../widgets/swipe_row.dart';
import '../../widgets/tap_guard.dart';
import '../players/player_screens.dart';
import '../players/stats_views.dart';

/// A team's logo, or its short name in its colour (the shared [Avatar]).
class TeamBadge extends StatelessWidget {
  final Team team;
  final double size;
  const TeamBadge(this.team, {super.key, this.size = 40});
  @override
  Widget build(BuildContext context) => Avatar(
        team.shortName.isEmpty ? initialsOf(team.name) : team.shortName,
        pic: team.id.isEmpty ? null : PicRef.team(team.id),
        bg: Color(team.color),
        fg: Colors.white,
        size: size,
      );
}

String roleLabel(BuildContext context, PlayerRole r) => switch (r) {
      PlayerRole.batter => context.tr('role_batter'),
      PlayerRole.bowler => context.tr('role_bowler'),
      PlayerRole.allrounder => context.tr('role_allrounder'),
      // The keeper role is no longer offered; old keepers read as players.
      PlayerRole.keeper || PlayerRole.none => context.tr('player'),
    };

/// Small square tag such as C, WK, NEW.
class Tag extends StatelessWidget {
  final String text;
  final Color bg, fg;
  const Tag(this.text, {super.key, this.bg = C.g100, this.fg = C.g700});
  const Tag.warn(this.text, {super.key})
      : bg = C.dueBg,
        fg = C.dueFg;
  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsetsDirectional.only(start: 4),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(6)),
        child: Text(text, style: T.inter(11, 700, fg)),
      );
}

// ------------------------------------------------------------------ teams

class TeamsScreen extends StatelessWidget {
  const TeamsScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final own = s.teams.where((t) => t.isOwn).toList();
    final others = s.teams.where((t) => !t.isOwn).toList()
      ..sort((a, b) => (s.lastPlayed(b.id) ?? b.createdAt).compareTo(s.lastPlayed(a.id) ?? a.createdAt));
    Widget row(Team t) {
      final n = s.squadOf(t.id).length;
      final last = s.lastPlayed(t.id);
      return SwipeRow(
        title: t.name,
        subtitle: context.tr('n_players', {'n': n}),
        leading: TeamBadge(t),
        quick: [
          QuickAction.open(context,
              () => Navigator.push(context, MaterialPageRoute(builder: (_) => TeamSquadScreen(teamId: t.id)))),
          QuickAction(
              icon: Icons.insights_outlined,
              label: context.tr('team_stats'),
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => TeamStatsScreen(teamId: t.id)))),
        ],
        start: SwipeAction.edit(context, () => editTeamSheet(context, t)),
        end: [
          if (!t.isOwn && s.canDelete(DeleteKind.team)) SwipeAction.delete(context, () => deleteTeam(context, t)),
        ],
        child: ListRow(
          leading: TeamBadge(t),
          title: t.name,
          subtitle: [
            context.tr('n_players', {'n': n}),
            if (last != null) context.tr('last_played', {'d': DateFormat('d MMM').format(last)}),
          ].join(' · '),
          trailing: const Icon(Icons.chevron_right, color: C.muted),
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => TeamSquadScreen(teamId: t.id))),
        ),
      );
    }

    return FabScroll(child: Scaffold(
      appBar: AppBar(title: Text(context.tr('teams'))),
      floatingActionButton: AutoFab(
        heroTag: 'new_team',
        icon: Icons.add,
        label: context.tr('new_team'),
        onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const NewTeamScreen())),
      ),
      body: ListView(padding: Insets.fabList, children: [
        if (own.isNotEmpty) ...[
          SectionLabel(context.tr('your_team')),
          ListGroup(children: [for (final t in own) row(t)]),
          const SizedBox(height: 16),
        ],
        SectionLabel(context.tr('opponents')),
        if (others.isEmpty)
          EmptyState(
            icon: Icons.groups_outlined,
            title: context.tr('no_opponents'),
            subtitle: context.tr('no_opponents_sub'),
          )
        else
          ListGroup(children: [for (final t in others) row(t)]),
      ]),
    ));
  }
}

/// Rename a team, change its short name or colour.
Future<void> editTeamSheet(BuildContext context, Team t) async {
  final name = TextEditingController(text: t.name);
  final short = TextEditingController(text: t.shortName);
  var color = t.color;
  final ok = await showAppSheet<bool>(
    context,
    StatefulBuilder(
      builder: (context, set) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(context.tr('edit_team'), style: T.h2),
          const SizedBox(height: 12),
          Center(
            child: EditableAvatar(t.shortName.isEmpty ? initialsOf(t.name) : t.shortName,
                pic: PicRef.team(t.id), bg: Color(color), fg: Colors.white,
                canEdit: context.read<AppState>().canEditPictures),
          ),
          const SizedBox(height: 12),
          FieldBlock(label: context.tr('team_name'), child: TextField(controller: name)),
          const SizedBox(height: 12),
          FieldBlock(label: context.tr('short_name'), child: TextField(controller: short, maxLength: 4)),
          Wrap(spacing: 10, children: [
            for (final c in teamColors)
              GestureDetector(
                onTap: () => set(() => color = c),
                child: CircleAvatar(
                  radius: 18,
                  backgroundColor: Color(c),
                  child: c == color ? const Icon(Icons.check, color: Colors.white, size: 18) : null,
                ),
              ),
          ]),
          const SizedBox(height: 16),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(context.tr('save'))),
        ]),
      ),
    ),
  );
  if (ok == true && name.text.trim().isNotEmpty && context.mounted) {
    t
      ..name = name.text.trim()
      ..shortName = short.text.trim().toUpperCase()
      ..color = color;
    await context.read<AppState>().saveTeam(t);
  }
}

/// Asks, then deletes a team. Old scorecards keep its name and players.
Future<void> deleteTeam(BuildContext context, Team t) async {
  final ok = await confirmDelete(context,
      title: context.trr('sw_del_team_t'), body: context.trr('sw_del_team_b', {'name': t.name}));
  if (ok && context.mounted) deleteWithUndo(context, DeleteKind.team, t.id, t.name);
}

/// A player row in a squad list: swipe right to edit, left to delete or
/// mark inactive.
Widget playerSwipe(BuildContext context, ClubPlayer p, {required Widget child}) {
  final s = context.read<AppState>();
  return SwipeRow(
    // A long press shows the player's numbers first (see [showPlayerPeek]).
    longPress: false,
    start: SwipeAction.edit(context, () => showAppSheet(context, EditPlayerSheet(player: p))),
    end: [
      SwipeAction(
        icon: p.active ? Icons.pause_circle_outline : Icons.play_circle_outline,
        label: context.tr(p.active ? 'sw_inactive_short' : 'sw_active_short'),
        color: C.muted,
        onTap: () {
          p.active = !p.active;
          s.savePlayers([p]);
        },
      ),
      // A member's player comes back with the member: remove the member instead.
      if (p.isGuest && s.canDelete(DeleteKind.player))
        SwipeAction.delete(context, () => deleteWithUndo(context, DeleteKind.player, p.id, p.name)),
    ],
    child: child,
  );
}

/// Quick team creation: name, short name, colour, then how to add players.
/// Pops with the new [Team].
class NewTeamScreen extends StatefulWidget {
  final String? initialName;
  const NewTeamScreen({super.key, this.initialName});
  @override
  State<NewTeamScreen> createState() => _NewTeamScreenState();
}

class _NewTeamScreenState extends State<NewTeamScreen> {
  /// The new team's id from the start, so its logo can be picked first.
  final _id = newId();
  late final name = TextEditingController(text: widget.initialName ?? '');
  late final short = TextEditingController(text: shortNameOf(widget.initialName ?? ''));
  bool shortEdited = false;
  int color = teamColors[1];

  Future<void> _create(String how) => once(this, () => _doCreate(how));

  Future<void> _doCreate(String how) async {
    final s = context.read<AppState>();
    final n = name.text.trim();
    if (n.isEmpty) return;
    if (s.teams.any((t) => t.name.toLowerCase() == n.toLowerCase())) {
      toast(context, context.trr('team_exists', {'name': n}));
      return;
    }
    final t = Team(id: _id, name: n, shortName: short.text.trim().toUpperCase(), color: color);
    await s.saveTeam(t);
    if (!mounted) return;
    if (how == 'type') {
      await Navigator.push(context, MaterialPageRoute(builder: (_) => QuickAddPlayersScreen(teamId: t.id)));
    } else if (how == 'paste') {
      await Navigator.push(context, MaterialPageRoute(builder: (_) => PastePlayersScreen(teamId: t.id)));
    }
    if (mounted) Navigator.pop(context, t);
  }

  @override
  Widget build(BuildContext context) {
    final preview = Team(id: _id, name: name.text.isEmpty ? '?' : name.text, shortName: short.text, color: color);
    final ok = name.text.trim().isNotEmpty;
    Widget option(IconData icon, String title, String sub, String how) => ListRow(
          leading: IconCircle(icon),
          title: title,
          subtitle: sub,
          trailing: const Icon(Icons.chevron_right, color: C.muted),
          onTap: ok ? () => _create(how) : null,
        );
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('new_team'))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Center(
          child: EditableAvatar(preview.shortName.isEmpty ? initialsOf(preview.name) : preview.shortName,
              pic: PicRef.team(_id), bg: Color(color), fg: Colors.white),
        ),
        const SizedBox(height: 4),
        Center(child: Text(context.tr('logo_optional'), style: T.help)),
        const SizedBox(height: 16),
        FieldBlock(
          label: context.tr('team_name'),
          child: TextField(
            controller: name,
            autofocus: widget.initialName == null,
            textCapitalization: TextCapitalization.words,
            onChanged: (v) => setState(() {
              if (!shortEdited) short.text = shortNameOf(v);
            }),
          ),
        ),
        const SizedBox(height: 16),
        FieldBlock(
          label: context.tr('short_name'),
          child: TextField(
            controller: short,
            maxLength: 4,
            textCapitalization: TextCapitalization.characters,
            decoration: InputDecoration(helperText: context.tr('short_name_help'), counterText: ''),
            onChanged: (_) => setState(() => shortEdited = true),
          ),
        ),
        const SizedBox(height: 16),
        FieldBlock(
          label: context.tr('colour'),
          child: Wrap(spacing: 10, runSpacing: 10, children: [
            for (final c in teamColors)
              GestureDetector(
                onTap: () => setState(() => color = c),
                child: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: Color(c),
                    shape: BoxShape.circle,
                    border: Border.all(color: c == color ? C.ink : Colors.transparent, width: 3),
                  ),
                  child: c == color ? const Icon(Icons.check, color: Colors.white, size: 20) : null,
                ),
              ),
          ]),
        ),
        const SizedBox(height: 20),
        SectionLabel(context.tr('players')),
        ListGroup(children: [
          option(Icons.keyboard_outlined, context.tr('add_players_now'), context.tr('add_players_now_sub'), 'type'),
          option(Icons.content_paste, context.tr('paste_list'), context.tr('paste_list_sub'), 'paste'),
          option(Icons.sports_cricket_outlined, context.tr('add_during_match'), context.tr('add_during_match_sub'),
              'later'),
        ]),
      ]),
    );
  }
}

// ------------------------------------------------------------------ squad

class TeamSquadScreen extends StatefulWidget {
  final String teamId;
  const TeamSquadScreen({super.key, required this.teamId});
  @override
  State<TeamSquadScreen> createState() => _TeamSquadScreenState();
}

class _TeamSquadScreenState extends State<TeamSquadScreen> {
  String filter = 'all';

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final t = s.team(widget.teamId);
    if (t == null) return const Scaffold();
    final all = s.squadOf(t.id, includeInactive: true);
    final active = all.where((p) => p.active).toList();
    final members = active.where((p) => !p.isGuest).toList();
    final guests = active.where((p) => p.isGuest).toList();
    final inactive = all.where((p) => !p.active).toList();
    final merged = s.data.players
        .where((p) =>
            p.teamId == t.id && p.isMerged && DateTime.now().difference(p.mergedAt ?? DateTime(2000)).inDays < 30)
        .toList();
    final shown = switch (filter) {
      'members' => members,
      'guests' => guests,
      'inactive' => inactive,
      _ => active,
    };
    final dups = s.duplicatesIn(t.id);
    final dupIds = {for (final d in dups) ...[d.$1.id, d.$2.id]};
    final stats = s.stats();

    return Scaffold(
      appBar: AppBar(
        title: Text(context.tr('squad_of', {'team': t.name})),
        actions: [
          AppMenuButton<String>(
            onSelected: (v) async {
              if (v == 'edit') {
                editTeamSheet(context, t);
              } else {
                if (!await requirePro(context, 'player_stats') || !context.mounted) return;
                Navigator.push(context, MaterialPageRoute(builder: (_) => TeamStatsScreen(teamId: t.id)));
              }
            },
            items: [
              AppMenuItem(
                value: 'stats',
                icon: Icons.insights_outlined,
                label: context.tr('team_stats'),
                badge: const ProTag(feature: 'player_stats'),
              ),
              AppMenuItem(value: 'edit', icon: Icons.edit_outlined, label: context.tr('edit_team'), dividerAbove: true),
            ],
          ),
        ],
      ),
      body: all.isEmpty
          ? ListView(children: [
              if (s.offline) InfoBanner(context.tr('squad_offline')),
              EmptyState(
                icon: Icons.person_add_alt,
                title: context.tr('no_players_in', {'team': t.name}),
                subtitle: context.tr('no_players_sub'),
                action: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  FilledButton(
                    onPressed: () => Navigator.push(
                        context, MaterialPageRoute(builder: (_) => QuickAddPlayersScreen(teamId: t.id))),
                    child: Text(context.tr('add_players')),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton(
                    onPressed: () => Navigator.push(
                        context, MaterialPageRoute(builder: (_) => PastePlayersScreen(teamId: t.id))),
                    child: Text(context.tr('paste_list')),
                  ),
                ]),
              ),
            ])
          : ListView(padding: Insets.fabListTight, children: [
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(children: [
                  for (final (k, n) in [
                    ('all', active.length),
                    ('members', members.length),
                    ('guests', guests.length),
                    ('inactive', inactive.length + merged.length),
                  ])
                    Padding(
                      padding: const EdgeInsetsDirectional.only(end: 8),
                      child: AppChip(
                        label: '${context.tr('filter_$k')} $n',
                        selected: filter == k,
                        onTap: () => setState(() => filter = k),
                      ),
                    ),
                ]),
              ),
              const SizedBox(height: 12),
              for (final d in dups.take(2))
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(R.card),
                    child: InfoBanner(
                      context.tr('maybe_same', {'a': d.$1.name, 'b': d.$2.name}),
                      kind: BannerKind.warn,
                      action: TextButton(
                        onPressed: () => Navigator.push(
                            context, MaterialPageRoute(builder: (_) => MergePlayersScreen(a: d.$1, b: d.$2))),
                        child: Text(context.tr('review')),
                      ),
                    ),
                  ),
                ),
              if (shown.isNotEmpty)
                ListGroup(children: [
                  for (final p in shown)
                    playerSwipe(
                      context,
                      p,
                      child: ListRow(
                          leading: Avatar(p.initials, pic: s.personPic(p.id)),
                          title: p.name,
                          subtitle: [
                            roleLabel(context, p.role),
                            context.tr('n_matches', {'n': stats[p.id]?.matches ?? 0}),
                            p.isGuest ? context.tr('guest') : context.tr('member'),
                          ].join(' · '),
                          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                            if (DateTime.now().difference(p.createdAt).inDays < 7 && p.isGuest) const Tag('NEW'),
                            if (dupIds.contains(p.id)) Tag.warn(context.tr('duplicate_q')),
                          ]),
                          onTap: () => Navigator.push(
                              context, MaterialPageRoute(builder: (_) => PlayerProfileScreen(playerId: p.id))),
                          onLongPress: () => showPlayerPeek(context, p.id, more: [
                            QuickAction(
                              icon: p.active ? Icons.pause_circle_outline : Icons.play_circle_outline,
                              label: context.trr(p.active ? 'sw_inactive_short' : 'sw_active_short'),
                              onTap: () {
                                p.active = !p.active;
                                s.savePlayers([p]);
                              },
                            ),
                            if (p.isGuest && s.canDelete(DeleteKind.player))
                              QuickAction.delete(
                                  context, () => deleteWithUndo(context, DeleteKind.player, p.id, p.name)),
                          ]),
                        ),
                    ),
                ]),
              if (filter == 'inactive' && merged.isNotEmpty) ...[
                const SizedBox(height: 16),
                SectionLabel(context.tr('merged_players')),
                ListGroup(children: [
                  for (final p in merged)
                    ListRow(
                      leading: Avatar(p.initials, pic: s.personPic(p.id)),
                      title: p.name,
                      subtitle: context.tr('merged_into', {'name': s.playerName(p.mergedInto!)}),
                      trailing: TextButton(
                        onPressed: () => s.unmerge(p),
                        child: Text(context.tr('undo')),
                      ),
                    ),
                ]),
              ],
              const SizedBox(height: 12),
              Text(context.tr('guests_note'), style: T.help),
            ]),
      bottomNavigationBar: all.isEmpty
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: Row(children: [
                  Expanded(
                    child: FilledButton.icon(
                      icon: const Icon(Icons.person_add_alt),
                      onPressed: () => Navigator.push(
                          context, MaterialPageRoute(builder: (_) => QuickAddPlayersScreen(teamId: t.id))),
                      label: Text(context.tr('add_players')),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.content_paste),
                      onPressed: () => Navigator.push(
                          context, MaterialPageRoute(builder: (_) => PastePlayersScreen(teamId: t.id))),
                      label: Text(context.tr('paste_list')),
                    ),
                  ),
                ]),
              ),
            ),
    );
  }
}

// -------------------------------------------------------------- quick add

/// Players added by [QuickAddPlayersScreen] or [PastePlayersScreen], with the
/// captain picked there.
class AddedPlayers {
  final List<ClubPlayer> players;
  final String? captainId;
  const AddedPlayers(this.players, {this.captainId});
}

/// Type a name, press Enter, type the next. Pops with [AddedPlayers].
class QuickAddPlayersScreen extends StatefulWidget {
  final String teamId;
  final String? matchId;
  const QuickAddPlayersScreen({super.key, required this.teamId, this.matchId});
  @override
  State<QuickAddPlayersScreen> createState() => _QuickAddPlayersScreenState();
}

class _QuickAddPlayersScreenState extends State<QuickAddPlayersScreen> {
  final name = TextEditingController();
  final focus = FocusNode();
  PlayerRole role = PlayerRole.none;
  final added = <ClubPlayer>[];
  String? captain;
  String? hint;

  Future<void> _add() => once(this, _doAdd);

  Future<void> _doAdd() async {
    final s = context.read<AppState>();
    final n = name.text.trim();
    if (n.isEmpty) return;
    final same = s.squadOf(widget.teamId).where((p) => p.name.toLowerCase() == n.toLowerCase());
    if (same.isNotEmpty || added.any((p) => p.name.toLowerCase() == n.toLowerCase())) {
      setState(() => hint = context.trr('already_in_squad', {'name': n}));
      return;
    }
    final p = await s.addPlayer(widget.teamId, n, role: role, matchId: widget.matchId);
    setState(() {
      added.add(p);
      name.clear();
      hint = null;
    });
    focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final t = s.team(widget.teamId);
    final similar = name.text.trim().length < 2
        ? <ClubPlayer>[]
        : s.similarIn(widget.teamId, name.text).where((p) => !added.contains(p)).toList();
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('players_of', {'team': t?.name ?? ''}))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        if (s.offline || s.connected == false)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: ClipRRect(
                borderRadius: BorderRadius.circular(R.card), child: InfoBanner(context.tr('saved_on_phone'))),
          ),
        FieldBlock(
          label: context.tr('player_name'),
          // Same name field and Add button as the playing XI and the
          // scoring "pick a player" sheet.
          child: Row(children: [
            Expanded(
              child: TextField(
                controller: name,
                focusNode: focus,
                autofocus: true,
                textCapitalization: TextCapitalization.words,
                textInputAction: TextInputAction.next,
                onChanged: (_) => setState(() => hint = null),
                onSubmitted: (_) => _add(),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(72, 48)),
              onPressed: name.text.trim().isEmpty ? null : _add,
              child: Text(context.tr('add')),
            ),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(context.tr('enter_to_add'), style: T.help),
        ),
        if (hint != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(hint!, style: T.err)),
        if (similar.isNotEmpty && hint == null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(context.tr('similar_in_squad', {'names': similar.map((p) => p.name).join(', ')}),
                style: T.inter(13, 500, C.dueFg)),
          ),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
            child: ChoiceChips<PlayerRole>(
              value: role,
              onChanged: (r) => setState(() => role = role == r ? PlayerRole.none : r),
              options: [
                for (final r in [PlayerRole.batter, PlayerRole.bowler, PlayerRole.allrounder])
                  (r, roleLabel(context, r)),
              ],
            ),
          ),
        ]),
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(context.tr('optional'), style: T.help),
        ),
        const SizedBox(height: 16),
        if (added.isNotEmpty) ...[
          SectionLabel('${context.tr('added')} · ${added.length}'),
          Text(context.tr('tap_for_c'), style: T.help),
          const SizedBox(height: 8),
          ListGroup(children: [
            for (var i = 0; i < added.length; i++)
              ListRow(
                leading: Avatar('${i + 1}', size: 32),
                title: added[i].name,
                trailing: captain == added[i].id ? const Tag('C') : null,
                onTap: () => setState(() => captain = captain == added[i].id ? null : added[i].id),
              ),
          ]),
        ],
        const SizedBox(height: 16),
        FilledButton(
          onPressed: () => Navigator.pop(context, AddedPlayers(added, captainId: captain)),
          child: Text(added.isEmpty ? context.tr('done') : context.tr('done_n_players', {'n': added.length})),
        ),
        const SizedBox(height: 8),
        Text(context.tr('fewer_than_11_ok'), style: T.help, textAlign: TextAlign.center),
      ]),
    );
  }
}

// ------------------------------------------------------------------ paste

class PastePlayersScreen extends StatefulWidget {
  final String teamId;
  final String? matchId;
  const PastePlayersScreen({super.key, required this.teamId, this.matchId});
  @override
  State<PastePlayersScreen> createState() => _PastePlayersScreenState();
}

class _PastePlayersScreenState extends State<PastePlayersScreen> {
  final text = TextEditingController();
  bool busy = false;

  Future<void> _save(List<PastedPlayer> list) async {
    final s = context.read<AppState>();
    setState(() => busy = true);
    final squad = s.squadOf(widget.teamId);
    final out = <ClubPlayer>[];
    String? captain;
    final fresh = <ClubPlayer>[];
    for (final p in list) {
      var cp = squad.where((x) => x.name.toLowerCase() == p.name.toLowerCase()).firstOrNull;
      if (cp == null) {
        cp = ClubPlayer(
          id: newId(),
          teamId: widget.teamId,
          name: p.name,
          role: PlayerRole.none,
          addedInMatch: widget.matchId,
        );
        fresh.add(cp);
      }
      out.add(cp);
      if (p.captain) captain ??= cp.id;
    }
    await s.savePlayers(fresh);
    if (mounted) Navigator.pop(context, AddedPlayers(out, captainId: captain));
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final r = parsePlayerList(text.text);
    final squad = s.squadOf(widget.teamId);
    bool inSquad(String n) => squad.any((x) => x.name.toLowerCase() == n.toLowerCase());
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('paste_players'))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        FieldBlock(
          label: context.tr('paste_label'),
          child: TextField(
            controller: text,
            autofocus: true,
            minLines: 5,
            maxLines: 10,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(hintText: '1. Usman Tariq (c)\n2. Waqar Ali\n3. Hamza Butt'),
          ),
        ),
        const SizedBox(height: 16),
        if (r.players.isNotEmpty) ...[
          SectionLabel(context.tr('found_n_players', {'n': r.players.length})),
          ListGroup(children: [
            for (final p in r.players)
              ListRow(
                leading: Avatar(initialsOf(p.name), size: 36),
                title: p.name,
                subtitle: [
                  if (p.captain) context.tr('captain_from_c'),
                  if (inSquad(p.name)) context.tr('already_in_squad_short'),
                ].join(' · '),
                trailing: p.captain ? const Tag('C') : null,
              ),
          ]),
          for (final rep in r.repeats.toSet())
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(context.tr('appears_twice', {'name': rep}), style: T.inter(13, 500, C.dueFg)),
            ),
        ],
        const SizedBox(height: 16),
        FilledButton(
          onPressed: r.players.isEmpty || busy ? null : () => _save(r.players),
          child: Text(context.tr('add_n_players', {'n': r.players.length})),
        ),
      ]),
    );
  }
}

// ------------------------------------------------------------------ merge

class MergePlayersScreen extends StatefulWidget {
  final ClubPlayer a, b;
  const MergePlayersScreen({super.key, required this.a, required this.b});
  @override
  State<MergePlayersScreen> createState() => _MergePlayersScreenState();
}

class _MergePlayersScreenState extends State<MergePlayersScreen> {
  late ClubPlayer keep = _defaultKeep();

  ClubPlayer _defaultKeep() {
    final a = widget.a, b = widget.b;
    if (a.isGuest != b.isGuest) return a.isGuest ? b : a;
    return a.name.length >= b.name.length ? a : b;
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final st = s.stats();
    final drop = keep == widget.a ? widget.b : widget.a;
    String line(ClubPlayer p) {
      final x = st[p.id];
      return [
        p.isGuest ? context.tr('guest') : context.tr('member'),
        context.tr('n_matches', {'n': x?.matches ?? 0}),
        context.tr('n_runs', {'n': x?.runs ?? 0}),
        if (p.isGuest) context.tr('added_on', {'d': DateFormat('d MMM').format(p.createdAt)}),
      ].join(' · ');
    }

    final km = (st[keep.id]?.matches ?? 0) + (st[drop.id]?.matches ?? 0);
    final kr = (st[keep.id]?.runs ?? 0) + (st[drop.id]?.runs ?? 0);
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('merge_players'))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Text(context.tr('merge_intro'), style: T.body),
        const SizedBox(height: 16),
        for (final p in [widget.a, widget.b])
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: AppCard(
              borderColor: keep == p ? C.g700 : C.line,
              onTap: () => setState(() => keep = p),
              child: Row(children: [
                Icon(keep == p ? Icons.radio_button_checked : Icons.radio_button_off,
                    color: keep == p ? C.g700 : C.muted),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(context.tr('keep_name', {'name': p.name}), style: T.title),
                    Text(line(p), style: T.sub),
                  ]),
                ),
              ]),
            ),
          ),
        const SizedBox(height: 8),
        AppCard(
          color: C.g50,
          borderColor: C.g100,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SectionLabel(context.tr('after_merging')),
            Text('${keep.name} · ${context.tr('n_matches', {'n': km})} · ${context.tr('n_runs', {'n': kr})}',
                style: T.title),
            Text(context.tr('scorecards_show', {'name': keep.name}), style: T.sub),
          ]),
        ),
        const SizedBox(height: 24),
        FilledButton(
          onPressed: () async {
            final msg = context.trr('merged_toast', {'name': keep.name});
            final undo = context.trr('undo');
            final messenger = ScaffoldMessenger.of(context);
            await s.mergePlayers(keep, drop);
            if (!context.mounted) return;
            Navigator.pop(context, true);
            messenger.showSnackBar(SnackBar(
              content: Text(msg),
              persist: false,
              action: SnackBarAction(label: undo, onPressed: () => s.unmerge(drop)),
            ));
          },
          child: Text(context.tr('merge_players')),
        ),
        TextButton(onPressed: () => Navigator.pop(context, false), child: Text(context.tr('not_same_person'))),
      ]),
    );
  }
}
