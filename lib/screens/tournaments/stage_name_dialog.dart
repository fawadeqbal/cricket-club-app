import 'package:flutter/material.dart';

import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../theme/tokens.dart';
import '../../tournament/stages.dart';
import '../../widgets/ds.dart';

/// Asks for the name of a new knockout stage: a quick pick (Pre-quarter
/// final, Quarter-final, Pre-semi final, Semi-final, Final, Qualifier,
/// Eliminator, 3rd place) or any name typed in. Gives back the stage key to use: an
/// existing stage when the name is already taken, else `round:name`.
Future<String?> askStageKey(BuildContext context, Tournament t) async {
  final c = TextEditingController();
  final stages = stagesOf(t);
  final quick = [
    for (final p in stagePresets)
      if (!p.table && !{'ipl', 'match', 'r32'}.contains(p.id)) p.name
  ];
  String? picked;
  final name = await showAppDialog<String>(
    context,
    icon: Icons.account_tree_outlined,
    title: context.trr('new_stage'),
    body: context.trr('new_stage_sub'),
    content: StatefulBuilder(
      builder: (ctx, set) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final q in quick)
            ChoiceChip(
              label: Text(q),
              selected: picked == q,
              selectedColor: C.g100,
              onSelected: (_) => set(() {
                picked = q;
                c.text = q;
              }),
            ),
        ]),
        const SizedBox(height: 14),
        TextField(
          controller: c,
          maxLength: 30,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(labelText: ctx.trr('stage_name'), hintText: ctx.trr('stage_name_hint')),
          onChanged: (v) => set(() => picked = quick.contains(v.trim()) ? v.trim() : null),
          onSubmitted: (v) {
            if (v.trim().isNotEmpty) Navigator.of(ctx, rootNavigator: true).pop(v.trim());
          },
        ),
      ]),
    ),
    actions: [
      DialogAction(context.trr('add'), onPressed: () {
        final n = c.text.trim();
        if (n.isNotEmpty) Navigator.of(context, rootNavigator: true).pop(n);
      }),
      DialogAction(context.trr('cancel'), kind: DialogButton.secondary),
    ],
  );
  if (name == null || name.trim().isEmpty) return null;
  final same = stages.where((st) => st.name.toLowerCase() == name.trim().toLowerCase()).firstOrNull;
  return same?.key ?? 'round:${name.trim()}';
}

/// The name shown for a stage key, including one not made yet.
String stageKeyName(Tournament t, String key) {
  final st = stagesOf(t).where((x) => x.key == key).firstOrNull;
  if (st != null) return st.name;
  return key.substring(key.indexOf(':') + 1);
}
