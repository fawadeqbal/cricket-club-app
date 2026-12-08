/* Score strip for the camera page: the same drawing as the app's
 * OverlayPainter (lib/live/overlay.dart), ported to Canvas 2D.
 *
 *   Strip.draw(ctx, data, { strip: true, popups: true })
 *
 * draws onto a 1280 x 720 canvas (scale the context first for other sizes).
 * `data` is OverlayData.toJson() from the app:
 *   { title, club, team, teamShort, score, wickets, overs,
 *     striker: {name, runs, balls} | null, nonStriker: ...,
 *     bowlerName, bowlerFigures, bowlerOvers, thisOver: ['4','1wd','W'],
 *     ballsPerOver, equation, rates, ticker,
 *     popup: {kind: 'four'|'six'|'wicket', title, sub} | null,
 *     card: {isResult, head, headScore, headSub, leftLabel, rightLabel,
 *            left: [[name, figure, sub]], right: [...], foot, footSub} | null }
 */
(function (root) {
  'use strict';

  var K = {
    g900: '#0B3D2E', g700: '#0F5C46', g50: '#EFF7F3', ink: '#13201B', muted: '#53625C',
    line: '#D9E1DC', pale: '#CFE7DC', four: '#1F5FD1', six: '#C2570C', red: '#C62828',
    green: '#1B7F47', gold: '#F6C453', night: '#13201B', grey: '#C9D6D0', extraBg: '#FFF1D6',
    extraLine: '#E9C98A', ballLine: '#B9C6C0', dark: 'rgba(11,26,20,0.78)', white: '#FFFFFF'
  };
  var W = 1280, H = 720;

  function inter(size, weight) { return weight + ' ' + size + 'px Inter, system-ui, sans-serif'; }
  function grot(size, weight) { return weight + ' ' + size + 'px "Space Grotesk", Inter, sans-serif'; }

  function initials(name) {
    var p = String(name || '').trim().split(/\s+/).filter(Boolean);
    if (!p.length) return '?';
    if (p.length === 1) return p[0].slice(0, 2).toUpperCase();
    return (p[0][0] + p[1][0]).toUpperCase();
  }

  // Shortens [t] with an ellipsis to fit [max] pixels in the current font.
  function fit(c, t, max) {
    t = String(t == null ? '' : t);
    if (!(max > 0)) return '';
    if (c.measureText(t).width <= max) return t;
    var lo = 0, hi = t.length;
    while (lo < hi) {
      var mid = (lo + hi + 1) >> 1;
      if (c.measureText(t.slice(0, mid) + '…').width <= max) lo = mid; else hi = mid - 1;
    }
    return lo ? t.slice(0, lo).replace(/\s+$/, '') + '…' : '';
  }

  function spaced(c, s) { if ('letterSpacing' in c) c.letterSpacing = s ? s + 'px' : '0px'; }

  function measure(c, t, font, spacing) {
    c.font = font; spaced(c, spacing || 0);
    var w = c.measureText(String(t)).width;
    spaced(c, 0);
    return w;
  }

  // Text with its top-left at x, y. Returns the drawn width.
  function text(c, t, font, color, x, y, max, spacing) {
    c.font = font; spaced(c, spacing || 0);
    var s = fit(c, t, max || 2000);
    c.fillStyle = color; c.textBaseline = 'top'; c.textAlign = 'left';
    c.fillText(s, x, y);
    var w = c.measureText(s).width;
    spaced(c, 0);
    return w;
  }
  // Text vertically centred on cy.
  function textC(c, t, font, color, x, cy, max, spacing) {
    c.font = font; spaced(c, spacing || 0);
    var s = fit(c, t, max || 2000);
    c.fillStyle = color; c.textBaseline = 'middle'; c.textAlign = 'left';
    c.fillText(s, x, cy + 1);
    var w = c.measureText(s).width;
    spaced(c, 0);
    return w;
  }
  // Text centred on cx, cy.
  function textM(c, t, font, color, cx, cy) {
    c.font = font; spaced(c, 0);
    c.fillStyle = color; c.textBaseline = 'middle'; c.textAlign = 'center';
    c.fillText(String(t), cx, cy + 1);
    c.textAlign = 'left';
  }

  function rr(c, x, y, w, h, r) {
    c.beginPath();
    if (c.roundRect) c.roundRect(x, y, w, h, r || 0);
    else {
      r = Math.min(r || 0, w / 2, h / 2);
      c.moveTo(x + r, y); c.arcTo(x + w, y, x + w, y + h, r); c.arcTo(x + w, y + h, x, y + h, r);
      c.arcTo(x, y + h, x, y, r); c.arcTo(x, y, x + w, y, r); c.closePath();
    }
  }
  function rect(c, x, y, w, h, color, r) { rr(c, x, y, w, h, r || 0); c.fillStyle = color; c.fill(); }
  function circle(c, x, y, r, color, stroke) {
    c.beginPath(); c.arc(x, y, r, 0, Math.PI * 2);
    if (stroke) { c.strokeStyle = color; c.lineWidth = 1; c.stroke(); } else { c.fillStyle = color; c.fill(); }
  }
  function shadowed(c, x, y, w, h, r) {
    c.save();
    c.shadowColor = 'rgba(0,0,0,0.35)'; c.shadowBlur = 16; c.shadowOffsetY = 4;
    rect(c, x, y, w, h, 'rgba(0,0,0,0.6)', r);
    c.restore();
  }
  function clip(c, x, y, w, h, r) { c.save(); rr(c, x, y, w, h, r); c.clip(); }

  // ---------------------------------------------------------------- top chips
  function top(c, d) {
    var liveW = measure(c, '● LIVE', inter(14, 700), 0.8);
    rect(c, 32, 24, liveW + 24, 31, K.red, 6);
    textC(c, '● LIVE', inter(14, 700), K.white, 44, 24 + 15.5, 2000, 0.8);
    if (d.title) {
      c.font = inter(14, 600);
      var t = fit(c, d.title, 520), tw = c.measureText(t).width;
      var x = 32 + liveW + 24 + 8;
      rect(c, x, 24, tw + 24, 31, K.dark, 6);
      textC(c, t, inter(14, 600), K.white, x + 12, 24 + 15.5);
    }
    if (d.club) {
      c.font = inter(13, 600);
      var ct = fit(c, d.club, 300), cw = c.measureText(ct).width;
      var w = cw + 12 + 28 + 8 + 6, x2 = W - 32 - w;
      rect(c, x2, 24, w, 40, K.dark, 20);
      circle(c, x2 + 6 + 14, 44, 14, K.white);
      textM(c, initials(d.club), inter(11, 700), K.g700, x2 + 20, 44);
      textC(c, ct, inter(13, 600), K.white, x2 + 6 + 28 + 8, 44);
    }
  }

  // ---------------------------------------------------------------- strip
  var STRIP_TOP = H - 24 - 106;

  function ball(c, label, x, y, maxRight) {
    label = String(label);
    var isW = label.indexOf('W') >= 0, four = label === '4', six = label === '6';
    var extra = !isW && /(wd|nb|b|lb)/.test(label);
    var bg = isW ? K.red : four ? K.four : six ? K.six : extra ? K.extraBg : K.white;
    var fg = (isW || four || six) ? K.white : K.ink;
    var w = Math.max(28, measure(c, label, inter(13, 700)) + 12);
    if (x + w > maxRight) return 0;
    rect(c, x, y, w, 28, bg, 14);
    if (!(isW || four || six)) {
      rr(c, x + 0.5, y + 0.5, w - 1, 27, 13.5);
      c.strokeStyle = extra ? K.extraLine : K.ballLine; c.lineWidth = 1; c.stroke();
    }
    textM(c, label, inter(13, 700), fg, x + w / 2, y + 14);
    return w;
  }

  function strip(c, d) {
    var left = 32, right = 1248, t = STRIP_TOP, h = 76;
    shadowed(c, left, t, right - left, 106, 10);
    clip(c, left, t, right - left, 106, 10);

    // team
    var x = left;
    rect(c, x, t, 310, h, K.g900);
    circle(c, x + 38, t + h / 2, 22, K.white);
    textM(c, d.teamShort || initials(d.team), inter(15, 700), K.g700, x + 38, t + h / 2);
    text(c, String(d.team || '').toUpperCase(), inter(13, 700), K.pale, x + 72, t + 12, 220, 1.5);
    var sw = text(c, (d.score || 0) + '/' + (d.wickets || 0), grot(36, 700), K.white, x + 72, t + 32);
    text(c, (d.overs || '0') + ' ov', inter(16, 500), K.pale, x + 72 + sw + 6, t + 46, 310 - 72 - sw - 16);
    x += 310;

    // batters
    rect(c, x, t, 270, h, K.white);
    function batter(b, on, cy) {
      if (!b) return;
      var bx = x + 16;
      if (on) {
        c.beginPath(); c.moveTo(bx, cy - 6); c.lineTo(bx + 8, cy); c.lineTo(bx, cy + 6); c.closePath();
        c.fillStyle = K.six; c.fill();
        bx += 12;
      }
      var rx = x + 270 - 16 - 40;
      textC(c, '(' + (b.balls || 0) + ')', inter(13, 400), K.muted, rx + 4, cy);
      var runs = String(b.runs || 0), rw = measure(c, runs, grot(20, 700));
      textC(c, runs, grot(20, 700), K.ink, rx - rw, cy);
      textC(c, b.name, inter(16, on ? 700 : 500), K.ink, bx, cy, rx - rw - 8 - bx);
    }
    batter(d.striker, true, t + 25);
    batter(d.nonStriker, false, t + 52);
    x += 270;
    rect(c, x, t, 1, h, K.line);

    // bowler
    rect(c, x, t, 200, h, K.g50);
    text(c, 'BOWLER', inter(11, 700), K.muted, x + 16, t + 11, 2000, 1.1);
    text(c, d.bowlerName || '', inter(16, 600), K.ink, x + 16, t + 27, 170);
    if (d.bowlerFigures) {
      var fw = text(c, d.bowlerFigures, grot(20, 700), K.ink, x + 16, t + 49);
      text(c, '(' + (d.bowlerOvers || '') + ')', inter(13, 500), K.muted, x + 16 + fw + 6, t + 53);
    }
    x += 200;
    rect(c, x, t, 1, h, K.line);

    // this over
    var eqW = 210, overW = right - eqW - x;
    rect(c, x, t, overW, h, K.white);
    text(c, 'THIS OVER', inter(11, 700), K.muted, x + 16, t + 13, 2000, 1.1);
    var bx = x + 16, all = d.thisOver || [];
    var labels = all.length > 7 ? all.slice(all.length - 7) : all;
    for (var i = 0; i < labels.length; i++) bx += ball(c, labels[i], bx, t + 32, x + overW - 8) + 6;
    var legal = all.filter(function (l) { l = String(l); return l.indexOf('wd') < 0 && l.indexOf('nb') < 0; }).length;
    for (var j = legal; j < (d.ballsPerOver || 6) && bx + 28 <= x + overW - 8; j++) {
      circle(c, bx + 14, t + 46, 13.5, K.ballLine, true);
      bx += 34;
    }
    x += overW;

    // equation
    rect(c, x, t, eqW, h, K.g700);
    text(c, d.equation || '', grot(18, 700), K.white, x + 16, t + 21, eqW - 24);
    text(c, d.rates || '', inter(13, 500), K.pale, x + 16, t + 46, eqW - 24);

    // ticker
    rect(c, left, t + h, right - left, 30, K.night);
    var brand = 'Scored live with Club Manager', bw = measure(c, brand, inter(13, 500));
    textC(c, brand, inter(13, 500), K.grey, right - 16 - bw, t + h + 15);
    textC(c, d.ticker || '', inter(13, 600), K.gold, left + 16, t + h + 15, right - left - 48 - bw);
    c.restore();
  }

  // ---------------------------------------------------------------- pop-up
  function popup(c, p) {
    var y = STRIP_TOP - 12 - 68, h = 68;
    var color = p.kind === 'six' ? K.six : p.kind === 'wicket' ? K.red : K.four;
    var word = p.kind === 'six' ? 'SIX' : p.kind === 'wicket' ? 'WICKET' : 'FOUR';
    var tagText = measure(c, word, grot(40, 700));
    var hasCircle = p.kind !== 'wicket';
    var tagW = 24 + (hasCircle ? 52 + 12 : 0) + tagText + 24;
    c.font = inter(20, 700); var title = fit(c, p.title, 640), tw = c.measureText(title).width;
    c.font = inter(15, 500); var sub = fit(c, p.sub, 640), sw = c.measureText(sub).width;
    var bodyW = Math.max(360, Math.max(tw, sw) + 40);
    shadowed(c, 32, y, tagW + bodyW, h, 10);
    clip(c, 32, y, tagW + bodyW, h, 10);
    rect(c, 32, y, tagW, h, color);
    var x = 32 + 24;
    if (hasCircle) {
      circle(c, x + 26, y + h / 2, 26, K.white);
      textM(c, p.kind === 'six' ? '6' : '4', grot(34, 700), color, x + 26, y + h / 2);
      x += 52 + 12;
    }
    textC(c, word, grot(40, 700), K.white, x, y + h / 2);
    rect(c, 32 + tagW, y, bodyW, h, K.white);
    text(c, title, inter(20, 700), K.ink, 32 + tagW + 20, y + 12);
    text(c, sub, inter(15, 500), K.muted, 32 + tagW + 20, y + 41);
    c.restore();
  }

  // ---------------------------------------------------------------- innings break / result
  function card(c, k) {
    var left = 32, right = 1248, bottom = 696, headH = 64, footH = 48;
    var rows = Math.min(3, Math.max(1, Math.max((k.left || []).length, (k.right || []).length)));
    var bodyH = 14 + 18 + rows * 32 + 10;
    var t = bottom - footH - bodyH - headH;
    shadowed(c, left, t, right - left, bottom - t, 12);
    clip(c, left, t, right - left, bottom - t, 12);

    rect(c, left, t, right - left, headH, k.isResult ? K.night : K.g900);
    var chipT = k.isResult ? 'RESULT' : 'INNINGS BREAK';
    var chipW = measure(c, chipT, inter(14, 700), 0.8);
    rect(c, left + 24, t + headH / 2 - 16, chipW + 24, 32, k.isResult ? K.green : K.gold, 6);
    textC(c, chipT, inter(14, 700), k.isResult ? K.white : K.ink, left + 36, t + headH / 2, 2000, 0.8);
    var hx = left + 24 + chipW + 24 + 14;
    if (k.isResult) {
      textC(c, k.head, grot(30, 700), K.gold, hx, t + headH / 2, 760);
      var hs = measure(c, k.headSub || '', inter(16, 600));
      textC(c, k.headSub || '', inter(16, 600), K.grey, right - 24 - hs, t + headH / 2);
    } else {
      textC(c, k.head, inter(18, 600), K.pale, hx, t + headH / 2, 520);
      var subW = measure(c, k.headSub || '', inter(18, 500));
      var scW = measure(c, k.headScore || '', grot(40, 700));
      textC(c, k.headSub || '', inter(18, 500), K.pale, right - 24 - subW, t + headH / 2 + 4);
      textC(c, k.headScore || '', grot(40, 700), K.white, right - 24 - subW - 8 - scW, t + headH / 2);
    }

    var by = t + headH, mid = (left + right) / 2;
    rect(c, left, by, right - left, bodyH, K.white);
    rect(c, mid, by, 1, bodyH, K.line);
    function column(x0, x1, label, list) {
      text(c, label || '', inter(11, 700), K.muted, x0 + 24, by + 15, 2000, 1.1);
      var y = by + 38;
      for (var i = 0; i < (list || []).length && i < 3; i++) {
        var r = list[i];
        var sw2 = measure(c, r[2] || '', inter(14, 400));
        text(c, r[2] || '', inter(14, 400), K.muted, x1 - 24 - sw2, y + 5);
        var fw2 = measure(c, r[1] || '', grot(20, 700));
        var fx = x1 - 24 - 64 - fw2;
        text(c, r[1] || '', grot(20, 700), K.ink, fx, y + 3);
        text(c, r[0] || '', inter(17, i === 0 ? 700 : 500), K.ink, x0 + 24, y + 3, fx - x0 - 40);
        y += 32;
      }
    }
    column(left, mid, k.leftLabel, k.left);
    if (k.isResult && k.right && k.right.length) {
      var cx = mid + 24, cy = by + bodyH / 2;
      circle(c, cx + 32, cy, 32, '#DCEFE6');
      textM(c, initials(k.right[0][0]), inter(20, 700), K.g700, cx + 32, cy);
      text(c, k.rightLabel || '', inter(11, 700), '#8A5200', cx + 80, cy - 29, 2000, 1.1);
      text(c, k.right[0][0], grot(24, 700), K.ink, cx + 80, cy - 8, right - cx - 110);
    } else if (!k.isResult) {
      column(mid, right, k.rightLabel, k.right);
    }

    var fy = bottom - footH;
    rect(c, left, fy, right - left, footH, K.night);
    var fs = measure(c, k.footSub || '', inter(15, 600));
    textC(c, k.footSub || '', inter(15, 600), K.grey, right - 24 - fs, fy + footH / 2);
    textC(c, k.foot || '', grot(20, 700), K.gold, left + 24, fy + footH / 2, right - left - 72 - fs);
    c.restore();
  }

  function draw(c, d, opt) {
    opt = opt || {};
    if (!d) return;
    // Like the app: with the strip switched off nothing is drawn at all.
    if (opt.strip === false) return;
    top(c, d);
    if (d.card) card(c, d.card);
    else {
      strip(c, d);
      if (opt.popups !== false && d.popup) popup(c, d.popup);
    }
  }

  var Strip = { W: W, H: H, draw: draw, initials: initials };
  if (typeof module !== 'undefined' && module.exports) module.exports = Strip;
  else root.Strip = Strip;
})(this);
