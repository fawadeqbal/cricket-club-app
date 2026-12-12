import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../data/app_state.dart';
import '../l10n/strings.dart';
import '../theme/tokens.dart';
import 'motion.dart' show reduceMotion;

/// Pull to refresh with a real cricket ball: red leather, a raised seam and
/// six rows of stitching. It rolls in as the list is pulled down, spins on
/// its seam while the refresh runs, then hops and shrinks away. Wraps a
/// scrolling list exactly like [RefreshIndicator].
class BallRefresh extends StatefulWidget {
  final Future<void> Function() onRefresh;
  final Widget child;
  const BallRefresh({super.key, required this.onRefresh, required this.child});

  @override
  State<BallRefresh> createState() => _BallRefreshState();
}

/// How far the list moves down to make room for the ball, in dp.
const double _kRoom = 84;

/// Pulled distance, in dp, that brings the ball fully in.
const double _kFullPull = 120;

class _BallRefreshState extends State<BallRefresh> with TickerProviderStateMixin {
  /// 0 = hidden, 1 = fully in. Follows the finger, then eases.
  late final AnimationController _pos = AnimationController(vsync: this, value: 0);
  late final AnimationController _spin = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100));
  late final AnimationController _exit = AnimationController(vsync: this, duration: const Duration(milliseconds: 520));
  RefreshIndicatorStatus? _status;
  double _dragged = 0;

  @override
  void dispose() {
    _pos.dispose();
    _spin.dispose();
    _exit.dispose();
    super.dispose();
  }

  bool get _dragging => _status == RefreshIndicatorStatus.drag || _status == RefreshIndicatorStatus.armed;

  bool _onScroll(ScrollNotification n) {
    if (n.depth != 0 || !_dragging) return false;
    if (n is OverscrollNotification && n.overscroll < 0) {
      _dragged -= n.overscroll;
    } else if (n is ScrollUpdateNotification && n.metrics.pixels < 0) {
      _dragged = -n.metrics.pixels;
    } else if (n is ScrollUpdateNotification && n.metrics.pixels > 0 && _status == RefreshIndicatorStatus.drag) {
      _dragged = 0;
    } else {
      return false;
    }
    // Resistance: the ball comes in quickly, then slows near the end.
    final t = (_dragged / _kFullPull).clamp(0.0, 1.0);
    _pos.value = _status == RefreshIndicatorStatus.armed ? 1 : Curves.easeOut.transform(t) * .96;
    return false;
  }

  void _onStatus(RefreshIndicatorStatus? s) {
    final was = _status;
    setState(() => _status = s);
    switch (s) {
      case RefreshIndicatorStatus.drag:
        if (was == null || was == RefreshIndicatorStatus.canceled) _dragged = 0;
        _exit.value = 0;
      case RefreshIndicatorStatus.armed:
        HapticFeedback.selectionClick();
        _pos.animateTo(1, duration: const Duration(milliseconds: 120), curve: Curves.easeOut);
      case RefreshIndicatorStatus.snap:
      case RefreshIndicatorStatus.refresh:
        _pos.animateTo(1, duration: const Duration(milliseconds: 180), curve: Curves.easeOut);
      case RefreshIndicatorStatus.done:
        _exit.forward(from: 0).whenComplete(() {
          if (!mounted) return;
          _pos.value = 0;
          _exit.value = 0;
          _dragged = 0;
        });
      case RefreshIndicatorStatus.canceled:
      case null:
        if (_exit.isAnimating) return;
        _dragged = 0;
        _pos.animateTo(0, duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
    }
  }

  Future<void> _refresh() async {
    final still = reduceMotion(context);
    if (!still) _spin.repeat();
    HapticFeedback.lightImpact();
    try {
      await widget.onRefresh();
    } finally {
      if (mounted) {
        // Finish the turn smoothly instead of stopping mid-spin.
        if (!still) {
          final left = 1 - _spin.value;
          _spin.animateTo(1, duration: Duration(milliseconds: (220 * left).round() + 60), curve: Curves.easeOut);
        }
      }
    }
  }

  String _label(BuildContext context) {
    final busy = _status == RefreshIndicatorStatus.snap || _status == RefreshIndicatorStatus.refresh;
    final key = busy
        ? 'refresh_busy'
        : _status == RefreshIndicatorStatus.armed
            ? 'refresh_release'
            : 'refresh_pull';
    String lang;
    try {
      lang = Provider.of<AppState>(context, listen: false).lang;
    } on ProviderNotFoundException {
      lang = 'en';
    }
    return translate(lang, key);
  }

  @override
  Widget build(BuildContext context) {
    final still = reduceMotion(context);
    final anim = Listenable.merge([_pos, _spin, _exit]);
    return NotificationListener<ScrollNotification>(
      onNotification: _onScroll,
      child: Stack(
        children: [
          AnimatedBuilder(
            animation: anim,
            child: RefreshIndicator.noSpinner(onRefresh: _refresh, onStatusChange: _onStatus, child: widget.child),
            builder: (context, child) {
              final away = Curves.easeInOut.transform(((_exit.value - .3) / .7).clamp(0.0, 1.0));
              return Transform.translate(offset: Offset(0, _pos.value * _kRoom * (1 - away)), child: child);
            },
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: _kRoom,
            child: IgnorePointer(
              child: AnimatedBuilder(
                animation: anim,
                builder: (context, _) {
                  final p = _pos.value;
                  if (p <= .02 && !_exit.isAnimating) return const SizedBox.shrink();
                  final e = _exit.value;
                  final leaving = e > 0 || _status == RefreshIndicatorStatus.done || _status == null;
                  final hop = e < .3 ? math.sin(e / .3 * math.pi) * 7 : 0.0;
                  final gone = Curves.easeIn.transform(((e - .3) / .7).clamp(0.0, 1.0));
                  final busy = _spin.isAnimating || _status == RefreshIndicatorStatus.refresh;
                  final bob = busy && !still ? (math.sin(_spin.value * 4 * math.pi).abs()) * 2.5 : 0.0;
                  // Ball drops in from above the list.
                  final y = -44 + p * 52;
                  return ClipRect(
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Positioned(
                          top: y - hop - bob,
                          left: 0,
                          right: 0,
                          child: Center(
                            child: Opacity(
                              opacity: ((p * 1.6).clamp(0.0, 1.0) * (1 - gone)).clamp(0.0, 1.0),
                              child: Transform.scale(
                                scale: (.82 + .18 * p) * (1 - gone * .85),
                                child: CustomPaint(
                                  size: const Size(44, 44),
                                  painter: CricketBallPainter(
                                    roll: still ? 0 : p * math.pi * 1.25,
                                    spin: still ? 0 : _spin.value * 2 * math.pi,
                                    shadowDrop: 4 + hop + bob,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          top: y + 48,
                          left: 0,
                          right: 0,
                          child: Opacity(
                            opacity: leaving ? 0 : ((p - .5) * 2).clamp(0.0, 1.0),
                            child: Text(
                              _label(context),
                              textAlign: TextAlign.center,
                              style: const TextStyle(fontSize: 11.5, color: C.muted, fontWeight: FontWeight.w500),
                            ),
                          ),
                        ),
                      ],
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
}

// ------------------------------------------------------------------ painter

/// A 3D red leather cricket ball: shaded body, fine leather grain, a raised
/// seam with three rows of stitches each side and a faint quarter seam.
/// [roll] turns it forward (as it rolls in), [spin] turns it about a tilted
/// axis through the seam (while refreshing), so the seam wobbles like a
/// spinner's delivery. [shadowDrop] moves the soft ground shadow down.
class CricketBallPainter extends CustomPainter {
  final double roll;
  final double spin;
  final double shadowDrop;
  const CricketBallPainter({this.roll = 0, this.spin = 0, this.shadowDrop = 4});

  // Seam lies on the great circle x = 0 of the ball. Stitch rows sit on the
  // small circles just either side of it.
  static List<_V> _ring(double off, int n) {
    final c = math.cos(off), s = math.sin(off);
    return [for (var i = 0; i <= n; i++) _V(s, c * math.cos(i / n * 2 * math.pi), c * math.sin(i / n * 2 * math.pi))];
  }

  static final List<_V> _seam = _ring(0, 120);
  static const _rows = [-.15, -.105, -.062, .062, .105, .15];
  static const _stitches = 58;
  static final List<List<_V>> _stitchRows = [
    for (final off in _rows)
      [
        for (var i = 0; i < _stitches; i++) ...[
          _V.onRing(off, i / _stitches * 2 * math.pi),
          _V.onRing(off, (i + .5) / _stitches * 2 * math.pi),
        ],
      ],
  ];
  // Quarter seam: two short arcs across the seam, opposite sides of the ball.
  static final List<_V> _quarter = [
    for (var i = 0; i <= 40; i++) _V(math.sin(-1.1 + i / 40 * 2.2), 0, math.cos(-1.1 + i / 40 * 2.2)),
  ];
  static final List<_V> _quarter2 = [for (final v in _quarter) _V(v.x, 0, -v.z)];
  static final List<(_V, double, bool)> _grain = () {
    var s = 11;
    double rnd() {
      s = (s * 16807) % 2147483647;
      return s / 2147483647;
    }

    return [
      for (var i = 0; i < 170; i++)
        () {
          final z = rnd() * 2 - 1, t = rnd() * 2 * math.pi, r = math.sqrt(1 - z * z);
          return (_V(r * math.cos(t), r * math.sin(t), z), .5 + rnd(), rnd() > .5);
        }(),
    ];
  }();

  static final _M _pose = _M.rotX(.25) * _M.rotY(-.95) * _M.rotZ(.35);
  static final _V _spinAxis = const _V(.8, .18, .56).unit;

  @override
  void paint(Canvas canvas, Size size) {
    final r = size.shortestSide / 2 - 3;
    final c = Offset(size.width / 2, size.height / 2);
    final m = _M.rotX(-roll) * _M.axis(_spinAxis, spin) * _pose;

    // Soft ground shadow.
    final sc = c.translate(0, r * .92 + shadowDrop);
    final fade = (1 - shadowDrop / 30).clamp(.4, 1.0);
    canvas.drawOval(
      Rect.fromCenter(center: sc, width: r * 1.7, height: r * .42),
      Paint()
        ..color = Color.fromRGBO(0, 0, 0, .22 * fade)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3.5),
    );

    final ball = Rect.fromCircle(center: c, radius: r);
    // Body, lit from the top left.
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(-.38, -.45),
          radius: 1.05,
          colors: [Color(0xFFDA4A36), Color(0xFFB2221A), Color(0xFF861612), Color(0xFF530C09)],
          stops: [0, .38, .78, 1],
        ).createShader(ball),
    );

    canvas.save();
    canvas.clipPath(Path()..addOval(ball));

    Offset at(_V p) => Offset(c.dx + p.x * r, c.dy - p.y * r);

    // Leather grain.
    final dot = Paint();
    for (final (v, k, light) in _grain) {
      final p = m.apply(v);
      if (p.z < .1) continue;
      dot.color = light ? Color.fromRGBO(255, 190, 170, .07 * p.z) : Color.fromRGBO(50, 0, 0, .13 * p.z);
      canvas.drawCircle(at(p), r * .03 * k, dot);
    }

    void curve(List<_V> pts, Paint paint) {
      final path = Path();
      var pen = false;
      for (final v in pts) {
        final p = m.apply(v);
        if (p.z < 0) {
          pen = false;
          continue;
        }
        final o = at(p);
        pen ? path.lineTo(o.dx, o.dy) : path.moveTo(o.dx, o.dy);
        pen = true;
      }
      canvas.drawPath(path, paint);
    }

    Paint line(Color color, double w) => Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = w
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    // Quarter seam: a faint pressed line.
    curve(_quarter, line(const Color(0x66420000), r * .022));
    curve(_quarter2, line(const Color(0x66420000), r * .022));

    // Raised seam: groove, ridge, then a thin catch light along its top.
    curve(_seam, line(const Color(0x80380000), r * .16));
    curve(_seam, line(const Color(0xFF9A1B14), r * .1));
    canvas.save();
    canvas.translate(0, -r * .012);
    curve(_seam, line(const Color(0x40FFA08C), r * .025));
    canvas.restore();

    // Stitches: short cream threads, shaded by how they face the light.
    final st = Paint()..strokeCap = StrokeCap.round;
    for (final row in _stitchRows) {
      for (var i = 0; i < row.length; i += 2) {
        final a = m.apply(row[i]), b = m.apply(row[i + 1]);
        if (a.z < .1 || b.z < .1) continue;
        final lit = .6 + .4 * math.max(0, -a.x * .45 + a.y * .55 + a.z * .7);
        st
          ..color = Color.fromRGBO((246 * lit).round(), (239 * lit).round(), (224 * lit).round(), math.min(1, .3 + a.z))
          ..strokeWidth = r * .038 * (.55 + .45 * a.z);
        canvas.drawLine(at(a), at(b), st);
      }
    }

    // Gloss and rim shade, fixed to the light, not the ball.
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(-.42, -.5),
          radius: .58,
          colors: [Color(0x80FFFFFF), Color(0x1FFFFFFF), Color(0x00FFFFFF)],
          stops: [0, .4, 1],
        ).createShader(ball),
    );
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..shader = const RadialGradient(
          colors: [Color(0x00000000), Color(0x00000000), Color(0x52000000)],
          stops: [0, .72, 1],
        ).createShader(ball),
    );
    // A little bounced light low on the right keeps the edge round.
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(.55, .7),
          radius: .45,
          colors: [Color(0x26FF7A66), Color(0x00FF7A66)],
        ).createShader(ball),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(CricketBallPainter old) => old.roll != roll || old.spin != spin || old.shadowDrop != shadowDrop;
}

class _V {
  final double x, y, z;
  const _V(this.x, this.y, this.z);
  factory _V.onRing(double off, double t) {
    final c = math.cos(off);
    return _V(math.sin(off), c * math.cos(t), c * math.sin(t));
  }
  _V get unit {
    final l = math.sqrt(x * x + y * y + z * z);
    return _V(x / l, y / l, z / l);
  }
}

/// A 3x3 rotation matrix, row major.
class _M {
  final List<double> a;
  const _M(this.a);
  factory _M.rotX(double t) {
    final c = math.cos(t), s = math.sin(t);
    return _M([1, 0, 0, 0, c, -s, 0, s, c]);
  }
  factory _M.rotY(double t) {
    final c = math.cos(t), s = math.sin(t);
    return _M([c, 0, s, 0, 1, 0, -s, 0, c]);
  }
  factory _M.rotZ(double t) {
    final c = math.cos(t), s = math.sin(t);
    return _M([c, -s, 0, s, c, 0, 0, 0, 1]);
  }
  factory _M.axis(_V k, double t) {
    final c = math.cos(t), s = math.sin(t), v = 1 - c;
    return _M([
      c + k.x * k.x * v, k.x * k.y * v - k.z * s, k.x * k.z * v + k.y * s,
      k.y * k.x * v + k.z * s, c + k.y * k.y * v, k.y * k.z * v - k.x * s,
      k.z * k.x * v - k.y * s, k.z * k.y * v + k.x * s, c + k.z * k.z * v,
    ]);
  }

  _M operator *(_M o) {
    final b = o.a, r = List<double>.filled(9, 0);
    for (var i = 0; i < 3; i++) {
      for (var j = 0; j < 3; j++) {
        r[i * 3 + j] = a[i * 3] * b[j] + a[i * 3 + 1] * b[3 + j] + a[i * 3 + 2] * b[6 + j];
      }
    }
    return _M(r);
  }

  _V apply(_V v) => _V(
    a[0] * v.x + a[1] * v.y + a[2] * v.z,
    a[3] * v.x + a[4] * v.y + a[5] * v.z,
    a[6] * v.x + a[7] * v.y + a[8] * v.z,
  );
}
