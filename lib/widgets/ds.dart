import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart' hide TextDirection;

import '../l10n/strings.dart';
import '../live/ball_fit.dart';
import '../services/pictures.dart';
import '../theme/tokens.dart';
import 'touch.dart';

// Part of [Avatar]'s interface, so every screen can name a picture.
export '../services/pictures.dart' show PicRef, PicKind, PicKindX;

final _fmt = NumberFormat('#,##0', 'en');
String pkr(int v) => _fmt.format(v);
String signedPkr(int v) => v < 0 ? '−${_fmt.format(-v)}' : '+${_fmt.format(v)}';

/// Card: white, 1px line, 12 radius, 16 padding.
class AppCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color color;
  final Color borderColor;
  final VoidCallback? onTap;

  /// Quick actions or a preview, with a light bump (see [showQuickActions]).
  final VoidCallback? onLongPress;
  const AppCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(Sp.l),
    this.color = Colors.white,
    this.borderColor = C.line,
    this.onTap,
    this.onLongPress,
  });
  @override
  Widget build(BuildContext context) {
    final box = Container(
      padding: padding,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(R.card),
        border: Border.all(color: borderColor),
      ),
      child: child,
    );
    if (onTap == null && onLongPress == null) return box;
    return PressScale(
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(R.card),
          onTap: onTap,
          onLongPress: onLongPress == null
              ? null
              : () {
                  Haptic.hold();
                  onLongPress!();
                },
          child: box,
        ),
      ),
    );
  }
}

class SectionLabel extends StatelessWidget {
  final String text;
  const SectionLabel(this.text, {super.key});
  @override
  Widget build(BuildContext context) =>
      Text(text.toUpperCase(), style: T.label);
}

/// Dark band to split long screens (Fall of wickets, Money out).
class SectionBand extends StatelessWidget {
  final String text;
  final Widget? trailing;
  const SectionBand(this.text, {super.key, this.trailing});
  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    color: C.g900,
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
    child: Row(
      children: [
        Expanded(child: Text(text, style: T.inter(14, 600, Colors.white))),
        ?trailing,
      ],
    ),
  );
}

enum BadgeKind { paid, due, over, pro, live, voided }

class StatusBadge extends StatelessWidget {
  final String text;
  final BadgeKind kind;
  const StatusBadge(this.text, this.kind, {super.key});
  const StatusBadge.pro({super.key}) : text = 'PRO', kind = BadgeKind.pro;
  const StatusBadge.live({super.key}) : text = '● LIVE', kind = BadgeKind.live;
  @override
  Widget build(BuildContext context) {
    final (bg, fg) = switch (kind) {
      BadgeKind.paid => (C.paidBg, C.paidFg),
      BadgeKind.due => (C.dueBg, C.dueFg),
      BadgeKind.over => (C.overBg, C.overFg),
      BadgeKind.pro => (C.ink, C.gold),
      BadgeKind.live => (C.danger, Colors.white),
      BadgeKind.voided => (C.voidBg, C.muted),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        text,
        style: T.inter(11, 700, fg).copyWith(letterSpacing: 0.33),
      ),
    );
  }
}

/// A round picture: [pic]'s photo or logo when there is one (see
/// [Pictures]), else [text] (initials) on a tint. Every person, team,
/// club, tournament and sponsor in the app shows through this one widget,
/// so a picture added anywhere shows everywhere.
class Avatar extends StatelessWidget {
  final String text;
  final Color bg, fg;
  final double size;
  final PicRef? pic;
  const Avatar(
    this.text, {
    super.key,
    this.bg = C.g100,
    this.fg = C.g700,
    this.size = 40,
    this.pic,
  });
  const Avatar.out(this.text, {super.key, this.size = 40, this.pic})
    : bg = C.overBg,
      fg = C.overFg;

  Widget _initials() => Container(
    width: size,
    height: size,
    alignment: Alignment.center,
    decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
    child: Text(text, style: T.inter(size * (text.length > 2 ? 0.28 : 0.35), 700, fg)),
  );

  @override
  Widget build(BuildContext context) {
    final r = pic;
    if (r == null) return _initials();
    return ListenableBuilder(
      listenable: Pictures.instance,
      builder: (context, _) {
        final img = Pictures.instance.image(r);
        if (img == null) return _initials();
        final logo = r.kind.isLogo;
        // A logo sits whole on white with a little room; a photo fills it.
        return Container(
          width: size,
          height: size,
          padding: EdgeInsets.all(logo ? size * 0.1 : 0),
          decoration: BoxDecoration(
            color: Colors.white,
            shape: BoxShape.circle,
            border: logo ? Border.all(color: C.line) : null,
          ),
          child: ClipOval(
            child: Image(
              image: img,
              width: size,
              height: size,
              fit: logo ? BoxFit.contain : BoxFit.cover,
              gaplessPlayback: true,
              errorBuilder: (_, _, _) => _initials(),
            ),
          ),
        );
      },
    );
  }
}

/// White grouped list with hairline dividers.
class ListGroup extends StatelessWidget {
  final List<Widget> children;
  const ListGroup({super.key, required this.children});
  @override
  Widget build(BuildContext context) => Container(
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(R.card),
      border: Border.all(color: C.line),
    ),
    child: Column(
      children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0) const Divider(height: 1, color: C.line),
          children[i],
        ],
      ],
    ),
  );
}

class ListRow extends StatelessWidget {
  final Widget? leading;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;

  /// Quick actions or a preview, with a light bump.
  final VoidCallback? onLongPress;
  final TextStyle? titleStyle;
  const ListRow({
    super.key,
    this.leading,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.onLongPress,
    this.titleStyle,
  });
  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    onLongPress: onLongPress == null
        ? null
        : () {
            Haptic.hold();
            onLongPress!();
          },
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 60),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          children: [
            ?leading,
            if (leading != null) const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    style: titleStyle ?? T.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (subtitle != null && subtitle!.isNotEmpty)
                    Text(
                      subtitle!,
                      style: T.sub,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                ],
              ),
            ),
            if (trailing != null) ...[const SizedBox(width: 12), trailing!],
          ],
        ),
      ),
    ),
  );
}

/// Ball in the "this over" strip. [size] is its height; a "+n" label is the
/// chip for older balls that [OverBalls] folded away.
class BallChip extends StatelessWidget {
  final String label;
  final double size;
  const BallChip(this.label, {super.key, this.size = 32});
  @override
  Widget build(BuildContext context) {
    final isW = label.contains('W');
    final four = label == '4';
    final six = label == '6';
    final more = label.startsWith('+');
    final extra = !isW && !more && RegExp(r'(wd|nb|b|lb)').hasMatch(label);
    final bg = isW
        ? C.danger
        : four
        ? C.four
        : six
        ? C.six
        : extra
        ? C.dueBg
        : more
        ? C.g50
        : Colors.white;
    final fg = (isW || four || six) ? Colors.white : more ? C.muted : C.ink;
    final k = size / 32;
    // Sized to the label (a plain run is a circle), never stretched to the
    // row's width, so balls sit side by side.
    return Container(
      height: size,
      constraints: BoxConstraints(minWidth: size),
      padding: EdgeInsets.symmetric(horizontal: 6 * k),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(size / 2),
        border: (isW || four || six)
            ? null
            : Border.all(color: extra ? C.extraBallBorder : C.line),
      ),
      child: Center(widthFactor: 1, child: Text(label, style: T.inter(13 * k, 700, fg))),
    );
  }
}

/// An over's balls on one line that fits its width. Wides and no-balls can
/// make an over 10 or more balls long, so the chips shrink first, and past
/// that the oldest fold into a "+n" chip: the newest ball always shows and
/// nothing scrolls out of sight. [slots] empty rings mark the legal balls
/// still to come, while there is room.
class OverBalls extends StatelessWidget {
  final List<String> labels;
  final int slots;
  final double size;
  final double gap;
  const OverBalls(this.labels, {super.key, this.slots = 0, this.size = 32, this.gap = 6});

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final k = size / 32;
    double chipW(String l, double s) {
      final tp = TextPainter(
        text: TextSpan(text: l, style: T.inter(13 * k * s, 700, C.ink)),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
      )..layout();
      // Text lays out to whole pixels, and a Container adds its 1px border
      // on each side to the padding.
      return math.max(size * s, tp.width.ceilToDouble() + 12 * k * s + 2);
    }

    return LayoutBuilder(builder: (context, box) {
      final avail = box.maxWidth.isFinite ? box.maxWidth - 1 : double.infinity;
      final fit = fitBalls(labels, avail, gap, chipW);
      final s = fit.scale;
      final shown = [if (fit.hidden > 0) '+${fit.hidden}', ...labels.skip(fit.hidden)];
      var used = 0.0;
      final children = <Widget>[];
      for (final (i, l) in shown.indexed) {
        if (children.isNotEmpty) children.add(SizedBox(width: gap * s));
        final chip = BallChip(l, size: size * s);
        // Tapping "+n" shows the whole over.
        children.add(i == 0 && fit.hidden > 0
            ? Semantics(
                button: true,
                label: context.tr('more_balls', {'n': fit.hidden}),
                child: GestureDetector(onTap: () => _showAll(context), child: chip),
              )
            : chip);
        used += chipW(l, s) + (children.length > 1 ? gap * s : 0);
      }
      for (var i = 0; i < slots && used + (gap + size) * s <= avail; i++) {
        if (children.isNotEmpty) children.add(SizedBox(width: gap * s));
        children.add(Container(
          width: size * s,
          height: size * s,
          decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: C.line)),
        ));
        used += (gap + size) * s;
      }
      return SizedBox(
        height: size,
        child: Row(mainAxisSize: MainAxisSize.min, children: children),
      );
    });
  }

  void _showAll(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(context.tr('over_all_balls', {'n': labels.length}).toUpperCase(), style: T.label),
            const SizedBox(height: 12),
            Wrap(spacing: 6, runSpacing: 6, children: [for (final l in labels) BallChip(l)]),
          ]),
        ),
      ),
    );
  }
}

class Pill extends StatelessWidget {
  final String text;
  final Color color;
  const Pill(this.text, {super.key, this.color = C.g600});
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(14),
    ),
    child: Text(
      text,
      style: T.inter(12, 700, Colors.white).copyWith(letterSpacing: .6),
    ),
  );
}

/// Chip group (single select). Selected chips are filled green.
class ChoiceChips<V> extends StatelessWidget {
  final List<(V, String)> options;
  final V? value;
  final ValueChanged<V> onChanged;
  const ChoiceChips({
    super.key,
    required this.options,
    this.value,
    required this.onChanged,
  });
  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final o in options)
        AppChip(
          label: o.$2,
          selected: o.$1 == value,
          onTap: () => onChanged(o.$1),
        ),
    ],
  );
}

class AppChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback? onTap;
  final Widget? icon;
  const AppChip({
    super.key,
    required this.label,
    this.selected = false,
    this.onTap,
    this.icon,
  });
  @override
  Widget build(BuildContext context) => Material(
    color: selected ? C.g700 : Colors.white,
    shape: StadiumBorder(
      side: BorderSide(color: selected ? C.g700 : C.inputBorder),
    ),
    child: InkWell(
      customBorder: const StadiumBorder(),
      onTap: onTap == null
          ? null
          : () {
              Haptic.tick();
              onTap!();
            },
      child: Container(
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        // A chip that gains or loses its icon (the tick on "I'm in")
        // grows into it instead of jumping.
        child: AnimatedSize(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                TweenAnimationBuilder<double>(
                  key: ValueKey(selected),
                  tween: Tween(begin: .4, end: 1),
                  duration: const Duration(milliseconds: 260),
                  curve: Curves.easeOutBack,
                  builder: (_, v, child) => Transform.scale(scale: v, child: child),
                  child: icon,
                ),
                const SizedBox(width: 6),
              ],
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: T.inter(14, 500, selected ? Colors.white : C.ink),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class Segmented extends StatelessWidget {
  final List<String> options;
  final int index;
  final ValueChanged<int> onChanged;
  const Segmented({
    super.key,
    required this.options,
    required this.index,
    required this.onChanged,
  });
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(4),
    decoration: BoxDecoration(
      color: C.segBg,
      borderRadius: BorderRadius.circular(10),
    ),
    child: Row(
      children: [
        for (var i = 0; i < options.length; i++)
          Expanded(
            child: GestureDetector(
              onTap: () {
                if (i != index) Haptic.tick();
                onChanged(i);
              },
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                height: 40,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: i == index ? Colors.white : Colors.transparent,
                  borderRadius: BorderRadius.circular(8),
                  boxShadow: i == index
                      ? const [
                          BoxShadow(
                            color: Color(0x1F000000),
                            blurRadius: 2,
                            offset: Offset(0, 1),
                          ),
                        ]
                      : null,
                ),
                child: Text(
                  options[i],
                  style: T.inter(14, 600, i == index ? C.ink : C.muted),
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

class ProgressBar extends StatelessWidget {
  final double value;
  const ProgressBar(this.value, {super.key});
  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(4),
    child: LinearProgressIndicator(
      value: value.clamp(0, 1),
      minHeight: 8,
      backgroundColor: C.g100,
      color: C.g600,
    ),
  );
}

class StepBar extends StatelessWidget {
  final int steps, current;
  const StepBar({super.key, required this.steps, required this.current});
  @override
  Widget build(BuildContext context) => Row(
    children: [
      for (var i = 0; i < steps; i++) ...[
        if (i > 0) const SizedBox(width: 6),
        Expanded(
          child: Container(
            height: 4,
            decoration: BoxDecoration(
              color: i <= current ? C.g600 : C.line,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ),
      ],
    ],
  );
}

class EmptyState extends StatelessWidget {
  final IconData icon;
  final String title, subtitle;
  final Widget? action;
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    this.action,
  });
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 80,
          height: 80,
          decoration: const BoxDecoration(
            color: C.g100,
            shape: BoxShape.circle,
          ),
          child: Icon(icon, color: C.g700, size: 36),
        ),
        const SizedBox(height: 12),
        Text(title, style: T.h2, textAlign: TextAlign.center),
        const SizedBox(height: 4),
        Text(subtitle, style: T.sub, textAlign: TextAlign.center),
        if (action != null) ...[const SizedBox(height: 16), action!],
      ],
    ),
  );
}

enum BannerKind { offline, error, ok, warn }

class InfoBanner extends StatelessWidget {
  final String text;
  final BannerKind kind;
  final Widget? action;
  const InfoBanner(
    this.text, {
    super.key,
    this.kind = BannerKind.offline,
    this.action,
  });
  @override
  Widget build(BuildContext context) {
    final (bg, fg, icon) = switch (kind) {
      BannerKind.offline => (C.dueBg, const Color(0xFF5C3600), Icons.cloud_off),
      BannerKind.error => (
        C.overBg,
        const Color(0xFF8E1B1B),
        Icons.error_outline,
      ),
      BannerKind.ok => (C.paidBg, C.paidFg, Icons.check_circle_outline),
      BannerKind.warn => (
        C.dueBg,
        const Color(0xFF5C3600),
        Icons.people_outline,
      ),
    };
    return Container(
      color: bg,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: [
          Icon(icon, size: 18, color: fg),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: T.inter(13, 500, fg))),
          ?action,
        ],
      ),
    );
  }
}

/// Green tab strip under the top bar: a soft darker track with a white
/// pill that slides to the picked tab and stretches a little on the way.
/// It follows the finger while the page is swiped, and the label colour
/// is cut exactly at the pill's edge, so a half-covered word is dark green
/// on the pill and light green off it. Used by every tabbed screen.
class GreenTabs extends StatefulWidget implements PreferredSizeWidget {
  final List<String> tabs;
  final TabController? controller;
  const GreenTabs(this.tabs, {super.key, this.controller});

  static const track = 40.0;
  static const inset = 3.0;
  @override
  Size get preferredSize => const Size.fromHeight(track + 12);
  @override
  State<GreenTabs> createState() => _GreenTabsState();
}

class _GreenTabsState extends State<GreenTabs> {
  final _scroll = ScrollController();
  TabController? _ctl;
  List<double> _starts = const [];
  List<double> _widths = const [];
  double _viewport = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _bind();
  }

  @override
  void didUpdateWidget(GreenTabs old) {
    super.didUpdateWidget(old);
    _bind();
  }

  void _bind() {
    final c = widget.controller ?? DefaultTabController.maybeOf(context);
    if (c == _ctl) return;
    _ctl?.removeListener(_follow);
    _ctl = c?..addListener(_follow);
  }

  @override
  void dispose() {
    _ctl?.removeListener(_follow);
    _scroll.dispose();
    super.dispose();
  }

  /// Scrolling strips keep the picked tab in view, centred where possible.
  void _follow() {
    final c = _ctl;
    if (c == null || !_scroll.hasClients || c.index >= _starts.length) return;
    final max = _scroll.position.maxScrollExtent;
    if (max <= 0) return;
    final target = (_starts[c.index] + _widths[c.index] / 2 - _viewport / 2).clamp(0.0, max);
    _scroll.animateTo(target, duration: const Duration(milliseconds: 300), curve: Curves.easeOutCubic);
  }

  void _pick(int i) {
    final c = _ctl;
    if (c == null) return;
    if (i != c.index) Haptic.tick();
    c.animateTo(i, duration: const Duration(milliseconds: 320), curve: Curves.easeOutCubic);
  }

  @override
  Widget build(BuildContext context) {
    final tabs = widget.tabs;
    // Four or more tabs get a smaller label so words like BOWLING fit on a phone.
    final style = T.inter(tabs.length >= 4 ? 12.0 : 13.0, 700).copyWith(letterSpacing: .4);
    final pad = tabs.length >= 4 ? 8.0 : 16.0;
    final labels = [for (final t in tabs) t.toUpperCase()];
    final scaler = MediaQuery.textScalerOf(context);
    final rtl = Directionality.of(context) == TextDirection.rtl;
    const inset = GreenTabs.inset, h = GreenTabs.track - 2 * GreenTabs.inset;
    const radius = BorderRadius.all(Radius.circular(GreenTabs.track / 2));
    return Container(
      color: C.g700,
      padding: const EdgeInsets.fromLTRB(12, 2, 12, 10),
      child: Container(
        height: GreenTabs.track,
        decoration: BoxDecoration(color: C.g900.withValues(alpha: .55), borderRadius: radius),
        padding: const EdgeInsets.all(inset),
        child: LayoutBuilder(
          builder: (context, box) {
            // Equal tabs while every label fits its share. A long one (a team
            // name) would be cut, so then the tabs scroll and each shows in full.
            _viewport = box.maxWidth;
            final natural = [for (final l in labels) _textWidth(l, style, scaler) + 2 * pad];
            final each = box.maxWidth / labels.length;
            final fits = natural.every((w) => w <= each);
            _widths = fits ? List.filled(labels.length, each) : natural;
            var x = 0.0;
            _starts = [for (final w in _widths) (x += w) - w];
            final total = x;

            Widget row(Color color) => Row(
              textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
              children: [
                for (var i = 0; i < labels.length; i++)
                  SizedBox(
                    width: _widths[i],
                    height: h,
                    child: Center(
                      child: Text(
                        labels[i],
                        maxLines: 1,
                        overflow: TextOverflow.visible,
                        softWrap: false,
                        style: style.copyWith(color: color),
                      ),
                    ),
                  ),
              ],
            );

            final anim = _ctl?.animation ?? const AlwaysStoppedAnimation<double>(0);
            final strip = AnimatedBuilder(
              animation: anim,
              builder: (context, _) {
                final pill = _pillRect(anim.value, total, rtl, h);
                final shape = RRect.fromRectAndRadius(pill, const Radius.circular(h / 2));
                final index = _ctl?.index ?? 0;
                return SizedBox(
                  width: total,
                  height: h,
                  child: Stack(
                    children: [
                      Positioned.fromRect(
                        rect: pill,
                        child: const DecoratedBox(
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.all(Radius.circular(h / 2)),
                            boxShadow: [BoxShadow(color: Color(0x33000000), blurRadius: 6, offset: Offset(0, 2))],
                          ),
                        ),
                      ),
                      ClipPath(clipper: _Outside(shape), child: row(C.tabInactive)),
                      ClipPath(clipper: _Inside(shape), child: row(C.g700)),
                      Row(
                        textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
                        children: [
                          for (var i = 0; i < labels.length; i++)
                            GreenTab(
                              width: _widths[i],
                              height: h,
                              label: tabs[i],
                              selected: i == index,
                              onTap: () => _pick(i),
                            ),
                        ],
                      ),
                    ],
                  ),
                );
              },
            );
            return fits
                ? strip
                : SingleChildScrollView(
                    controller: _scroll,
                    scrollDirection: Axis.horizontal,
                    reverse: rtl,
                    physics: const ClampingScrollPhysics(),
                    child: strip,
                  );
          },
        ),
      ),
    );
  }

  /// Where the pill sits for page position [v]. Between two tabs the edge
  /// in front moves first and the one behind follows, so the pill stretches
  /// toward where it is going and settles back to the tab's width.
  Rect _pillRect(double v, double total, bool rtl, double h) {
    if (_starts.isEmpty) return Rect.zero;
    final n = _starts.length;
    v = v.clamp(0.0, n - 1.0);
    final i = v.floor().clamp(0, n - 1);
    final j = math.min(i + 1, n - 1);
    final f = v - i;
    final lead = math.sin(f * math.pi / 2), trail = 1 - math.cos(f * math.pi / 2);
    final s0 = _starts[i], e0 = s0 + _widths[i], s1 = _starts[j], e1 = s1 + _widths[j];
    final start = s0 + (s1 - s0) * trail, end = e0 + (e1 - e0) * lead;
    return rtl ? Rect.fromLTRB(total - end, 0, total - start, h) : Rect.fromLTRB(start, 0, end, h);
  }
}

class _Inside extends CustomClipper<Path> {
  final RRect shape;
  _Inside(this.shape);
  @override
  Path getClip(Size size) => Path()..addRRect(shape);
  @override
  bool shouldReclip(_Inside old) => old.shape != shape;
}

class _Outside extends CustomClipper<Path> {
  final RRect shape;
  _Outside(this.shape);
  @override
  Path getClip(Size size) => Path()
    ..fillType = PathFillType.evenOdd
    ..addRect(Offset.zero & size)
    ..addRRect(shape);
  @override
  bool shouldReclip(_Outside old) => old.shape != shape;
}

/// One tab of [GreenTabs]: its touch area, with a soft light wash while the
/// finger is down.
class GreenTab extends StatefulWidget {
  final double width, height;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  const GreenTab({
    super.key,
    required this.width,
    required this.height,
    required this.label,
    required this.selected,
    required this.onTap,
  });
  @override
  State<GreenTab> createState() => _GreenTabState();
}

class _GreenTabState extends State<GreenTab> {
  bool _down = false;
  void _set(bool v) {
    if (_down != v) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: widget.selected,
    label: widget.label,
    excludeSemantics: true,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => _set(true),
      onTapCancel: () => _set(false),
      onTapUp: (_) => _set(false),
      onTap: widget.onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        width: widget.width,
        height: widget.height,
        decoration: BoxDecoration(
          color: _down && !widget.selected ? Colors.white.withValues(alpha: .12) : Colors.transparent,
          borderRadius: BorderRadius.circular(widget.height / 2),
        ),
      ),
    ),
  );
}

/// Text that may wrap between words but never inside one. When its longest
/// word is wider than the space (Partnership on a small tile), the text
/// gets a smaller size instead of breaking as "Partnershi / p".
class WordSafeText extends StatelessWidget {
  final String text;
  final TextStyle style;
  final int maxLines;
  final TextAlign textAlign;
  const WordSafeText(this.text,
      {super.key, required this.style, this.maxLines = 2, this.textAlign = TextAlign.start});
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final scaler = MediaQuery.textScalerOf(context);
        var fit = style;
        if (box.maxWidth.isFinite) {
          final longest = text
              .split(RegExp(r'\s+'))
              .fold(0.0, (double w, word) => math.max(w, _textWidth(word, style, scaler)));
          if (longest > box.maxWidth && longest > 0) {
            fit = style.copyWith(fontSize: (style.fontSize ?? 14) * box.maxWidth / longest * .98);
          }
        }
        return Text(text, style: fit, maxLines: maxLines, textAlign: textAlign, overflow: TextOverflow.ellipsis);
      });
}

double _textWidth(String text, TextStyle style, TextScaler scaler) {
  final tp = TextPainter(text: TextSpan(text: text, style: style), textScaler: scaler, maxLines: 1,
      textDirection: TextDirection.ltr)
    ..layout();
  final w = tp.width;
  tp.dispose();
  return w;
}

/// Banded table: green header, bold key column, alternate row shading.
class DsTable extends StatelessWidget {
  final List<String> header;
  final List<List<String>> rows;
  final List<int> flex;
  final List<String?>? subtitles;
  final Set<int> boldRows;

  /// A tap on row r opens what it is about (a player's profile).
  final ValueChanged<int>? onRowTap;

  /// A long press on row r: a preview or quick actions.
  final ValueChanged<int>? onRowLongPress;
  const DsTable({
    super.key,
    required this.header,
    required this.rows,
    this.flex = const [],
    this.subtitles,
    this.boldRows = const {},
    this.onRowTap,
    this.onRowLongPress,
  });
  int _f(int i) => i < flex.length ? flex[i] : (i == 0 ? 3 : 1);
  @override
  Widget build(BuildContext context) {
    Widget cell(String s, int i, TextStyle st) => Expanded(
      flex: _f(i),
      child: Text(
        s,
        textAlign: i == 0 ? TextAlign.start : TextAlign.end,
        style: st,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
    return Container(
      color: Colors.white,
      child: Column(
        children: [
          Container(
            color: C.g600,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            child: Row(
              children: [
                for (var i = 0; i < header.length; i++)
                  cell(header[i], i, T.inter(13, 600, Colors.white)),
              ],
            ),
          ),
          for (var r = 0; r < rows.length; r++)
            _tapRow(r, Container(
              decoration: BoxDecoration(
                color: r.isOdd ? C.g50 : Colors.white,
                border: const Border(top: BorderSide(color: C.line)),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              child: Row(
                children: [
                  for (var i = 0; i < rows[r].length; i++)
                    if (i == 0 && subtitles != null && subtitles![r] != null)
                      Expanded(
                        flex: _f(0),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              rows[r][0],
                              style: T.inter(13, 700, C.ink),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(
                              subtitles![r]!,
                              style: T.inter(12, 400, C.muted),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      )
                    else
                      cell(
                        rows[r][i],
                        i,
                        T.inter(
                          13,
                          (i == 0 || boldRows.contains(r)) ? 700 : 400,
                          C.ink,
                        ),
                      ),
                ],
              ),
            )),
        ],
      ),
    );
  }

  Widget _tapRow(int r, Widget row) {
    if (onRowTap == null && onRowLongPress == null) return row;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onRowTap == null ? null : () => onRowTap!(r),
        onLongPress: onRowLongPress == null
            ? null
            : () {
                Haptic.hold();
                onRowLongPress!(r);
              },
        child: row,
      ),
    );
  }
}

/// Labelled form field wrapper (label above, help or error below).
class FieldBlock extends StatelessWidget {
  final String label;
  final Widget child;
  const FieldBlock({super.key, required this.label, required this.child});
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: T.inter(14, 600, C.ink)),
      const SizedBox(height: 6),
      child,
    ],
  );
}

class NumText extends StatelessWidget {
  final String text;
  final double size;
  final Color color;
  const NumText(this.text, {super.key, this.size = 15, this.color = C.ink});
  @override
  Widget build(BuildContext context) =>
      Text(text, style: T.grotesk(size, 700, color));
}

/// The bottom sheet for the whole app. The sheet is as tall as what it
/// holds, so build [child] to size itself: a Column with
/// `mainAxisSize: MainAxisSize.min` (or a scroll view for long content).
/// A Column left at its default fills all the height it is given, and the
/// sheet grows into a tall, mostly empty box. The width is always the
/// sheet's full width, so centred content can't shrink it to a narrow card.
///
/// The sheet rides above the keyboard on its own, so [child] must not add
/// the keyboard's height again: [KeyboardSafe] lifts it and tells what is
/// inside that the keyboard is already out of the way.
Future<V?> showAppSheet<V>(BuildContext context, Widget child) =>
    showModalBottomSheet<V>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => KeyboardSafe(
        child: SizedBox(width: double.infinity, child: child),
      ),
    );

/// Keeps a bottom sheet above the on-screen keyboard. Put it at the top of
/// a sheet's builder. It reads the keyboard from the sheet's own context,
/// never from the screen that opened it: a screen's Scaffold hides the
/// keyboard from what it holds, so its context always says 0 and the sheet
/// would sit behind the keys. Inside, the keyboard reads as 0, so a sheet
/// that also pads for it doesn't jump twice as high.
class KeyboardSafe extends StatelessWidget {
  final Widget child;
  const KeyboardSafe({super.key, required this.child});
  @override
  Widget build(BuildContext context) => AnimatedPadding(
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOut,
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: MediaQuery.removeViewInsets(context: context, removeBottom: true, child: child),
      );
}

/// A short message at the bottom. [clear] is a widget that must stay
/// usable while it shows (the scoring keypad): the message floats above it,
/// or beside it when it sits on the right of a sideways screen.
void toast(
  BuildContext context,
  String msg, {
  String? action,
  VoidCallback? onAction,
  GlobalKey? clear,
}) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(msg),
        margin: clear == null ? null : _marginClearOf(context, clear),
        // Hides by itself after a few seconds, even with a button on it.
        persist: false,
        action: action == null
            ? null
            : SnackBarAction(label: action, onPressed: onAction ?? () {}),
      ),
    );
}

/// Floating-message margin that keeps clear of [key]'s widget: above it
/// when it runs across the screen, to its left when it fills the right side.
EdgeInsets? _marginClearOf(BuildContext context, GlobalKey key) {
  final box = key.currentContext?.findRenderObject();
  if (box is! RenderBox || !box.attached || !box.hasSize) return null;
  final screen = MediaQuery.sizeOf(context);
  final r = box.localToGlobal(Offset.zero) & box.size;
  if (r.width >= screen.width * 0.6) {
    return EdgeInsets.fromLTRB(Sp.l, 0, Sp.l, math.max(Sp.s, screen.height - r.top + Sp.s));
  }
  return EdgeInsets.fromLTRB(Sp.l, 0, math.max(Sp.l, screen.width - r.left + Sp.s), Sp.l);
}

class IconCircle extends StatelessWidget {
  final IconData icon;
  final Color bg, fg;
  const IconCircle(this.icon, {super.key, this.bg = C.g100, this.fg = C.g700});
  @override
  Widget build(BuildContext context) => Container(
    width: 40,
    height: 40,
    decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
    child: Icon(icon, color: fg, size: 20),
  );
}


// ------------------------------------------------------------------ menus

/// A small red count, such as unread notifications: on a header's ⋮ and
/// beside the menu row it belongs to.
class CountBadge extends StatelessWidget {
  final int n;
  const CountBadge(this.n, {super.key});
  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
        duration: const Duration(milliseconds: 260),
        transitionBuilder: (c, a) => ScaleTransition(scale: CurvedAnimation(parent: a, curve: Curves.easeOutBack), child: c),
        child: n <= 0
            ? const SizedBox.shrink(key: ValueKey(0))
            : Container(
                key: ValueKey(n),
                constraints: const BoxConstraints(minWidth: 18),
                height: 18,
                padding: const EdgeInsets.symmetric(horizontal: 4),
                decoration: BoxDecoration(
                  color: const Color(0xFFE53935),
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(color: C.g700, width: 2),
                ),
                alignment: Alignment.center,
                child: Text(n > 9 ? '9+' : '$n', style: T.inter(10, 700, Colors.white)),
              ),
      );
}

/// One row of an [AppMenuButton]: an icon, a name, and for a setting its
/// state. [sub] is a short line under the name, only for a live status
/// ("On air now") or why the option can't be used now. The name says what
/// it does, so no line explains it.
class AppMenuItem<V> {
  final V value;
  final IconData icon;
  final String label;
  final String? sub;
  /// For a setting: on or off, shown as a switch-like pill.
  final bool? on;
  /// Red, for something that can't be undone easily.
  final bool danger;
  final bool enabled;
  /// A thin line above this row, to group it apart.
  final bool dividerAbove;
  /// A tag after the name, such as the Pro lock.
  final Widget? badge;
  const AppMenuItem({
    required this.value,
    required this.icon,
    required this.label,
    this.sub,
    this.on,
    this.danger = false,
    this.enabled = true,
    this.dividerAbove = false,
    this.badge,
  });
}

/// The ⋮ menu used everywhere in the app: same look, an icon and name for
/// every option, settings that show whether they are on, red for risky
/// ones, a reason under options that can't be used now, and a label for
/// screen readers. Each option is a full 48dp row.
class AppMenuButton<V> extends StatelessWidget {
  final List<AppMenuItem<V>> items;
  final ValueChanged<V> onSelected;
  final Color? color;
  final String? tooltip;
  /// Unread things inside, such as new notifications: a red count on the ⋮.
  final int count;
  const AppMenuButton(
      {super.key, required this.items, required this.onSelected, this.color, this.tooltip, this.count = 0});

  @override
  Widget build(BuildContext context) {
    final dots = Icon(Icons.more_vert, color: color);
    return PopupMenuButton<V>(
      tooltip: tooltip ?? context.tr('more_options'),
      icon: count <= 0
          ? dots
          : Stack(clipBehavior: Clip.none, children: [
              dots,
              Positioned(top: -5, right: -9, child: CountBadge(count)),
            ]),
      onSelected: onSelected,
      itemBuilder: (context) => [
        for (final it in items) ...[
          if (it.dividerAbove) const PopupMenuDivider(height: 9),
          PopupMenuItem<V>(
            value: it.value,
            enabled: it.enabled,
            padding: EdgeInsets.zero,
            height: it.sub == null ? 48 : 64,
            child: _row(context, it),
          ),
        ],
      ],
    );
  }

  Widget _row(BuildContext context, AppMenuItem<V> it) {
    final fg = !it.enabled
        ? C.disabledFg
        : it.danger
            ? C.danger
            : C.ink;
    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 220, maxWidth: 300),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 14, 6),
        child: Row(children: [
          Icon(it.icon, size: 20, color: it.danger && it.enabled ? C.danger : it.enabled ? C.g700 : C.disabledFg),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(it.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: T.inter(15, 500, fg)),
              if (it.sub != null)
                Text(it.sub!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: T.inter(12, 400, it.enabled ? C.muted : C.disabledFg)),
            ]),
          ),
          if (it.badge != null) ...[const SizedBox(width: 8), it.badge!],
          if (it.on != null) ...[
            const SizedBox(width: 10),
            Semantics(
              toggled: it.on,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: it.on! ? C.g700 : C.segBg,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(context.tr(it.on! ? 'menu_on' : 'menu_off'),
                    style: T.inter(11.5, 700, it.on! ? Colors.white : C.muted)),
              ),
            ),
          ],
        ]),
      ),
    );
  }
}

// ------------------------------------------------------------------ dialogs

/// How a dialog's main button looks: the one to press, a second choice,
/// or a quiet way out.
enum DialogButton { primary, secondary, quiet }

/// One button of an [AppDialog]. Pressing it closes the dialog with
/// [value], unless [onPressed] is given (for forms that check first).
class DialogAction<V> {
  final String label;
  final V? value;
  final DialogButton kind;
  /// Red: the action can't be undone easily (delete, end, void).
  final bool danger;
  final VoidCallback? onPressed;
  final bool enabled;
  const DialogAction(this.label,
      {this.value, this.kind = DialogButton.primary, this.danger = false, this.onPressed, this.enabled = true});
}

/// The one dialog design for the whole app: an optional icon in a tinted
/// circle, a title, a line or two of text or a small form, and the buttons
/// as full-width 48dp rows. Two short buttons sit side by side with the
/// main one on the right; three or more stack, main one first.
class AppDialog<V> extends StatelessWidget {
  final IconData? icon;
  final bool danger;
  final String title;
  final String? body;
  final Widget? content;
  final List<DialogAction<V>> actions;
  const AppDialog({
    super.key,
    this.icon,
    this.danger = false,
    required this.title,
    this.body,
    this.content,
    required this.actions,
  });

  @override
  Widget build(BuildContext context) {
    final tint = danger ? C.overBg : C.g100;
    final ink = danger ? C.danger : C.g700;
    return Dialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(22, 22, 22, 18),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            if (icon != null) ...[
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(color: tint, shape: BoxShape.circle),
                  child: Icon(icon, color: ink, size: 22),
                ),
              ),
              const SizedBox(height: 14),
            ],
            Semantics(header: true, child: Text(title, style: T.grotesk(21, 700, C.ink))),
            if (body != null) ...[
              const SizedBox(height: 8),
              Text(body!, style: T.inter(15, 400, C.muted).copyWith(height: 1.45)),
            ],
            if (content != null) ...[
              const SizedBox(height: 14),
              DefaultTextStyle.merge(style: T.inter(15, 400, C.ink), child: content!),
            ],
            const SizedBox(height: 20),
            _buttons(context),
          ]),
        ),
      ),
    );
  }

  Widget _buttons(BuildContext context) {
    final sorted = [
      ...actions.where((a) => a.kind == DialogButton.primary),
      ...actions.where((a) => a.kind == DialogButton.secondary),
      ...actions.where((a) => a.kind == DialogButton.quiet),
    ];
    final side = sorted.length == 2 && sorted.every((a) => a.label.length <= 14);
    if (side) {
      // Way out on the left, main action on the right.
      return Row(children: [
        Expanded(child: _button(context, sorted[1], forceOutline: true)),
        const SizedBox(width: 10),
        Expanded(child: _button(context, sorted[0])),
      ]);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final (i, a) in sorted.indexed) ...[
        if (i > 0) const SizedBox(height: 8),
        _button(context, a),
      ],
    ]);
  }

  Widget _button(BuildContext context, DialogAction<V> a, {bool forceOutline = false}) {
    final onPressed = !a.enabled ? null : a.onPressed ?? () => Navigator.pop(context, a.value);
    const size = Size.fromHeight(48);
    final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(12));
    final label = Text(a.label, textAlign: TextAlign.center, maxLines: 2);
    final kind = forceOutline && a.kind == DialogButton.quiet ? DialogButton.secondary : a.kind;
    switch (kind) {
      case DialogButton.primary:
        return FilledButton(
          style: FilledButton.styleFrom(
            minimumSize: size,
            shape: shape,
            backgroundColor: a.danger ? C.danger : C.g700,
            textStyle: T.inter(15, 600),
          ),
          onPressed: onPressed,
          child: label,
        );
      case DialogButton.secondary:
        return OutlinedButton(
          style: OutlinedButton.styleFrom(
            minimumSize: size,
            shape: shape,
            foregroundColor: a.danger ? C.danger : C.g700,
            side: BorderSide(color: a.danger ? C.danger : C.line, width: 1.5),
            textStyle: T.inter(15, 600),
          ),
          onPressed: onPressed,
          child: label,
        );
      case DialogButton.quiet:
        return TextButton(
          style: TextButton.styleFrom(
            minimumSize: size,
            shape: shape,
            foregroundColor: a.danger ? C.danger : C.muted,
            textStyle: T.inter(15, 600),
          ),
          onPressed: onPressed,
          child: label,
        );
    }
  }
}

/// Shows an [AppDialog] and gives back the value of the button pressed.
Future<V?> showAppDialog<V>(
  BuildContext context, {
  IconData? icon,
  bool danger = false,
  required String title,
  String? body,
  Widget? content,
  required List<DialogAction<V>> actions,
  bool dismissible = true,
}) =>
    showDialog<V>(
      context: context,
      barrierDismissible: dismissible,
      builder: (_) =>
          AppDialog<V>(icon: icon, danger: danger, title: title, body: body, content: content, actions: actions),
    );

/// Asks yes or no. [danger] makes the yes button red.
Future<bool> confirmDialog(
  BuildContext context, {
  required String title,
  String? body,
  Widget? content,
  required String yes,
  String? no,
  bool danger = false,
  IconData? icon,
}) async =>
    await showAppDialog<bool>(
      context,
      icon: icon ?? (danger ? Icons.warning_amber_rounded : null),
      danger: danger,
      title: title,
      body: body,
      content: content,
      actions: [
        DialogAction(yes, value: true, danger: danger),
        DialogAction(no ?? context.tr('cancel'), value: false, kind: DialogButton.secondary),
      ],
    ) ==
    true;
