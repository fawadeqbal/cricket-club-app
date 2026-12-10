import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/tokens.dart';

/// Small charts for the stats screens, drawn with [CustomPainter] so the app
/// needs no chart package. Colours follow one fixed order (checked for
/// colour-blind contrast): green, blue, orange, purple, gold.
class ChartColors {
  static const green = Color(0xFF0E9A6E);
  static const blue = Color(0xFF1F5FD1);
  static const orange = Color(0xFFC2570C);
  static const purple = Color(0xFF8E5BD9);
  static const gold = Color(0xFFC99A0E);
  static const grey = Color(0xFF8A9691);
  static const series = [green, blue, orange, purple, gold];
  static const grid = Color(0xFFE6ECE9);
  static const axis = Color(0xFFC7D1CC);
  static const wicket = Color(0xFFC62828);
}

TextPainter _tp(String t, double size, Color c, {int w = 400}) => TextPainter(
      text: TextSpan(
        text: t,
        style: TextStyle(
          fontFamily: 'Inter',
          fontSize: size,
          color: c,
          fontWeight: FontWeight.values[(w ~/ 100) - 1],
          fontVariations: [FontVariation.weight(w.toDouble())],
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();

void _text(Canvas c, String t, Offset at, {double size = 10, Color color = C.muted, int w = 400, String align = 'c'}) {
  final p = _tp(t, size, color, w: w);
  final dx = switch (align) { 'l' => 0.0, 'r' => -p.width, _ => -p.width / 2 };
  p.paint(c, at + Offset(dx, -p.height / 2));
}

/// Rounded top, flat bottom: a bar sitting on the baseline.
Path _bar(Rect r, [double radius = 4]) {
  final rad = math.min(radius, math.min(r.width / 2, r.height));
  return Path()
    ..moveTo(r.left, r.bottom)
    ..lineTo(r.left, r.top + rad)
    ..quadraticBezierTo(r.left, r.top, r.left + rad, r.top)
    ..lineTo(r.right - rad, r.top)
    ..quadraticBezierTo(r.right, r.top, r.right, r.top + rad)
    ..lineTo(r.right, r.bottom)
    ..close();
}

double _niceMax(double v, {double min = 4}) {
  v = math.max(v, min);
  // Every choice splits into 4 whole-number grid steps.
  if (v <= 4) return 4;
  if (v <= 8) return 8;
  final mag = math.pow(10, (math.log(v) / math.ln10).floor()).toDouble();
  for (final m in [1.2, 1.6, 2, 4, 6, 8, 10]) {
    if (m * mag >= v) return m * mag;
  }
  return 10 * mag;
}

void _grid(Canvas c, Rect plot, double max, {int steps = 4, String Function(double)? fmt}) {
  final g = Paint()
    ..color = ChartColors.grid
    ..strokeWidth = 1;
  for (var i = 0; i <= steps; i++) {
    final v = max * i / steps;
    final y = plot.bottom - plot.height * i / steps;
    g.color = i == 0 ? ChartColors.axis : ChartColors.grid;
    c.drawLine(Offset(plot.left, y), Offset(plot.right, y), g);
    _text(c, fmt?.call(v) ?? (v == v.roundToDouble() ? v.round().toString() : v.toStringAsFixed(1)),
        Offset(plot.left - 6, y), align: 'r');
  }
}

void _dashed(Canvas c, Offset a, Offset b, Paint p, {double dash = 4, double gap = 3}) {
  final d = b - a;
  final len = d.distance;
  if (len == 0) return;
  final u = d / len;
  var t = 0.0;
  while (t < len) {
    final e = math.min(t + dash, len);
    c.drawLine(a + u * t, a + u * e, p);
    t += dash + gap;
  }
}

// ---------------------------------------------------------------- bars

/// Columns with labels under them. [highlight] picks a second colour for some
/// bars (fifties, 3-wicket hauls); [marks] puts a red dot over bars (wickets);
/// [reference] draws a dashed line with its label (an average).
class BarChart extends StatelessWidget {
  final List<double> values;
  final List<String> labels;
  final Color color;
  final Color? highlightColor;
  final bool Function(int i)? highlight;
  final Set<int> marks;
  final (double, String)? reference;
  final String Function(int i)? valueLabel;
  final double height;
  final double? maxY;
  final int? slots; // draw this many slots (empty ones for overs to come)
  const BarChart({
    super.key,
    required this.values,
    required this.labels,
    this.color = ChartColors.green,
    this.highlightColor,
    this.highlight,
    this.marks = const {},
    this.reference,
    this.valueLabel,
    this.height = 170,
    this.maxY,
    this.slots,
  });

  @override
  Widget build(BuildContext context) => SizedBox(
        height: height,
        width: double.infinity,
        child: CustomPaint(painter: _BarPainter(this)),
      );
}

class _BarPainter extends CustomPainter {
  final BarChart w;
  _BarPainter(this.w);
  @override
  void paint(Canvas c, Size s) {
    final n = math.max(w.slots ?? 0, w.values.length);
    if (n == 0) return;
    final top = w.valueLabel != null ? 16.0 : 8.0;
    final plot = Rect.fromLTRB(28, top, s.width - 2, s.height - 18);
    final max = w.maxY ?? _niceMax(w.values.fold<double>(0, math.max) * 1.1);
    _grid(c, plot, max);
    final slot = plot.width / n;
    final bw = math.min(26.0, slot * 0.68);
    for (var i = 0; i < n; i++) {
      final cx = plot.left + slot * (i + 0.5);
      if (i < w.values.length) {
        final v = w.values[i];
        final h = plot.height * (v / max).clamp(0.0, 1.0);
        final r = Rect.fromLTWH(cx - bw / 2, plot.bottom - h, bw, h);
        final hi = w.highlight?.call(i) ?? false;
        if (h > 0) c.drawPath(_bar(r), Paint()..color = hi ? (w.highlightColor ?? ChartColors.gold) : w.color);
        if (w.marks.contains(i)) {
          c.drawCircle(Offset(cx, r.top - 7), 4, Paint()..color = ChartColors.wicket);
        }
        final vl = w.valueLabel?.call(i) ?? '';
        if (vl.isNotEmpty) _text(c, vl, Offset(cx, r.top - (w.marks.contains(i) ? 17 : 7)), color: C.ink, w: 600);
      } else {
        c.drawRect(Rect.fromLTWH(cx - bw / 2, plot.bottom - 2, bw, 2), Paint()..color = ChartColors.grid);
      }
      final every = n > 14 ? 2 : 1;
      if (i < w.labels.length && (i % every == 0 || i == n - 1)) {
        _text(c, w.labels[i], Offset(cx, s.height - 8), size: 9.5);
      }
    }
    final ref = w.reference;
    if (ref != null) {
      final y = plot.bottom - plot.height * (ref.$1 / max).clamp(0.0, 1.0);
      _dashed(c, Offset(plot.left, y), Offset(plot.right, y), Paint()
        ..color = C.ink
        ..strokeWidth = 1.2);
      _text(c, ref.$2, Offset(plot.left + 4, top - 2), color: C.ink, w: 600, align: 'l');
    }
  }

  @override
  bool shouldRepaint(_BarPainter o) => true;
}

// ---------------------------------------------------------------- lines

class LineSeries {
  final List<double> values;
  final Color color;
  final String? endLabel;
  final bool area;
  final Set<int> marks; // red dots (wickets) at these points
  final double width;
  const LineSeries(this.values, this.color, {this.endLabel, this.area = false, this.marks = const {}, this.width = 2});
}

/// Lines over the same x positions. [startAtZero] adds a point at 0 first
/// (cumulative runs by over). [projections] are dashed lines from the end of
/// the first series to the last slot.
class LineChart extends StatelessWidget {
  final List<LineSeries> series;
  final List<String> labels;
  final (double, String)? reference;
  final Color referenceColor;
  final double height;
  final double? maxY, minY;
  final int? slots;
  final bool dots;
  final List<(double, Color, String)> projections;
  const LineChart({
    super.key,
    required this.series,
    this.labels = const [],
    this.reference,
    this.referenceColor = C.ink,
    this.height = 170,
    this.maxY,
    this.minY,
    this.slots,
    this.dots = true,
    this.projections = const [],
  });

  @override
  Widget build(BuildContext context) => SizedBox(
        height: height,
        width: double.infinity,
        child: CustomPaint(painter: _LinePainter(this)),
      );
}

class _LinePainter extends CustomPainter {
  final LineChart w;
  _LinePainter(this.w);
  @override
  void paint(Canvas c, Size s) {
    final n = math.max(w.slots ?? 0, w.series.fold<int>(0, (a, l) => math.max(a, l.values.length)));
    if (n < 2) return;
    final hasProj = w.projections.isNotEmpty;
    final plot = Rect.fromLTRB(30, 14, s.width - (hasProj ? 54 : 8), s.height - 18);
    var hi = w.series.expand((l) => l.values).fold<double>(0, math.max);
    for (final p in w.projections) {
      hi = math.max(hi, p.$1);
    }
    if (w.reference != null) hi = math.max(hi, w.reference!.$1);
    final max = w.maxY ?? _niceMax(hi * 1.08);
    final min = w.minY ?? 0;
    _grid(c, plot, max - min, fmt: (v) => (v + min).round().toString());
    Offset at(int i, double v) =>
        Offset(plot.left + plot.width * i / (n - 1), plot.bottom - plot.height * ((v - min) / (max - min)).clamp(0.0, 1.0));
    final ref = w.reference;
    if (ref != null) {
      final y = at(0, ref.$1).dy;
      _dashed(c, Offset(plot.left, y), Offset(plot.right, y), Paint()
        ..color = w.referenceColor
        ..strokeWidth = 1.2);
      _text(c, ref.$2, Offset(plot.left + 4, y - 8), color: w.referenceColor, w: 700, align: 'l');
    }
    final labels = <(String, Offset)>[];
    for (final l in w.series) {
      if (l.values.isEmpty) continue;
      final pts = [for (var i = 0; i < l.values.length; i++) at(i, l.values[i])];
      final path = Path()..moveTo(pts.first.dx, pts.first.dy);
      for (final p in pts.skip(1)) {
        path.lineTo(p.dx, p.dy);
      }
      if (l.area) {
        final a = Path.from(path)
          ..lineTo(pts.last.dx, plot.bottom)
          ..lineTo(pts.first.dx, plot.bottom)
          ..close();
        c.drawPath(a, Paint()..color = l.color.withValues(alpha: 0.08));
      }
      c.drawPath(
          path,
          Paint()
            ..color = l.color
            ..style = PaintingStyle.stroke
            ..strokeWidth = l.width
            ..strokeJoin = StrokeJoin.round);
      if (w.dots) {
        for (final p in pts) {
          c.drawCircle(p, 3.2, Paint()..color = Colors.white);
          c.drawCircle(
              p,
              3.2,
              Paint()
                ..color = l.color
                ..style = PaintingStyle.stroke
                ..strokeWidth = 1.8);
        }
      }
      for (final i in l.marks) {
        if (i < pts.length) {
          c.drawCircle(pts[i], 4.2, Paint()..color = Colors.white);
          c.drawCircle(pts[i], 3.2, Paint()..color = ChartColors.wicket);
        }
      }
      if (l.endLabel != null) labels.add((l.endLabel!, pts.last));
    }
    // End labels, nudged apart so close finishes stay readable.
    labels.sort((a, b) => a.$2.dy.compareTo(b.$2.dy));
    var lastY = double.negativeInfinity;
    for (final (text, p) in labels) {
      // Above the point if there is room, otherwise just under it.
      var y = p.dy - 10;
      if (y < lastY + 13) y = math.max(p.dy + 12, lastY + 13);
      _text(c, text, Offset(p.dx - 4, y), color: C.ink, w: 700, size: 10.5, align: 'r');
      lastY = y;
    }
    // Projections from the end of the first series.
    if (hasProj && w.series.isNotEmpty && w.series.first.values.isNotEmpty) {
      final f = w.series.first.values;
      final from = at(f.length - 1, f.last);
      final ends = <double>[];
      for (final p in w.projections) {
        final to = at(n - 1, p.$1);
        _dashed(c, from, to, Paint()
          ..color = p.$2
          ..strokeWidth = 1.6);
        c.drawCircle(to, 3, Paint()..color = p.$2);
        var y = to.dy;
        for (final e in ends) {
          if ((y - e).abs() < 11) y = e + (y >= e ? 11 : -11);
        }
        ends.add(y);
        _text(c, p.$3, Offset(to.dx + 6, y), color: C.ink, w: 600, size: 10, align: 'l');
      }
    }
    final every = n > 14 ? (n / 7).ceil() : 1;
    for (var i = 0; i < w.labels.length && i < n; i++) {
      if (i % every == 0 || i == n - 1) _text(c, w.labels[i], Offset(at(i, min).dx, s.height - 8), size: 9.5);
    }
  }

  @override
  bool shouldRepaint(_LinePainter o) => true;
}

// ---------------------------------------------------------------- donut

class Slice {
  final String label;
  final int value;
  final Color color;
  const Slice(this.label, this.value, this.color);
}

/// A donut with the total in the middle and a legend table beside it.
class DonutChart extends StatelessWidget {
  final List<Slice> slices;
  final String center, sub;
  const DonutChart({super.key, required this.slices, required this.center, required this.sub});

  @override
  Widget build(BuildContext context) {
    final total = slices.fold<int>(0, (a, s) => a + s.value);
    return LayoutBuilder(builder: (context, c) {
      final d = math.min(150.0, c.maxWidth * 0.42);
      return Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
        SizedBox(
          width: d,
          height: d,
          child: CustomPaint(
            painter: _DonutPainter(slices),
            child: Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                FittedBox(child: Text(center, style: T.grotesk(24, 700, C.ink))),
                Text(sub, style: T.inter(11, 500, C.muted)),
              ]),
            ),
          ),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(children: [
            for (final s in slices)
              Container(
                padding: const EdgeInsets.symmetric(vertical: 6),
                decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: ChartColors.grid))),
                child: Row(children: [
                  Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(color: s.color, borderRadius: BorderRadius.circular(3))),
                  const SizedBox(width: 8),
                  Expanded(child: Text(s.label, style: T.inter(13, 500, C.ink), overflow: TextOverflow.ellipsis)),
                  Text('${s.value} · ${total == 0 ? 0 : (s.value * 100 / total).round()}%',
                      style: T.inter(12, 500, C.muted)),
                ]),
              ),
          ]),
        ),
      ]);
    });
  }
}

class _DonutPainter extends CustomPainter {
  final List<Slice> slices;
  _DonutPainter(this.slices);
  @override
  void paint(Canvas c, Size s) {
    final total = slices.fold<int>(0, (a, x) => a + x.value);
    if (total == 0) return;
    final r = s.shortestSide / 2;
    final stroke = r * 0.34;
    final rect = Rect.fromCircle(center: s.center(Offset.zero), radius: r - stroke / 2);
    var a = -math.pi / 2;
    final gap = slices.where((x) => x.value > 0).length > 1 ? 0.04 : 0.0;
    for (final x in slices) {
      if (x.value == 0) continue;
      final sweep = 2 * math.pi * x.value / total;
      c.drawArc(
          rect,
          a + gap / 2,
          math.max(0.001, sweep - gap),
          false,
          Paint()
            ..color = x.color
            ..style = PaintingStyle.stroke
            ..strokeWidth = stroke);
      a += sweep;
    }
  }

  @override
  bool shouldRepaint(_DonutPainter o) => true;
}

// ---------------------------------------------------------------- stacked bar

/// One bar split into parts, with percentages inside and a legend under it.
class StackBar extends StatelessWidget {
  final List<Slice> parts;
  const StackBar({super.key, required this.parts});

  @override
  Widget build(BuildContext context) {
    final total = parts.fold<int>(0, (a, s) => a + s.value);
    final shown = parts.where((p) => p.value > 0).toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: SizedBox(
          height: 24,
          child: Row(children: [
            for (var i = 0; i < shown.length; i++) ...[
              if (i > 0) const SizedBox(width: 2),
              Expanded(
                flex: math.max(1, shown[i].value),
                child: Container(
                  color: shown[i].color,
                  alignment: Alignment.center,
                  child: total == 0 || shown[i].value * 100 / total < 9
                      ? null
                      : Text('${(shown[i].value * 100 / total).round()}%', style: T.inter(11, 700, Colors.white)),
                ),
              ),
            ],
          ]),
        ),
      ),
      const SizedBox(height: 8),
      Wrap(spacing: 14, runSpacing: 4, children: [
        for (final p in parts)
          Row(mainAxisSize: MainAxisSize.min, children: [
            Container(
                width: 10, height: 10, decoration: BoxDecoration(color: p.color, borderRadius: BorderRadius.circular(3))),
            const SizedBox(width: 5),
            Text(p.label, style: T.inter(12, 500, C.muted)),
            const SizedBox(width: 4),
            Text('${p.value}', style: T.inter(12, 700, C.ink)),
          ]),
      ]),
    ]);
  }
}

// ---------------------------------------------------------------- radar

/// Spider chart of 0-to-1 scores. Each series is (values, colour).
class RadarChart extends StatelessWidget {
  final List<String> axes;
  final List<String> sub;
  final List<(List<double>, Color)> series;
  final double size;
  const RadarChart({super.key, required this.axes, required this.series, this.sub = const [], this.size = 280});

  @override
  Widget build(BuildContext context) => SizedBox(
        height: size,
        width: double.infinity,
        child: CustomPaint(painter: _RadarPainter(this)),
      );
}

class _RadarPainter extends CustomPainter {
  final RadarChart w;
  _RadarPainter(this.w);
  @override
  void paint(Canvas c, Size s) {
    final n = w.axes.length;
    if (n < 3) return;
    final center = Offset(s.width / 2, s.height / 2 + 4);
    final r = s.height / 2 - 40;
    Offset pt(int i, double v) {
      final a = -math.pi / 2 + i * 2 * math.pi / n;
      return center + Offset(math.cos(a), math.sin(a)) * r * v;
    }

    final g = Paint()
      ..color = ChartColors.grid
      ..style = PaintingStyle.stroke;
    for (final k in [0.25, 0.5, 0.75, 1.0]) {
      final p = Path()..addPolygon([for (var i = 0; i < n; i++) pt(i, k)], true);
      if (k == 1) c.drawPath(p, Paint()..color = const Color(0xFFF7FAF8));
      c.drawPath(p, g);
    }
    for (var i = 0; i < n; i++) {
      c.drawLine(center, pt(i, 1), g);
      final l = pt(i, 1.18);
      _text(c, w.axes[i], l, size: 11, color: C.ink, w: 600);
      if (i < w.sub.length) _text(c, w.sub[i], l + const Offset(0, 13), size: 10);
    }
    for (final (vals, color) in w.series) {
      final pts = [for (var i = 0; i < n; i++) pt(i, i < vals.length ? vals[i].clamp(0.0, 1.0) : 0)];
      final p = Path()..addPolygon(pts, true);
      c.drawPath(p, Paint()..color = color.withValues(alpha: 0.16));
      c.drawPath(
          p,
          Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2
            ..strokeJoin = StrokeJoin.round);
      for (final q in pts) {
        c.drawCircle(q, 4, Paint()..color = Colors.white);
        c.drawCircle(q, 3, Paint()..color = color);
      }
    }
  }

  @override
  bool shouldRepaint(_RadarPainter o) => true;
}

// ---------------------------------------------------------------- horizontal bars

/// Rows of label, bar and value. [max] is the full width of a bar.
class HBars extends StatelessWidget {
  final List<(String, String, double, Color?)> rows; // label, sub, value, colour
  final double max;
  final String Function(double) fmt;
  final Color color;
  final double labelWidth;
  const HBars(
      {super.key,
      required this.rows,
      required this.max,
      required this.fmt,
      this.color = ChartColors.green,
      this.labelWidth = 90});

  @override
  Widget build(BuildContext context) => Column(children: [
        for (final r in rows)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(children: [
              SizedBox(
                width: labelWidth,
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(r.$1, style: T.inter(12.5, 600, C.ink), overflow: TextOverflow.ellipsis),
                  if (r.$2.isNotEmpty) Text(r.$2, style: T.inter(10.5, 400, C.muted), overflow: TextOverflow.ellipsis),
                ]),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Container(
                  height: 14,
                  decoration: BoxDecoration(color: const Color(0xFFF1F4F2), borderRadius: BorderRadius.circular(5)),
                  alignment: AlignmentDirectional.centerStart,
                  child: FractionallySizedBox(
                    widthFactor: max <= 0 ? 0 : (r.$3 / max).clamp(0.0, 1.0),
                    child: Container(
                        decoration:
                            BoxDecoration(color: r.$4 ?? color, borderRadius: BorderRadius.circular(5))),
                  ),
                ),
              ),
              SizedBox(width: 50, child: Text(fmt(r.$3), textAlign: TextAlign.end, style: T.grotesk(14, 700, C.ink))),
            ]),
          ),
      ]);
}

// ---------------------------------------------------------------- scatter

/// Points with names: x is batting average, y strike rate (or anything).
class ScatterChart extends StatelessWidget {
  final List<(String, double, double, bool)> points; // name, x, y, highlighted
  final String xLabel, yLabel;
  final double height;
  const ScatterChart(
      {super.key, required this.points, required this.xLabel, required this.yLabel, this.height = 230});

  @override
  Widget build(BuildContext context) => SizedBox(
        height: height,
        width: double.infinity,
        child: CustomPaint(painter: _ScatterPainter(this)),
      );
}

class _ScatterPainter extends CustomPainter {
  final ScatterChart w;
  _ScatterPainter(this.w);
  @override
  void paint(Canvas c, Size s) {
    if (w.points.isEmpty) return;
    final plot = Rect.fromLTRB(46, 10, s.width - 8, s.height - 34);
    final xs = w.points.map((p) => p.$2), ys = w.points.map((p) => p.$3);
    final xMax = _niceMax(xs.reduce(math.max) * 1.1, min: 10);
    // Whole steps of 10/20/25/50 so the axis reads cleanly.
    final lo = ys.reduce(math.min) * 0.85, hi = ys.reduce(math.max) * 1.08;
    final step = [10.0, 20.0, 25.0, 30.0, 40.0, 50.0, 100.0].firstWhere((st) => (lo / st).floor() * st + st * 4 >= hi,
        orElse: () => 100.0);
    var yMin = (lo / step).floor() * step;
    var yMax = yMin + step * 4;
    if (yMax < hi) {
      yMin = 0;
      yMax = _niceMax(hi, min: 50);
    }
    final g = Paint()..color = ChartColors.grid;
    for (var i = 0; i <= 4; i++) {
      final y = plot.bottom - plot.height * i / 4;
      c.drawLine(Offset(plot.left, y), Offset(plot.right, y), g);
      _text(c, (yMin + (yMax - yMin) * i / 4).round().toString(), Offset(plot.left - 6, y), align: 'r');
      final x = plot.left + plot.width * i / 4;
      _text(c, (xMax * i / 4).round().toString(), Offset(x, plot.bottom + 10));
    }
    Offset at(double x, double y) => Offset(plot.left + plot.width * (x / xMax).clamp(0.0, 1.0),
        plot.bottom - plot.height * ((y - yMin) / (yMax - yMin)).clamp(0.0, 1.0));
    // Medians split the chart into four.
    final mx = (xs.toList()..sort())[xs.length ~/ 2], my = (ys.toList()..sort())[ys.length ~/ 2];
    final mp = Paint()
      ..color = ChartColors.axis
      ..strokeWidth = 1;
    _dashed(c, at(mx, yMin), at(mx, yMax), mp, dash: 3, gap: 3);
    _dashed(c, at(0, my), at(xMax, my), mp, dash: 3, gap: 3);
    for (final p in w.points) {
      final o = at(p.$2, p.$3);
      c.drawCircle(o, p.$4 ? 7 : 5.5, Paint()..color = Colors.white);
      c.drawCircle(o, p.$4 ? 5.5 : 4.2, Paint()..color = p.$4 ? const Color(0xFF157A5C) : const Color(0xFF9FB3AA));
      final left = o.dx > plot.right - 60;
      _text(c, p.$1, o + Offset(left ? -9 : 9, 0),
          color: C.ink, w: p.$4 ? 600 : 400, size: 10.5, align: left ? 'r' : 'l');
    }
    _text(c, '${w.xLabel} →', Offset(plot.center.dx, s.height - 6), size: 10.5);
    c.save();
    c.translate(8, plot.center.dy);
    c.rotate(-math.pi / 2);
    _text(c, '${w.yLabel} →', Offset.zero, size: 10.5);
    c.restore();
  }

  @override
  bool shouldRepaint(_ScatterPainter o) => true;
}

/// A white card with a title row, used around each chart.
class ChartCard extends StatelessWidget {
  final String title;
  final String? trailing, sub;
  final Widget child;
  final Widget? badge;
  const ChartCard({super.key, required this.title, required this.child, this.trailing, this.sub, this.badge});

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: C.line),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
              child: Row(children: [
                Flexible(child: Text(title, style: T.grotesk(15, 600, C.ink))),
                if (badge != null) ...[const SizedBox(width: 8), badge!],
              ]),
            ),
            if (trailing != null) ...[
              const SizedBox(width: 8),
              Text(trailing!, style: T.inter(12, 500, C.muted)),
            ],
          ]),
          if (sub != null) ...[
            const SizedBox(height: 2),
            Text(sub!, style: T.inter(12, 400, C.muted)),
          ],
          const SizedBox(height: 10),
          child,
        ]),
      );
}

/// A small coloured square and its label, for legends.
class LegendDot extends StatelessWidget {
  final Color color;
  final String label;
  final bool line;
  const LegendDot(this.color, this.label, {super.key, this.line = false});
  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        line
            ? Container(width: 14, height: 2, color: color)
            : Container(
                width: 10, height: 10, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3))),
        const SizedBox(width: 5),
        Text(label, style: T.inter(11.5, 500, C.muted)),
      ]);
}

/// One scoring shot on a wagon wheel: degrees clockwise from straight past
/// the bowler (as seen on the picture), runs off the bat, and how far it
/// went in percent of the way to the rope (null when only the direction
/// was recorded).
typedef Shot = (int, int, int?);

/// A wagon wheel: the field seen from behind the batter, a line for each
/// scoring shot. Singles to threes are white and stop where they were
/// fielded, fours are blue and sixes orange, both to the rope.
class WagonWheel extends StatelessWidget {
  final List<Shot> shots;
  final double size;
  final Shot? highlight;
  const WagonWheel({super.key, required this.shots, this.size = 220, this.highlight});

  @override
  Widget build(BuildContext context) => SizedBox(
      width: size, height: size, child: CustomPaint(painter: WagonPainter(shots, highlight: highlight)));
}

class WagonPainter extends CustomPainter {
  final List<Shot> shots;

  /// The shot being picked or shown, in white on top with a dot where it
  /// stopped.
  final Shot? highlight;

  /// Fielding positions written on the field, in this language (the shot
  /// picker). Null for none.
  final String? labels;
  final bool leftHanded; // labels for a left-hander: the mirror image
  final bool faint; // the other shots drawn faintly, behind [highlight]
  const WagonPainter(this.shots, {this.highlight, this.labels, this.leftHanded = false, this.faint = false});

  static const grass = Color(0xFF4C9B57), edge = Color(0xFF3E8E4A);
  static const pitch = Color(0xFFD9C58F);
  static const four = Color(0xFF7FB0FF), six = Color(0xFFF29A4A);

  /// Where a shot ends, as a fraction of the radius.
  static double reach(int runs, int? dist) {
    if (runs >= 4) return .97;
    if (dist != null) return (.97 * dist / 100).clamp(.08, .97);
    return .3 + .12 * runs;
  }

  @override
  void paint(Canvas c, Size s) {
    final r = math.min(s.width, s.height) / 2, o = Offset(s.width / 2, s.height / 2);
    final small = r < 40;
    c.drawCircle(o, r, Paint()..color = edge);
    c.drawCircle(o, r * .97, Paint()..color = grass);
    if (labels != null) {
      // Lines between the fielding positions.
      final zone = Paint()
        ..color = const Color(0x30FFFFFF)
        ..strokeWidth = 1;
      for (final d in const [10, 35, 70, 105, 135, 165, 195, 225, 255, 290, 325, 350]) {
        final a = ((leftHanded ? 360 - d : d) - 90) * math.pi / 180;
        c.drawLine(o, o + Offset(math.cos(a), math.sin(a)) * r * .97, zone);
      }
    }
    // The 30-yard circle.
    final ring = Paint()
      ..color = const Color(0x80FFFFFF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = small ? .8 : 1.2;
    for (var a = 0.0; a < 2 * math.pi; a += math.pi / 20) {
      c.drawArc(Rect.fromCircle(center: o, radius: r * .5), a, math.pi / 40, false, ring);
    }
    c.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(o.dx - r * .05, o.dy - r * .2, r * .1, r * .24), const Radius.circular(2)),
        Paint()..color = pitch);
    if (labels != null) _labels(c, o, r);
    for (final (d, runs, dist) in shots) {
      final end = _shot(c, o, r, d, runs, dist, small ? 1.3 : 1, alpha: faint ? .55 : 1);
      // On a small field a short single is easy to miss: mark where it stopped.
      if (small && runs < 4) c.drawCircle(end, 2, Paint()..color = Colors.white);
    }
    final h = highlight;
    if (h != null) {
      final (d, runs, dist) = h;
      final end = _shot(c, o, r, d, runs, dist, small ? 1.3 : 2.2, color: Colors.white);
      if (runs < 4) {
        c.drawCircle(end, small ? 2.4 : 6, Paint()..color = Colors.white);
        c.drawCircle(
            end,
            small ? 2.4 : 6,
            Paint()
              ..color = const Color(0xFF0F5C46)
              ..style = PaintingStyle.stroke
              ..strokeWidth = small ? 1 : 2.4);
      }
    }
    c.drawCircle(o, small ? 2 : 4, Paint()..color = Colors.white);
  }

  Offset _shot(Canvas c, Offset o, double r, int deg, int runs, int? dist, double scale,
      {Color? color, double alpha = 1}) {
    final a = (deg - 90) * math.pi / 180;
    final end = o + Offset(math.cos(a), math.sin(a)) * r * reach(runs, dist);
    final base = color ?? (runs >= 6 ? six : runs >= 4 ? four : const Color(0xD9FFFFFF));
    c.drawLine(
        o,
        end,
        Paint()
          ..color = base.withValues(alpha: base.a * alpha)
          ..strokeWidth = (runs >= 4 ? 2.2 : 1.4) * scale
          ..strokeCap = StrokeCap.round);
    return end;
  }

  void _labels(Canvas c, Offset o, double r) {
    final lang = labels!;
    // Right-handed degrees and how far out, mirrored for a left-hander.
    const deep = [(22, 'long-off'), (55, 'deep cover'), (90, 'deep point'), (150, 'third man'),
      (208, 'fine leg'), (268, 'deep square leg'), (303, 'deep midwicket'), (338, 'long-on')];
    const inner = [(52, 'cover'), (92, 'point'), (265, 'square leg'), (305, 'midwicket')];
    final names = <String, String>{
      if (lang == 'ur') ...{
        'long-off': 'لانگ آف', 'deep cover': 'ڈیپ کور', 'deep point': 'ڈیپ\nپوائنٹ', 'third man': 'تھرڈ مین',
        'fine leg': 'فائن لیگ', 'deep square leg': 'ڈیپ\nاسکوائر لیگ', 'deep midwicket': 'ڈیپ\nمڈ وکٹ',
        'long-on': 'لانگ آن', 'cover': 'کور', 'point': 'پوائنٹ', 'square leg': 'اسکوائر لیگ', 'midwicket': 'مڈ وکٹ',
      },
    };
    void put(int deg, String key, double k) {
      final d = leftHanded ? 360 - deg : deg;
      final a = (d - 90) * math.pi / 180;
      final at = o + Offset(math.cos(a), math.sin(a)) * r * k;
      // Long names go on two lines so they stay inside the rope.
      const en = {'deep square leg': 'deep\nsquare leg', 'deep midwicket': 'deep\nmidwicket', 'deep point': 'deep\npoint'};
      final tp = TextPainter(
        text: TextSpan(
            text: names[key] ?? en[key] ?? key,
            style: TextStyle(
                fontFamily: 'Inter',
                fontFamilyFallback: const ['NotoNastaliqUrdu'],
                fontSize: math.max(8, r / 15),
                height: 1,
                fontWeight: FontWeight.w600,
                color: const Color(0xB3FFFFFF))),
        textDirection: TextDirection.ltr,
        textAlign: TextAlign.center,
      )..layout(maxWidth: r * .6);
      tp.paint(c, at - Offset(tp.width / 2, tp.height / 2));
    }

    for (final (d, n) in deep) {
      put(d, n, .76);
    }
    for (final (d, n) in inner) {
      put(d, n, .35);
    }
  }

  @override
  bool shouldRepaint(WagonPainter old) =>
      old.shots != shots ||
      old.highlight != highlight ||
      old.labels != labels ||
      old.leftHanded != leftHanded ||
      old.faint != faint;
}
