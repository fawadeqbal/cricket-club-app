import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../data/app_state.dart';
import '../data/repository.dart';
import '../l10n/strings.dart';
import '../theme/tokens.dart';
import 'ds.dart';
import 'touch.dart';

export 'touch.dart' show QuickAction, showQuickActions, Haptic, PressScale, TapZone;

/// One button behind a row, shown when the row is swiped.
class SwipeAction {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;
  const SwipeAction({required this.icon, required this.label, required this.color, required this.onTap});

  SwipeAction copyWith({IconData? icon, String? label}) =>
      SwipeAction(icon: icon ?? this.icon, label: label ?? this.label, color: color, onTap: onTap);

  /// Green Edit (or Rename) button, shown by swiping right.
  factory SwipeAction.edit(BuildContext context, VoidCallback onTap, {String? label}) =>
      SwipeAction(icon: Icons.edit_outlined, label: label ?? context.tr('edit'), color: C.g600, onTap: onTap);

  /// Red Delete button, shown by swiping left.
  factory SwipeAction.delete(BuildContext context, VoidCallback onTap) =>
      SwipeAction(icon: Icons.delete_outline, label: context.tr('sw_delete'), color: C.danger, onTap: onTap);

  /// Brown Void button for money: the entry stays, crossed out.
  factory SwipeAction.voidEntry(BuildContext context, VoidCallback onTap) =>
      SwipeAction(icon: Icons.block, label: context.tr('sw_void'), color: C.warn, onTap: onTap);

  /// Grey More button: the row's other actions.
  factory SwipeAction.more(BuildContext context, VoidCallback onTap) =>
      SwipeAction(icon: Icons.more_horiz, label: context.tr('sw_more'), color: C.muted, onTap: onTap);
}

/// The one way to edit or delete a row on every list. Swipe right (from
/// where a line of text starts) for [start], usually Edit; swipe left for
/// [end], usually Delete with More beside it. A long swipe runs the outer
/// button. In Urdu the sides swap with the text. Only one row is open at a
/// time, and a tap on an open row closes it.
///
/// A long press on the row opens the same actions as a sheet, headed by
/// [title], with [quick] (Open, Share) first. So a person who never swipes
/// still finds Edit and Delete.
class SwipeRow extends StatefulWidget {
  final Widget child;
  final SwipeAction? start;
  final List<SwipeAction> end;

  /// Rounds the buttons to match a card. Rows inside a [ListGroup] are square.
  final BorderRadius borderRadius;

  /// The name at the top of the long-press sheet.
  final String? title;
  final String? subtitle;
  final Widget? leading;

  /// Rows on the long-press sheet before the swipe actions: Open, Share.
  final List<QuickAction> quick;

  /// Off where the row's own long press does something else.
  final bool longPress;

  const SwipeRow({
    super.key,
    required this.child,
    this.start,
    this.end = const [],
    this.borderRadius = BorderRadius.zero,
    this.title,
    this.subtitle,
    this.leading,
    this.quick = const [],
    this.longPress = true,
  });

  /// The row that is open now, so opening another closes it.
  static final ValueNotifier<Object?> _open = ValueNotifier(null);

  /// Closes whichever row is open (after an action, or a scroll).
  static void closeAll() => _open.value = null;

  @override
  State<SwipeRow> createState() => _SwipeRowState();
}

class _SwipeRowState extends State<SwipeRow> with SingleTickerProviderStateMixin {
  static const _btn = 80.0;
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 180));
  late Animation<double> _anim = const AlwaysStoppedAnimation(0);

  /// Offset in pixels, positive towards the end of a line (right in English).
  double _dx = 0;
  double _width = 0;
  bool _passed = false;

  double get _maxStart => widget.start == null ? 0 : _btn;
  double get _maxEnd => widget.end.length * _btn;

  @override
  void initState() {
    super.initState();
    _c.addListener(() => setState(() => _dx = _anim.value));
    SwipeRow._open.addListener(_other);
  }

  @override
  void dispose() {
    SwipeRow._open.removeListener(_other);
    _c.dispose();
    super.dispose();
  }

  void _other() {
    if (SwipeRow._open.value != this && _dx != 0) _to(0);
  }

  void _to(double x) {
    _anim = Tween(begin: _dx, end: x).animate(CurvedAnimation(parent: _c, curve: Curves.easeOutCubic));
    _c.forward(from: 0);
    if (x != 0) {
      SwipeRow._open.value = this;
    } else if (SwipeRow._open.value == this) {
      SwipeRow._open.value = null;
    }
  }

  bool get _rtl => Directionality.of(context) == TextDirection.rtl;

  void _drag(DragUpdateDetails d) {
    _c.stop();
    final delta = _rtl ? -d.delta.dx : d.delta.dx;
    final far = _width * 0.6;
    // Past the buttons the row keeps following the finger up to a long swipe.
    final lo = widget.end.isEmpty ? 0.0 : -far, hi = widget.start == null ? 0.0 : far;
    // Like WhatsApp: the row follows the finger 1:1 over the buttons, then
    // drags a little heavier until a long swipe.
    final past = _dx > _maxStart || _dx < -_maxEnd;
    setState(() => _dx = (_dx + delta * (past ? 0.7 : 1)).clamp(lo, hi));
    final passed = _dx > _width * 0.55 || _dx < -_width * 0.55;
    if (passed != _passed) {
      _passed = passed;
      if (passed) HapticFeedback.mediumImpact();
    }
  }

  void _release(DragEndDetails d) {
    final v = (_rtl ? -1 : 1) * (d.primaryVelocity ?? 0);
    if (_passed) {
      _passed = false;
      final a = _dx > 0 ? widget.start! : widget.end.last;
      _to(0);
      a.onTap();
      return;
    }
    if (_dx > 0) {
      _to(_dx > _maxStart / 2 || v > 600 ? _maxStart : 0);
    } else if (_dx < 0) {
      _to(-_dx > _maxEnd / 2 || v < -600 ? -_maxEnd : 0);
    }
  }

  Widget _button(SwipeAction a, double width, BorderRadius r) => Semantics(
    button: true,
    label: a.label,
    child: GestureDetector(
      onTap: () {
        _to(0);
        a.onTap();
      },
      child: Container(
        width: width,
        decoration: BoxDecoration(color: a.color, borderRadius: r),
        alignment: Alignment.center,
        clipBehavior: Clip.hardEdge,
        child: OverflowBox(
          maxWidth: _btn,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(a.icon, color: Colors.white, size: 22),
              const SizedBox(height: 4),
              // The name fades in as the button opens, so a narrow button
              // shows its icon alone instead of squeezed letters.
              Opacity(
                opacity: ((width - 48) / 28).clamp(0.0, 1.0),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Text(
                    a.label,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: T.inter(12, 600, Colors.white),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  /// Every action the row has, as a sheet: [SwipeRow.quick], then the
  /// swipe buttons with Delete last.
  void _quick() {
    SwipeRow.closeAll();
    final swipe = [?widget.start, ...widget.end];
    swipe.sort((a, b) => (a.color == C.danger ? 1 : 0).compareTo(b.color == C.danger ? 1 : 0));
    showQuickActions(
      context,
      title: widget.title,
      subtitle: widget.subtitle,
      leading: widget.leading,
      actions: [
        ...widget.quick,
        for (final a in swipe) QuickAction(icon: a.icon, label: a.label, onTap: a.onTap, danger: a.color == C.danger),
      ],
    );
  }

  bool get _hasQuick => widget.longPress && (widget.quick.isNotEmpty || widget.start != null || widget.end.isNotEmpty);

  @override
  Widget build(BuildContext context) {
    if (widget.start == null && widget.end.isEmpty) {
      if (!_hasQuick) return widget.child;
      return GestureDetector(onLongPress: _quick, child: widget.child);
    }
    final br = widget.borderRadius;
    // On a card the whole row is clipped to the card's rounded shape, and
    // the buttons reach a corner's width under the card, so no gap or
    // notch shows where the card's corner meets the button.
    final card = br != BorderRadius.zero;
    final tuck = card ? br.topRight.x : 0.0;
    return LayoutBuilder(
      builder: (context, box) {
        _width = box.maxWidth;
        final open = _dx.abs();
        final Widget behind;
        if (_dx > 0) {
          // The start button grows with the swipe, so a long swipe fills the row.
          behind = Align(
            alignment: AlignmentDirectional.centerStart,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _button(widget.start!, open, BorderRadius.zero),
                if (tuck > 0) Container(width: tuck, color: widget.start!.color),
              ],
            ),
          );
        } else if (_dx < 0) {
          final each = open / widget.end.length;
          final outer = _passed ? open : each;
          behind = Align(
            alignment: AlignmentDirectional.centerEnd,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (tuck > 0) Container(width: tuck, color: (_passed ? widget.end.last : widget.end.first).color),
                for (var i = 0; i < widget.end.length; i++)
                  if (i < widget.end.length - 1)
                    if (!_passed) _button(widget.end[i], each, BorderRadius.zero) else const SizedBox.shrink()
                  else
                    _button(widget.end[i], outer, BorderRadius.zero),
              ],
            ),
          );
        } else {
          behind = const SizedBox.shrink();
        }
        return GestureDetector(
          behavior: HitTestBehavior.translucent,
          onLongPress: _hasQuick && _dx == 0 ? _quick : null,
          onHorizontalDragUpdate: _drag,
          onHorizontalDragEnd: _release,
          child: _clip(
            br,
            Stack(
              children: [
                Positioned.fill(child: behind),
                Transform.translate(
                  offset: Offset(_rtl ? -_dx : _dx, 0),
                  child: _dx == 0
                      ? widget.child
                      : GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => _to(0),
                          child: AbsorbPointer(child: widget.child),
                        ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  static Widget _clip(BorderRadius r, Widget child) =>
      r == BorderRadius.zero ? child : ClipRRect(borderRadius: r, child: child);
}

/// Deletes a row at once and shows Undo for five seconds. The delete is
/// saved only when the Undo goes away, so Undo leaves nothing behind.
void deleteWithUndo(BuildContext context, DeleteKind kind, String id, String name, {Future<void> Function()? before}) {
  final s = context.read<AppState>();
  undoable(
    context,
    translate(s.lang, 'sw_deleted', {'name': name}),
    hide: () => s.hideRow(kind, id),
    commit: () async {
      if (before != null) await before();
      await s.commitDelete(kind, id);
    },
  );
}

/// The one Undo for the whole app: [hide] takes the thing away on the
/// phone at once and gives back what puts it back; [commit] runs only when
/// the five-second Undo goes away without being pressed.
void undoable(BuildContext context, String message,
    {required VoidCallback Function() hide, required Future<void> Function() commit}) {
  final s = context.read<AppState>();
  final messenger = ScaffoldMessenger.of(context);
  final restore = hide();
  var undone = false;
  messenger.hideCurrentSnackBar();
  messenger
      .showSnackBar(
        SnackBar(
          content: Text(message),
          duration: const Duration(seconds: 5),
          // Goes by itself even with its Undo button, so the delete is saved.
          persist: false,
          action: SnackBarAction(
            label: translate(s.lang, 'undo'),
            onPressed: () {
              undone = true;
              restore();
            },
          ),
        ),
      )
      .closed
      .then((_) {
        if (!undone) commit();
      });
}

/// Asks before deleting something that takes history with it. Returns true
/// when the person said yes.
Future<bool> confirmDelete(BuildContext context, {required String title, required String body}) => confirmDialog(
  context,
  title: title,
  body: body,
  yes: context.trr('sw_delete'),
  danger: true,
  icon: Icons.delete_outline,
);
