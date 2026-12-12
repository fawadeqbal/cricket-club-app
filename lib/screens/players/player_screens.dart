import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../links.dart' show showPlayerPeek;
import '../../data/app_state.dart';
import '../../data/seed.dart' show newId;
import '../../data/supabase_repository.dart' show SupabaseAuth;
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../services/app_links.dart';
import '../../services/export_service.dart';
import '../../stats/stats.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';
import '../../widgets/picture_sheet.dart';
import '../../widgets/pro_gate.dart';
import '../matches/scorecard_screen.dart';
import '../teams/teams_screens.dart';
import 'stats_views.dart';
import '../../widgets/charts.dart';

/// Scope chips used on stats screens: all cricket, friendlies, tournaments,
/// then each tournament that has scored matches.
class ScopeChips extends StatelessWidget {
  final StatsScope value;
  final ValueChanged<StatsScope> onChanged;
  final bool friendlies;
  const ScopeChips({super.key, required this.value, required this.onChanged, this.friendlies = true});
  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final tours = s.data.tournaments
        .where((t) => s.data.matches.any((m) => m.tournamentId == t.id && m.status == MatchStatus.completed))
        .toList();
    final opts = <(StatsScope, String)>[
      (const StatsScope.all(), context.tr('all_cricket')),
      if (friendlies) (const StatsScope.friendlies(), context.tr('friendlies')),
      if (friendlies) (const StatsScope.tournaments(), context.tr('tournaments')),
      (StatsScope.all(year: DateTime.now().year), '${DateTime.now().year}'),
      for (final t in tours) (StatsScope.tournament(t.id), t.name),
    ];
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(children: [
        for (final o in opts)
          Padding(
            padding: const EdgeInsetsDirectional.only(end: 8),
            child: AppChip(label: o.$2, selected: o.$1 == value, onTap: () => onChanged(o.$1)),
          ),
      ]),
    );
  }
}

class PlayerProfileScreen extends StatefulWidget {
  final String playerId;
  const PlayerProfileScreen({super.key, required this.playerId});
  @override
  State<PlayerProfileScreen> createState() => _PlayerProfileScreenState();
}

class _PlayerProfileScreenState extends State<PlayerProfileScreen> with SingleTickerProviderStateMixin {
  late final tabs = TabController(length: 4, vsync: this);
  StatsScope scope = const StatsScope.all();

  @override
  void dispose() {
    tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final id = s.resolve(widget.playerId);
    final cp = s.clubPlayer(id);
    final name = s.playerName(id);
    final st = s.stats(scope)[id] ?? PlayerStats(id);
    final team = s.team(cp?.teamId);
    final sub = [
      team?.name ?? s.teamNameOf(id),
      if (cp != null) roleLabel(context, cp.role),
      if (cp != null) cp.isGuest ? context.tr('guest') : context.tr('member'),
      if (cp != null && cp.isGuest && cp.addedInMatch != null)
        context.tr('added_during_match', {'d': DateFormat('d MMM').format(cp.createdAt)}),
    ].where((x) => x.isNotEmpty).join(' · ');

    return Scaffold(
      appBar: AppBar(
        title: Text(name),
        actions: [
          AppMenuButton<String>(
            onSelected: (v) async {
              if (v == 'compare') {
                if (!await requirePro(context, 'player_stats') || !context.mounted) return;
                Navigator.push(context, MaterialPageRoute(builder: (_) => ComparePlayersScreen(a: id)));
              } else if (cp != null) {
                _action(v, cp);
              }
            },
            items: [
              AppMenuItem(
                value: 'compare',
                icon: Icons.compare_arrows,
                label: context.tr('compare_players'),
                badge: const ProTag(feature: 'player_stats'),
              ),
              if (cp != null) ...[
                AppMenuItem(value: 'edit', icon: Icons.edit_outlined, label: context.tr('edit_player'), dividerAbove: true),
                if (cp.isGuest)
                  AppMenuItem(value: 'member', icon: Icons.badge_outlined, label: context.tr('make_member')),
                AppMenuItem(value: 'invite', icon: Icons.person_add_alt, label: context.tr('invite_to_app')),
                AppMenuItem(value: 'move', icon: Icons.swap_horiz, label: context.tr('move_team')),
                AppMenuItem(value: 'merge', icon: Icons.merge_type, label: context.tr('merge_with')),
                AppMenuItem(
                  value: 'active',
                  icon: cp.active ? Icons.pause_circle_outline : Icons.play_circle_outline,
                  label: cp.active ? context.tr('mark_inactive') : context.tr('mark_active'),
                  danger: cp.active,
                  dividerAbove: true,
                ),
              ],
            ],
          ),
        ],
      ),
      body: NestedScrollView(
        headerSliverBuilder: (_, _) => [
          SliverToBoxAdapter(
            child: Container(
              color: Colors.white,
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  // Tap to add or change the photo (one photo per person).
                  EditableAvatar(initialsOf(name), pic: s.personPic(id), size: 56, canEdit: s.canEditPictures),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(name, style: T.h2),
                      Text(sub, style: T.sub),
                    ]),
                  ),
                ]),
                if (cp != null && cp.isGuest) ...[
                  const SizedBox(height: 12),
                  Row(children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.send_outlined, size: 18),
                        onPressed: () => _action('invite', cp),
                        label: Text(context.tr('invite')),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.badge_outlined, size: 18),
                        onPressed: () => _action('member', cp),
                        label: Text(context.tr('make_member')),
                      ),
                    ),
                  ]),
                ],
                const SizedBox(height: 12),
                ScopeChips(value: scope, onChanged: (v) => setState(() => scope = v)),
              ]),
            ),
          ),
          SliverPersistentHeader(
            pinned: true,
            delegate: _TabsHeader(GreenTabs([
              context.tr('overview'),
              context.tr('batting'),
              context.tr('bowling'),
              context.tr('matches'),
            ], controller: tabs)),
          ),
        ],
        body: TabBarView(controller: tabs, children: [
          PlayerOverviewTab(
            st: st,
            all: s.stats(scope),
            awards: _awards(s, st),
            awardName: (k) => awardTitle(context, k),
          ),
          // Career charts are Pro; the overview stays on Free.
          if (s.can('player_stats'))
            PlayerBattingTab(st: st, byCompetition: _byCompetition(context, s, st))
          else
            ProLockedPanel(feature: 'player_stats', title: context.tr('pfs_stats_t'), body: context.tr('pfs_stats_b')),
          if (s.can('player_stats'))
            PlayerBowlingTab(st: st, spells: _spells(context, st))
          else
            ProLockedPanel(feature: 'player_stats', title: context.tr('pfs_stats_t'), body: context.tr('pfs_stats_b')),
          _matches(context, st),
        ]),
      ),
    );
  }

  Map<String, int> _awards(AppState s, PlayerStats st) {
    final awards = <String, int>{};
    for (final m in s.data.matches) {
      if (!scope.includes(m)) continue;
      m.awards.forEach((k, v) {
        if (s.resolve(v) == st.playerId) awards[k] = (awards[k] ?? 0) + 1;
      });
    }
    return awards;
  }

  Widget? _byCompetition(BuildContext context, AppState s, PlayerStats st) {
    final byComp = <String, PlayerStats>{};
    for (final l in st.lines) {
      final t = l.match.tournamentId == null
          ? context.tr('friendlies')
          : s.data.tournaments.where((x) => x.id == l.match.tournamentId).firstOrNull?.name ?? '';
      byComp.putIfAbsent(t, () => PlayerStats(st.playerId)).lines.add(l);
    }
    if (byComp.length < 2) return null;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SectionLabel(context.tr('by_competition')),
      DsTable(
        header: [context.tr('competition'), 'M', 'R', 'Avg', 'SR'],
        flex: const [4, 1, 1, 1, 1],
        rows: [
          for (final e in byComp.entries)
            [
              e.key,
              '${e.value.matches}',
              '${e.value.runs}',
              fmt1(e.value.average),
              e.value.balls == 0 ? '-' : e.value.strikeRate.toStringAsFixed(1),
            ]
        ],
      ),
    ]);
  }

  Widget? _spells(BuildContext context, PlayerStats st) {
    if (st.bowlBalls == 0) return null;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SectionLabel(context.tr('recent_spells')),
      DsTable(
        header: [context.tr('match'), 'O', 'R', 'W', context.tr('econ')],
        flex: const [4, 1, 1, 1, 1],
        rows: [
          for (final l in recent(st, 8, bowling: true))
            [
              'vs ${l.match.team(l.match.other(l.side))} · ${DateFormat('d MMM').format(l.match.startsAt)}',
              l.oversText,
              '${l.bowlRuns}',
              '${l.wickets}',
              l.economy.toStringAsFixed(2),
            ]
        ],
      ),
    ]);
  }

  Widget _matches(BuildContext context, PlayerStats st) {
    final l = recent(st, 100);
    if (l.isEmpty) {
      return ListView(children: [
        EmptyState(icon: Icons.sports_cricket_outlined, title: context.tr('no_matches_yet'), subtitle: ''),
      ]);
    }
    return ListView(padding: const EdgeInsets.all(16), children: [
      ListGroup(children: [
        for (final x in l)
          ListRow(
            title: 'vs ${x.match.team(x.match.other(x.side))} · ${DateFormat('d MMM').format(x.match.startsAt)}',
            subtitle: [
              x.batted ? x.battingLine : context.tr('did_not_bat'),
              if (x.bowled) x.bowlingLine,
              if (x.catches > 0) context.tr('n_catches', {'n': x.catches}),
            ].join(' · '),
            trailing: const Icon(Icons.chevron_right, color: C.muted),
            onTap: () => Navigator.push(
                context, MaterialPageRoute(builder: (_) => ScorecardScreen(matchId: x.match.id))),
          ),
      ]),
    ]);
  }

  Future<void> _action(String v, ClubPlayer cp) async {
    final s = context.read<AppState>();
    switch (v) {
      case 'edit':
        await showAppSheet(context, EditPlayerSheet(player: cp));
      case 'invite':
        // The club's join code too, when the club is on the server.
        final code = s.connected ? await SupabaseAuth.inviteCode(s.club.id).catchError((_) => null) : null;
        if (!mounted) return;
        final msg = context.trr('invite_msg', {
          'name': cp.name,
          'club': s.club.name,
          'code': code == null || code.isEmpty ? '' : context.trr('invite_msg_code', {'code': code}),
          'url': downloadLink('player_invite'),
        });
        await ExportService.whatsapp(msg, phone: cp.phone ?? s.member(cp.memberId)?.phone);
      case 'member':
        final phone = TextEditingController(text: cp.phone ?? '');
        final ok = await confirmDialog(
          context,
          icon: Icons.badge_outlined,
          title: context.tr('make_member'),
          body: context.tr('make_member_sub'),
          content: TextField(
            controller: phone,
            keyboardType: TextInputType.phone,
            decoration: InputDecoration(labelText: context.tr('phone')),
          ),
          yes: context.tr('make_member'),
        );
        if (ok && cp.memberId == null) {
          final m = Member(id: newId(), name: cp.name, phone: phone.text.trim(), joinedOn: DateTime.now());
          cp
            ..memberId = m.id
            ..phone = phone.text.trim();
          await s.savePlayers([cp]);
          await s.saveMember(m);
        }
      case 'move':
        if (!mounted) return;
        final to = await showAppSheet<String>(
          context,
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(context.tr('move_team'), style: T.h2),
              const SizedBox(height: 12),
              ListGroup(children: [
                for (final t in s.teams.where((t) => t.id != cp.teamId))
                  ListRow(leading: TeamBadge(t, size: 32), title: t.name, onTap: () => Navigator.pop(context, t.id)),
              ]),
            ]),
          ),
        );
        if (to != null) {
          cp.teamId = to;
          await s.savePlayers([cp]);
        }
      case 'merge':
        if (!mounted) return;
        final other = await showAppSheet<ClubPlayer>(
          context,
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * .7),
            child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 0, 16, 24), children: [
              Text(context.tr('merge_with'), style: T.h2),
              const SizedBox(height: 12),
              ListGroup(children: [
                for (final p in s.squadOf(cp.teamId).where((p) => p.id != cp.id))
                  ListRow(
                      leading: Avatar(p.initials, size: 32, pic: s.personPic(p.id)),
                      title: p.name,
                      onTap: () => Navigator.pop(context, p)),
              ]),
            ]),
          ),
        );
        if (other != null && mounted) {
          await Navigator.push(
              context, MaterialPageRoute(builder: (_) => MergePlayersScreen(a: cp, b: other)));
        }
      case 'active':
        cp.active = !cp.active;
        await s.savePlayers([cp]);
    }
  }
}

class _TabsHeader extends SliverPersistentHeaderDelegate {
  final GreenTabs tabs;
  _TabsHeader(this.tabs);
  @override
  double get minExtent => tabs.preferredSize.height;
  @override
  double get maxExtent => tabs.preferredSize.height;
  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) => tabs;
  @override
  bool shouldRebuild(covariant _TabsHeader old) => old.tabs != tabs;
}

String awardTitle(BuildContext context, String key) => switch (key) {
      'pom' => context.tr('player_of_match'),
      'best_batter' => context.tr('best_batter'),
      'best_bowler' => context.tr('best_bowler'),
      'best_catch' => context.tr('best_catch'),
      _ => key,
    };

/// Rename a player, set the role, or link and remove them during a match.
class EditPlayerSheet extends StatefulWidget {
  final ClubPlayer? player;
  final MatchRecord? match;
  final String? matchPlayerId;
  const EditPlayerSheet({super.key, this.player, this.match, this.matchPlayerId});
  @override
  State<EditPlayerSheet> createState() => _EditPlayerSheetState();
}

class _EditPlayerSheetState extends State<EditPlayerSheet> {
  late final String id = widget.player?.id ?? widget.matchPlayerId!;
  late final String oldName =
      widget.player?.name ?? widget.match?.player(id)?.name ?? '';
  late final name = TextEditingController(text: oldName);
  late PlayerRole role = widget.player?.role ?? PlayerRole.none;

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final m = widget.match;
    final side = m?.sideOf(id);
    final teamId = widget.player?.teamId ?? (side == null ? null : m!.teamId(side));
    final link = teamId == null
        ? <ClubPlayer>[]
        : s.similarIn(teamId, name.text).where((p) => p.id != id && !(m?.player(p.id) != null)).toList();
    var involved = false;
    if (m != null) {
      for (final l in matchLines(m)) {
        if (l.playerId == id && (l.batted || l.bowled)) involved = true;
      }
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(context.tr('edit_player'), style: T.h2),
        const SizedBox(height: 12),
        FieldBlock(
          label: context.tr('name'),
          child: TextField(
            controller: name,
            textCapitalization: TextCapitalization.words,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              helperText: oldName.isEmpty ? null : context.tr('was_name', {'name': oldName}),
              helperMaxLines: 2,
            ),
          ),
        ),
        const SizedBox(height: 12),
        FieldBlock(
          label: context.tr('role'),
          child: ChoiceChips<PlayerRole>(
            value: role,
            onChanged: (r) => setState(() => role = r),
            options: [
              for (final r in [PlayerRole.batter, PlayerRole.bowler, PlayerRole.allrounder])
                (r, roleLabel(context, r)),
            ],
          ),
        ),
        if (m != null && link.isNotEmpty) ...[
          const SizedBox(height: 16),
          SectionLabel(context.tr('same_as_squad')),
          ListGroup(children: [
            for (final p in link.take(3))
              ListRow(
                leading: Avatar(p.initials, size: 32, pic: s.personPic(p.id)),
                title: context.tr('link_to', {'name': p.name, 'team': s.team(p.teamId)?.name ?? ''}),
                trailing: TextButton(
                  onPressed: () async {
                    await linkMatchPlayer(s, m, id, p);
                    if (context.mounted) Navigator.pop(context, true);
                  },
                  child: Text(context.tr('link')),
                ),
              ),
          ]),
        ],
        if (m != null) ...[
          const SizedBox(height: 8),
          TextButton.icon(
            style: TextButton.styleFrom(foregroundColor: C.danger),
            icon: const Icon(Icons.person_remove_outlined),
            onPressed: involved
                ? null
                : () async {
                    m.squad(side!).removeWhere((p) => p.id == id);
                    await s.saveMatch(m);
                    if (context.mounted) Navigator.pop(context, true);
                  },
            label: Text(context.tr('remove_from_match')),
          ),
          Text(context.tr('remove_only_if'), style: T.help, textAlign: TextAlign.center),
        ],
        const SizedBox(height: 12),
        FilledButton(
          onPressed: name.text.trim().isEmpty
              ? null
              : () async {
                  final cp = widget.player ?? s.clubPlayer(id);
                  if (cp != null) {
                    cp.role = role;
                    await s.renamePlayer(cp, name.text);
                  } else if (m != null) {
                    m.player(id)?.name = name.text.trim();
                    await s.saveMatch(m);
                  }
                  if (context.mounted) Navigator.pop(context, true);
                },
          child: Text(context.tr('save')),
        ),
      ]),
    );
  }
}

/// Replaces player [fromId] with squad player [to] everywhere in match [m]
/// (XI, captain and keeper, every ball), then merges the temporary player.
Future<void> linkMatchPlayer(AppState s, MatchRecord m, String fromId, ClubPlayer to) async {
  dynamic swap(dynamic v) {
    if (v is String) return v == fromId ? to.id : v;
    if (v is Map) return {for (final e in v.entries) e.key: swap(e.value)};
    if (v is List) return [for (final x in v) swap(x)];
    return v;
  }

  final j = swap(m.toJson()) as Map<String, dynamic>;
  final fixed = MatchRecord.fromJson(Map<String, dynamic>.from(j));
  for (final side in ['A', 'B']) {
    final p = fixed.squad(side).where((p) => p.id == to.id);
    if (p.isNotEmpty) p.first.name = to.name;
  }
  m
    ..squadA = fixed.squadA
    ..squadB = fixed.squadB
    ..innings = fixed.innings
    ..captainA = fixed.captainA
    ..keeperA = fixed.keeperA
    ..captainB = fixed.captainB
    ..keeperB = fixed.keeperB
    ..awards = fixed.awards;
  await s.saveMatch(m);
  final temp = s.clubPlayer(fromId);
  if (temp != null) await s.mergePlayers(to, temp);
}

// ------------------------------------------------------------ leaderboards

class LeaderboardsScreen extends StatefulWidget {
  final StatsScope initial;
  const LeaderboardsScreen({super.key, this.initial = const StatsScope.all()});
  @override
  State<LeaderboardsScreen> createState() => _LeaderboardsScreenState();
}

class _LeaderboardsScreenState extends State<LeaderboardsScreen> {
  late StatsScope scope = widget.initial;
  Board board = Board.runs;
  final shareKey = GlobalKey();

  (String, String) _value(PlayerStats p) => switch (board) {
        Board.runs => ('${p.runs}', 'SR ${p.strikeRate.toStringAsFixed(1)}'),
        Board.wickets => ('${p.wickets}', 'Econ ${fmt2(p.economy)}'),
        Board.strikeRate => (p.strikeRate.toStringAsFixed(1), '${p.runs} (${p.balls})'),
        Board.economy => (fmt2(p.economy), '${p.oversText} ov'),
        Board.sixes => ('${p.sixes}', '${p.runs} runs'),
      };

  String _sub(BuildContext context, PlayerStats p) => switch (board) {
        Board.wickets || Board.economy =>
          '${context.tr('n_inns', {'n': p.bowlInnings})} · ${context.tr('best')} ${p.bestBowling}',
        _ => '${context.tr('n_inns', {'n': p.innings})} · avg ${fmt1(p.average)}',
      };

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final own = s.ownTeam;
    final stats = s.stats(scope);
    // Club boards show the club's own squad; a tournament board shows everyone.
    final only = scope.kind == 'tournament' || own == null
        ? null
        : s.data.players.where((p) => p.teamId == own.id).map((p) => p.id).toSet();
    final list = leaderboard(stats, board, only: only);
    Widget rows(List<PlayerStats> l, {bool forImage = false, int from = 0}) => ListGroup(children: [
          for (var i = from; i < l.length; i++)
            ListRow(
              leading: SizedBox(
                width: 68,
                child: Row(children: [
                  SizedBox(width: 22, child: Text('${i + 1}', style: T.inter(15, 700, i < 3 ? C.g700 : C.muted))),
                  Avatar(initialsOf(s.playerName(l[i].playerId)), size: 40, pic: s.personPic(l[i].playerId)),
                ]),
              ),
              title: s.playerName(l[i].playerId),
              subtitle: scope.kind == 'tournament'
                  ? '${s.teamNameOf(l[i].playerId)} · ${_sub(context, l[i])}'
                  : _sub(context, l[i]),
              trailing: Column(crossAxisAlignment: CrossAxisAlignment.end, mainAxisSize: MainAxisSize.min, children: [
                NumText(_value(l[i]).$1, size: 20),
                Text(_value(l[i]).$2, style: T.inter(12, 500, C.muted)),
              ]),
              onTap: forImage
                  ? null
                  : () => Navigator.push(context,
                      MaterialPageRoute(builder: (_) => PlayerProfileScreen(playerId: l[i].playerId))),
              onLongPress: forImage ? null : () => showPlayerPeek(context, l[i].playerId),
            ),
        ]);

    return Scaffold(
      appBar: AppBar(title: Text(context.tr('stats'))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        ScopeChips(value: scope, onChanged: (v) => setState(() => scope = v), friendlies: false),
        const SizedBox(height: 12),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(children: [
            for (final (b, label) in [
              (Board.runs, context.tr('most_runs')),
              (Board.wickets, context.tr('most_wickets')),
              (Board.strikeRate, context.tr('best_sr')),
              (Board.economy, context.tr('best_econ')),
              (Board.sixes, context.tr('sixes')),
            ])
              Padding(
                padding: const EdgeInsetsDirectional.only(end: 8),
                child: AppChip(label: label, selected: board == b, onTap: () => setState(() => board = b)),
              ),
          ]),
        ),
        const SizedBox(height: 12),
        if (list.isEmpty)
          EmptyState(
            icon: Icons.leaderboard_outlined,
            title: context.tr('no_stats_yet'),
            subtitle: context.tr('no_stats_sub'),
          )
        else ...[
          if (list.length >= 3) ...[
            Container(
              padding: const EdgeInsets.fromLTRB(8, 14, 8, 0),
              decoration: BoxDecoration(
                  color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: C.line)),
              child: Podium(
                top: [
                  for (final p in list.take(3)) (s.playerName(p.playerId), _value(p).$1, p.playerId),
                ],
                onTap: (id) => Navigator.push(
                    context, MaterialPageRoute(builder: (_) => PlayerProfileScreen(playerId: id))),
              ),
            ),
            const SizedBox(height: 12),
          ],
          rows(list.take(25).toList(), from: list.length >= 3 ? 3 : 0),
          if (board == Board.runs || board == Board.strikeRate) ...[
            () {
              final pts = [
                for (final p in list.where((p) => p.average != null && p.balls >= 20).take(12))
                  (s.playerName(p.playerId).split(' ').first, p.average!, p.strikeRate, list.indexOf(p) < 3),
              ];
              if (pts.length < 3) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.only(top: 12),
                child: ChartCard(
                  title: context.tr('avg_vs_sr'),
                  sub: context.tr('avg_vs_sr_sub'),
                  child: ScatterChart(points: pts, xLabel: context.tr('average'), yLabel: context.tr('strike_rate')),
                ),
              );
            }(),
          ],
          if (board == Board.runs && list.length >= 2)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: seasonRace(context, list.take(3).toList(), s.playerName),
            ),
        ],
        const SizedBox(height: 8),
        Text(
          scope.kind == 'tournament' ? context.tr('board_note_tour') : context.tr('board_note'),
          style: T.help,
        ),
        if (list.isNotEmpty) ...[
          const SizedBox(height: 16),
          OutlinedButton.icon(
            icon: const Icon(Icons.image_outlined),
            onPressed: () => _share(context, rows(list.take(5).toList(), forImage: true)),
            label: Text(context.tr('share_top5')),
          ),
        ],
      ]),
    );
  }

  Future<void> _share(BuildContext context, Widget rows) async {
    final s = context.read<AppState>();
    final key = GlobalKey();
    final title = switch (board) {
      Board.runs => context.trr('most_runs'),
      Board.wickets => context.trr('most_wickets'),
      Board.strikeRate => context.trr('best_sr'),
      Board.economy => context.trr('best_econ'),
      Board.sixes => context.trr('sixes'),
    };
    await showDialog(
      context: context,
      builder: (dctx) => Dialog(
        insetPadding: const EdgeInsets.all(16),
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            RepaintBoundary(
              key: key,
              child: Container(
                color: C.ground,
                padding: const EdgeInsets.all(16),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Text(s.club.name, style: T.inter(13, 600, C.muted)),
                  Text(title, style: T.h2),
                  const SizedBox(height: 12),
                  rows,
                ]),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: FilledButton.icon(
                icon: const Icon(Icons.share),
                onPressed: () async {
                  final f = await ExportService.save(await ExportService.widgetPng(key), 'top5-${board.name}.png');
                  await ExportService.shareFile(f, mime: 'image/png');
                },
                label: Text(context.tr('share')),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}
