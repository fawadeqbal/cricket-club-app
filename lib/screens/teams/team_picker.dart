import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../data/app_state.dart';
import '../../data/seed.dart' show newId;
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../widgets/search_picker.dart';
import 'teams_screens.dart';

/// The result of [pickClubTeam]: a team, or "not decided yet".
class TeamPick {
  final Team? team;
  const TeamPick(this.team);
}

/// Opens the team picker: search, recent teams first, every team A to Z,
/// and "Add (name)" to save a new team to the club. [otherId] is the team
/// already on the other side, which can't be picked again.
Future<TeamPick?> pickClubTeam(
  BuildContext context, {
  required String title,
  String? selectedId,
  String? otherId,
  String? otherLabel,
  bool allowNone = false,
}) async {
  final s = context.read<AppState>();
  final last = {for (final t in s.teams) t.id: s.lastPlayed(t.id)};
  final recent = [...s.teams.where((t) => last[t.id] != null)]..sort((a, b) => last[b.id]!.compareTo(last[a.id]!));
  String sub(Team t) => [
        context.trr('n_players', {'n': s.squadOf(t.id).length}),
        if (last[t.id] != null) context.trr('last_played', {'d': DateFormat('d MMM', s.lang).format(last[t.id]!)}),
      ].join(' · ');
  final choice = await showSearchPicker(
    context,
    title: title,
    items: [
      for (final t in s.teams)
        PickerItem(
          t.id,
          t.name,
          subtitle: sub(t),
          leading: TeamBadge(t, size: 36),
          tag: t.isOwn ? context.trr('your_club') : null,
          disabledReason: t.id == otherId ? context.trr('picker_other_side', {'side': otherLabel ?? ''}) : null,
        ),
    ],
    recentIds: [for (final t in recent) t.id],
    selectedId: selectedId,
    noneLabel: allowNone ? context.trr('not_decided') : null,
    noneSub: allowNone ? context.trr('not_decided_sub') : null,
    createKey: 'picker_add_team',
    createSub: context.trr('add_players_now_or_later'),
    searchHint: context.trr('search_or_create'),
    emptyTitle: context.trr('no_teams_yet'),
    emptySub: context.trr('no_teams_yet_sub'),
    allLabel: context.trr('all_teams'),
  );
  if (choice == null || !context.mounted) return null;
  if (choice.none) return const TeamPick(null);
  if (choice.id != null) return TeamPick(s.team(choice.id));
  // A new team, saved to the club so it is there next time.
  final name = choice.newName!.trim();
  final same = s.teams.where((t) => t.name.toLowerCase() == name.toLowerCase()).firstOrNull;
  if (same != null) return TeamPick(same);
  final t = Team(id: newId(), name: name, color: teamColors[s.teams.length % teamColors.length]);
  await s.saveTeam(t);
  return TeamPick(t);
}

/// A team field: tap to open [pickClubTeam]. Shows the team's badge, squad
/// size and when it last played once picked.
class TeamPickerField extends StatelessWidget {
  final String title;
  final Team? value;
  final String? otherId, otherLabel;
  final ValueChanged<Team?> onChanged;
  final bool allowNone, error;
  const TeamPickerField({
    super.key,
    required this.title,
    required this.value,
    required this.onChanged,
    this.otherId,
    this.otherLabel,
    this.allowNone = false,
    this.error = false,
  });

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final t = value;
    final last = t == null ? null : s.lastPlayed(t.id);
    return PickerField(
      value: t?.name,
      leading: t == null ? null : TeamBadge(t, size: 36),
      sub: t == null
          ? null
          : [
              context.tr('n_players', {'n': s.squadOf(t.id).length}),
              if (last != null) context.tr('last_played', {'d': DateFormat('d MMM', s.lang).format(last)}),
            ].join(' · '),
      hint: allowNone ? context.tr('not_decided_tap') : context.tr('team_pick_hint'),
      dashed: t == null && allowNone,
      error: error,
      onClear: t == null ? null : () => onChanged(null),
      onTap: () async {
        final r = await pickClubTeam(context,
            title: title, selectedId: t?.id, otherId: otherId, otherLabel: otherLabel, allowNone: allowNone);
        if (r != null) onChanged(r.team);
      },
    );
  }
}
