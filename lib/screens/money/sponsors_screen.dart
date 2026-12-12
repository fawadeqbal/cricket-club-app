import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../data/app_state.dart';
import '../../l10n/strings.dart';
import '../../live/sponsors.dart';
import '../../models/models.dart' show initialsOf;
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';
import '../../widgets/picture_sheet.dart';
import '../../widgets/touch.dart' show withTick;

/// The club's sponsors, from the money book: each one's logo, a line under
/// the name and whether it shows on the live stream.
class SponsorsScreen extends StatelessWidget {
  const SponsorsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('sponsors'))),
      body: ListenableBuilder(
        listenable: Sponsors.instance,
        builder: (context, _) {
          final list = Sponsors.instance.all;
          if (list.isEmpty) {
            return EmptyState(
              icon: Icons.campaign_outlined,
              title: context.tr('sp_none_t'),
              subtitle: context.tr('sp_none_b'),
            );
          }
          return ListView(padding: Insets.fabList, children: [
            ListGroup(children: [
              for (final sp in list) _SponsorRow(sp, canEdit: s.canEditPictures),
            ]),
          ]);
        },
      ),
    );
  }
}

class _SponsorRow extends StatelessWidget {
  final Sponsor sp;
  final bool canEdit;
  const _SponsorRow(this.sp, {required this.canEdit});

  @override
  Widget build(BuildContext context) {
    final line = Sponsors.instance.line(sp);
    return InkWell(
      onTap: canEdit ? () => _editLine(context) : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Sp.l, vertical: Sp.m),
        child: Row(children: [
          EditableAvatar(initialsOf(sp.name), pic: sp.pic, size: 48, canEdit: canEdit),
          const SizedBox(width: Sp.m),
          Expanded(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(sp.name, style: T.title, maxLines: 1, overflow: TextOverflow.ellipsis),
              Text(line.isEmpty ? context.tr('sp_given', {'amt': pkr(sp.given)}) : line,
                  style: T.sub, maxLines: 1, overflow: TextOverflow.ellipsis),
            ]),
          ),
          Switch(
            value: Sponsors.instance.isOn(sp),
            onChanged: withTick(canEdit ? (v) => Sponsors.instance.set(sp, on: v) : null),
          ),
        ]),
      ),
    );
  }

  /// The line under the sponsor's name on the stream ("Sports goods ·
  /// Model Town"); empty for none.
  Future<void> _editLine(BuildContext context) async {
    final c = TextEditingController(text: Sponsors.instance.line(sp));
    final saved = await showAppSheet<bool>(
      context,
      SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Sp.l, 0, Sp.l, Sp.l),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(sp.name, style: T.h2),
            const SizedBox(height: Sp.m),
            TextField(
              controller: c,
              autofocus: true,
              maxLength: 40,
              textInputAction: TextInputAction.done,
              decoration: InputDecoration(labelText: context.tr('sp_line'), hintText: context.tr('sp_line_hint')),
              onSubmitted: (_) => Navigator.pop(context, true),
            ),
            const SizedBox(height: Sp.s),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(context.tr('sp_save'))),
          ]),
        ),
      ),
    );
    if (saved == true) await Sponsors.instance.set(sp, line: c.text);
    c.dispose();
  }
}
