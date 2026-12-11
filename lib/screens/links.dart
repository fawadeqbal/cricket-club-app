import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../data/app_state.dart';
import '../l10n/strings.dart';
import '../models/models.dart';
import '../public/share_sheet.dart';
import '../services/weather.dart';
import '../stats/stats.dart';
import '../theme/tokens.dart';
import '../widgets/ds.dart';
import '../widgets/motion.dart';
import '../widgets/touch.dart';
import 'home/home_widgets.dart' show showForecastSheet;
import 'matches/availability_screen.dart';
import 'matches/awards_screens.dart' show MatchResultScreen;
import 'matches/match_change_sheet.dart';
import 'matches/schedule_match_screen.dart';
import 'matches/scorecard_screen.dart';
import 'matches/scoring_screen.dart';
import 'players/player_screens.dart';
import 'teams/teams_screens.dart';

/// Taps that open what a piece of the screen shows: a team badge opens the
/// team, a player's name their profile, a score the scorecard, a weather
/// chip the forecast. Long presses that show a preview or the actions.

void _push(BuildContext context, Widget w) => Navigator.push(context, MaterialPageRoute(builder: (_) => w));

/// The team's squad, when the club has saved the team. Null when there is
/// nothing to open (an opponent typed in once, a team not decided yet).
VoidCallback? teamLink(BuildContext context, String? teamId, String name) {
  final s = context.read<AppState>();
  final t = s.data.teams.where((x) => (teamId != null && x.id == teamId) || (name.isNotEmpty && x.name == name)).firstOrNull;
  if (t == null) return null;
  return () => _push(context, TeamSquadScreen(teamId: t.id));
}

void openPlayer(BuildContext context, String playerId) => _push(context, PlayerProfileScreen(playerId: playerId));

/// The scorecard, once a ball has been bowled.
VoidCallback? scorecardLink(BuildContext context, String? matchId) {
  if (matchId == null) return null;
  final m = context.read<AppState>().data.matches.where((x) => x.id == matchId).firstOrNull;
  if (m == null || m.isManual || m.innings.isEmpty) return null;
  return () => Navigator.push(context, GrowRoute<void>(builder: (_) => ScorecardScreen(matchId: m.id)));
}

/// The week's forecast, when there is one.
VoidCallback? forecastLink(BuildContext context) {
  final w = WeatherStore.instance.weather;
  if (w == null) return null;
  return () {
    Haptic.tick();
    showForecastSheet(context, w);
  };
}

// ------------------------------------------------------------------ players

/// A small card of a player's numbers, opened by a long press on their name
/// anywhere: matches, runs, average and strike rate, then wickets, economy
/// and best bowling, with their full profile one tap away. [more] adds the
/// row's own actions (edit, mark inactive).
Future<void> showPlayerPeek(BuildContext context, String playerId, {List<QuickAction> more = const []}) {
  final s = context.read<AppState>();
  final id = s.resolve(playerId);
  final cp = s.clubPlayer(id);
  final name = s.playerName(id);
  final team = s.teamNameOf(id);
  return showQuickActions(
    context,
    title: name,
    subtitle: [
      if (team.isNotEmpty) team,
      if (cp != null) roleLabel(context, cp.role),
    ].join(' · '),
    leading: Avatar(initialsOf(name), pic: s.personPic(id), size: 48),
    header: PlayerPeek(stats: s.stats()[id] ?? PlayerStats(id)),
    actions: [
      QuickAction(icon: Icons.person_outline, label: context.trr('qa_profile'), onTap: () => openPlayer(context, id)),
      if (cp != null)
        QuickAction.edit(context, () => showAppSheet(context, EditPlayerSheet(player: cp))),
      ...more,
      QuickAction(
        icon: Icons.copy_rounded,
        label: context.trr('qa_copy'),
        onTap: () {
          Clipboard.setData(ClipboardData(text: name));
          toast(context, context.trr('qa_copied'));
        },
      ),
    ],
  );
}

/// The numbers on [showPlayerPeek]: batting and bowling, three each.
class PlayerPeek extends StatelessWidget {
  final PlayerStats stats;
  const PlayerPeek({super.key, required this.stats});

  @override
  Widget build(BuildContext context) {
    final st = stats;
    if (st.matches == 0) {
      return Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: C.g50, borderRadius: BorderRadius.circular(R.card)),
        child: Row(children: [
          const Icon(Icons.sports_cricket_outlined, color: C.muted, size: 20),
          const SizedBox(width: 10),
          Text(context.tr('qa_no_stats'), style: T.inter(14, 500, C.muted)),
        ]),
      );
    }
    Widget tile(String v, String k) => Expanded(
          child: Column(children: [
            Text(v, style: T.grotesk(20, 700, C.ink), maxLines: 1),
            const SizedBox(height: 2),
            Text(k, style: T.inter(11.5, 500, C.muted), maxLines: 1, overflow: TextOverflow.ellipsis),
          ]),
        );
    Widget band(String title, List<Widget> tiles) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title.toUpperCase(), style: T.inter(11, 700, C.g700).copyWith(letterSpacing: .6)),
          const SizedBox(height: 8),
          Row(children: tiles),
        ]);
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      decoration: BoxDecoration(color: C.g50, borderRadius: BorderRadius.circular(R.card)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        band(context.tr('qa_batting'), [
          tile('${st.matches}', context.tr('qa_m')),
          tile('${st.runs}', context.tr('qa_runs')),
          tile(st.average == null ? '-' : st.average!.toStringAsFixed(1), context.tr('qa_avg')),
          tile(st.balls == 0 ? '-' : st.strikeRate.toStringAsFixed(0), context.tr('qa_sr')),
        ]),
        if (st.bowlBalls > 0) ...[
          const Padding(padding: EdgeInsets.symmetric(vertical: 10), child: Divider(height: 1, color: C.line)),
          band(context.tr('qa_bowling'), [
            tile(st.oversText, context.tr('ov')),
            tile('${st.wickets}', context.tr('qa_wkts')),
            tile(st.economy == null ? '-' : st.economy!.toStringAsFixed(1), context.tr('qa_econ')),
            tile(st.bestBowling, context.tr('qa_best')),
          ]),
        ],
      ]),
    );
  }
}

// ------------------------------------------------------------------ matches

/// What a long press on a match card offers. A scheduled match gets its
/// full action sheet; a live or finished one gets open, scorecard, share,
/// edit and delete as they apply.
Future<void> showMatchQuickActions(BuildContext context, MatchRecord m) async {
  if (m.status == MatchStatus.upcoming) {
    Haptic.hold();
    return openMatchActions(context, m);
  }
  final s = context.read<AppState>();
  final live = m.status == MatchStatus.live;
  final scored = !m.isManual && m.innings.isNotEmpty;
  final scoredInTournament = m.tournamentId != null && m.status == MatchStatus.completed;
  return showQuickActions(
    context,
    title: matchTitle(context, m),
    subtitle: [
      if (m.result.isNotEmpty) m.result,
      matchWhen(context, m),
    ].join(' · '),
    actions: [
      if (live)
        QuickAction(
            icon: Icons.sports_cricket, label: context.trr('qa_open_scorer'), onTap: () => _push(context, ScoringScreen(matchId: m.id)))
      else
        QuickAction.open(context, () => _push(context, MatchResultScreen(matchId: m.id))),
      if (scored)
        QuickAction(
            icon: Icons.table_chart_outlined,
            label: context.trr('qa_scorecard'),
            onTap: () => _push(context, ScorecardScreen(matchId: m.id))),
      if (m.status == MatchStatus.completed && m.isManual)
        QuickAction.edit(context, () => _push(context, ScheduleMatchScreen(existing: m, resultOnly: true))),
      QuickAction.share(context, () => showMatchShare(context, m)),
      if (!live && !scoredInTournament && s.canDeleteMatches)
        QuickAction.delete(context, () => deleteMatchAsking(context, m)),
    ],
  );
}

/// Long press on the next-match card: who's coming sits first.
Future<void> showNextMatchQuickActions(BuildContext context, MatchRecord m) => showQuickActions(
      context,
      title: matchTitle(context, m),
      subtitle: matchWhen(context, m),
      actions: [
        QuickAction(
            icon: Icons.how_to_reg_outlined,
            label: context.trr('qa_who_coming'),
            onTap: () => _push(context, AvailabilityScreen(matchId: m.id))),
        QuickAction(icon: Icons.more_horiz, label: context.trr('sw_more'), onTap: () => openMatchActions(context, m)),
        QuickAction.share(context, () => showMatchShare(context, m)),
      ],
    );
