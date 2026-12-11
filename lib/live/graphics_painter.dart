import 'dart:math' as math;

import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';

import '../services/pictures.dart';
import 'ball_fit.dart';

/// Draws [img] whole on a white circle of radius [r] at [o], with a thin
/// ring: a logo on the stream. False when there is no image yet, for the
/// caller to draw initials instead (strip.js: badge).
bool paintLogo(Canvas c, Offset o, double r, ui.Image? img) {
  if (img == null) return false;
  c.drawCircle(o, r, Paint()..color = const Color(0xFFFFFFFF));
  final box = r * 1.6, k = math.min(box / img.width, box / img.height);
  final w = img.width * k, h = img.height * k;
  c.save();
  c.clipPath(Path()..addOval(Rect.fromCircle(center: o, radius: r)));
  c.drawImageRect(img, Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
      Rect.fromCenter(center: o, width: w, height: h), Paint()..filterQuality = FilterQuality.medium);
  c.restore();
  c.drawCircle(o, r, Paint()
    ..color = const Color(0xFFD9E1DC)
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1);
  return true;
}

/// Draws a stream graphic ([OverlayGraphic.toJson]) onto the 1280 × 720
/// overlay, above the score strip. This is the same drawing as the camera
/// page's (web_public/pub/strip.js, "graphics"), for streams from the
/// scorer's own phone. Keep the two in step.
class GraphicPainter {
  final Canvas c;
  GraphicPainter(this.c);

  static const _stripTop = 720.0 - 24 - 106;
  static const _gx = 150.0, _gw = 980.0, _bottom = _stripTop - 14;

  // Colours, as in strip.js.
  static const _g900 = Color(0xFF0B3D2E), _g700 = Color(0xFF0F5C46), _g50 = Color(0xFFEFF7F3);
  static const _ink = Color(0xFF13201B), _muted = Color(0xFF53625C), _night = Color(0xFF13201B);
  static const _red = Color(0xFFC62828), _gold = Color(0xFFF6C453), _green = Color(0xFF1B7F47);
  static const _six = Color(0xFFC2570C), _white = Color(0xFFFFFFFF), _blue = Color(0xFF1F5FD1);
  static const _faint = Color(0xFFEEF2F0), _axis = Color(0xFFC7D1CC), _tick = Color(0xFF8A9691);
  static const _hi = Color(0xFFFFF8E4), _soft = Color(0xFFBFE0D2), _pale = Color(0xFFDCEFE6);
  static const _extraBg = Color(0xFFFFF1D6), _extraLine = Color(0xFFE9C98A), _ballLine = Color(0xFFB9C6C0);

  void draw(Map<String, dynamic> g) {
    switch (g['kind']) {
      case 'batting':
        _batting(g);
      case 'bowling':
        _bowling(g);
      case 'over':
        _over(g);
      case 'projected':
        _projected(g);
      case 'chase':
        _chase(g);
      case 'predictor':
        _predictor(g);
      case 'partnership':
        _partnership(g);
      case 'batter':
        _batter(g, false);
      case 'wicket':
        _batter(g, true);
      case 'summary':
        _summary(g);
      case 'sponsor':
        _sponsor(g);
    }
  }

  /// A sponsor: logo, name and a line, small and centred above the strip,
  /// as strip.js draws it (gSponsor).
  void _sponsor(Map<String, dynamic> g) {
    const w = 640.0, h = 124.0, r = 44.0, x = (1280 - w) / 2, y = _bottom - h;
    _panel(x, y, w, h);
    _rect(x, y, 8, h, _gold);
    final ini = '${g['initials'] ?? ''}';
    final logo = Pictures.instance.decoded(PicRef.parse(g['pic']));
    if (!paintLogo(c, const Offset(x + 32 + r, y + h / 2), r, logo)) {
      _circle(x + 32 + r, y + h / 2, r, _g700);
      _textM(ini, _inter(ini.length > 2 ? 27 : 35, 800, _white), x + 32 + r, y + h / 2);
    }
    const tx = x + 32 + 2 * r + 24, tw = x + w - 28 - tx;
    final line = '${g['line'] ?? ''}';
    final top = y + h / 2 - (line.isEmpty ? 32 : 44);
    _text('${g['tag'] ?? 'SPONSOR'}', _inter(12, 700, _muted, 1.5), tx, top, tw);
    _text(g['name'], _grot(30, 700, _ink), tx, top + 20, tw);
    if (line.isNotEmpty) _text(line, _inter(17, 500, _muted), tx, top + 60, tw);
    c.restore();
  }

  // ------------------------------------------------------------ text

  static TextStyle _inter(double s, int w, Color col, [double spacing = 0]) => TextStyle(
        fontFamily: 'Inter',
        fontSize: s,
        fontWeight: FontWeight.values[(w ~/ 100) - 1],
        fontVariations: [FontVariation.weight(w.toDouble())],
        color: col,
        letterSpacing: spacing == 0 ? null : spacing,
        height: 1.15,
      );
  static TextStyle _grot(double s, int w, Color col) => TextStyle(
        fontFamily: 'SpaceGrotesk',
        fontSize: s,
        fontWeight: FontWeight.values[(w ~/ 100) - 1],
        fontVariations: [FontVariation.weight(w.toDouble())],
        color: col,
        height: 1.1,
      );

  TextPainter _tp(Object? t, TextStyle s, [double max = 2000]) => TextPainter(
        text: TextSpan(text: '${t ?? ''}', style: s),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: math.max(0, max));

  double _w(Object? t, TextStyle s) => _tp(t, s).width;

  /// Top-left at x, y. Returns the width drawn.
  double _text(Object? t, TextStyle s, double x, double y, [double max = 2000]) {
    final p = _tp(t, s, max);
    p.paint(c, Offset(x, y));
    return p.width;
  }

  /// Centred on cy.
  double _textC(Object? t, TextStyle s, double x, double cy, [double max = 2000]) {
    final p = _tp(t, s, max);
    p.paint(c, Offset(x, cy - p.height / 2));
    return p.width;
  }

  /// Centred on cx, cy.
  void _textM(Object? t, TextStyle s, double cx, double cy) {
    final p = _tp(t, s);
    p.paint(c, Offset(cx - p.width / 2, cy - p.height / 2));
  }

  void _rect(double x, double y, double w, double h, Color col, [double r = 0]) {
    if (w <= 0 || h <= 0) return;
    c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x, y, w, h), Radius.circular(math.min(r, math.min(w, h) / 2))),
        Paint()..color = col);
  }

  void _circle(double x, double y, double r, Color col) => c.drawCircle(Offset(x, y), r, Paint()..color = col);

  void _lab(String t, double x, double y) => _text(t.toUpperCase(), _inter(11, 700, _muted, 1.2), x, y);

  void _wicketDot(double x, double y) {
    _circle(x, y, 5.5, _white);
    _circle(x, y, 4, _red);
  }

  void _dashed(Offset a, Offset b, Color col, double width, [List<double> dash = const [6, 5]]) {
    final d = b - a, len = d.distance;
    if (len == 0) return;
    final u = d / len;
    final p = Paint()
      ..color = col
      ..strokeWidth = width
      ..strokeCap = StrokeCap.butt;
    var t = 0.0, i = 0;
    while (t < len) {
      final seg = dash[i % dash.length];
      if (i.isEven) c.drawLine(a + u * t, a + u * math.min(len, t + seg), p);
      t += seg;
      i++;
    }
  }

  void _poly(List<Offset> pts, Color col, double width) {
    if (pts.length < 2) return;
    final path = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (final p in pts.skip(1)) {
      path.lineTo(p.dx, p.dy);
    }
    c.drawPath(
        path,
        Paint()
          ..color = col
          ..style = PaintingStyle.stroke
          ..strokeWidth = width
          ..strokeJoin = StrokeJoin.round
          ..strokeCap = StrokeCap.round);
  }

  void _area(List<Offset> pts, double baseY, Color col) {
    if (pts.length < 2) return;
    final path = Path()..moveTo(pts.first.dx, baseY);
    for (final p in pts) {
      path.lineTo(p.dx, p.dy);
    }
    path
      ..lineTo(pts.last.dx, baseY)
      ..close();
    c.drawPath(path, Paint()..color = col.withValues(alpha: .09));
  }

  // ------------------------------------------------------------ frame

  (Color, Color) _tagColors(String? kind) => switch (kind) {
        'bowling' || 'wicket' => (_red, _white),
        'predictor' || 'chase' || 'batter' => (_blue, _white),
        'partnership' => (const Color(0xFF7A4FB5), _white),
        _ => (_gold, _g900),
      };

  void _panel(double x, double y, double w, double h) {
    final r = RRect.fromRectAndRadius(Rect.fromLTWH(x, y, w, h), const Radius.circular(14));
    c.drawShadow(Path()..addRRect(r), const Color(0xFF000000), 14, false);
    c.save();
    c.clipRRect(r);
    _rect(x, y, w, h, _white);
  }

  double _head(double x, double y, double w, Map<String, dynamic> g) {
    const h = 58.0;
    final (bg, fg) = _tagColors(g['kind'] as String?);
    _rect(x, y, w, h, _g900);
    final tagStyle = _inter(13, 700, fg, 1);
    final tw = _w(g['tag'], tagStyle);
    _rect(x + 24, y + h / 2 - 15, tw + 22, 30, bg, 6);
    _textC(g['tag'], tagStyle, x + 35, y + h / 2);
    final right = x + w - 24;
    final sub = '${g['scoreSub'] ?? ''}';
    final sw = sub.isEmpty ? 0.0 : _w(sub, _inter(16, 500, _soft));
    if (sub.isNotEmpty) _textC(sub, _inter(16, 500, _soft), right - sw, y + h / 2 + 5);
    final sc = '${g['score'] ?? ''}';
    final scW = sc.isEmpty ? 0.0 : _w(sc, _grot(34, 700, _white));
    if (sc.isNotEmpty) _textC(sc, _grot(34, 700, _white), right - sw - (sub.isEmpty ? 0 : 10) - scW, y + h / 2);
    final tx = x + 24 + tw + 22 + 16;
    _textC(g['title'], _grot(19, 600, _pale), tx, y + h / 2, right - sw - scW - 40 - tx);
    return h;
  }

  double _foot(double x, double y, double w, Object? t, [String sub = '', bool gold = false]) {
    const h = 38.0;
    _rect(x, y, w, h, _night);
    final sw = sub.isEmpty ? 0.0 : _w(sub, _inter(14, 500, _soft));
    if (sub.isNotEmpty) _textC(sub, _inter(14, 500, _soft), x + w - 24 - sw, y + h / 2);
    if (t is List) {
      _facts(x + 24, y, x + w - 24 - (sw > 0 ? sw + 32 : 0), h, t, gold);
    } else {
      _textC(t, gold ? _grot(17, 700, _gold) : _inter(14, 500, _white), x + 24, y + h / 2, w - 72 - sw);
    }
    return h;
  }

  /// A broadcast fact strip: LABEL value │ LABEL value … Facts that do not
  /// fit are left off whole, never cut.
  void _facts(double x, double y, double right, double h, List<dynamic> t, bool gold) {
    final lab = _inter(11, 700, _soft, 1);
    var fx = x;
    for (final (i, f) in t.indexed) {
      final p = f as List;
      final l = '${p[0]}'.toUpperCase(), v = '${p[1]}';
      final vs = _grot(17, 700, gold && i == 0 ? _gold : _white);
      final lw = _w(l, lab), cw = lw + 8 + _w(v, vs);
      if (fx + cw > right) break;
      if (i > 0) _rect(fx - 14, y + 10, 1, h - 20, const Color(0x33FFFFFF));
      _textC(l, lab, fx, y + h / 2 + 1);
      _textC(v, vs, fx + lw + 8, y + h / 2);
      fx += cw + 28;
    }
  }

  /// A foot with a red dot before [note] on the right.
  void _footDot(double x, double y, double w, Object? t, String note) {
    _foot(x, y, w, t, '●  $note');
    final sw = _w('●  $note', _inter(14, 500, _soft));
    _textC('●', _inter(14, 500, const Color(0xFFE04848)), x + w - 24 - sw, y + 19);
  }

  void _cols(List<double> cols, double right, double y, List<Object?> vals, List<TextStyle> styles) {
    var x = right;
    for (var i = cols.length - 1; i >= 0; i--) {
      final v = '${vals[i] ?? ''}';
      _text(v, styles[i], x - _w(v, styles[i]), y);
      x -= cols[i];
    }
  }

  List<num> _nums(Object? v) => [for (final e in (v as List?) ?? const []) e as num];
  List<Map<String, dynamic>> _maps(Object? v) => [for (final e in (v as List?) ?? const []) (e as Map).cast<String, dynamic>()];
  List<List<dynamic>> _rows(Object? v) => [for (final e in (v as List?) ?? const []) e as List];

  double _chipW(String l, double s) => math.max(28 * s, _w(l, _inter(13 * s, 700, _ink)) + 12 * s);

  /// One ball chip at [s] times its 28px size; returns its width.
  double _ball(String l, double x, double y, double s, double maxRight) {
    final isW = l.contains('W'), four = l == '4', six = l == '6', more = l.startsWith('+');
    final extra = !isW && !more && RegExp(r'(wd|nb|b|lb)').hasMatch(l);
    final bg = isW ? _red : four ? _blue : six ? _six : extra ? _extraBg : more ? _g50 : _white;
    final fg = (isW || four || six) ? _white : more ? _muted : _ink;
    final st = _inter(13 * s, 700, fg);
    final size = 28 * s;
    final w = math.max(size, _w(l, st) + 12 * s);
    if (x + w > maxRight + .5) return 0;
    _rect(x, y, w, size, bg, size / 2);
    if (!(isW || four || six)) {
      c.drawRRect(
          RRect.fromRectAndRadius(Rect.fromLTWH(x + .5, y + .5, w - 1, size - 1), Radius.circular(size / 2)),
          Paint()
            ..style = PaintingStyle.stroke
            ..color = extra ? _extraLine : _ballLine);
    }
    _textM(l, st, x + w / 2, y + size / 2);
    return w;
  }

  /// An over's balls from [x], centred on [cy], within [avail] (see [fitBalls]).
  void _ballRow(List<String> labels, double x, double cy, double avail, double gap) {
    final f = fitBalls(labels, avail, gap, _chipW);
    final s = f.scale;
    var bx = x;
    for (final l in [if (f.hidden > 0) '+${f.hidden}', ...labels.skip(f.hidden)]) {
      bx += _ball(l, bx, cy - 14 * s, s, x + avail) + gap * s;
    }
  }

  // ------------------------------------------------------------ charts

  /// Which over numbers to label under a bar chart (same rule as strip.js):
  /// all of a short innings, every other one up to 26 overs, then every 5th.
  /// The latest over is always labelled, and a regular label too close to it
  /// is dropped.
  static bool _overTick(int j, int n) {
    final step = n <= 12 ? 1 : n <= 26 ? 2 : 5;
    if (j == n - 1) return true;
    final on = step == 1 || (step == 2 ? j.isEven : j == 0 || (j + 1) % step == 0);
    return on && n - 1 - j >= step / 2;
  }

  void _manhattan(double x, double y, double w, double h, List<num> per, List<num> wk) {
    final n = math.max(per.length, 1);
    var max = 6.0;
    for (final v in per) {
      max = math.max(max, v.toDouble());
    }
    max = (max / 6).ceil() * 6.0;
    final pl = x + 26, pb = y + h - 16, ph = h - 30, slot = (x + w - pl) / n;
    final bw = math.max(4.0, math.min(28.0, slot - 4));
    for (var v = 0.0; v <= max; v += max / 2) {
      final gy = pb - ph * v / max;
      _rect(pl, gy, x + w - pl, 1, v > 0 ? _faint : _axis);
      final s = '${v.round()}';
      _text(s, _inter(10, 500, _tick), pl - 6 - _w(s, _inter(10, 500, _tick)), gy - 6);
    }
    for (var j = 0; j < per.length; j++) {
      final bx = pl + j * slot + (slot - bw) / 2;
      final bh = math.max(per[j] > 0 ? 2.0 : 0.0, ph * per[j] / max);
      final col = j == per.length - 1 ? _gold : (j.isOdd ? const Color(0xFF157A5C) : const Color(0xFF3E9B7A));
      if (bh > 0) _rect(bx, pb - bh, bw, bh, col, math.min(3, bw / 2));
      if (wk.contains(j)) _wicketDot(bx + bw / 2, pb - bh - 9);
      if (_overTick(j, per.length)) _textM('${j + 1}', _inter(10, 500, _tick), bx + bw / 2, pb + 9);
    }
  }

  static double _niceStep(double max) {
    for (final s in [10.0, 20.0, 25.0, 40.0, 50.0, 100.0, 200.0]) {
      if (max / s <= 6) return s;
    }
    return 500;
  }

  /// Runs by overs with projections; see strip.js overChart.
  void _overChart(double x, double y, double w, double h,
      {required int overs,
      required double maxRuns,
      double rightRoom = 0,
      int? powerplay,
      int? target,
      required (double, double) from,
      required List<({List<num> cum, Color color, double width, bool fill, double alpha, List<num> wk, String? end, bool endRight})> lines,
      required List<({num runs, Color color, String? label, bool main, bool faint})> proj}) {
    final step = _niceStep(maxRuns), max = (maxRuns / step).ceil() * step;
    final pl = x + 40, pt = y + 8, pb = y + h - 34, pr = x + w - rightRoom;
    double gx(num ov) => pl + (pr - pl) * ov / overs;
    double gy(num r) => pb - (pb - pt) * r / max;
    if (powerplay != null && powerplay > 0) {
      _rect(gx(0), pt, gx(powerplay) - gx(0), pb - pt, _gold.withValues(alpha: .1));
      _textM('Powerplay', _inter(11, 500, const Color(0xFF8A6B10)), (gx(0) + gx(powerplay)) / 2, pt + 12);
    }
    for (var v = 0.0; v <= max; v += step) {
      _rect(pl, gy(v), pr - pl, 1, v > 0 ? _faint : _axis);
      final s = '${v.round()}';
      _text(s, _inter(11, 500, _tick), pl - 8 - _w(s, _inter(11, 500, _tick)), gy(v) - 7);
    }
    final ostep = overs > 30 ? 10 : overs > 12 ? 2 : 1;
    for (var ov = 0; ov <= overs; ov += ostep) {
      _textM('$ov', _inter(11, 500, _tick), gx(ov), pb + 12);
    }
    _textM('Overs', _inter(11, 500, _tick), (pl + pr) / 2, pb + 28);
    if (target != null) {
      _dashed(Offset(pl, gy(target)), Offset(pr, gy(target)), _red, 1.5);
      _text('Target $target', _inter(12, 700, _red), pl + 6, gy(target) - 18);
    }
    final labels = <(double, String, bool)>[];
    for (final p in proj) {
      final a = Offset(gx(from.$1), gy(from.$2)), e = Offset(gx(overs), gy(p.runs));
      final col = p.faint ? p.color.withValues(alpha: .55) : p.color;
      _dashed(a, e, col, p.main ? 3 : 2);
      _circle(e.dx, e.dy, 4.5, col);
      if (p.label != null) labels.add((e.dy, p.label!, p.main));
    }
    labels.sort((a, b) => a.$1.compareTo(b.$1));
    var last = -1e9;
    for (final (ly0, t, main) in labels) {
      final ly = math.max(ly0, last + 18);
      last = ly;
      _textC(t, _inter(13, main ? 700 : 500, _ink), gx(overs) + 12, ly, x + w - gx(overs) - 14);
    }
    for (final l in lines) {
      final pts = [for (var i = 0; i < l.cum.length; i++) Offset(gx(i), gy(l.cum[i]))];
      if (l.fill) _area(pts, pb, l.color);
      _poly(pts, l.color.withValues(alpha: l.alpha), l.width);
      for (final i in l.wk) {
        if (i + 1 < pts.length) _wicketDot(pts[i.toInt() + 1].dx, pts[i.toInt() + 1].dy);
      }
      if (l.end != null && pts.isNotEmpty) {
        final e = pts.last;
        _circle(e.dx, e.dy, 7, _white);
        _circle(e.dx, e.dy, 5.5, l.color);
        final ew = _w(l.end, _inter(13, 700, _ink));
        _text(l.end, _inter(13, 700, _ink), l.endRight ? e.dx + 10 : e.dx - 10 - ew, e.dy - 22);
      }
    }
  }

  void _stats(double x, double y, double w, List<List<dynamic>> stats, double h) {
    final n = math.max(1, stats.length), cw = w / n;
    _rect(x, y, w, 1, _faint);
    for (var i = 0; i < stats.length; i++) {
      if (i > 0) _rect(x + i * cw, y + 10, 1, h - 20, _faint);
      _lab('${stats[i][0]}', x + i * cw + 24, y + 12);
      _text(stats[i][1], _grot(20, 700, _ink), x + i * cw + 24, y + 30, cw - 36);
    }
  }

  // ------------------------------------------------------------ cards

  void _batting(Map<String, dynamic> g) {
    const x = _gx, w = _gw, rowH = 25.0;
    final rows = _maps(g['rows']).take(11).toList();
    final dnb = '${g['dnb'] ?? ''}', fow = '${g['fow'] ?? ''}';
    final h = 58 + 26 + rows.length * rowH + 26 + (dnb.isEmpty ? 0 : 24) + (fow.isEmpty ? 0 : 30) + 38;
    final y = _bottom - h;
    _panel(x, y, w, h);
    var yy = y + _head(x, y, w, g);
    const cols = [56.0, 50.0, 44.0, 44.0, 64.0], right = x + w - 24;
    final hdr = _inter(11, 700, _muted, 1);
    _rect(x, yy, w, 26, _g50);
    _text('BATTER', hdr, x + 24, yy + 8);
    _cols(cols, right, yy + 8, ['R', 'B', '4s', '6s', 'SR'], List.filled(5, hdr));
    yy += 26;
    final num = _inter(14, 500, _ink);
    for (final (i, r) in rows.indexed) {
      final top = r['top'] == true, on = r['on'] == true;
      if (top) _rect(x, yy, w, rowH, _hi);
      if (i > 0) _rect(x + 24, yy, w - 48, 1, _faint);
      final name = '${r['name']}${r['out'] == true ? '' : on ? ' *' : ''}';
      final nw = _text(name, _inter(15, top || on ? 700 : 500, _ink), x + 24, yy + 4, 240);
      final hx = x + 24 + math.max(nw, 200) + 16;
      _text(r['how'], _inter(13, 400, _muted), hx, yy + 6, right - 262 - hx);
      _cols(cols, right, yy + 3, [r['r'], r['b'], r['4s'], r['6s'], r['sr']], [_grot(17, 700, _ink), num, num, num, num]);
      yy += rowH;
    }
    _rect(x + 24, yy, w - 48, 1, _faint);
    _text('Extras', _inter(14, 500, _muted), x + 24, yy + 5);
    _text(g['extrasText'], _inter(13, 400, _muted), x + 240, yy + 6, 400);
    _cols(cols, right, yy + 3, [g['extras'], '', '', '', ''], List.filled(5, _grot(17, 700, _ink)));
    yy += 26;
    if (dnb.isNotEmpty) {
      _text('Did not bat', _inter(14, 500, _tick), x + 24, yy + 2);
      _text(dnb, _inter(13, 400, _tick), x + 140, yy + 3, w - 164);
      yy += 24;
    }
    if (fow.isNotEmpty) {
      _rect(x, yy, w, 1, _faint);
      _lab('Fall of wickets', x + 24, yy + 10);
      _text(fow, _inter(13, 400, _muted), x + 150, yy + 8, w - 174);
      yy += 30;
    }
    _foot(x, yy, w, g['foot'], '${g['footSub'] ?? ''}', true);
    c.restore();
  }

  void _bowling(Map<String, dynamic> g) {
    const x = _gx, w = _gw, rowH = 27.0, chartH = 120.0;
    final rows = _maps(g['rows']).take(8).toList();
    final h = 58 + 26 + rows.length * rowH + 14 + chartH + 14 + 38;
    final y = _bottom - h;
    _panel(x, y, w, h);
    var yy = y + _head(x, y, w, g);
    const cols = [44.0, 40.0, 46.0, 40.0, 66.0, 50.0, 40.0, 40.0, 44.0, 44.0], right = x + w - 24;
    final hdr = _inter(11, 700, _muted, 1);
    _rect(x, yy, w, 26, _g50);
    _text('BOWLER', hdr, x + 24, yy + 8);
    _cols(cols, right, yy + 8, ['O', 'M', 'R', 'W', 'ECON', '0s', '4s', '6s', 'WD', 'NB'], List.filled(10, hdr));
    yy += 26;
    final n = _inter(14, 500, _ink);
    for (final (i, r) in rows.indexed) {
      final top = r['top'] == true;
      if (top) _rect(x, yy, w, rowH, _hi);
      if (i > 0) _rect(x + 24, yy, w - 48, 1, _faint);
      _text('${r['name']}${r['on'] == true ? ' •' : ''}', _inter(15, top ? 700 : 500, _ink), x + 24, yy + 5, 380);
      _cols(cols, right, yy + 4, [r['o'], r['m'], r['r'], r['w'], r['econ'], r['dots'], r['4s'], r['6s'], r['wd'], r['nb']],
          [n, n, n, _grot(17, 700, _ink), n, n, n, n, n, n]);
      yy += rowH;
    }
    _rect(x, yy, w, 1, _faint);
    yy += 14;
    const cw = 600.0;
    _lab('Runs per over', x + 24, yy);
    _manhattan(x + 16, yy + 16, cw, chartH - 16, _nums(g['perOver']), _nums(g['wkOvers']));
    const fx = x + 24 + cw + 24;
    _lab('Best moments', fx, yy);
    for (final (i, f) in _rows(g['facts']).indexed) {
      final lw = _text('${f[0]} ', _inter(14, 400, _muted), fx, yy + 22 + i * 28);
      _text(f[1], _inter(15, 700, _ink), fx + lw, yy + 21 + i * 28, x + w - 24 - fx - lw);
    }
    yy += chartH + 14;
    _footDot(x, yy, w, g['foot'], '${g['footSub'] ?? ''}');
    c.restore();
  }

  void _over(Map<String, dynamic> g) {
    final foot = g['foot'];
    final footH = foot is List && foot.isNotEmpty ? 38.0 : 0.0;
    const x = 32.0, w = 640.0, chartH = 110.0;
    final h = 58 + 58 + chartH + 12 + 64 + footH;
    final y = _bottom - h;
    _panel(x, y, w, h);
    var yy = y + _head(x, y, w, {'kind': 'over', 'tag': g['tag'], 'title': g['title'], 'score': g['score']});
    _lab('This over', x + 24, yy + 23);
    // The whole row is for the balls (an over with extras can run to 12 or
    // more); the partnership sits with the stats below.
    _ballRow([for (final l in (g['balls'] as List? ?? const [])) '$l'], x + 120, yy + 29, w - 144, 8);
    yy += 58;
    _lab('Runs per over', x + 24, yy);
    _manhattan(x + 16, yy + 14, w - 40, chartH - 14, _nums(g['perOver']), _nums(g['wkOvers']));
    yy += chartH + 12;
    final p = '${g['partnership'] ?? ''}';
    _stats(x, yy, w, [..._rows(g['stats']), if (p.isNotEmpty) ['Partnership', p]], 64);
    if (footH > 0) _foot(x, yy + 64, w, foot);
    c.restore();
  }

  void _projected(Map<String, dynamic> g) {
    const x = _gx, w = _gw, chartH = 330.0, h = 58 + 10 + chartH + 38;
    const y = _bottom - h;
    _panel(x, y, w, h);
    final yy = y + _head(x, y, w, g);
    final cum = _nums(g['cum']);
    final now = cum.isEmpty ? 0 : cum.last;
    final proj = _maps(g['projections']);
    var max = now.toDouble();
    for (final p in proj) {
      max = math.max(max, (p['runs'] as num).toDouble());
    }
    final sc = int.tryParse('${g['score']}'.split('/').first) ?? now.toInt();
    final ov = cum.length - 1;
    final line = [...cum, if (sc != now) sc];
    const colors = [Color(0xFF0F5C46), _six, _blue, _tick];
    _overChart(x + 16, yy + 10, w - 32, chartH,
        overs: (g['overs'] as num?)?.toInt() ?? 20,
        maxRuns: max * 1.08,
        powerplay: (g['powerplay'] as num?)?.toInt(),
        rightRoom: 170,
        from: (sc != now ? ov + .5 : ov.toDouble(), sc.toDouble()),
        lines: [
          (cum: line, color: _g700, width: 3, fill: true, alpha: 1, wk: _nums(g['wkOvers']), end: '${g['score']}', endRight: false)
        ],
        proj: [
          for (final (i, p) in proj.indexed)
            (
              runs: p['runs'] as num,
              color: p['main'] == true ? _g700 : colors[math.min(i, 3)],
              label: '${p['runs']} ${p['label']}',
              main: p['main'] == true,
              faint: false
            )
        ]);
    _footDot(x, y + h - 38, w, g['foot'], 'wicket');
    c.restore();
  }

  void _chase(Map<String, dynamic> g) {
    const x = _gx, w = _gw, chartH = 330.0, h = 58 + 10 + chartH + 38;
    const y = _bottom - h;
    _panel(x, y, w, h);
    final yy = y + _head(x, y, w, g);
    final ch = (g['chase'] as Map).cast<String, dynamic>(), fi = (g['first'] as Map).cast<String, dynamic>();
    final cum = _nums(ch['cum']);
    final sc = int.tryParse('${g['score']}'.split('/').first) ?? 0;
    final now = cum.isEmpty ? 0 : cum.last, ov = cum.length - 1;
    final target = (g['target'] as num).toInt(), projection = (g['projection'] as num).toInt();
    final max = [target, projection, (fi['score'] as num?) ?? 0].reduce((a, b) => math.max(a, b)).toDouble();
    const sideW = 250.0, cw = w - sideW;
    _overChart(x + 16, yy + 10, cw - 16, chartH,
        overs: (g['overs'] as num?)?.toInt() ?? 20,
        maxRuns: max * 1.08,
        rightRoom: 110,
        target: target,
        from: (sc != now ? ov + .5 : ov.toDouble(), sc.toDouble()),
        lines: [
          (
            cum: _nums(fi['cum']),
            color: _tick,
            width: 2.5,
            fill: false,
            alpha: .9,
            wk: const <num>[],
            end: '${'${fi['team']}'.split(' ').first} ${fi['score']}',
            endRight: false
          ),
          (
            cum: [...cum, if (sc != now) sc],
            color: _blue,
            width: 3,
            fill: true,
            alpha: 1,
            wk: _nums(ch['wkOvers']),
            end: '${g['score']}',
            endRight: false
          ),
        ],
        proj: [
          (runs: target, color: _red, label: null, main: false, faint: true),
          (runs: projection, color: _blue, label: '$projection at this rate', main: true, faint: false),
        ]);
    const sx = x + cw;
    _rect(sx, yy, 1, chartH + 10, _faint);
    var sy = yy + 16;
    for (final s in _rows(g['side'])) {
      final label = '${s[0]}';
      if (label.isNotEmpty) {
        _lab(label, sx + 20, sy);
        sy += 18;
      }
      final big = RegExp(r'^[0-9.\-]+$').hasMatch('${s[1]}');
      final col = label == 'At this rate'
          ? (g['reaches'] == true ? _green : _red)
          : label.isEmpty
              ? (((g['ahead'] as num?) ?? 0) >= 0 ? _green : _red)
              : _ink;
      _text(s[1], big ? _grot(26, 700, col) : _grot(16, 700, col), sx + 20, sy, sideW - 36);
      sy += big ? 32 : 22;
      if (s.length > 2 && '${s[2]}'.isNotEmpty) {
        _text(s[2], _inter(13, 400, _muted), sx + 20, sy, sideW - 36);
        sy += 20;
      }
      sy += 10;
    }
    _foot(x, y + h - 38, w, g['foot']);
    c.restore();
  }

  void _predictor(Map<String, dynamic> g) {
    const x = _gx, w = _gw, wormH = 190.0, h = 58 + 70 + 24 + wormH + 64 + 38;
    const y = _bottom - h;
    _panel(x, y, w, h);
    var yy = y + _head(x, y, w, g);
    final pc = ((g['pct'] as num?) ?? 50).toInt().clamp(1, 99), bl = 100 - pc;
    _text(g['setter'], _inter(15, 600, _ink), x + 24, yy + 14);
    final cwid = _w(g['chasing'], _inter(15, 600, _ink));
    _text(g['chasing'], _inter(15, 600, _ink), x + w - 24 - cwid, yy + 14);
    const bx = x + 24, bw = w - 48;
    final by = yy + 38, split = bx + bw * bl / 100;
    c.save();
    c.clipRRect(RRect.fromRectAndRadius(Rect.fromLTWH(bx, by, bw, 32), const Radius.circular(8)));
    _rect(bx, by, split - bx, 32, _g700);
    _rect(split, by, bx + bw - split, 32, _blue);
    c.restore();
    _textC('$bl%', _grot(17, 700, _white), bx + 12, by + 16);
    final pw = _w('$pc%', _grot(17, 700, _white));
    _textC('$pc%', _grot(17, 700, _white), bx + bw - 12 - pw, by + 16);
    yy += 78;
    _lab('Win chance through the chase', x + 24, yy);
    yy += 16;
    const pl = x + 64, pr = x + w - 190;
    final pt = yy + 6, pb = yy + wormH - 26;
    final worm = _nums(g['worm']);
    final n = math.max(((g['overs'] as num?) ?? worm.length - 1).toInt(), 1);
    double gx(num i) => pl + (pr - pl) * i / n;
    double gy(num v) => pb - (pb - pt) * v / 100;
    for (final v in [0, 25, 50, 75, 100]) {
      if (v == 50) {
        _dashed(Offset(pl, gy(v)), Offset(pr, gy(v)), _axis, 1, const [4, 4]);
      } else {
        _rect(pl, gy(v), pr - pl, 1, _faint);
      }
      _text('$v%', _inter(10, 500, _tick), pl - 8 - _w('$v%', _inter(10, 500, _tick)), gy(v) - 6);
    }
    _text('${g['chasing']} more likely ↑', _inter(11, 500, _muted), pl + 6, pt + 2);
    _text('${g['setter']} more likely ↓', _inter(11, 500, _muted), pl + 6, pb - 16);
    final ostep = n > 30 ? 10 : n > 12 ? 5 : 2;
    for (var o = 0; o <= n; o += ostep) {
      _textM(o == 0 ? 'Start' : 'Over $o', _inter(10, 500, _tick), gx(o), pb + 12);
    }
    final pts = [for (var i = 0; i < worm.length; i++) Offset(gx(i), gy(worm[i]))];
    _area(pts, gy(50), _blue);
    _poly(pts, _blue, 2.5);
    for (final i in _nums(g['wkPoints'])) {
      if (i < pts.length) _wicketDot(pts[i.toInt()].dx, pts[i.toInt()].dy);
    }
    if (pts.isNotEmpty) {
      final e = pts.last;
      _circle(e.dx, e.dy, 7, _white);
      _circle(e.dx, e.dy, 5.5, _blue);
      _text('${g['chasing']} $pc% now', _inter(12, 700, _ink), e.dx + 12, e.dy - 8, x + w - e.dx - 30);
    }
    yy += wormH;
    final p = '${g['partnership'] ?? ''}';
    _stats(x, yy, w, [..._rows(g['stats']), if (p.isNotEmpty) ['Partnership', p]], 64);
    yy += 64;
    _foot(x, yy, w, g['foot']);
    c.restore();
  }

  void _partnership(Map<String, dynamic> g) {
    const x = _gx, w = _gw;
    final list = _maps(g['list']).take(10).toList();
    final cur = ((g['current'] as Map?) ?? const {}).cast<String, dynamic>();
    final bodyH = math.max(200.0, 40.0 + list.length * 26), h = 58 + bodyH + 38;
    final y = _bottom - h;
    _panel(x, y, w, h);
    final yy = y + _head(x, y, w, g);
    const lw = 440.0;
    _lab('This stand', x + 24, yy + 16);
    final a = (cur['a'] as Map?)?.cast<String, dynamic>(), b = (cur['b'] as Map?)?.cast<String, dynamic>();
    final tot = math.max(1, ((a?['runs'] as num?) ?? 0) + ((b?['runs'] as num?) ?? 0));
    for (final (i, p) in [a, b].indexed) {
      if (p == null) continue;
      final py = yy + 42 + i * 62;
      _text(p['name'], _inter(16, 600, _ink), x + 24, py, 260);
      final sc = '${p['runs']} (${p['balls']})', sw = _w(sc, _grot(18, 700, _ink));
      _text(sc, _grot(18, 700, _ink), x + lw - 24 - sw, py - 1);
      _rect(x + 24, py + 26, lw - 48, 12, _g50, 6);
      _rect(x + 24, py + 26, math.max(6, (lw - 48) * (p['runs'] as num) / tot), 12, i == 1 ? _blue : _g700, 6);
      if (p['sr'] != null) _text('SR ${p['sr']}  ·  ${p['pct']}% of stand', _inter(12, 500, _muted), x + 24, py + 42, lw - 48);
    }
    _text(
        ['RR ${cur['rate'] ?? '-'}', if (cur['fours'] != null) '4s ${cur['fours']}', if (cur['sixes'] != null) '6s ${cur['sixes']}'].join('   ·   '),
        _inter(14, 600, _ink), x + 24, yy + 172);
    const rx = x + lw;
    _rect(rx, yy, 1, bodyH, _faint);
    _lab('Every stand this innings', rx + 24, yy + 16);
    var max = 1.0;
    for (final p in list) {
      max = math.max(max, (p['runs'] as num).toDouble());
    }
    const bx = rx + 24 + 200, bw = x + w - 24 - 70 - bx;
    for (final (i, p) in list.indexed) {
      final py = yy + 40 + i * 26, now = p['now'] == true;
      if (now) _rect(rx + 8, py - 3, x + w - rx - 16, 24, _hi, 4);
      _text(p['wkt'], _inter(12, 600, _muted), rx + 24, py + 2);
      _text(p['names'], _inter(14, now ? 700 : 500, _ink), rx + 64, py, 150);
      _rect(bx, py + 4, math.max(3, bw * (p['runs'] as num) / max), 12, now ? _gold : const Color(0xFF3E9B7A), 3);
      final t = '${p['runs']} (${p['balls']})', tw = _w(t, _inter(13, 700, _ink));
      _text(t, _inter(13, 700, _ink), x + w - 24 - tw, py + 1);
    }
    _foot(x, yy + bodyH, w, g['foot']);
    c.restore();
  }

  /// A wagon wheel: the field from behind the batter, a line per scoring shot.
  void _wagon(double cx, double cy, double r, List<List<dynamic>> shots) {
    _circle(cx, cy, r, const Color(0xFF3E8E4A));
    _circle(cx, cy, r * .97, const Color(0xFF4C9B57));
    final ring = Paint()
      ..color = const Color(0x80FFFFFF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    for (var a = 0.0; a < 2 * math.pi; a += math.pi / 20) {
      c.drawArc(Rect.fromCircle(center: Offset(cx, cy), radius: r * .5), a, math.pi / 40, false, ring);
    }
    _rect(cx - 5, cy - r * .16, 10, r * .2, const Color(0xFFD9C58F), 2);
    for (final s in shots) {
      final a = ((s[0] as num) - 90) * math.pi / 180, runs = (s[1] as num).toInt();
      final len = runs >= 6 ? r : runs >= 4 ? r * .94 : r * (.3 + .12 * runs);
      c.drawLine(
          Offset(cx, cy),
          Offset(cx + math.cos(a) * len, cy + math.sin(a) * len),
          Paint()
            ..color = runs >= 6 ? const Color(0xFFF29A4A) : runs >= 4 ? const Color(0xFF7FB0FF) : const Color(0xD9FFFFFF)
            ..strokeWidth = runs >= 4 ? 2.2 : 1.4);
    }
    _circle(cx, cy, 4, _white);
  }

  void _wagonLegend(double x, double y, List<List<dynamic>> shots) {
    final n = [0, 0, 0];
    for (final s in shots) {
      final r = (s[1] as num).toInt();
      n[r >= 6 ? 2 : r >= 4 ? 1 : 0] += 1; // shots, not runs
    }
    for (final (i, (l, col)) in [('1s-3s', _ballLine), ('Fours', _blue), ('Sixes', _six)].indexed) {
      _circle(x + 5, y + 8 + i * 20, 5, col);
      _text('$l ${n[i]}', _inter(12, 500, _muted), x + 16, y + 1 + i * 20);
    }
  }

  void _batter(Map<String, dynamic> g, bool wicket) {
    const x = _gx, w = _gw;
    final shots = _rows(g['shots']);
    final hasWheel = shots.isNotEmpty;
    final k = (g['career'] as Map?)?.cast<String, dynamic>();
    const bodyH = 236.0;
    final h = 58 + bodyH + (k != null ? 76 : 0) + 38;
    final y = _bottom - h;
    _panel(x, y, w, h);
    var yy = y + _head(x, y, w, g);
    final lw = hasWheel ? w - 300 : w;
    var ly = yy + 16;
    if (wicket) {
      _text(g['how'], _grot(24, 700, _red), x + 24, ly, lw - 48);
      ly += 34;
      final parts = [
        if ('${g['bowler'] ?? ''}'.isNotEmpty) 'Bowler ${g['bowler']}',
        if ('${g['fow'] ?? ''}'.isNotEmpty) 'Fall of wicket ${g['fow']}',
      ].join('   ·   ');
      _text(parts, _inter(14, 500, _muted), x + 24, ly, lw - 48);
      ly += 26;
    } else {
      _text('${g['team']} · ${g['how']}', _inter(14, 500, _muted), x + 24, ly, lw - 48);
      ly += 26;
    }
    final mix = _nums(g['mix']);
    final tiles = [('Fours', g['fours']), ('Sixes', g['sixes']), ('Strike rate', g['sr']), ('Dot balls', mix.isEmpty ? 0 : mix[0])];
    final tw = (lw - 48) / tiles.length;
    for (final (i, (l, v)) in tiles.indexed) {
      final tx = x + 24 + i * tw + (i > 0 ? 4 : 0);
      _rect(tx, ly, tw - 4, 56, _g50, 8);
      _text(v, _grot(22, 700, _ink), tx + 12, ly + 8, tw - 24);
      _text(l, _inter(11, 600, _muted), tx + 12, ly + 35, tw - 24);
    }
    ly += 72;
    _lab('How the runs came', x + 24, ly);
    _mixBar(x + 24, ly + 18, lw - 48, mix);
    ly += 62;
    if (!wicket) {
      _lab('Ball by ball', x + 24, ly);
      _ballStrip(x + 24, ly + 14, lw - 48, _nums(g['byBall']));
    } else if ('${g['broke'] ?? ''}'.isNotEmpty) {
      _text('Partnership broken: ${g['broke']}', _inter(14, 600, _ink), x + 24, ly + 4, lw - 48);
    }
    if (hasWheel) {
      const wx = x + w - 300;
      _rect(wx, yy, 1, bodyH, _faint);
      _lab('Wagon wheel', wx + 20, yy + 14);
      final r = math.min(86.0, (bodyH - 40) / 2);
      _wagon(wx + 20 + r, yy + 34 + r, r, shots);
      _wagonLegend(wx + 40 + 2 * r, yy + 50, shots);
    }
    yy += bodyH;
    if (k != null) {
      _rect(x, yy, w, 1, _faint);
      _lab('For the club', x + 24, yy + 12);
      final items = [
        ('Matches', k['matches']),
        ('Runs', k['runs']),
        ('Average', k['avg']),
        ('Strike rate', k['sr']),
        ('Best', k['best']),
        ('50s / 100s', '${k['fifties']} / ${k['hundreds']}'),
      ];
      final cw = (w - 48) / items.length;
      for (final (i, (l, v)) in items.indexed) {
        _text(v, _grot(20, 700, _ink), x + 24 + i * cw, yy + 30, cw - 10);
        _text(l, _inter(11, 500, _muted), x + 24 + i * cw, yy + 54, cw - 10);
      }
      yy += 76;
    }
    if (g['foot'] is List) {
      _foot(x, yy, w, g['foot'], '', true);
    } else {
      _foot(x, yy, w, wicket ? g['teamScore'] : g['team'], wicket ? '' : 'Runs ${g['runs']} · Balls ${g['balls']}', wicket);
    }
    c.restore();
  }

  void _mixBar(double x, double y, double w, List<num> mix) {
    const cols = [Color(0xFFC9D6D0), Color(0xFF7FC2A6), Color(0xFF3E9B7A), Color(0xFF157A5C), _blue, _six];
    const names = ['Dots', '1s', '2s', '3s', '4s', '6s'];
    final total = mix.fold<num>(0, (a, b) => a + b);
    if (total == 0) return;
    c.save();
    c.clipRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x, y, w, 14), const Radius.circular(7)));
    var bx = x;
    for (var i = 0; i < mix.length && i < cols.length; i++) {
      final bw = w * mix[i] / total;
      _rect(bx, y, bw, 14, cols[i]);
      bx += bw;
    }
    c.restore();
    var lx = x;
    for (var i = 0; i < mix.length && i < cols.length; i++) {
      if (mix[i] == 0) continue;
      _circle(lx + 5, y + 28, 5, cols[i]);
      lx += 14 + _text('${names[i]} ${mix[i]}', _inter(12, 500, _muted), lx + 14, y + 21) + 14;
    }
  }

  void _ballStrip(double x, double y, double w, List<num> balls) {
    final n = balls.length;
    if (n == 0) return;
    // A long innings (80+ balls) packs tighter instead of losing its end.
    final gap = n > 60 ? 1.0 : 2.0, bw = math.min(12.0, (w - (n - 1) * gap) / n);
    for (var i = 0; i < n; i++) {
      final r = balls[i];
      final col = r >= 6 ? _six : r >= 4 ? _blue : r > 0 ? const Color(0xFF3E9B7A) : const Color(0xFFC9D6D0);
      final h = r >= 6 ? 26.0 : r >= 4 ? 22.0 : r > 0 ? 10.0 + r * 3 : 6.0;
      _rect(x + i * (bw + gap), y + 26 - h, bw, h, col, math.min(2, bw / 2));
    }
  }

  void _summary(Map<String, dynamic> g) {
    const x = 170.0, w = 940.0, rowH = 88.0;
    final inns = _maps(g['innings']);
    final pom = '${g['pom'] ?? ''}';
    final h = 66 + inns.length * rowH + (pom.isEmpty ? 0 : 60) + 38;
    final y = _bottom - h;
    _panel(x, y, w, h);
    c.drawRect(
        Rect.fromLTWH(x, y, w, 66),
        Paint()
          ..shader = const LinearGradient(colors: [_g700, _g900])
              .createShader(Rect.fromLTWH(x, y, w, 66)));
    final (bg, fg) = _tagColors('summary');
    final tagStyle = _inter(13, 700, fg, 1);
    final tw = _w(g['tag'], tagStyle);
    _rect(x + 24, y + 18, tw + 22, 30, bg, 6);
    _textC(g['tag'], tagStyle, x + 35, y + 33);
    final sw = _w(g['sub'], _inter(14, 500, _soft));
    _textC(g['sub'], _inter(14, 500, _soft), x + w - 24 - sw, y + 33);
    _textC(g['title'], _grot(26, 700, _white), x + 24 + tw + 22 + 16, y + 33, w - tw - sw - 120);
    var yy = y + 66;
    for (final (i, r) in inns.indexed) {
      if (i > 0) _rect(x, yy, w, 1, _faint);
      _text(r['team'], _inter(16, 600, _ink), x + 24, yy + 14, 210);
      final scw = _text(r['score'], _grot(32, 700, _ink), x + 24, yy + 36);
      _text(r['overs'], _inter(14, 500, _muted), x + 24 + scw + 8, yy + 50);
      const c1 = x + 270, c2 = x + 600, cw = 300.0;
      for (final (j, b) in _rows(r['bat']).indexed) {
        _text(b[0], _inter(15, 500, _ink), c1, yy + 18 + j * 28, cw - 100);
        final bw = _w(b[1], _inter(15, 700, _ink));
        _text(b[1], _inter(15, 700, _ink), c1 + cw - 20 - bw, yy + 18 + j * 28);
      }
      _rect(c2 - 20, yy + 14, 1, rowH - 28, _faint);
      for (final (j, b) in _rows(r['bowl']).indexed) {
        _text(b[0], _inter(15, 500, _ink), c2, yy + 18 + j * 28, cw - 100);
        final bw = _w(b[1], _inter(15, 700, _ink));
        _text(b[1], _inter(15, 700, _ink), x + w - 24 - bw, yy + 18 + j * 28);
      }
      yy += rowH;
    }
    if (pom.isNotEmpty) {
      _rect(x, yy, w, 60, _hi);
      _rect(x, yy, w, 1, const Color(0xFFF1E2B5));
      _circle(x + 46, yy + 30, 20, _gold);
      final ini = pom.trim().split(RegExp(r'\s+')).take(2).map((s) => s[0]).join().toUpperCase();
      _textM(ini, _inter(14, 700, _g900), x + 46, yy + 30);
      _lab('Player of the match', x + 80, yy + 12);
      _text(pom, _grot(19, 700, _ink), x + 80, yy + 28, w - 110);
      yy += 60;
    }
    _foot(x, yy, w, g['foot'], '', true);
    c.restore();
  }
}
