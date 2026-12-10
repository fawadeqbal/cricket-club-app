import 'package:flutter/material.dart';

import '../l10n/strings.dart';
import '../models/models.dart' show namesLookSame;
import '../theme/tokens.dart';
import 'ds.dart';

/// One choice in a [showSearchPicker] list.
class PickerItem {
  final String id, name;
  final String? subtitle;
  final Widget? leading;

  /// Shown greyed out with this reason, and can't be picked.
  final String? disabledReason;

  /// Small tag after the name, such as "Your club".
  final String? tag;

  /// A heading to list it under. When items have sections the list keeps
  /// the order given, under each heading, instead of A to Z.
  final String? section;
  const PickerItem(this.id, this.name, {this.subtitle, this.leading, this.disabledReason, this.tag, this.section});
}

/// What the person picked: a listed item, a new name to add, or "not
/// decided yet".
class PickerChoice {
  final String? id, newName;
  final bool none;
  const PickerChoice.item(this.id)
      : newName = null,
        none = false;
  const PickerChoice.create(this.newName)
      : id = null,
        none = false;
  const PickerChoice.none()
      : id = null,
        newName = null,
        none = true;
}

/// A tall sheet to pick one item from a list that can grow long: a search
/// box, the few most recent first, then everything A to Z, and a row to add
/// a new one when nothing matches. Handles an empty list, no matches,
/// names that look like one already there, names too long, and items that
/// can't be picked here (such as the team already on the other side).
Future<PickerChoice?> showSearchPicker(
  BuildContext context, {
  required String title,
  required List<PickerItem> items,
  List<String> recentIds = const [],
  String? selectedId,
  String? noneLabel,
  String? noneSub,
  bool allowCreate = true,
  String createKey = 'picker_add_named',
  String? createSub,
  String? searchHint,
  String? emptyTitle,
  String? emptySub,
  String? allLabel,
  int maxNameLength = 40,
}) =>
    showModalBottomSheet<PickerChoice>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _PickerSheet(
        title: title,
        items: items,
        recentIds: recentIds,
        selectedId: selectedId,
        noneLabel: noneLabel,
        noneSub: noneSub,
        allowCreate: allowCreate,
        createKey: createKey,
        createSub: createSub,
        searchHint: searchHint,
        emptyTitle: emptyTitle,
        emptySub: emptySub,
        allLabel: allLabel,
        maxNameLength: maxNameLength,
      ),
    );

/// The same sheet for picking several at once, such as the teams of a
/// tournament: tap to tick, type a new name and add it, then one button
/// takes them all. Returns the ticked items in the order they were ticked,
/// then the new names, or null when the sheet is closed.
Future<List<PickerChoice>?> showMultiPicker(
  BuildContext context, {
  required String title,
  required List<PickerItem> items,
  required String Function(int n) doneLabel,
  List<String> recentIds = const [],
  bool allowCreate = true,
  String createKey = 'picker_add_named',
  String? createSub,
  String? searchHint,
  String? emptyTitle,
  String? emptySub,
  String? allLabel,
  int maxNameLength = 40,
}) =>
    showModalBottomSheet<List<PickerChoice>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _PickerSheet(
        title: title,
        items: items,
        recentIds: recentIds,
        allowCreate: allowCreate,
        createKey: createKey,
        createSub: createSub,
        searchHint: searchHint,
        emptyTitle: emptyTitle,
        emptySub: emptySub,
        allLabel: allLabel,
        maxNameLength: maxNameLength,
        doneLabel: doneLabel,
      ),
    );

class _PickerSheet extends StatefulWidget {
  final String title;
  final List<PickerItem> items;
  final List<String> recentIds;
  final String? selectedId, noneLabel, noneSub, createSub, searchHint, emptyTitle, emptySub, allLabel;
  final bool allowCreate;
  final String createKey;
  final int maxNameLength;

  /// Set for picking several at once: the label of the button that takes
  /// them, for how many are ticked.
  final String Function(int n)? doneLabel;
  const _PickerSheet({
    required this.title,
    required this.items,
    required this.recentIds,
    this.selectedId,
    this.noneLabel,
    this.noneSub,
    required this.allowCreate,
    required this.createKey,
    this.createSub,
    this.searchHint,
    this.emptyTitle,
    this.emptySub,
    this.allLabel,
    required this.maxNameLength,
    this.doneLabel,
  });
  @override
  State<_PickerSheet> createState() => _PickerSheetState();
}

class _PickerSheetState extends State<_PickerSheet> {
  final q = TextEditingController();

  /// Picking several: ticked ids in the order ticked, and new names.
  final picked = <String>[];
  final added = <String>[];
  bool get multi => widget.doneLabel != null;

  @override
  void dispose() {
    q.dispose();
    super.dispose();
  }

  void _pick(PickerChoice c) => Navigator.pop(context, c);

  void _toggle(String id) => setState(() => picked.contains(id) ? picked.remove(id) : picked.add(id));

  /// Picking several: a new name joins the list and the search clears for
  /// the next one.
  void _addNew(String name) => setState(() {
        if (!added.any((x) => x.toLowerCase() == name.toLowerCase())) added.add(name);
        q.clear();
      });

  void _done() => Navigator.pop(context, <PickerChoice>[
        for (final id in picked) PickerChoice.item(id),
        for (final n in added) PickerChoice.create(n),
      ]);

  Widget _tick(bool on) => Icon(on ? Icons.check_box : Icons.check_box_outline_blank, color: on ? C.g600 : C.muted, size: 24);

  Widget _newRow(String n) => InkWell(
        onTap: () => setState(() => added.remove(n)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(children: [
              const IconCircle(Icons.add, bg: C.g100, fg: C.g700),
              const SizedBox(width: 12),
              Expanded(child: Text(n, maxLines: 1, overflow: TextOverflow.ellipsis, style: T.inter(15, 600, C.ink))),
              _tick(true),
            ]),
          ),
        ),
      );

  Widget _row(PickerItem it) {
    final off = it.disabledReason != null;
    final sel = multi ? picked.contains(it.id) : it.id == widget.selectedId;
    return InkWell(
      onTap: off ? null : () => multi ? _toggle(it.id) : _pick(PickerChoice.item(it.id)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 56),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(children: [
            if (it.leading != null) ...[Opacity(opacity: off ? .45 : 1, child: it.leading!), const SizedBox(width: 12)],
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Row(children: [
                  Flexible(
                    child: Text(it.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: T.inter(15, 600, off ? C.disabledFg : C.ink)),
                  ),
                  if (it.tag != null) ...[
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                      decoration: BoxDecoration(color: C.g100, borderRadius: BorderRadius.circular(6)),
                      child: Text(it.tag!, style: T.inter(11, 600, C.g700)),
                    ),
                  ],
                ]),
                if (off)
                  Text(it.disabledReason!, style: T.inter(12, 400, C.disabledFg))
                else if (it.subtitle != null && it.subtitle!.isNotEmpty)
                  Text(it.subtitle!, maxLines: 1, overflow: TextOverflow.ellipsis, style: T.sub),
              ]),
            ),
            if (multi && !off)
              _tick(sel)
            else if (sel)
              const Icon(Icons.check_circle, color: C.g600, size: 22),
          ]),
        ),
      ),
    );
  }

  Widget _label(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
        child: Text(text.toUpperCase(), style: T.inter(12, 600, C.muted).copyWith(letterSpacing: .5)),
      );

  @override
  Widget build(BuildContext context) {
    final text = q.text.trim();
    final lower = text.toLowerCase();
    final items = widget.items;
    final sectioned = items.any((i) => i.section != null);
    final byName = sectioned ? List.of(items) : (List.of(items)..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase())));
    final recent = [
      for (final id in widget.recentIds)
        if (items.any((i) => i.id == id)) items.firstWhere((i) => i.id == id)
    ].take(5).toList();

    // Search: names that start with the text first, then the rest that
    // contain it.
    final starts = byName.where((i) => i.name.toLowerCase().startsWith(lower)).toList();
    final contains = byName.where((i) => !i.name.toLowerCase().startsWith(lower) && i.name.toLowerCase().contains(lower)).toList();
    final found = [...starts, ...contains];
    final exact = items.where((i) => i.name.trim().toLowerCase() == lower).firstOrNull;
    final exactNew = added.any((x) => x.toLowerCase() == lower);
    final similar = text.isEmpty || exact != null ? null : items.where((i) => namesLookSame(i.name, text)).firstOrNull;
    final tooLong = text.length > widget.maxNameLength;

    final rows = <Widget>[];
    if (text.isEmpty) {
      if (added.isNotEmpty) {
        rows.add(_label(context.tr('picker_new', {'n': added.length})));
        rows.addAll(added.map(_newRow));
      }
      if (widget.noneLabel != null) {
        rows.add(ListRow(
          onTap: () => _pick(const PickerChoice.none()),
          leading: const IconCircle(Icons.help_outline, bg: C.segBg, fg: C.muted),
          title: widget.noneLabel!,
          subtitle: widget.noneSub,
          trailing: widget.selectedId == null ? const Icon(Icons.check_circle, color: C.g600, size: 22) : null,
        ));
      }
      if (items.isEmpty && added.isEmpty) {
        rows.add(EmptyState(
          icon: Icons.search,
          title: widget.emptyTitle ?? context.tr('picker_empty'),
          subtitle: widget.emptySub ?? context.tr(widget.allowCreate ? 'picker_empty_sub' : 'picker_empty_sub_no_add'),
        ));
      } else if (sectioned) {
        String? last;
        for (final it in items) {
          if (it.section != last) rows.add(_label(it.section ?? ''));
          last = it.section;
          rows.add(_row(it));
        }
      } else if (items.isNotEmpty) {
        if (recent.isNotEmpty && items.length > 5) {
          rows.add(_label(context.tr('recent')));
          rows.addAll(recent.map(_row));
        }
        rows.add(_label('${widget.allLabel ?? context.tr('picker_all')} (${items.length})'));
        rows.addAll(byName.map(_row));
      }
    } else {
      final create = widget.allowCreate && exact == null && !exactNew
          ? ListRow(
              onTap: tooLong ? null : () => multi ? _addNew(text) : _pick(PickerChoice.create(text)),
              leading: IconCircle(Icons.add, bg: tooLong ? C.segBg : C.g100, fg: tooLong ? C.disabledFg : C.g700),
              title: context.tr(widget.createKey, {'name': text}),
              titleStyle: T.inter(15, 600, tooLong ? C.disabledFg : C.g700),
              subtitle: tooLong
                  ? context.tr('picker_too_long', {'n': widget.maxNameLength})
                  : similar != null
                      ? context.tr('picker_similar', {'name': similar.name})
                      : widget.createSub,
            )
          : null;
      // A list with sections (a team, a place in the table, a winner) shows
      // what it found first, and adding a new team last.
      final createLast = sectioned && found.isNotEmpty;
      if (create != null && !createLast) rows.add(create);
      if (found.isEmpty) {
        rows.add(Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Text(context.tr('picker_no_match', {'q': text}), style: T.sub),
        ));
      } else {
        rows.add(_label(context.tr('picker_matches', {'n': found.length})));
        rows.addAll(found.map(_row));
      }
      if (create != null && createLast) rows.add(create);
    }

    final h = MediaQuery.of(context).size.height;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SizedBox(
        height: h * .8,
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 4, 0),
            child: Row(children: [
              Expanded(child: Text(widget.title, style: T.h2)),
              IconButton(
                tooltip: context.tr('close'),
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.pop(context),
              ),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
            child: TextField(
              controller: q,
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.done,
              onChanged: (_) => setState(() {}),
              // Picking several: Enter keeps the keyboard up for the next name.
              onEditingComplete: multi ? () {} : null,
              onSubmitted: (_) {
                if (multi) {
                  final one = exact ?? (found.length == 1 ? found.first : null);
                  if (one != null && one.disabledReason == null) {
                    if (!picked.contains(one.id)) _toggle(one.id);
                    setState(q.clear);
                  } else if (one == null && widget.allowCreate && text.isNotEmpty && !tooLong && !exactNew) {
                    _addNew(text);
                  }
                  return;
                }
                if (exact != null && exact.disabledReason == null) {
                  _pick(PickerChoice.item(exact.id));
                } else if (found.length == 1 && found.first.disabledReason == null) {
                  _pick(PickerChoice.item(found.first.id));
                } else if (widget.allowCreate && exact == null && text.isNotEmpty && !tooLong) {
                  _pick(PickerChoice.create(text));
                }
              },
              decoration: InputDecoration(
                hintText: widget.searchHint ?? context.tr('picker_search'),
                prefixIcon: const Icon(Icons.search),
                suffixIcon: text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: context.tr('clear'),
                        icon: const Icon(Icons.close),
                        onPressed: () => setState(q.clear),
                      ),
              ),
            ),
          ),
          Expanded(
            child: ListView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.only(bottom: 24),
              children: rows,
            ),
          ),
          if (multi)
            Container(
              decoration: const BoxDecoration(border: Border(top: BorderSide(color: C.line))),
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: picked.isEmpty && added.isEmpty ? null : _done,
                  child: Text(widget.doneLabel!(picked.length + added.length)),
                ),
              ),
            ),
        ]),
      ),
    );
  }
}

/// A form field that opens a picker: empty it shows a hint and a search
/// icon; filled it shows the choice with a way to change or clear it.
class PickerField extends StatelessWidget {
  final String? value, sub, hint;
  final Widget? leading;
  final VoidCallback? onTap;
  final VoidCallback? onClear;
  final bool dashed, error;
  const PickerField({
    super.key,
    this.value,
    this.sub,
    this.hint,
    this.leading,
    this.onTap,
    this.onClear,
    this.dashed = false,
    this.error = false,
  });

  @override
  Widget build(BuildContext context) {
    final empty = value == null || value!.isEmpty;
    return Semantics(
      button: true,
      label: empty ? hint : value,
      child: Material(
        color: dashed ? C.g50 : Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(R.button),
          side: BorderSide(color: error ? C.danger : C.inputBorder, width: 1.5),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(R.button),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
              child: Row(children: [
                if (empty) const Icon(Icons.search, color: C.muted) else ?leading,
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                    Text(empty ? (hint ?? '') : value!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: empty ? T.inter(15, 400, C.muted) : T.title),
                    if (!empty && sub != null && sub!.isNotEmpty)
                      Text(sub!, maxLines: 1, overflow: TextOverflow.ellipsis, style: T.sub),
                  ]),
                ),
                if (!empty && onClear != null)
                  IconButton(
                    tooltip: context.tr('clear'),
                    icon: const Icon(Icons.close, size: 20, color: C.muted),
                    onPressed: onClear,
                  )
                else
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 8),
                    child: Icon(Icons.arrow_drop_down, color: C.muted),
                  ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
