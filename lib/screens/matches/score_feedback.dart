import 'dart:async';

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../theme/tokens.dart';
import '../../widgets/motion.dart';

/// What kind of change a cue reports; sets its colour and icon.
enum CueKind { runs, dot, four, six, wicket, extra, over, info, milestone, undo }

class ScoreCue {
  final String text;
  final CueKind kind;
  const ScoreCue(this.text, this.kind);

  (Color, Color, IconData?) get style => switch (kind) {
        CueKind.four => (C.four, Colors.white, Icons.sports_cricket),
        CueKind.six => (C.six, Colors.white, Icons.sports_cricket),
        CueKind.wicket => (C.danger, Colors.white, Icons.close),
        CueKind.extra => (const Color(0xFF8A5200), Colors.white, Icons.add_circle_outline),
        CueKind.over => (C.g700, Colors.white, Icons.flag_outlined),
        CueKind.milestone => (C.gold, C.ink, Icons.star),
        CueKind.undo => (const Color(0xFF53625C), Colors.white, Icons.undo),
        CueKind.info => (C.g900, Colors.white, Icons.swap_horiz),
        CueKind.dot => (C.ink, Colors.white, null),
        CueKind.runs => (C.ink, Colors.white, null),
      };
}

/// Shows each scoring change as a short pill under the app bar, one after
/// another, so the scorer always sees what the last tap did: runs, a
/// boundary, a wicket, an extra, the end of an over, a new batter...
/// Lives in the root overlay, so it works with every scorer layout.
class ScoreCues {
  final _now = ValueNotifier<(int, ScoreCue)?>(null);
  final _queue = <ScoreCue>[];
  OverlayEntry? _entry;
  Timer? _timer;
  int _id = 0;

  void attach(BuildContext context) {
    if (_entry != null) return;
    _entry = OverlayEntry(builder: (context) {
      // Over the app bar's title, which nobody reads mid-over, so the cue
      // never covers the score or the players.
      final mq = MediaQuery.of(context);
      final bar = mq.orientation == Orientation.landscape ? 48.0 : kToolbarHeight;
      return Positioned(
        top: mq.padding.top + (bar - 38) / 2,
        left: 56,
        right: 148,
        height: 38,
        child: IgnorePointer(
          child: SizedBox.expand(
            child: ValueListenableBuilder<(int, ScoreCue)?>(
              valueListenable: _now,
              builder: (context, v, _) => AnimatedSwitcher(
                duration: const Duration(milliseconds: 180),
                transitionBuilder: (child, a) => FadeTransition(
                  opacity: a,
                  child: SlideTransition(
                    position: Tween(begin: const Offset(0, -.4), end: Offset.zero).animate(a),
                    child: child,
                  ),
                ),
                // The bar's own colour behind the pill hides the title while
                // the cue shows.
                child: v == null
                    ? const SizedBox.shrink()
                    : Container(
                        key: ValueKey(v.$1),
                        color: Theme.of(context).appBarTheme.backgroundColor ?? C.g700,
                        alignment: Alignment.center,
                        child: _Pill(cue: v.$2),
                      ),
              ),
            ),
          ),
        ),
      );
    });
    Overlay.of(context).insert(_entry!);
  }

  /// Shows [cues] in order. Older ones still waiting are dropped so the
  /// pill never lags behind fast scoring.
  void show(List<ScoreCue> cues) {
    if (cues.isEmpty) return;
    _queue
      ..clear()
      ..addAll(cues);
    _timer?.cancel();
    _next();
  }

  void _next() {
    if (_queue.isEmpty) {
      _now.value = null;
      return;
    }
    final c = _queue.removeAt(0);
    _now.value = (++_id, c);
    // A boundary gets a firm tap, a wicket a heavy one, so the scorer
    // feels the big moments without looking.
    switch (c.kind) {
      case CueKind.four || CueKind.six:
        HapticFeedback.mediumImpact();
      case CueKind.wicket:
        HapticFeedback.heavyImpact();
      default:
        break;
    }
    _timer = Timer(Duration(milliseconds: c.kind == CueKind.runs || c.kind == CueKind.dot ? 900 : 1500), _next);
  }

  void dispose() {
    _timer?.cancel();
    _entry?.remove();
    _entry = null;
    _now.dispose();
  }
}

/// The cue pill. A four or six pops in with a burst of rays around it; a
/// wicket shakes. Everything else just slides in.
class _Pill extends StatefulWidget {
  final ScoreCue cue;
  const _Pill({required this.cue});

  @override
  State<_Pill> createState() => _PillState();
}

class _PillState extends State<_Pill> with SingleTickerProviderStateMixin {
  late final AnimationController _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 650));
  }

  bool get _moment => const [CueKind.four, CueKind.six, CueKind.wicket].contains(widget.cue.kind);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_moment && !reduceMotion(context) && _c.value == 0) _c.forward();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_moment) return _pill();
    final (bg, _, _) = widget.cue.style;
    return AnimatedBuilder(
      animation: _c,
      builder: (context, child) {
        final v = _c.value;
        if (widget.cue.kind == CueKind.wicket) {
          // Three quick shakes that die away.
          final dx = math.sin(v * math.pi * 6) * 7 * (1 - v);
          return Transform.translate(offset: Offset(dx, 0), child: child);
        }
        final pop = .8 + .2 * Curves.elasticOut.transform(v);
        return CustomPaint(
          painter: _BurstPainter(v, widget.cue.kind == CueKind.six ? C.gold : bg),
          child: Transform.scale(scale: v < 1 ? pop : 1, child: child),
        );
      },
      child: _pill(),
    );
  }

  Widget _pill() {
    final cue = widget.cue;
    final (bg, fg, icon) = cue.style;
    return Semantics(
      liveRegion: true,
      child: Material(
        color: bg,
        elevation: 4,
        shadowColor: Colors.black38,
        borderRadius: BorderRadius.circular(22),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (icon != null) ...[Icon(icon, size: 16, color: fg), const SizedBox(width: 6)],
            Flexible(
              child: Text(cue.text,
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: T.inter(14, 700, fg).copyWith(letterSpacing: .2)),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Short rays that fly out from the pill and fade, for a four or a six.
class _BurstPainter extends CustomPainter {
  final double t;
  final Color color;
  _BurstPainter(this.t, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    if (t <= 0 || t >= 1) return;
    final c = size.center(Offset.zero);
    final e = Curves.easeOut.transform(t);
    final paint = Paint()
      ..color = color.withValues(alpha: 1 - t)
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round;
    const n = 10;
    final rx = size.width / 2 + 4, ry = size.height / 2 + 4;
    for (var i = 0; i < n; i++) {
      final a = i * 2 * math.pi / n;
      final dir = Offset(math.cos(a), math.sin(a));
      final from = c + Offset(dir.dx * (rx + 14 * e), dir.dy * (ry + 10 * e));
      final to = c + Offset(dir.dx * (rx + 26 * e), dir.dy * (ry + 20 * e));
      canvas.drawLine(from, to, paint);
    }
  }

  @override
  bool shouldRepaint(_BurstPainter old) => old.t != t;
}
