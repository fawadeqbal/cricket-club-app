import 'package:flutter/gestures.dart' show kTouchSlop;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/strings.dart';
import '../theme/tokens.dart';
import 'ds.dart';

/// The small feel of the app under a finger: a tick when a chip or toggle
/// changes, a soft bump when a long press opens something.
class Haptic {
  Haptic._();

  /// A chip, toggle, tab or segment changed.
  static void tick() => HapticFeedback.selectionClick();

  /// A long press opened its sheet or preview.
  static void hold() => HapticFeedback.lightImpact();
}

/// Shrinks [child] a little while a finger is on it, so a card feels
/// pressed. It only listens, so taps, long presses, swipes and scrolls
/// all still reach the widgets inside. A finger that starts to scroll lets
/// go of the press at once.
class PressScale extends StatefulWidget {
  final Widget child;
  final bool enabled;
  final double scale;
  const PressScale({super.key, required this.child, this.enabled = true, this.scale = 0.98});

  @override
  State<PressScale> createState() => _PressScaleState();
}

class _PressScaleState extends State<PressScale> {
  bool _down = false;
  Offset _at = Offset.zero;

  void _set(bool v) {
    if (_down != v && mounted) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled || (MediaQuery.maybeDisableAnimationsOf(context) ?? false)) return widget.child;
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (e) {
        _at = e.position;
        _set(true);
      },
      onPointerMove: (e) {
        if ((e.position - _at).distance > kTouchSlop) _set(false);
      },
      onPointerUp: (_) => _set(false),
      onPointerCancel: (_) => _set(false),
      child: AnimatedScale(
        scale: _down ? widget.scale : 1,
        duration: Duration(milliseconds: _down ? 90 : 160),
        curve: Curves.easeOut,
        child: widget.child,
      ),
    );
  }
}

/// A small target inside a bigger tappable card: a team badge, a score, a
/// weather chip. A tap here opens what it shows instead of the card; a
/// long press is left to the card. Grows the hit area a little so a
/// fingertip finds it.
class TapZone extends StatelessWidget {
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final String? label;
  final EdgeInsets slop;
  const TapZone({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.label,
    this.slop = const EdgeInsets.symmetric(vertical: 4),
  });

  @override
  Widget build(BuildContext context) {
    if (onTap == null && onLongPress == null) return child;
    return Semantics(
      button: true,
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        onLongPress: onLongPress == null
            ? null
            : () {
                Haptic.hold();
                onLongPress!();
              },
        child: Padding(padding: slop, child: child),
      ),
    );
  }
}

/// One row on a quick-actions sheet.
class QuickAction {
  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  /// A short line under the name: a status, or why it can't be used now.
  final String? sub;

  /// Red, for delete and other things that are hard to undo.
  final bool danger;
  const QuickAction({required this.icon, required this.label, this.onTap, this.sub, this.danger = false});

  bool get enabled => onTap != null;

  factory QuickAction.open(BuildContext context, VoidCallback onTap, {String? label}) =>
      QuickAction(icon: Icons.open_in_new_rounded, label: label ?? context.trr('qa_open'), onTap: onTap);

  factory QuickAction.edit(BuildContext context, VoidCallback onTap, {String? label}) =>
      QuickAction(icon: Icons.edit_outlined, label: label ?? context.trr('edit'), onTap: onTap);

  factory QuickAction.share(BuildContext context, VoidCallback onTap) =>
      QuickAction(icon: Icons.share_outlined, label: context.trr('share'), onTap: onTap);

  factory QuickAction.delete(BuildContext context, VoidCallback onTap, {String? label}) => QuickAction(
      icon: Icons.delete_outline, label: label ?? context.trr('sw_delete'), onTap: onTap, danger: true);
}

/// The sheet a long press opens: what was pressed at the top, then what
/// can be done with it. Picking a row closes the sheet first, then runs
/// it, so the action's own dialogs and pages open over the list.
///
/// [header] goes between the title and the rows: a player's numbers, a
/// match's score.
Future<void> showQuickActions(
  BuildContext context, {
  String? title,
  String? subtitle,
  Widget? leading,
  Widget? header,
  required List<QuickAction> actions,
  bool haptic = true,
}) async {
  if (actions.isEmpty && header == null) return;
  if (haptic) Haptic.hold();
  final picked = await showAppSheet<QuickAction>(
    context,
    QuickActionsSheet(title: title, subtitle: subtitle, leading: leading, header: header, actions: actions),
  );
  if (picked != null && context.mounted) picked.onTap?.call();
}

class QuickActionsSheet extends StatelessWidget {
  final String? title, subtitle;
  final Widget? leading, header;
  final List<QuickAction> actions;
  const QuickActionsSheet({super.key, this.title, this.subtitle, this.leading, this.header, required this.actions});

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * .85),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (title != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(children: [
                if (leading != null) ...[leading!, const SizedBox(width: 12)],
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                    Text(title!, style: T.h2, maxLines: 2, overflow: TextOverflow.ellipsis),
                    if (subtitle != null && subtitle!.isNotEmpty)
                      Text(subtitle!, style: T.sub, maxLines: 2, overflow: TextOverflow.ellipsis),
                  ]),
                ),
              ]),
            ),
          if (header != null) ...[header!, const SizedBox(height: 12)],
          if (actions.isNotEmpty)
            ListGroup(children: [
              for (final a in actions)
                Opacity(
                  opacity: a.enabled ? 1 : .55,
                  child: ListRow(
                    leading: IconCircle(a.icon,
                        bg: a.danger ? C.overBg : C.g100, fg: a.danger ? C.danger : (a.enabled ? C.g700 : C.muted)),
                    title: a.label,
                    subtitle: a.sub,
                    titleStyle: a.danger ? T.inter(15, 600, C.danger) : null,
                    onTap: a.enabled ? () => Navigator.pop(context, a) : null,
                  ),
                ),
            ]),
        ]),
      ),
    );
  }
}

/// Adds the toggle tick to a switch or checkbox's onChanged, keeping null
/// (a disabled control) as it is.
ValueChanged<V>? withTick<V>(ValueChanged<V>? f) => f == null
    ? null
    : (v) {
        Haptic.tick();
        f(v);
      };
