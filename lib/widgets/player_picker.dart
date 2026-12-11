import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/app_state.dart';
import '../l10n/strings.dart';
import '../models/models.dart';
import '../theme/tokens.dart';
import 'ds.dart';

class PickOption {
  final String id, name;
  final String? subtitle, disabled;
  final List<String> tags;
  final bool highlight;
  const PickOption(this.id, this.name, {this.subtitle, this.disabled, this.tags = const [], this.highlight = false});
}

/// Either an existing player id or a new name typed in the sheet.
class PickResult {
  final String? id, newName;
  const PickResult.existing(this.id) : newName = null;
  const PickResult.create(this.newName) : id = null;
}

/// Bottom sheet to pick a player, with a field to add someone not listed.
/// [suggest] finds squad players for the typed name (shown as "found in squad").
Future<PickResult?> showPlayerPicker(
  BuildContext context, {
  required String title,
  String? badge,
  Widget? header,
  required List<PickOption> options,
  String? addNote,
  bool allowAdd = true,
  List<PickOption> Function(String typed)? suggest,
  Widget? footer,
  String Function(String name)? confirm,
}) => showAppSheet<PickResult>(
  context,
  _PickerSheet(
    title: title,
    badge: badge,
    header: header,
    options: options,
    addNote: addNote,
    allowAdd: allowAdd,
    suggest: suggest,
    footer: footer,
    confirm: confirm,
  ),
);

class _PickerSheet extends StatefulWidget {
  final String title;
  final String? badge, addNote;
  final Widget? header, footer;
  final List<PickOption> options;
  final bool allowAdd;
  final List<PickOption> Function(String typed)? suggest;
  final String Function(String name)? confirm;
  const _PickerSheet({
    this.confirm,
    required this.title,
    this.badge,
    this.header,
    required this.options,
    this.addNote,
    required this.allowAdd,
    this.suggest,
    this.footer,
  });
  @override
  State<_PickerSheet> createState() => _PickerSheetState();
}

class _PickerSheetState extends State<_PickerSheet> {
  final name = TextEditingController();
  String? selected;

  @override
  void initState() {
    super.initState();
    selected = widget.options.where((o) => o.disabled == null && o.highlight).firstOrNull?.id;
  }

  void _addTyped() {
    final n = name.text.trim();
    if (n.isEmpty) return;
    final exact = widget.options
        .where((o) => o.disabled == null && o.name.toLowerCase() == n.toLowerCase())
        .firstOrNull;
    Navigator.pop(context, exact != null ? PickResult.existing(exact.id) : PickResult.create(n));
  }

  @override
  Widget build(BuildContext context) {
    final typed = name.text.trim();
    final found = typed.length < 2 || widget.suggest == null ? <PickOption>[] : widget.suggest!(typed);
    final visible = typed.isEmpty
        ? widget.options
        : widget.options.where((o) => o.name.toLowerCase().contains(typed.toLowerCase())).toList();
    final selName = widget.options.where((o) => o.id == selected).firstOrNull?.name;
    // In landscape the sheet is short: scroll everything together, so the
    // list and the button are never squeezed out of reach.
    final short = MediaQuery.of(context).size.height < 500;
    final top = <Widget>[
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: Row(
          children: [
            Expanded(child: Text(widget.title, style: T.h2)),
            if (widget.badge != null) StatusBadge(widget.badge!, BadgeKind.over),
          ],
        ),
      ),
      if (widget.header != null) Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 8), child: widget.header!),
      if (widget.allowAdd)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: name,
                  textCapitalization: TextCapitalization.words,
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) => _addTyped(),
                  decoration: InputDecoration(
                    hintText: context.tr('type_name'),
                    prefixIcon: const Icon(Icons.search),
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size(72, 48)),
                onPressed: typed.isEmpty ? null : _addTyped,
                child: Text(context.tr('add')),
              ),
            ],
          ),
        ),
      if (found.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: AppCard(
            color: C.g50,
            borderColor: C.g100,
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final f in found.take(3))
                  InkWell(
                    onTap: () => Navigator.pop(context, PickResult.existing(f.id)),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Text(
                        f.subtitle ?? context.tr('found_in_squad', {'name': f.name}),
                        style: T.inter(14, 600, C.g700),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
    ];
    final list = <Widget>[
      if (visible.isNotEmpty)
        ListGroup(
          children: [
            for (final o in visible)
              ListRow(
                leading: Avatar(
                  initialsOf(o.name),
                  pic: context.read<AppState>().personPic(o.id),
                  bg: o.id == selected ? C.g700 : C.g100,
                  fg: o.id == selected ? Colors.white : C.g700,
                ),
                title: o.name,
                titleStyle: o.disabled != null ? T.title.copyWith(color: C.muted) : null,
                subtitle: o.disabled ?? o.subtitle,
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final t in o.tags)
                      Container(
                        margin: const EdgeInsetsDirectional.only(start: 4),
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(color: C.g100, borderRadius: BorderRadius.circular(6)),
                        child: Text(t, style: T.inter(11, 700, C.g700)),
                      ),
                    if (o.id == selected)
                      const Padding(
                        padding: EdgeInsetsDirectional.only(start: 8),
                        child: Icon(Icons.check_circle, color: C.g700),
                      ),
                  ],
                ),
                onTap: o.disabled != null ? null : () => setState(() => selected = o.id),
              ),
          ],
        ),
      if (widget.addNote != null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(widget.addNote!, style: T.help),
        ),
      if (widget.footer != null) Padding(padding: const EdgeInsets.only(top: 8), child: widget.footer!),
    ];
    final button = Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      child: FilledButton(
        onPressed: selected == null ? null : () => Navigator.pop(context, PickResult.existing(selected)),
        child: Text(
          selName == null ? context.tr('pick_a_player') : (widget.confirm == null ? selName : widget.confirm!(selName)),
        ),
      ),
    );
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * (short ? 1 : .85)),
      child: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
        child: short
            ? ListView(
                shrinkWrap: true,
                children: [
                  ...top,
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: list),
                  ),
                  button,
                ],
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ...top,
                  Flexible(
                    child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 0, 16, 8), children: list),
                  ),
                  button,
                ],
              ),
      ),
    );
  }
}
