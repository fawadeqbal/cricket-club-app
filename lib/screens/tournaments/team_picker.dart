import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../data/app_state.dart';
import '../../l10n/strings.dart';
import '../../widgets/search_picker.dart';
import '../teams/teams_screens.dart';

/// "Add 3 teams": the button that takes the teams ticked in [pickTeamNames].
String addTeamsLabel(BuildContext context, int n) =>
    context.trr(n == 0 ? 'add_teams' : (n == 1 ? 'add_one_team' : 'add_n_teams'), {'n': n});

/// The club's teams as a list to tick, with a row to add a new name, for
/// putting teams in a tournament. Teams named in [have] are already in and
/// can't be picked again. Returns the names in the order they were picked
/// (club teams first, then new names), or null when closed.
Future<List<String>?> pickTeamNames(BuildContext context, Iterable<String> have) async {
  final s = context.read<AppState>();
  final already = {for (final n in have) n.trim().toLowerCase()};
  final picked = await showMultiPicker(
    context,
    title: context.trr('add_teams'),
    items: [
      for (final t in s.teams)
        PickerItem(t.id, t.name,
            leading: TeamBadge(t, size: 36),
            tag: t.isOwn ? context.trr('your_club') : null,
            disabledReason: already.contains(t.name.trim().toLowerCase()) ? context.trr('t_already_in') : null),
    ],
    doneLabel: (n) => addTeamsLabel(context, n),
    createKey: 'picker_add_team',
    createSub: context.trr('t_adds_name_only'),
    searchHint: context.trr('search_or_create'),
    emptyTitle: context.trr('no_teams_yet'),
    emptySub: context.trr('no_teams_yet_sub'),
    allLabel: context.trr('all_teams'),
  );
  if (picked == null) return null;
  final out = <String>[];
  for (final c in picked) {
    final n = (c.newName ?? s.team(c.id)?.name ?? '').trim();
    if (n.isEmpty || already.contains(n.toLowerCase())) continue;
    already.add(n.toLowerCase());
    out.add(n.length > 40 ? n.substring(0, 40).trim() : n);
  }
  return out;
}
