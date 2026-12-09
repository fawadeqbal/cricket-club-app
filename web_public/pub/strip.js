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
 *            left: [[name, figure, sub]], right: [...], foot, footSub} | null,
 *     pre: {head, sub, toss, startsAt (ms), link, qr: ['0110…'],
 *           teams: [{name, short, players: ['Bilal Ahmed (c)']}, …]} | null,
 *     moment: {kind: 'bat'|'bowl'|'pair', word, badge, title, sub} | null,
 *     overSummary: {over, runs, balls: ['1','4','W'], line} | null }
 *
 * `pre` (starting soon), `moment` and `overSummary` are drawn here only, not
 * yet by the app's OverlayPainter. opt.now (ms) sets the clock for the
 * countdown; the camera page redraws every second while `pre` shows.
 *
 * Fans, from the scorer's app in `data`:
 *   fans: {viewers: bool, reactions: bool, comments: 'all'|'picked'|'off'},
 *   shout: {name, text} | null          (a comment the scorer picked)
 *   poll: {question, hint, options: ['Lions', 'Eagles'], since, until?} | null
 * and from Facebook through the server in opt.fans (live_cameras.fans):
 *   {viewers, peak, reactions, comments, latest: [{id, name, text, at}],
 *    top: [{name, n}], poll: {counts: [..], votes}}
 * opt.bubbles: [{t0 (ms), kind: 'like'|'love', x}] reactions floating up.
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
  function top(c, d, fans) {
    var liveW = measure(c, '● LIVE', inter(14, 700), 0.8);
    rect(c, 32, 24, liveW + 24, 31, K.red, 6);
    textC(c, '● LIVE', inter(14, 700), K.white, 44, 24 + 15.5, 2000, 0.8);
    var x = 32 + liveW + 24 + 8;
    var set = d.fans || {};
    if (set.viewers !== false && fans && fans.viewers != null) {
      var vt = fmt(fans.viewers) + (d.pre ? ' waiting' : ' watching');
      var vw = measure(c, vt, inter(14, 600));
      rect(c, x, 24, 12 + 18 + 6 + vw + 12, 31, K.dark, 6);
      eye(c, x + 12 + 9, 24 + 15.5);
      textC(c, vt, inter(14, 600), K.white, x + 12 + 18 + 6, 24 + 15.5);
      x += 12 + 18 + 6 + vw + 12 + 8;
    }
    if (d.title) {
      c.font = inter(14, 600);
      var t = fit(c, d.title, 520), tw = c.measureText(t).width;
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
  function popup(c, p, maxRight) {
    var y = STRIP_TOP - 12 - 68, h = 68;
    var color = p.kind === 'six' ? K.six : p.kind === 'wicket' ? K.red : K.four;
    var word = p.kind === 'six' ? 'SIX' : p.kind === 'wicket' ? 'WICKET' : 'FOUR';
    var tagText = measure(c, word, grot(40, 700));
    var hasCircle = p.kind !== 'wicket';
    var tagW = 24 + (hasCircle ? 52 + 12 : 0) + tagText + 24;
    var room = Math.min(640, (maxRight || 1248) - 32 - tagW - 40);
    c.font = inter(20, 700); var title = fit(c, p.title, room), tw = c.measureText(title).width;
    c.font = inter(15, 500); var sub = fit(c, p.sub, room), sw = c.measureText(sub).width;
    var bodyW = Math.min(room + 40, Math.max(360, Math.max(tw, sw) + 40));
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
    return t;
  }


  // ---------------------------------------------------------------- milestone
  var MOMENT = { bat: '#9A6B00', bowl: K.red, pair: K.g700 };

  // Same place and shape as the pop-up: a coloured tag with a badge and a
  // word, then the player and the numbers.
  function moment(c, m, maxRight) {
    var y = STRIP_TOP - 12 - 68, h = 68;
    var color = MOMENT[m.kind] || K.g700;
    var word = String(m.word || '');
    var wordFont = grot(word.length > 12 ? 28 : 34, 700);
    var tagW = 22 + 50 + 12 + measure(c, word, wordFont) + 22;
    var room = Math.min(600, (maxRight || 1248) - 32 - tagW - 44);
    c.font = inter(20, 600); var title = fit(c, m.title, room), tw = c.measureText(title).width;
    c.font = inter(15, 500); var sub = fit(c, m.sub, room), sw = c.measureText(sub).width;
    var bodyW = Math.min(room + 44, Math.max(300, Math.max(tw, sw) + 44));
    shadowed(c, 32, y, tagW + bodyW, h, 10);
    clip(c, 32, y, tagW + bodyW, h, 10);
    rect(c, 32, y, tagW, h, color);
    var x = 32 + 22;
    circle(c, x + 25, y + h / 2, 25, K.white);
    var badge = String(m.badge || ''), bs = 24;
    while (bs > 12 && measure(c, badge, grot(bs, 700)) > 40) bs -= 2;
    textM(c, badge, grot(bs, 700), color, x + 25, y + h / 2);
    textC(c, word, wordFont, K.white, x + 50 + 12, y + h / 2);
    rect(c, 32 + tagW, y, bodyW, h, K.white);
    text(c, title, inter(20, 600), K.ink, 32 + tagW + 22, y + 12);
    text(c, sub, inter(15, 500), K.muted, 32 + tagW + 22, y + 41);
    c.restore();
  }

  // ---------------------------------------------------------------- end of over
  var OVER_W = 400;

  function overSummary(c, o) {
    var w = OVER_W, x = 1248 - w, pad = 18, h = 14 + 16 + 10 + 34 + 10 + 18 + 14;
    var y = STRIP_TOP - 12 - h;
    c.save();
    c.shadowColor = 'rgba(0,0,0,0.3)'; c.shadowBlur = 24; c.shadowOffsetY = 8;
    rect(c, x, y, w, h, 'rgba(11,61,46,0.96)', 12);
    c.restore();
    text(c, 'END OF OVER ' + (o.over || ''), inter(12, 700), K.pale, x + pad, y + 16, 2000, 1.2);
    var rw = measure(c, o.runs || '', grot(20, 700));
    text(c, o.runs || '', grot(20, 700), K.white, x + w - pad - rw, y + 12);
    // Balls, newest kept when they don't all fit.
    var all = (o.balls || []).map(String), sizes = [], total = 0, first = all.length;
    for (var i = all.length - 1; i >= 0; i--) {
      var bw = Math.max(34, measure(c, all[i], inter(14, 700)) + 14);
      if (total + bw + (total ? 8 : 0) > w - 2 * pad) break;
      total += bw + (total ? 8 : 0); sizes[i] = bw; first = i;
    }
    var bx = x + pad, by = y + 14 + 16 + 10;
    for (var j = first; j < all.length; j++) {
      var l = all[j], isW = l.indexOf('W') >= 0, four = l === '4', six = l === '6';
      var extra = !isW && /(wd|nb|b|lb)/.test(l);
      var bg = isW ? K.red : four ? K.four : six ? K.six : extra ? K.extraBg : K.white;
      rect(c, bx, by, sizes[j], 34, bg, 17);
      textM(c, l, inter(14, 700), (isW || four || six) ? K.white : K.ink, bx + sizes[j] / 2, by + 17);
      bx += sizes[j] + 8;
    }
    text(c, o.line || '', inter(14, 500), K.pale, x + pad, by + 34 + 10, w - 2 * pad);
  }

  // ---------------------------------------------------------------- starting soon
  function two(n) { return (n < 10 ? '0' : '') + n; }

  // "04:32", "1:04:32", or the day and time when it's more than 12 hours off.
  function countdown(startsAt, now) {
    var ms = (startsAt || 0) - now;
    if (!startsAt || ms <= 0) return { label: 'First ball', big: 'Any minute' };
    if (ms > 12 * 3600 * 1000) {
      var d = new Date(startsAt);
      var days = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
      var hh = d.getHours() % 12 || 12;
      return { label: 'First ball', big: days[d.getDay()] + ' ' + hh + ':' + two(d.getMinutes()) + (d.getHours() < 12 ? ' AM' : ' PM') };
    }
    var s = Math.ceil(ms / 1000), h = Math.floor(s / 3600), m = Math.floor((s % 3600) / 60);
    return { label: 'First ball in', big: (h ? h + ':' + two(m) : two(m)) + ':' + two(s % 60) };
  }

  function qrCode(c, rows, x, y, size) {
    rect(c, x, y, size, size, K.white, 8);
    rr(c, x + 0.5, y + 0.5, size - 1, size - 1, 7.5); c.strokeStyle = K.line; c.lineWidth = 1; c.stroke();
    var n = rows.length; if (!n) return;
    // Whole pixels for each module edge, so the code stays sharp.
    var cell = (size - 12) / n, off = 6;
    function at(i) { return Math.round(off + i * cell); }
    c.fillStyle = K.ink;
    for (var r = 0; r < n; r++) {
      var row = rows[r];
      for (var k = 0; k < row.length; k++) {
        if (row.charAt(k) === '1') c.fillRect(x + at(k), y + at(r), at(k + 1) - at(k), at(r + 1) - at(r));
      }
    }
  }

  function pre(c, p, now) {
    c.fillStyle = 'rgba(8,24,18,0.55)'; c.fillRect(0, 0, W, H);
    var left = 140, w = 1000, pad = 32, t = 84;
    var teams = p.teams || [];
    var rows = 0;
    for (var i = 0; i < teams.length; i++) rows = Math.max(rows, Math.ceil(Math.min(12, (teams[i].players || []).length) / 2));
    rows = Math.max(rows, 1);
    var headH = 112, tossH = p.toss ? 44 : 0, xiH = 18 + 34 + 10 + rows * 24 + 16, qr = (p.qr || []).length > 0;
    var footH = qr ? 144 : 56, total = headH + tossH + xiH + footH;
    c.save();
    c.shadowColor = 'rgba(0,0,0,0.35)'; c.shadowBlur = 60; c.shadowOffsetY = 20;
    rect(c, left, t, w, total, K.white, 16);
    c.restore();
    clip(c, left, t, w, total, 16);

    // head: teams, format and ground, countdown
    rect(c, left, t, w, headH, K.g900);
    var cd = countdown(p.startsAt, now);
    var bigW = measure(c, cd.big, grot(44, 700)), lblW = measure(c, cd.label, inter(13, 500));
    var rightW = Math.max(bigW, lblW);
    text(c, 'STARTING SOON', inter(13, 700), K.gold, left + pad, t + 22, 2000, 1.5);
    text(c, p.head || '', grot(30, 700), K.white, left + pad, t + 42, w - 2 * pad - rightW - 24);
    text(c, p.sub || '', inter(15, 500), K.pale, left + pad, t + 80, w - 2 * pad - rightW - 24);
    text(c, cd.label, inter(13, 500), K.pale, left + w - pad - lblW, t + 24);
    text(c, cd.big, grot(44, 700), K.white, left + w - pad - bigW, t + 44);
    var y = t + headH;

    if (p.toss) {
      rect(c, left, y, w, tossH, '#EEF5F1');
      var cx = left + pad + 9, cy = y + tossH / 2;
      c.beginPath(); c.arc(cx, cy, 8, 0, Math.PI * 2); c.strokeStyle = K.g700; c.lineWidth = 2; c.stroke();
      c.beginPath(); c.moveTo(cx, cy - 4); c.lineTo(cx, cy + 4); c.moveTo(cx - 4, cy); c.lineTo(cx + 4, cy); c.stroke();
      textC(c, p.toss, inter(16, 600), K.g900, left + pad + 28, cy, w - 2 * pad - 28);
      y += tossH;
    }

    // both XIs
    var colGap = 32, colW = (w - 2 * pad - colGap) / 2;
    var colors = [K.g700, K.four];
    for (var s = 0; s < 2 && s < teams.length; s++) {
      var tm = teams[s], x0 = left + pad + s * (colW + colGap), yy = y + 18;
      circle(c, x0 + 17, yy + 17, 17, colors[s]);
      textM(c, tm.short || initials(tm.name), inter(12, 700), K.white, x0 + 17, yy + 17);
      textC(c, (tm.name || '') + ' XI', grot(20, 700), K.ink, x0 + 44, yy + 17, colW - 44);
      yy += 34 + 10;
      var ps = tm.players || [];
      if (ps.length > 12) ps = ps.slice(0, 11).concat(['and ' + (ps.length - 11) + ' more']);
      if (!ps.length) ps = ['Players to be named'];
      var cellW = (colW - 16) / 2;
      for (var k = 0; k < ps.length; k++) {
        var px = x0 + (k % 2) * (cellW + 16), py = yy + Math.floor(k / 2) * 24;
        text(c, ps[k], inter(15, 400), (tm.players || []).length ? '#2A3A34' : K.muted, px, py + 3, cellW);
      }
    }
    y += xiH;

    // QR for the scorecard, or just the brand
    rect(c, left, y, w, 1, K.line);
    var brand = 'Scored live with Club Manager', bw = measure(c, brand, inter(13, 500));
    if (qr) {
      qrCode(c, p.qr, left + pad, y + 16, 112);
      var tx = left + pad + 112 + 24, room = w - pad - tx;
      var link = String(p.link || '').replace(/^https?:\/\//, '').replace(/\/$/, '');
      text(c, 'Full scorecard on your phone', inter(17, 700), K.ink, tx, y + 26, room - bw - 24);
      textC(c, brand, inter(13, 500), K.muted, left + w - pad - bw, y + 36);
      text(c, 'Scan the code, or open the link:', inter(15, 500), K.muted, tx, y + 56, room);
      text(c, link, inter(16, 600), K.g700, tx, y + 82, room);
    } else {
      textC(c, 'Comment who you think will win', inter(16, 600), K.ink, left + pad, y + footH / 2, w - 2 * pad - bw - 24);
      textC(c, brand, inter(13, 500), K.muted, left + w - pad - bw, y + footH / 2);
    }
    c.restore();
  }


  // ---------------------------------------------------------------- fans
  var FB = '#1877F2', LOVE = '#E0245E';
  var HEART = 'M12 21s-7.5-4.6-9.5-9.2C1.2 8.6 3.3 5 6.8 5c2 0 3.6 1.1 5.2 3 1.6-1.9 3.2-3 5.2-3 3.5 0 5.6 3.6 4.3 6.8C19.5 16.4 12 21 12 21z';
  var THUMB = 'M7 10v11H3V10h4zm2 11h8.5a2 2 0 0 0 2-1.6l1.4-7A2 2 0 0 0 19 10h-5l.8-4.2A1.8 1.8 0 0 0 13 3.6L9 9.5V21z';
  var AVATAR = ['#0F5C46', '#1F5FD1', '#C2570C', '#7A4FB5', '#B8860B', '#C62828'];

  function fmt(n) {
    n = Math.max(0, Math.round(n || 0));
    if (n >= 10000) return (Math.round(n / 100) / 10) + 'k';
    return String(n).replace(/\B(?=(\d{3})+(?!\d))/g, ',');
  }

  function eye(c, cx, cy) {
    c.save();
    c.strokeStyle = K.white; c.lineWidth = 1.8;
    c.beginPath(); c.moveTo(cx - 8, cy);
    c.quadraticCurveTo(cx, cy - 8, cx + 8, cy); c.quadraticCurveTo(cx, cy + 8, cx - 8, cy);
    c.stroke();
    c.beginPath(); c.arc(cx, cy, 2.6, 0, Math.PI * 2); c.stroke();
    c.restore();
  }

  // A 24 x 24 icon path drawn white in a coloured circle.
  function badgeIcon(c, path, color, cx, cy, r, alpha) {
    c.save();
    c.globalAlpha = alpha == null ? 1 : alpha;
    circle(c, cx, cy, r, color);
    if (typeof Path2D !== 'undefined') {
      var s = r * 1.05 / 24;
      c.translate(cx - 12 * s, cy - 12 * s + r * 0.04); c.scale(s, s);
      c.fillStyle = K.white; c.fill(new Path2D(path));
    }
    c.restore();
  }

  function avatar(c, name, cx, cy, r) {
    var n = String(name || ''), h = 0;
    for (var i = 0; i < n.length; i++) h = (h * 31 + n.charCodeAt(i)) >>> 0;
    circle(c, cx, cy, r, AVATAR[h % AVATAR.length]);
    textM(c, n ? initials(n) : '?', inter(Math.round(r * 0.75), 700), K.white, cx, cy);
  }

  // Splits [t] into at most [max] lines of [w] pixels in [font].
  function wrap(c, t, font, w, max) {
    c.font = font;
    var words = String(t || '').replace(/\s+/g, ' ').trim().split(' '), lines = [], cur = '';
    for (var i = 0; i < words.length; i++) {
      var next = cur ? cur + ' ' + words[i] : words[i];
      if (c.measureText(next).width <= w || !cur) cur = next;
      else { lines.push(cur); cur = words[i]; }
      if (lines.length === max) break;
    }
    if (lines.length < max && cur) lines.push(cur);
    var used = lines.join(' ').split(' ').length;
    if (used < words.length && lines.length) lines[lines.length - 1] = fit(c, lines[lines.length - 1] + ' …', w).replace(/ …$/, '…');
    for (var k = 0; k < lines.length; k++) lines[k] = fit(c, lines[k], w);
    return lines;
  }

  function who(n) { return n ? String(n) : 'A fan'; }

  // The comment the scorer picked. Returns its height.
  function shout(c, s, x, y, w) {
    var lines = wrap(c, '\u201C' + String(s.text || '').trim() + '\u201D', grot(22, 600), w - 32 - 44 - 12, 3);
    var bodyH = Math.max(44, 22 + lines.length * 28) + 28, h = 32 + bodyH;
    shadowed(c, x, y, w, h, 14);
    clip(c, x, y, w, h, 14);
    rect(c, x, y, w, h, K.white);
    rect(c, x, y, w, 32, FB);
    text(c, 'FAN SHOUT-OUT', inter(12, 700), K.white, x + 16, y + 10, 2000, 1.2);
    avatar(c, s.name, x + 16 + 22, y + 32 + 14 + 22, 22);
    var tx = x + 16 + 44 + 12;
    text(c, who(s.name), inter(15, 700), K.ink, tx, y + 32 + 14, w - (tx - x) - 16);
    for (var i = 0; i < lines.length; i++) text(c, lines[i], grot(22, 600), K.ink, tx, y + 32 + 14 + 22 + i * 28);
    c.restore();
    return h;
  }

  function pct(n, all) { return all ? Math.round(n * 100 / all) : 0; }

  // The fan poll and its counts so far. Returns its height.
  function poll(c, p, tally, x, y, w) {
    var opts = p.options || [], counts = (tally && tally.counts) || [], votes = (tally && tally.votes) || 0;
    var hint = p.hint ? wrap(c, p.hint, inter(15, 500), w - 40, 2) : [];
    var headH = 14 + 16 + 4 + 30 + hint.length * 20 + 14;
    var bodyH = 16 + opts.length * 40 + 22 + 16, h = headH + bodyH;
    shadowed(c, x, y, w, h, 16);
    clip(c, x, y, w, h, 16);
    rect(c, x, y, w, h, K.white);
    rect(c, x, y, w, headH, K.g900);
    text(c, 'FAN POLL', inter(12, 700), K.gold, x + 20, y + 14, 2000, 1.2);
    text(c, p.question || '', grot(26, 700), K.white, x + 20, y + 14 + 20, w - 40);
    for (var i = 0; i < hint.length; i++) text(c, hint[i], inter(15, 500), K.pale, x + 20, y + 14 + 20 + 34 + i * 20);
    var by = y + headH + 16, colors = [K.g700, K.four, K.six, K.red];
    for (var j = 0; j < opts.length; j++) {
      var n = counts[j] || 0, pc = pct(n, votes) + '%', pw = measure(c, pc, inter(16, 700));
      text(c, (j + 1) + ' · ' + opts[j], inter(16, 700), K.ink, x + 20, by, w - 40 - pw - 12);
      text(c, pc, inter(16, 700), K.ink, x + w - 20 - pw, by);
      rect(c, x + 20, by + 22, w - 40, 12, '#E5ECE8', 6);
      if (votes && n) rect(c, x + 20, by + 22, Math.max(12, (w - 40) * n / votes), 12, colors[j % colors.length], 6);
      by += 40;
    }
    text(c, votes ? fmt(votes) + (votes === 1 ? ' vote' : ' votes') + ' from comments · closes at the innings break'
                  : 'Comment a number to vote', inter(14, 500), K.muted, x + 20, by + 2, w - 40);
    c.restore();
    return h;
  }

  // The newest comments, newest at the bottom, ending at [bottom].
  function feed(c, items, x, bottom, w) {
    var list = (items || []).slice(0, 3).reverse(), cards = [];
    for (var i = 0; i < list.length; i++) {
      var lines = wrap(c, list[i].text, inter(14, 400), w - 24 - 32 - 10, 2);
      cards.push({ it: list[i], lines: lines, h: 20 + 19 + lines.length * 19 });
    }
    var y = bottom;
    for (var k = cards.length - 1; k >= 0; k--) y -= cards[k].h + (k < cards.length - 1 ? 8 : 0);
    for (var j = 0; j < cards.length; j++) {
      var cd = cards[j], alpha = [0.55, 0.8, 1][3 - cards.length + j];
      c.save(); c.globalAlpha = alpha;
      rect(c, x, y, w, cd.h, j === cards.length - 1 ? K.white : 'rgba(255,255,255,0.94)', 12);
      avatar(c, cd.it.name, x + 12 + 16, y + 10 + 16, 16);
      text(c, who(cd.it.name), inter(14, 700), K.ink, x + 12 + 32 + 10, y + 10, w - 66);
      for (var l = 0; l < cd.lines.length; l++) text(c, cd.lines[l], inter(14, 400), K.ink, x + 12 + 32 + 10, y + 10 + 19 + l * 19);
      c.restore();
      y += cd.h + 8;
    }
  }

  // Reaction count, with hearts and likes floating up from it.
  var PILL_Y = 424;
  function reactions(c, fans, bubbles, now, topY) {
    var t = fmt(fans.reactions) + (fans.reactions === 1 ? ' reaction' : ' reactions');
    var tw = measure(c, t, inter(13, 700));
    var x = 1248 - tw - 20;
    for (var i = 0; i < (bubbles || []).length; i++) {
      var b = bubbles[i], p = (now - b.t0) / 2600;
      if (p < 0 || p > 1) continue;
      var r = 17 + 6 * p, cy = PILL_Y - 10 - p * (PILL_Y - 10 - topY - r), cx = 1248 - 40 - (b.x || 0) * 60 + Math.sin(p * 6 + (b.x || 0) * 3) * 8;
      badgeIcon(c, b.kind === 'love' ? HEART : THUMB, b.kind === 'love' ? LOVE : FB, cx, cy, r, p < 0.7 ? 1 : (1 - p) / 0.3);
    }
    rect(c, x, PILL_Y, tw + 20, 28, K.dark, 14);
    textC(c, t, inter(13, 700), K.white, x + 10, PILL_Y + 14);
  }

  // At the innings break and the end: how many watched, and the poll result.
  function fansCard(c, d, fans, x, bottom, w) {
    var stats = [];
    if (fans.peak != null) stats.push([fmt(fans.peak), 'peak viewers']);
    if (fans.reactions != null) stats.push([fmt(fans.reactions), 'reactions']);
    if (fans.comments != null) stats.push([fmt(fans.comments), 'comments']);
    var top = (fans.top || []).filter(function (f) { return f && f.name; }).slice(0, 3);
    var p = d.poll, tally = fans.poll, result = '';
    if (p && tally && tally.votes) {
      var best = 0;
      for (var i = 1; i < (p.options || []).length; i++) if ((tally.counts[i] || 0) > (tally.counts[best] || 0)) best = i;
      result = pct(tally.counts[best] || 0, tally.votes) + '% say ' + p.options[best] + ' · ' + fmt(tally.votes) + ' votes';
    }
    if (!stats.length && !result) return;
    var headH = 70, h = headH + (stats.length ? 16 + 30 + 18 + 8 : 8) + (top.length ? 24 + top.length * 26 + 4 : 0) + (result ? 44 : 0) + 8;
    var y = bottom - h;
    shadowed(c, x, y, w, h, 16);
    clip(c, x, y, w, h, 16);
    rect(c, x, y, w, h, K.white);
    rect(c, x, y, w, headH, FB);
    text(c, d.card && d.card.isResult ? 'FANS TODAY' : 'FANS SO FAR', inter(12, 700), K.white, x + 24, y + 14, 2000, 1.2);
    text(c, 'Thank you for watching', grot(24, 700), K.white, x + 24, y + 32, w - 48);
    var yy = y + headH + 16, colW = (w - 48) / Math.max(1, stats.length);
    for (var s = 0; s < stats.length; s++) {
      text(c, stats[s][0], grot(24, 700), K.ink, x + 24 + s * colW, yy, colW - 8);
      text(c, stats[s][1], inter(12, 500), K.muted, x + 24 + s * colW, yy + 30, colW - 8);
    }
    yy += stats.length ? 30 + 18 + 8 : 0;
    if (top.length) {
      text(c, 'TOP FANS', inter(11, 700), K.muted, x + 24, yy + 6, 2000, 1.1);
      yy += 24;
      for (var k = 0; k < top.length; k++) {
        var cnt = top[k].n + (top[k].n === 1 ? ' comment' : ' comments'), cw = measure(c, cnt, inter(14, 500));
        text(c, cnt, inter(14, 500), K.muted, x + w - 24 - cw, yy + 4);
        text(c, top[k].name, inter(15, 600), K.ink, x + 24, yy + 3, w - 48 - cw - 12);
        yy += 26;
      }
      yy += 4;
    }
    if (result) {
      rect(c, x, yy + 4, w, 1, K.line);
      text(c, 'Fan poll: ' + result, inter(15, 600), K.g900, x + 24, yy + 16, w - 48);
    }
    c.restore();
  }

  // Everything from the fans that goes over the play: shout-out and poll on
  // the right, comments on the left, reactions floating up on the right.
  function fanLayer(c, d, opt) {
    var fans = opt.fans || {}, set = d.fans || {}, now = opt.now || Date.now();
    var y = 80;
    if (d.shout && d.shout.text) y += shout(c, d.shout, 1248 - 440, y, 440) + 12;
    if (d.poll && !d.poll.until && (d.poll.options || []).length) y += poll(c, d.poll, fans.poll, 1248 - 460, y, 460) + 12;
    if (set.comments === 'all') {
      // The newest comments, gone again three minutes after they were written.
      var fresh = (fans.latest || []).filter(function (it) {
        var at = it.at ? Date.parse(it.at) : NaN;
        return isNaN(at) || now - at < 180000;
      });
      if (fresh.length) feed(c, fresh, 32, STRIP_TOP - 12 - 68 - 16, 420);
    }
    if (set.reactions !== false && fans.reactions != null && y < PILL_Y - 40) reactions(c, fans, opt.bubbles, now, Math.max(y, 160));
  }

  function draw(c, d, opt) {
    opt = opt || {};
    if (!d) return;
    // Like the app: with the strip switched off nothing is drawn at all.
    if (opt.strip === false) return;
    if (d.pre) {
      pre(c, d.pre, opt.now || Date.now());
      top(c, d, opt.fans);
      return;
    }
    top(c, d, opt.fans);
    if (d.card) {
      var cardTop = card(c, d.card);
      if (opt.fans) fansCard(c, d, opt.fans, 1248 - 420, cardTop - 16, 420);
    } else {
      fanLayer(c, d, opt);
      strip(c, d);
      if (opt.popups !== false) {
        // The over summary sits on the right; the pop-up or milestone on the
        // left keeps clear of it.
        if (d.overSummary) overSummary(c, d.overSummary);
        var maxRight = d.overSummary ? 1248 - OVER_W - 16 : 1248;
        if (d.popup) popup(c, d.popup, maxRight);
        else if (d.moment) moment(c, d.moment, maxRight);
      }
    }
  }

  var Strip = { W: W, H: H, draw: draw, initials: initials, countdown: countdown, fmt: fmt };
  if (typeof module !== 'undefined' && module.exports) module.exports = Strip;
  else root.Strip = Strip;
})(this);
