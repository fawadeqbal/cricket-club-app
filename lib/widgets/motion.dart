import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/services.dart';

import '../theme/tokens.dart';
import 'tap_guard.dart';

/// Small moving parts of the app: numbers that count up, the live dot that
/// pulses, the saved tick, busy buttons, the cricket-ball refresh, the
/// skeleton while something loads, the + button that shrinks on scroll.
/// All of them stand still when the phone asks for less motion.

/// True when the phone's "remove animations" setting is on (and in tests
/// that ask for it). Everything here then jumps straight to its end.
bool reduceMotion(BuildContext context) => MediaQuery.maybeDisableAnimationsOf(context) ?? false;

/// Animations that never end (the live pulse, the skeleton shimmer) hold
/// a still frame under `flutter test`, so pumpAndSettle can finish.
bool loopsPaused = Platform.environment.containsKey('FLUTTER_TEST');

// ------------------------------------------------------------------ count up

/// A number that rolls from its last value to the new one instead of
/// jumping: cash in hand, runs. The first build shows the value as it is.
class CountUp extends StatefulWidget {
  final int value;
  final String Function(int) format;
  final TextStyle? style;
  final TextAlign? textAlign;
  final Duration duration;
  const CountUp(
    this.value, {
    super.key,
    required this.format,
    this.style,
    this.textAlign,
    this.duration = const Duration(milliseconds: 650),
  });

  @override
  State<CountUp> createState() => _CountUpState();
}

class _CountUpState extends State<CountUp> {
  late int _from = widget.value;

  @override
  void didUpdateWidget(CountUp old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value) _from = old.value;
  }

  @override
  Widget build(BuildContext context) {
    if (reduceMotion(context) || _from == widget.value) {
      return Text(widget.format(widget.value), style: widget.style, textAlign: widget.textAlign);
    }
    return TweenAnimationBuilder<double>(
      key: ValueKey(widget.value),
      tween: Tween(begin: _from.toDouble(), end: widget.value.toDouble()),
      duration: widget.duration,
      curve: Curves.easeOutCubic,
      onEnd: () => _from = widget.value,
      builder: (context, v, _) => Text(widget.format(v.round()), style: widget.style, textAlign: widget.textAlign),
    );
  }
}

/// A score such as "127/4": the runs roll up, the wickets change at once.
class ScoreCountUp extends StatelessWidget {
  final String score;
  final TextStyle? style;
  const ScoreCountUp(this.score, {super.key, this.style});

  @override
  Widget build(BuildContext context) {
    final cut = score.indexOf('/');
    final runs = int.tryParse(cut < 0 ? score : score.substring(0, cut));
    if (runs == null) return Text(score, style: style);
    final rest = cut < 0 ? '' : score.substring(cut);
    return CountUp(runs, format: (n) => '$n$rest', style: style);
  }
}

// ------------------------------------------------------------------ live dot

/// The white dot on a LIVE badge, with a soft ring that keeps growing and
/// fading so a live match always looks live.
class LivePulse extends StatefulWidget {
  final Color color;
  final double size;
  const LivePulse({super.key, this.color = Colors.white, this.size = 6});

  @override
  State<LivePulse> createState() => _LivePulseState();
}

class _LivePulseState extends State<LivePulse> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1500),
    value: loopsPaused ? .35 : 0,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (reduceMotion(context) || loopsPaused) {
      _c.stop();
    } else if (!_c.isAnimating) {
      _c.repeat();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.size;
    final dot = Container(
      width: s,
      height: s,
      decoration: BoxDecoration(color: widget.color, shape: BoxShape.circle),
    );
    if (reduceMotion(context)) return dot;
    return SizedBox(
      width: s,
      height: s,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: [
          AnimatedBuilder(
            animation: _c,
            builder: (context, _) {
              final t = Curves.easeOut.transform(_c.value);
              final d = s * (1 + 1.6 * t);
              return Positioned(
                left: (s - d) / 2,
                top: (s - d) / 2,
                child: Container(
                  width: d,
                  height: d,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: widget.color.withValues(alpha: .7 * (1 - t)), width: 1.5),
                  ),
                ),
              );
            },
          ),
          dot,
        ],
      ),
    );
  }
}

// ------------------------------------------------------------------ saved tick

/// A green tick that pops in the middle of the screen with a small buzz
/// after something is saved, then fades. Lives in the root overlay, so it
/// stays while the form closes underneath.
void showSavedTick(BuildContext context, {required String label, String? sub}) {
  HapticFeedback.mediumImpact();
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return;
  final still = reduceMotion(context);
  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (_) => _SavedTick(label: label, sub: sub, still: still, onDone: () => entry.remove()),
  );
  overlay.insert(entry);
}

class _SavedTick extends StatefulWidget {
  final String label;
  final String? sub;
  final bool still;
  final VoidCallback onDone;
  const _SavedTick({required this.label, this.sub, required this.still, required this.onDone});

  @override
  State<_SavedTick> createState() => _SavedTickState();
}

class _SavedTickState extends State<_SavedTick> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1300))
    ..forward().whenComplete(widget.onDone);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Material(
        type: MaterialType.transparency,
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, _) {
            final v = _c.value;
            // In for the first fifth, hold, out over the last quarter.
            final inT = widget.still ? 1.0 : Curves.easeOutBack.transform((v / .22).clamp(0.0, 1.0));
            final out = v < .75 ? 1.0 : 1 - (v - .75) / .25;
            final draw = widget.still ? 1.0 : ((v - .12) / .2).clamp(0.0, 1.0);
            return Opacity(
              opacity: out.clamp(0.0, 1.0),
              child: Center(
                child: Transform.scale(
                  scale: .6 + .4 * inT,
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(28, 24, 28, 20),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(22),
                      boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 24, offset: Offset(0, 8))],
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 64,
                          height: 64,
                          decoration: const BoxDecoration(color: C.g700, shape: BoxShape.circle),
                          child: CustomPaint(painter: _TickPainter(draw)),
                        ),
                        const SizedBox(height: 12),
                        Text(widget.label, style: T.grotesk(19, 700, C.ink)),
                        if (widget.sub != null && widget.sub!.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(widget.sub!, style: T.inter(13, 500, C.muted)),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _TickPainter extends CustomPainter {
  final double t;
  _TickPainter(this.t);
  @override
  void paint(Canvas canvas, Size size) {
    final p = Path()
      ..moveTo(size.width * .28, size.height * .52)
      ..lineTo(size.width * .44, size.height * .67)
      ..lineTo(size.width * .73, size.height * .36);
    final m = p.computeMetrics().first;
    canvas.drawPath(
      m.extractPath(0, m.length * t),
      Paint()
        ..color = Colors.white
        ..strokeWidth = 5
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_TickPainter old) => old.t != t;
}

// ------------------------------------------------------------------ busy button

/// The main button of a form. While [onPressed] runs it shows a spinner
/// and ignores more taps, so a double tap can't make two records.
class BusyButton extends StatefulWidget {
  final String label;
  final Future<void> Function()? onPressed;
  final String? busyLabel;
  final IconData? icon;
  const BusyButton({super.key, required this.label, required this.onPressed, this.busyLabel, this.icon});

  @override
  State<BusyButton> createState() => _BusyButtonState();
}

class _BusyButtonState extends State<BusyButton> {
  bool _busy = false;

  Future<void> _run() => once(this, () async {
    setState(() => _busy = true);
    try {
      await widget.onPressed!();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  });

  @override
  Widget build(BuildContext context) {
    final child = AnimatedSwitcher(
      duration: const Duration(milliseconds: 150),
      child: _busy
          ? Row(
              key: const ValueKey('busy'),
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white),
                ),
                if (widget.busyLabel != null) ...[const SizedBox(width: 10), Text(widget.busyLabel!)],
              ],
            )
          : Row(
              key: const ValueKey('idle'),
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.icon != null) ...[Icon(widget.icon, size: 20), const SizedBox(width: 8)],
                Flexible(child: Text(widget.label, overflow: TextOverflow.ellipsis)),
              ],
            ),
    );
    return FilledButton(
      style: _busy
          ? FilledButton.styleFrom(disabledBackgroundColor: C.g600, disabledForegroundColor: Colors.white)
          : null,
      onPressed: widget.onPressed == null || _busy ? null : _run,
      child: child,
    );
  }
}

// ------------------------------------------------------------------ ball refresh

/// Pull to refresh with a spinning cricket ball instead of the plain
/// circle. Wraps a scrolling list exactly like [RefreshIndicator].
class BallRefresh extends StatefulWidget {
  final Future<void> Function() onRefresh;
  final Widget child;
  const BallRefresh({super.key, required this.onRefresh, required this.child});

  @override
  State<BallRefresh> createState() => _BallRefreshState();
}

class _BallRefreshState extends State<BallRefresh> with SingleTickerProviderStateMixin {
  late final AnimationController _spin;
  RefreshIndicatorStatus? _status;

  @override
  void initState() {
    super.initState();
    _spin = AnimationController(vsync: this, duration: const Duration(milliseconds: 700));
  }

  double _pull = 0;

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  bool _onScroll(ScrollNotification n) {
    if (n.depth != 0) return false;
    if (n is OverscrollNotification && n.overscroll < 0 && _status == RefreshIndicatorStatus.drag) {
      setState(() => _pull = (_pull - n.overscroll / 120).clamp(0.0, 1.0));
    } else if (n is ScrollUpdateNotification && n.metrics.pixels < 0 && _status == RefreshIndicatorStatus.drag) {
      setState(() => _pull = (-n.metrics.pixels / 120).clamp(0.0, 1.0));
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    const live = [
      RefreshIndicatorStatus.drag,
      RefreshIndicatorStatus.armed,
      RefreshIndicatorStatus.snap,
      RefreshIndicatorStatus.refresh,
    ];
    final show = live.contains(_status) && (_pull > 0.05 || _status != RefreshIndicatorStatus.drag);
    return NotificationListener<ScrollNotification>(
      onNotification: _onScroll,
      child: Stack(
        children: [
          RefreshIndicator.noSpinner(
            onRefresh: () async {
              if (!reduceMotion(context)) _spin.repeat();
              HapticFeedback.lightImpact();
              try {
                await widget.onRefresh();
              } finally {
                _spin.stop();
              }
            },
            onStatusChange: (s) => setState(() {
              _status = s;
              if (s == null || s == RefreshIndicatorStatus.done) _pull = 0;
              if (s == RefreshIndicatorStatus.armed) HapticFeedback.selectionClick();
            }),
            child: widget.child,
          ),
          if (show)
            Positioned(
              top: 12,
              left: 0,
              right: 0,
              child: IgnorePointer(
                child: Center(
                  child: AnimatedBuilder(
                    animation: _spin,
                    builder: (context, _) {
                      final busy = _status == RefreshIndicatorStatus.refresh || _status == RefreshIndicatorStatus.snap;
                      final p = busy ? 1.0 : _pull;
                      return Opacity(
                        opacity: p.clamp(0.0, 1.0),
                        child: Transform.translate(
                          offset: Offset(0, -20 * (1 - p)),
                          child: Container(
                            width: 40,
                            height: 40,
                            padding: const EdgeInsets.all(7),
                            decoration: const BoxDecoration(
                              color: Colors.white,
                              shape: BoxShape.circle,
                              boxShadow: [BoxShadow(color: Color(0x33000000), blurRadius: 6, offset: Offset(0, 2))],
                            ),
                            child: Transform.rotate(
                              angle: (busy ? _spin.value : p) * 2 * math.pi,
                              child: const CustomPaint(painter: CricketBallPainter()),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// A red leather ball with its seam, for the refresh spinner.
class CricketBallPainter extends CustomPainter {
  const CricketBallPainter();
  @override
  void paint(Canvas canvas, Size size) {
    final r = size.shortestSide / 2;
    final c = size.center(Offset.zero);
    canvas.drawCircle(c, r, Paint()..color = const Color(0xFFB3261E));
    canvas.drawCircle(c.translate(-r * .3, -r * .3), r * .35, Paint()..color = Colors.white.withValues(alpha: .18));
    final seam = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = r * .1;
    final rect = Rect.fromCircle(center: c, radius: r * .82);
    canvas.drawArc(rect.shift(Offset(-r * .55, 0)), -.9, 1.8, false, seam);
    canvas.drawArc(rect.shift(Offset(r * .55, 0)), math.pi - .9, 1.8, false, seam);
  }

  @override
  bool shouldRepaint(CricketBallPainter old) => false;
}

// ------------------------------------------------------------------ skeleton

/// A grey placeholder that shimmers while the real thing loads, in place
/// of a blank space or a spinner.
class Skeleton extends StatefulWidget {
  final double? width;
  final double height;
  final double radius;
  const Skeleton({super.key, this.width, this.height = 14, this.radius = 8});

  /// A whole card's worth of placeholder lines.
  static Widget card({double height = 120}) => Container(
    constraints: BoxConstraints(minHeight: height),
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(R.card),
      border: Border.all(color: C.line),
    ),
    child: const Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Skeleton(width: 120, height: 12),
        SizedBox(height: 14),
        Row(
          children: [
            Skeleton(width: 26, height: 26, radius: 13),
            SizedBox(width: 10),
            Expanded(child: Skeleton()),
          ],
        ),
        SizedBox(height: 10),
        Row(
          children: [
            Skeleton(width: 26, height: 26, radius: 13),
            SizedBox(width: 10),
            Expanded(child: Skeleton()),
          ],
        ),
      ],
    ),
  );

  @override
  State<Skeleton> createState() => _SkeletonState();
}

class _SkeletonState extends State<Skeleton> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1200));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (reduceMotion(context) || loopsPaused) {
      _c.stop();
    } else if (!_c.isAnimating) {
      _c.repeat();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _c,
    builder: (context, _) {
      final t = _c.value * 3 - 1;
      return Container(
        width: widget.width,
        height: widget.height,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(widget.radius),
          gradient: LinearGradient(
            begin: Alignment(t - 1, 0),
            end: Alignment(t + 1, 0),
            colors: const [Color(0xFFE9EEEB), Color(0xFFF5F8F6), Color(0xFFE9EEEB)],
          ),
        ),
      );
    },
  );
}

// ------------------------------------------------------------------ shrinking fab

/// Wrap a screen's body in this, and an [AutoFab] in the same Scaffold
/// shrinks to a round + while the list scrolls down and grows back when it
/// scrolls up, like Gmail's Compose.
class FabScroll extends StatefulWidget {
  final Widget child;
  const FabScroll({super.key, required this.child});

  static ValueNotifier<bool>? _of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_FabScope>()?.notifier;

  @override
  State<FabScroll> createState() => _FabScrollState();
}

class _FabScrollState extends State<FabScroll> {
  final _extended = ValueNotifier(true);

  @override
  void dispose() {
    _extended.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _FabScope(
    notifier: _extended,
    child: NotificationListener<UserScrollNotification>(
      onNotification: (n) {
        if (n.metrics.axis != Axis.vertical) return false;
        if (n.direction == ScrollDirection.reverse) {
          _extended.value = false;
        } else if (n.direction == ScrollDirection.forward ||
            (n.direction == ScrollDirection.idle && n.metrics.pixels <= 0)) {
          _extended.value = true;
        }
        return false;
      },
      child: widget.child,
    ),
  );
}

class _FabScope extends InheritedNotifier<ValueNotifier<bool>> {
  const _FabScope({required super.notifier, required super.child});
}

/// An extended + button that follows the nearest [FabScroll]. Put the
/// [FabScroll] around the Scaffold so this button can find it.
class AutoFab extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final Object? heroTag;
  const AutoFab({super.key, required this.icon, required this.label, required this.onPressed, this.heroTag});

  @override
  Widget build(BuildContext context) {
    final extended = FabScroll._of(context)?.value ?? true;
    return FloatingActionButton.extended(
      heroTag: heroTag,
      backgroundColor: C.g700,
      foregroundColor: Colors.white,
      onPressed: onPressed,
      isExtended: extended,
      extendedIconLabelSpacing: extended ? 8 : 0,
      extendedPadding: extended ? null : const EdgeInsets.all(16),
      icon: Icon(icon),
      label: AnimatedSize(
        duration: reduceMotion(context) ? Duration.zero : const Duration(milliseconds: 200),
        child: extended ? Text(label) : const SizedBox.shrink(),
      ),
      tooltip: label,
    );
  }
}

// ------------------------------------------------------------------ routes

/// Opens a page that grows out of the card that was tapped and fades in,
/// so the card and the page feel like one thing.
class GrowRoute<V> extends PageRouteBuilder<V> {
  GrowRoute({required WidgetBuilder builder})
    : super(
        transitionDuration: const Duration(milliseconds: 320),
        reverseTransitionDuration: const Duration(milliseconds: 240),
        pageBuilder: (context, _, _) => builder(context),
        transitionsBuilder: (context, a, _, child) {
          if (reduceMotion(context)) return child;
          final c = CurvedAnimation(parent: a, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
          return FadeTransition(
            opacity: c,
            child: ScaleTransition(scale: Tween(begin: .92, end: 1.0).animate(c), child: child),
          );
        },
      );
}

// ------------------------------------------------------------------ heart pop

/// Double tap [child] to like it: a heart pops over it with a buzz.
/// [onLike] gets the new state; a second double tap takes the like back.
class DoubleTapLike extends StatefulWidget {
  final Widget child;
  final bool liked;
  final ValueChanged<bool> onLike;
  const DoubleTapLike({super.key, required this.child, required this.liked, required this.onLike});

  @override
  State<DoubleTapLike> createState() => _DoubleTapLikeState();
}

class _DoubleTapLikeState extends State<DoubleTapLike> with SingleTickerProviderStateMixin {
  late final AnimationController _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 700));
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _tap() {
    final now = !widget.liked;
    HapticFeedback.lightImpact();
    widget.onLike(now);
    if (now && !reduceMotion(context)) _c.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    onDoubleTap: _tap,
    child: Stack(
      alignment: Alignment.center,
      children: [
        widget.child,
        Positioned.fill(
          child: IgnorePointer(
            child: AnimatedBuilder(
              animation: _c,
              builder: (context, _) {
                if (!_c.isAnimating) return const SizedBox.shrink();
                final v = _c.value;
                final s = Curves.elasticOut.transform((v / .6).clamp(0.0, 1.0));
                final o = v < .7 ? 1.0 : 1 - (v - .7) / .3;
                return Center(
                  child: Opacity(
                    opacity: o,
                    child: Transform.scale(
                      scale: .3 + .9 * s,
                      child: const Icon(
                        Icons.favorite,
                        color: Color(0xFFE53950),
                        size: 56,
                        shadows: [Shadow(color: Color(0x55000000), blurRadius: 12)],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ],
    ),
  );
}
