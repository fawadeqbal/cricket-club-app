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
 *     overSummary: {over, runs, balls: ['1','4','W'], line} | null,
 *     graphic: {kind: 'batting'|'bowling'|'over'|'projected'|'chase'|
 *               'predictor'|'partnership'|'batter'|'wicket'|'summary',
 *               tag, title, score, ...} | null }
 *
 * `graphic` is a full card the scorer put on (lib/live/graphics.dart). It
 * sits above the strip, which stays on, and pop-ups wait while it shows.
 *
 * `pre` (starting soon), `moment` and `overSummary` are drawn here only, not
 * yet by the app's OverlayPainter. opt.now (ms) sets the clock for the
 * countdown; the camera page redraws every second while `pre` shows.
 *
 * The top shows only the club and an eye with the viewer count (from 1 up),
 * on the right; Facebook's player shows LIVE itself. `title` is not drawn.
 *
 * Fans, from the scorer's app in `data`. Reactions show only when
 * reactions === true, the comment feed only when comments === 'all', and the
 * fan stats at the break only with one of those or a finished poll:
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
    g900: '#0B3D2E', g700: '#0F5C46', g50: '#EFF7F3', ink: '#13201B', muted: '#3F4D47',
    line: '#D9E1DC', pale: '#CFE7DC', four: '#1F5FD1', six: '#C2570C', red: '#C62828',
    green: '#1B7F47', gold: '#F6C453', night: '#13201B', grey: '#C9D6D0', extraBg: '#FFF1D6',
    extraLine: '#E9C98A', ballLine: '#B9C6C0', dark: 'rgba(11,26,20,0.78)', white: '#FFFFFF'
  };
  var W = 1280, H = 720;

  // The relay's studio draws with @napi-rs/canvas, which picks the wrong
  // face out of a family with many weights (thin italics instead of Medium),
  // so the studio registers each weight as its own family ("Inter 500") and
  // calls Strip.weightFamilies(). Browsers keep the plain family.
  var byWeight = false;
  function inter(size, weight) {
    if (byWeight) {
      var w = Math.min(900, Math.max(400, Math.round(weight / 100) * 100));
      return weight + ' ' + size + 'px "Inter ' + w + '", Inter, sans-serif';
    }
    return weight + ' ' + size + 'px Inter, system-ui, sans-serif';
  }
  function grot(size, weight) {
    if (byWeight) {
      var w = weight >= 600 ? 700 : 500;
      return weight + ' ' + size + 'px "Space Grotesk ' + w + '", "Inter ' + w + '", sans-serif';
    }
    return weight + ' ' + size + 'px "Space Grotesk", Inter, sans-serif';
  }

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
  // Logos by address, each loaded once. Null until it has loaded, and where
  // there are no browser images (the relay's studio): initials show then.
  // The storage sends them with CORS, so the canvas stays fit to stream.
  var LOGOS = {};
  function logo(url) {
    if (!url || typeof Image === 'undefined') return null;
    var im = LOGOS[url];
    if (!im) {
      im = LOGOS[url] = new Image();
      im.crossOrigin = 'anonymous';
      im.src = url;
    }
    return im.complete && im.naturalWidth > 0 ? im : null;
  }

  // A round badge: the logo, whole on white, once it has loaded; until
  // then [ini] (initials) in [fg] on [bg]. One badge for every logo drawn.
  function badge(c, cx, cy, r, ini, url, bg, fg) {
    var im = logo(url);
    if (!im) {
      circle(c, cx, cy, r, bg);
      textM(c, ini, inter(Math.round(r * (String(ini).length > 2 ? 0.62 : 0.8)), 800), fg, cx, cy);
      return;
    }
    circle(c, cx, cy, r, K.white);
    var box = r * 1.6, k = Math.min(box / im.naturalWidth, box / im.naturalHeight);
    var w = im.naturalWidth * k, h = im.naturalHeight * k;
    c.save();
    c.beginPath(); c.arc(cx, cy, r, 0, Math.PI * 2); c.clip();
    c.drawImage(im, cx - w / 2, cy - h / 2, w, h);
    c.restore();
    circle(c, cx, cy, r, K.line, true);
  }

  function shadowed(c, x, y, w, h, r) {
    c.save();
    c.shadowColor = 'rgba(0,0,0,0.35)'; c.shadowBlur = 16; c.shadowOffsetY = 4;
    rect(c, x, y, w, h, 'rgba(0,0,0,0.6)', r);
    c.restore();
  }
  function clip(c, x, y, w, h, r) { c.save(); rr(c, x, y, w, h, r); c.clip(); }

  // ---------------------------------------------------------------- top chips
  // The club, and an eye with the viewer count (no words), on the right.
  // The top-left stays empty: Facebook's player puts its own back arrow and
  // LIVE badge there, so a LIVE of ours would sit under them twice.
  function top(c, d, fans) {
    var y = 24, h = 30, right = W - 32;
    if (d.club) {
      c.font = inter(13, 600);
      var ct = fit(c, d.club, 220), cw = c.measureText(ct).width;
      var bw = 4 + 24 + 8 + cw + 12, x2 = right - bw;
      rect(c, x2, y, bw, h, GLASS, 15);
      badge(c, x2 + 4 + 12, y + h / 2, 12, initials(d.club), d.clubLogo, K.white, K.g700);
      textC(c, ct, inter(13, 600), K.white, x2 + 4 + 24 + 8, y + h / 2);
      right = x2 - 8;
    }
    var set = d.fans || {};
    if (set.viewers !== false && fans && fans.viewers > 0) {
      var vt = fmt(fans.viewers), vw = measure(c, vt, inter(14, 700));
      var w = 12 + 18 + 7 + vw + 12, x = right - w;
      rect(c, x, y, w, h, GLASS, 8);
      eye(c, x + 12 + 9, y + h / 2);
      textC(c, vt, inter(14, 700), K.white, x + 12 + 18 + 7, y + h / 2);
    }
  }

  var GLASS = 'rgba(10,20,16,0.80)';

  // ---------------------------------------------------------------- motion
  // Like a TV broadcast, banners don't just appear: they wipe in, settle,
  // and wipe out again. A Stage remembers when each one came and went; the
  // camera page keeps one and redraws about 30 times a second while
  // anything moves (Stage.busy). Without a Stage everything is drawn still.
  function clamp01(x) { return x < 0 ? 0 : x > 1 ? 1 : x; }
  function seg(t, a, b) { return clamp01((t - a) / (b - a)); }
  function easeOut(x) { return 1 - Math.pow(1 - x, 3); }
  function easeIn(x) { return x * x * x; }
  function back(x) {
    if (x <= 0) return 0;
    if (x >= 1) return 1;
    var k = 1.70158;
    return 1 + (k + 1) * Math.pow(x - 1, 3) + k * Math.pow(x - 1, 2);
  }
  function zoom(c, cx, cy, s, f) {
    if (s <= 0.001) return;
    c.save(); c.translate(cx, cy); c.scale(s, s); c.translate(-cx, -cy); f(); c.restore();
  }
  var STILL = { t: 1e9, out: -1 };
  var ENTER = 1300, EXIT = 480, BALL_POP = 650, SCORE_POP = 1000;

  function Stage() {
    this.slots = {}; this.leaving = [];
    this.ballKey = null; this.ballAt = -1e9; this.scoreKey = null; this.scoreAt = -1e9;
  }
  // Notes what is on screen now. A banner that goes away wipes out; one that
  // replaces another waits for the old one to leave first.
  Stage.prototype.update = function (d, opt, now) {
    var gfx = !!d && !d.pre && !!d.graphic && opt.strip !== false;
    var live = !!d && !d.pre && !d.card && opt.strip !== false, pops = live && opt.popups !== false && !gfx;
    var want = {
      banner: pops && d.popup ? ['popup', d.popup] : pops && d.moment ? ['moment', d.moment] : null,
      over: pops && d.overSummary ? ['over', d.overSummary] : null,
      shout: live && d.shout && d.shout.text ? ['shout', d.shout] : null,
      poll: live && d.poll && !d.poll.until && (d.poll.options || []).length ? ['poll', d.poll] : null,
      card: d && d.card && opt.strip !== false ? ['card', d.card] : null,
      graphic: gfx ? ['graphic', d.graphic] : null
    };
    for (var slot in want) {
      var w = want[slot], cur = this.slots[slot] || null;
      // A graphic that only changes its numbers stays put.
      var key = !w ? null : slot === 'graphic' ? 'graphic' + w[1].kind : w[0] + JSON.stringify(w[1]);
      if (cur && w && cur.key === key) { cur.v = w[1]; continue; }
      if (cur ? cur.key === key : !w) continue;
      var delay = 0;
      if (cur && slot !== 'card') {
        this.leaving.push({ slot: slot, kind: cur.kind, v: cur.v, at: cur.at, out: Math.max(now, cur.at), y: cur.y });
        if (w) delay = Math.max(0, cur.at - now) + EXIT * 0.75;
      }
      this.slots[slot] = w ? { kind: w[0], v: w[1], key: key, at: now + delay } : null;
    }
    if (d && !d.pre && !d.card) {
      var n = (d.thisOver || []).length, bk = (d.overs || '') + '|' + n;
      if (this.ballKey !== null && bk !== this.ballKey && n) this.ballAt = now;
      this.ballKey = bk;
      var sk = (d.score || 0) + '/' + (d.wickets || 0);
      if (this.scoreKey !== null && sk !== this.scoreKey) this.scoreAt = now;
      this.scoreKey = sk;
    }
    this.leaving = this.leaving.filter(function (l) { return now - l.out < EXIT; });
  };
  Stage.prototype.anim = function (slot, now) {
    var s = this.slots[slot];
    return s ? { t: now - s.at, out: -1 } : STILL;
  };
  // True while something is still moving.
  Stage.prototype.busy = function (now) {
    if (this.leaving.length) return true;
    if (now - this.ballAt < BALL_POP || now - this.scoreAt < SCORE_POP) return true;
    for (var k in this.slots) if (this.slots[k] && now - this.slots[k].at < ENTER) return true;
    return false;
  };

  // ---------------------------------------------------------------- strip
  var STRIP_TOP = H - 24 - 106;

  // Where a pop-up, milestone or over summary of height [h] sits: just above
  // the strip, or on the score screen in the lane under the board (see SS).
  function bannerY(h, lane) { return lane != null ? lane : STRIP_TOP - 12 - h; }
  // Left and right edges for them: the strip's, or the board's on the lane.
  function bannerX(lane) { return lane != null ? SS.x : 32; }
  function bannerRight(lane) { return lane != null ? SS.x + SS.w : 1248; }

  // One ball chip, [s] times its normal 28px size; returns its width.
  function ball(c, label, x, y, maxRight, s) {
    label = String(label); s = s || 1;
    var isW = label.indexOf('W') >= 0, four = label === '4', six = label === '6';
    var more = label.charAt(0) === '+';
    var extra = !isW && !more && /(wd|nb|b|lb)/.test(label);
    var bg = isW ? K.red : four ? K.four : six ? K.six : extra ? K.extraBg : more ? K.g50 : K.white;
    var fg = (isW || four || six) ? K.white : more ? K.muted : K.ink;
    var size = 28 * s, font = inter(13 * s, 700);
    var w = Math.max(size, measure(c, label, font) + 12 * s);
    if (x + w > maxRight + 0.5) return 0;
    rect(c, x, y, w, size, bg, size / 2);
    if (!(isW || four || six)) {
      rr(c, x + 0.5, y + 0.5, w - 1, size - 1, size / 2 - 0.5);
      c.strokeStyle = extra ? K.extraLine : K.ballLine; c.lineWidth = 1; c.stroke();
    }
    textM(c, label, font, fg, x + w / 2, y + size / 2);
    return w;
  }

  // Fits an over's balls into [avail] px. Wides and no-balls can stretch an
  // over to 10 or more balls, so the chips shrink first, and past that the
  // oldest fold into a "+n" chip: the newest ball is always on screen.
  function fitBalls(c, labels, avail, gap) {
    var scales = [1, 0.86, 0.74];
    function cw(l, s) { return Math.max(28 * s, measure(c, String(l), inter(13 * s, 700)) + 12 * s); }
    function total(ls, s, lead) {
      var t = lead ? cw(lead, s) + gap * s : 0;
      ls.forEach(function (l, i) { t += cw(l, s) + (i ? gap * s : 0); });
      return t;
    }
    for (var k = 0; k < scales.length; k++) if (total(labels, scales[k]) <= avail) return { s: scales[k], hidden: 0 };
    var s = scales[scales.length - 1];
    for (var h = 1; h < labels.length; h++) if (total(labels.slice(h), s, '+' + h) <= avail) return { s: s, hidden: h };
    return { s: s, hidden: Math.max(0, labels.length - 1) };
  }

  // Draws [labels] from [x], centred on [cy], within [avail] px. Returns the
  // x after the last chip and the scale used.
  function ballRow(c, labels, x, cy, avail, gap, last) {
    var f = fitBalls(c, labels, avail, gap), s = f.s, bx = x, end = x + avail;
    if (f.hidden) bx += ball(c, '+' + f.hidden, bx, cy - 14 * s, end, s) + gap * s;
    var shown = labels.slice(f.hidden);
    for (var i = 0; i < shown.length; i++) {
      var w = i === shown.length - 1 && last ? last(shown[i], bx, s) : ball(c, shown[i], bx, cy - 14 * s, end, s);
      bx += w + gap * s;
    }
    return { x: bx, s: s };
  }

  function strip(c, d, an) {
    an = an || { ball: 1e9, score: 1e9 };
    var left = 32, right = 1248, t = STRIP_TOP, h = 76;
    shadowed(c, left, t, right - left, 106, 10);
    clip(c, left, t, right - left, 106, 10);

    // team
    var x = left;
    rect(c, x, t, 310, h, K.g900);
    circle(c, x + 38, t + h / 2, 22, K.white);
    textM(c, d.teamShort || initials(d.team), inter(15, 700), K.g700, x + 38, t + h / 2);
    text(c, String(d.team || '').toUpperCase(), inter(13, 700), K.pale, x + 72, t + 12, 220, 1.5);
    // When the score changes it glows gold for a moment and a gold line
    // runs under it.
    var scoreText = (d.score || 0) + '/' + (d.wickets || 0);
    var sw = text(c, scoreText, grot(36, 700), K.white, x + 72, t + 32);
    if (an.score < SCORE_POP) {
      c.save(); c.globalAlpha = 1 - easeIn(seg(an.score, 200, SCORE_POP));
      text(c, scoreText, grot(36, 700), K.gold, x + 72, t + 32);
      c.restore();
      c.save(); c.globalAlpha = 1 - seg(an.score, 650, SCORE_POP);
      rect(c, x + 72, t + h - 7, sw * easeOut(seg(an.score, 80, 420)), 3, K.gold, 1.5);
      c.restore();
    }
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
    var all = (d.thisOver || []).map(String);
    var legal = all.filter(function (l) { return l.indexOf('wd') < 0 && l.indexOf('nb') < 0; }).length;
    var row = ballRow(c, all, x + 16, t + 46, overW - 24, 6, an.ball < BALL_POP ? function (lb, bx, s) {
      // The ball just bowled pops in with a ring around it.
      var bw0 = Math.max(28 * s, measure(c, lb, inter(13 * s, 700)) + 12 * s), bcx = bx + bw0 / 2;
      var ring = seg(an.ball, 120, BALL_POP);
      if (ring > 0 && ring < 1) {
        c.save(); c.globalAlpha = 1 - ring; c.strokeStyle = K.gold; c.lineWidth = 2;
        c.beginPath(); c.arc(bcx, t + 46, 14 * s + ring * 14, 0, Math.PI * 2); c.stroke(); c.restore();
      }
      var drawn = 0;
      zoom(c, bcx, t + 46, back(seg(an.ball, 0, 340)), function () { drawn = ball(c, lb, bx, t + 46 - 14 * s, x + overW - 8, s); });
      return drawn || bw0;
    } : null);
    // Empty slots for the legal balls still to come, while there is room.
    var bx = row.x, rs = row.s;
    for (var j = legal; j < (d.ballsPerOver || 6) && bx + 28 * rs <= x + overW - 8; j++) {
      circle(c, bx + 14 * rs, t + 46, 13.5 * rs, K.ballLine, true);
      bx += 34 * rs;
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
  // A lower-third banner: the coloured tag wipes in from the left edge, the
  // white panel slides out from behind it, the badge pops and the words
  // rise into place, then a shine runs across the tag. Going out, the panel
  // slides back in and the tag wipes away to the left.
  function banner(c, g, a) {
    var x0 = g.x != null ? g.x : 32, y = g.y, h = g.h, t = a.t, out = a.out;
    var tagP = easeOut(seg(t, 0, 300)), bodyP = easeOut(seg(t, 200, 620)), textP = easeOut(seg(t, 430, 820));
    if (out >= 0) {
      bodyP *= 1 - easeIn(seg(out, 0, 260));
      textP *= 1 - seg(out, 0, 150);
      tagP *= 1 - easeIn(seg(out, 170, EXIT));
    }
    if (tagP <= 0.001) return;
    var visTag = g.tagW * tagP, visBody = g.bodyW * bodyP;
    shadowed(c, x0, y, visTag + visBody, h, 10);
    clip(c, x0, y, visTag + visBody, h, 10);
    if (visBody > 0.5) {
      var bx = x0 + visTag + visBody - g.bodyW;
      rect(c, bx, y, g.bodyW, h, K.white);
      if (textP > 0) {
        c.save(); c.globalAlpha = textP; c.translate((1 - textP) * 16, 0);
        g.body(bx);
        c.restore();
      }
    }
    var tx = x0 - g.tagW + visTag;
    rect(c, tx, y, g.tagW, h, g.color);
    g.tag(tx, out >= 0 ? STILL : a);
    var sp = seg(t, 700, 1250);
    if (out < 0 && sp > 0 && sp < 1) {
      var sx = tx - 60 + (g.tagW + 120) * easeOut(sp);
      c.save(); c.beginPath(); c.rect(tx, y, g.tagW, h); c.clip();
      c.globalAlpha = Math.sin(Math.PI * sp) * 0.35; c.fillStyle = K.white;
      c.beginPath(); c.moveTo(sx - 22, y + h); c.lineTo(sx + 6, y); c.lineTo(sx + 30, y); c.lineTo(sx + 2, y + h); c.closePath(); c.fill();
      c.restore();
    }
    c.restore();
  }

  function popup(c, p, maxRight, a, lane) {
    a = a || STILL;
    var h = 68, y = bannerY(h, lane);
    var color = p.kind === 'six' ? K.six : p.kind === 'wicket' ? K.red : K.four;
    var word = p.kind === 'six' ? 'SIX' : p.kind === 'wicket' ? 'WICKET' : 'FOUR';
    var tagText = measure(c, word, grot(40, 700));
    var hasCircle = p.kind !== 'wicket';
    var tagW = 24 + (hasCircle ? 52 + 12 : 0) + tagText + 24;
    var room = Math.min(640, (maxRight || 1248) - bannerX(lane) - tagW - 40);
    c.font = inter(20, 700); var title = fit(c, p.title, room), tw = c.measureText(title).width;
    c.font = inter(15, 500); var sub = fit(c, p.sub, room), sw = c.measureText(sub).width;
    var bodyW = Math.min(room + 40, Math.max(360, Math.max(tw, sw) + 40));
    banner(c, {
      x: bannerX(lane), y: y, h: h, color: color, tagW: tagW, bodyW: bodyW,
      tag: function (tx, a) {
        var x = tx + 24, wp = easeOut(seg(a.t, 260, 600));
        if (hasCircle) {
          zoom(c, x + 26, y + h / 2, back(seg(a.t, 200, 560)), function () {
            circle(c, x + 26, y + h / 2, 26, K.white);
            textM(c, p.kind === 'six' ? '6' : '4', grot(34, 700), color, x + 26, y + h / 2);
          });
          x += 52 + 12;
        }
        c.save(); c.globalAlpha = wp;
        textC(c, word, grot(40, 700), K.white, x, y + h / 2 + (1 - wp) * 18);
        c.restore();
      },
      body: function (bx) {
        text(c, title, inter(20, 700), K.ink, bx + 20, y + 12);
        text(c, sub, inter(15, 500), K.muted, bx + 20, y + 41);
      }
    }, a);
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
  var MOMENT = { bat: '#9A6B00', bowl: K.red, pair: K.g700, intro: '#1F3C88', team: '#1F7A8C', alert: '#7A4FB5' };

  // Same place and shape as the pop-up: a coloured tag with a badge and a
  // word, then the player and the numbers.
  function moment(c, m, maxRight, a, lane) {
    a = a || STILL;
    var h = 68, y = bannerY(h, lane);
    var color = MOMENT[m.kind] || K.g700;
    var word = String(m.word || '');
    var wordFont = grot(word.length > 12 ? 28 : 34, 700);
    var tagW = 22 + 50 + 12 + measure(c, word, wordFont) + 22;
    var room = Math.min(600, (maxRight || 1248) - bannerX(lane) - tagW - 44);
    c.font = inter(20, 600); var title = fit(c, m.title, room), tw = c.measureText(title).width;
    c.font = inter(15, 500); var sub = fit(c, m.sub, room), sw = c.measureText(sub).width;
    var bodyW = Math.min(room + 44, Math.max(300, Math.max(tw, sw) + 44));
    var badge = String(m.badge || ''), bs = 24;
    while (bs > 12 && measure(c, badge, grot(bs, 700)) > 40) bs -= 2;
    banner(c, {
      x: bannerX(lane), y: y, h: h, color: color, tagW: tagW, bodyW: bodyW,
      tag: function (tx, a) {
        var x = tx + 22, wp = easeOut(seg(a.t, 260, 600));
        zoom(c, x + 25, y + h / 2, back(seg(a.t, 200, 560)), function () {
          circle(c, x + 25, y + h / 2, 25, K.white);
          textM(c, badge, grot(bs, 700), color, x + 25, y + h / 2);
        });
        c.save(); c.globalAlpha = wp;
        textC(c, word, wordFont, K.white, x + 50 + 12, y + h / 2 + (1 - wp) * 18);
        c.restore();
      },
      body: function (bx) {
        text(c, title, inter(20, 600), K.ink, bx + 22, y + 12);
        text(c, sub, inter(15, 500), K.muted, bx + 22, y + 41);
      }
    }, a);
  }

  // ---------------------------------------------------------------- end of over
  var OVER_W = 400;

  // Rises into place, then the balls of the over pop in one by one and the
  // runs and the line follow. Going out, it sinks and fades.
  function overSummary(c, o, a, lane) {
    a = a || STILL;
    var t = a.t, p = easeOut(seg(t, 0, 420));
    if (a.out >= 0) p *= 1 - easeIn(seg(a.out, 0, EXIT));
    if (p <= 0.001) return;
    var w = OVER_W, x = bannerRight(lane) - w, pad = 18, h = 14 + 16 + 10 + 34 + 10 + 18 + 14;
    var y = bannerY(h, lane);
    c.save();
    c.globalAlpha = p; c.translate(0, (1 - p) * 34);
    c.save();
    c.shadowColor = 'rgba(0,0,0,0.3)'; c.shadowBlur = 24; c.shadowOffsetY = 8;
    rect(c, x, y, w, h, 'rgba(11,61,46,0.96)', 12);
    c.restore();
    text(c, 'END OF OVER ' + (o.over || ''), inter(12, 700), K.pale, x + pad, y + 16, 2000, 1.2);
    var rw = measure(c, o.runs || '', grot(20, 700));
    // Balls, newest kept when they don't all fit.
    var all = (o.balls || []).map(String), sizes = [], total = 0, first = all.length;
    for (var i = all.length - 1; i >= 0; i--) {
      var bw = Math.max(34, measure(c, all[i], inter(14, 700)) + 14);
      if (total + bw + (total ? 8 : 0) > w - 2 * pad) break;
      total += bw + (total ? 8 : 0); sizes[i] = bw; first = i;
    }
    var bx = x + pad, by = y + 14 + 16 + 10;
    for (var j = first; j < all.length; j++) {
      (function (l, bw, bx, k) {
        var isW = l.indexOf('W') >= 0, four = l === '4', six = l === '6';
        var extra = !isW && /(wd|nb|b|lb)/.test(l);
        var bg = isW ? K.red : four ? K.four : six ? K.six : extra ? K.extraBg : K.white;
        zoom(c, bx + bw / 2, by + 17, back(seg(t, 320 + k * 85, 320 + k * 85 + 260)), function () {
          rect(c, bx, by, bw, 34, bg, 17);
          textM(c, l, inter(14, 700), (isW || four || six) ? K.white : K.ink, bx + bw / 2, by + 17);
        });
      })(all[j], sizes[j], bx, j - first);
      bx += sizes[j] + 8;
    }
    var after = 320 + (all.length - first) * 85;
    c.save(); c.globalAlpha = p * easeOut(seg(t, after, after + 320));
    text(c, o.runs || '', grot(20, 700), K.white, x + w - pad - rw, y + 12);
    text(c, o.line || '', inter(14, 500), K.pale, x + pad, by + 34 + 10, w - 2 * pad);
    c.restore();
    c.restore();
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
  // Slides a card in from the right (and out again), fading.
  function slide(c, a, f) {
    var p = easeOut(seg(a.t, 0, 480));
    if (a.out >= 0) p *= 1 - easeIn(seg(a.out, 0, EXIT));
    if (p <= 0.001) return;
    c.save(); c.globalAlpha = p; c.translate((1 - p) * 70, 0); f(); c.restore();
  }

  function fanLayer(c, d, opt) {
    var fans = opt.fans || {}, set = d.fans || {}, now = opt.now || Date.now(), st = opt.stage;
    var y = 80, h1 = 0;
    if (d.shout && d.shout.text) {
      if (st && st.slots.shout) st.slots.shout.y = y;
      slide(c, st ? st.anim('shout', now) : STILL, function () { h1 = shout(c, d.shout, 1248 - 440, y, 440); });
      y += (h1 || 120) + 12;
    }
    if (d.poll && !d.poll.until && (d.poll.options || []).length) {
      if (st && st.slots.poll) st.slots.poll.y = y;
      var h2 = 0;
      slide(c, st ? st.anim('poll', now) : STILL, function () { h2 = poll(c, d.poll, fans.poll, 1248 - 460, y, 460); });
      y += (h2 || 200) + 12;
    }
    if (set.comments === 'all') {
      // The newest comments, gone again three minutes after they were written.
      var fresh = (fans.latest || []).filter(function (it) {
        if (it.hidden) return false; // the scorer hid it on Facebook
        var at = it.at ? Date.parse(it.at) : NaN;
        return isNaN(at) || now - at < 180000;
      });
      if (fresh.length) feed(c, fresh, 32, STRIP_TOP - 12 - 68 - 16, 420);
    }
    if (set.reactions === true && fans.reactions > 0 && y < PILL_Y - 40) reactions(c, fans, opt.bubbles, now, Math.max(y, 160));
  }

  // ---------------------------------------------------------------- graphics
  // Full-size cards the scorer puts on from the app (data.graphic, built by
  // lib/live/graphics.dart): batting and bowling cards, end of over,
  // projected score, chase tracker, win predictor and match summary. They
  // sit above the score strip, which stays on, and pop-ups wait meanwhile.
  var G = { faint: '#EEF2F0', axis: '#C7D1CC', tick: '#8A9691', hi: '#FFF8E4', blue: '#1F5FD1', soft: '#BFE0D2' };
  var GX = 150, GW = 980, GBOTTOM = STRIP_TOP - 14;

  function gTag(k) {
    return ({ bowling: [K.red, K.white], wicket: [K.red, K.white], predictor: [G.blue, K.white], chase: [G.blue, K.white],
      batter: [G.blue, K.white], partnership: ['#7A4FB5', K.white] })[k] || [K.gold, K.g900];
  }

  // The dark header: tag, title and the score on the right. Returns its height.
  function gHead(c, x, y, w, g) {
    var h = 58, col = gTag(g.kind);
    rect(c, x, y, w, h, K.g900);
    var tw = measure(c, g.tag || '', inter(13, 700), 1);
    rect(c, x + 24, y + h / 2 - 15, tw + 22, 30, col[0], 6);
    textC(c, g.tag || '', inter(13, 700), col[1], x + 35, y + h / 2, 2000, 1);
    var right = x + w - 24, sub = g.scoreSub || '';
    var sw = sub ? measure(c, sub, inter(16, 500)) : 0;
    if (sub) textC(c, sub, inter(16, 500), G.soft, right - sw, y + h / 2 + 5);
    var sc = g.score || '', scW = sc ? measure(c, sc, grot(34, 700)) : 0;
    if (sc) textC(c, sc, grot(34, 700), K.white, right - sw - (sub ? 10 : 0) - scW, y + h / 2);
    var tx = x + 24 + tw + 22 + 16;
    textC(c, g.title || '', grot(19, 600), '#DCEFE6', tx, y + h / 2, right - sw - scW - 40 - tx);
    return h;
  }

  function gFoot(c, x, y, w, t, sub, gold) {
    var h = 38;
    rect(c, x, y, w, h, K.night);
    var sw = sub ? measure(c, sub, inter(14, 500)) : 0;
    if (sub) textC(c, sub, inter(14, 500), G.soft, x + w - 24 - sw, y + h / 2);
    if (Array.isArray(t)) gFacts(c, x + 24, y, x + w - 24 - (sw ? sw + 32 : 0), h, t, gold);
    else textC(c, t || '', gold ? grot(17, 700) : inter(14, 500), gold ? K.gold : K.white, x + 24, y + h / 2, w - 72 - sw);
    return h;
  }

  // A broadcast fact strip: LABEL value | LABEL value ... Facts that do not
  // fit are left off whole, never cut. Mirrors _facts in graphics_painter.dart.
  function gFacts(c, x, y, right, h, t, gold) {
    var fx = x;
    for (var i = 0; i < t.length; i++) {
      var l = String(t[i][0]).toUpperCase(), v = String(t[i][1]);
      var lw = measure(c, l, inter(11, 700), 1), cw = lw + 8 + measure(c, v, grot(17, 700));
      if (fx + cw > right) break;
      if (i) rect(c, fx - 14, y + 10, 1, h - 20, 'rgba(255,255,255,0.2)');
      textC(c, l, inter(11, 700), G.soft, fx, y + h / 2 + 1, 2000, 1);
      textC(c, v, grot(17, 700), gold && i === 0 ? K.gold : K.white, fx + lw + 8, y + h / 2);
      fx += cw + 28;
    }
  }

  function gLab(c, t, x, y) { text(c, String(t || '').toUpperCase(), inter(11, 700), K.muted, x, y, 2000, 1.2); }

  // Right-aligned columns: [[header, width]], filled by row callbacks.
  function gCols(c, cols, right, y, vals, font, color) {
    var x = right;
    for (var i = cols.length - 1; i >= 0; i--) {
      var v = vals[i] == null ? '' : String(vals[i]), f = Array.isArray(font) ? font[i] : font;
      var vw = measure(c, v, f);
      text(c, v, f, Array.isArray(color) ? color[i] : color, x - vw, y);
      x -= cols[i];
    }
  }

  function wicketDot(c, x, y) { circle(c, x, y, 5.5, K.white); circle(c, x, y, 4, K.red); }

  // Runs per over as bars; the last over in gold, wickets as red dots.
  // Which over numbers to label under a bar chart: all of a short innings,
  // every other one up to 26 overs, then every 5th. The latest over is always
  // labelled, and a regular label too close to it is dropped (no "4748").
  function overTick(j, n) {
    var step = n <= 12 ? 1 : n <= 26 ? 2 : 5;
    if (j === n - 1) return true;
    var on = step === 1 || (step === 2 ? j % 2 === 0 : j === 0 || (j + 1) % step === 0);
    return on && n - 1 - j >= step / 2;
  }

  function manhattan(c, x, y, w, h, per, wk, overs) {
    per = per || []; var n = Math.max(per.length, overs || 0, 1);
    var max = 6; for (var i = 0; i < per.length; i++) max = Math.max(max, per[i]);
    max = Math.ceil(max / 6) * 6;
    var pl = x + 26, pb = y + h - 16, ph = h - 30, slot = (x + w - pl) / n, bw = Math.max(4, Math.min(28, slot - 4));
    for (var v = 0; v <= max; v += max / 2) {
      var gy = pb - ph * v / max;
      rect(c, pl, gy, x + w - pl, 1, v ? G.faint : G.axis);
      var lw = measure(c, String(v), inter(10, 500));
      text(c, String(v), inter(10, 500), G.tick, pl - 6 - lw, gy - 6);
    }
    for (var j = 0; j < per.length; j++) {
      var bx = pl + j * slot + (slot - bw) / 2, bh = Math.max(per[j] ? 2 : 0, ph * per[j] / max);
      if (bh > 0) rect(c, bx, pb - bh, bw, bh, j === per.length - 1 ? K.gold : (j % 2 ? '#157A5C' : '#3E9B7A'), Math.min(3, bw / 2));
      if ((wk || []).indexOf(j) >= 0) wicketDot(c, bx + bw / 2, pb - bh - 9);
      if (overTick(j, per.length)) textM(c, String(j + 1), inter(10, 500), G.tick, bx + bw / 2, pb + 9);
    }
  }

  function dashed(c, x1, y1, x2, y2, color, width, dash) {
    c.save(); c.setLineDash(dash || [6, 5]); c.strokeStyle = color; c.lineWidth = width || 2;
    c.beginPath(); c.moveTo(x1, y1); c.lineTo(x2, y2); c.stroke(); c.restore();
  }
  function poly(c, pts, color, width) {
    if (pts.length < 2) return;
    c.save(); c.strokeStyle = color; c.lineWidth = width || 3; c.lineJoin = 'round'; c.lineCap = 'round';
    c.beginPath(); c.moveTo(pts[0][0], pts[0][1]);
    for (var i = 1; i < pts.length; i++) c.lineTo(pts[i][0], pts[i][1]);
    c.stroke(); c.restore();
  }
  function area(c, pts, baseY, color) {
    if (pts.length < 2) return;
    c.save(); c.globalAlpha = 0.09; c.fillStyle = color; c.beginPath(); c.moveTo(pts[0][0], baseY);
    for (var i = 0; i < pts.length; i++) c.lineTo(pts[i][0], pts[i][1]);
    c.lineTo(pts[pts.length - 1][0], baseY); c.closePath(); c.fill(); c.restore();
  }
  function niceStep(max) {
    var steps = [10, 20, 25, 40, 50, 100, 200];
    for (var i = 0; i < steps.length; i++) if (max / steps[i] <= 6) return steps[i];
    return 500;
  }

  // Runs (y) by overs (x), for the projected score and the chase tracker.
  // o: {overs, max, lines: [{cum, color, width, fill, wk, end, endRight}],
  //     proj: [{runs, color, label, main}], from: [over, runs], target, powerplay}
  function overChart(c, x, y, w, h, o) {
    var step = niceStep(o.max), max = Math.ceil(o.max / step) * step;
    var pl = x + 40, pt = y + 8, pb = y + h - 34, pr = x + w - (o.rightRoom || 0);
    var X = function (ov) { return pl + (pr - pl) * ov / o.overs; };
    var Y = function (r) { return pb - (pb - pt) * r / max; };
    if (o.powerplay) {
      c.save(); c.globalAlpha = 0.1; rect(c, X(0), pt, X(o.powerplay) - X(0), pb - pt, K.gold); c.restore();
      textM(c, 'Powerplay', inter(11, 500), '#8A6B10', (X(0) + X(o.powerplay)) / 2, pt + 12);
    }
    for (var v = 0; v <= max; v += step) {
      rect(c, pl, Y(v), pr - pl, 1, v ? G.faint : G.axis);
      var lw = measure(c, String(v), inter(11, 500));
      text(c, String(v), inter(11, 500), G.tick, pl - 8 - lw, Y(v) - 7);
    }
    var ostep = o.overs > 30 ? 10 : o.overs > 12 ? 2 : 1;
    for (var ov = 0; ov <= o.overs; ov += ostep) textM(c, String(ov), inter(11, 500), G.tick, X(ov), pb + 12);
    textM(c, 'Overs', inter(11, 500), G.tick, (pl + pr) / 2, pb + 28);
    if (o.target) {
      dashed(c, pl, Y(o.target), pr, Y(o.target), K.red, 1.5);
      text(c, 'Target ' + o.target, inter(12, 700), K.red, pl + 6, Y(o.target) - 18);
    }
    var labels = [];
    (o.proj || []).forEach(function (p) {
      var a = o.from, ex = X(o.overs), ey = Y(p.runs);
      c.save(); c.globalAlpha = p.faint ? 0.55 : 1;
      dashed(c, X(a[0]), Y(a[1]), ex, ey, p.color, p.main ? 3 : 2);
      circle(c, ex, ey, 4.5, p.color);
      c.restore();
      if (p.label) labels.push({ y: ey, t: p.label, main: p.main });
    });
    // Labels right of the chart, nudged apart.
    labels.sort(function (a, b) { return a.y - b.y; });
    var last = -1e9;
    labels.forEach(function (l) {
      var ly = Math.max(l.y, last + 18); last = ly;
      textC(c, l.t, inter(13, l.main ? 700 : 500), K.ink, X(o.overs) + 12, ly, x + w - X(o.overs) - 14);
    });
    (o.lines || []).forEach(function (l) {
      var pts = (l.cum || []).map(function (r, i) { return [X(i), Y(r)]; });
      if (l.fill) area(c, pts, pb, l.color);
      c.save(); c.globalAlpha = l.alpha || 1; poly(c, pts, l.color, l.width || 3); c.restore();
      (l.wk || []).forEach(function (i) { if (pts[i + 1]) wicketDot(c, pts[i + 1][0], pts[i + 1][1]); });
      if (l.end && pts.length) {
        var e = pts[pts.length - 1];
        circle(c, e[0], e[1], 7, K.white); circle(c, e[0], e[1], 5.5, l.color);
        var ew = measure(c, l.end, inter(13, 700));
        text(c, l.end, inter(13, 700), K.ink, l.endRight ? e[0] + 10 : e[0] - 10 - ew, e[1] - 22);
      }
    });
  }

  function gBatting(c, x, w, g) {
    var rows = (g.rows || []).slice(0, 11), rowH = 25;
    var extraH = 26, fowH = g.fow ? 30 : 0;
    var h = 58 + 26 + rows.length * rowH + extraH + (g.dnb ? 24 : 0) + fowH + 38;
    var y = GBOTTOM - h;
    gPanel(c, x, y, w, h);
    var yy = y + gHead(c, x, y, w, g);
    var cols = [56, 50, 44, 44, 64], right = x + w - 24;
    rect(c, x, yy, w, 26, K.g50);
    text(c, 'BATTER', inter(11, 700), K.muted, x + 24, yy + 8, 2000, 1);
    gCols(c, cols, right, yy + 8, ['R', 'B', '4s', '6s', 'SR'], inter(11, 700), K.muted);
    yy += 26;
    rows.forEach(function (r, i) {
      if (r.top) rect(c, x, yy, w, rowH, G.hi);
      if (i) rect(c, x + 24, yy, w - 48, 1, G.faint);
      var name = r.name + (r.out ? '' : r.on ? ' *' : '');
      var nw = text(c, name, inter(15, r.top || r.on ? 700 : 500), K.ink, x + 24, yy + 5, 240);
      text(c, r.how || '', inter(13, 400), K.muted, x + 24 + Math.max(nw, 200) + 16, yy + 7, right - 262 - (x + 24 + Math.max(nw, 200) + 16));
      gCols(c, cols, right, yy + 4, [r.r, r.b, r['4s'], r['6s'], r.sr],
        [grot(17, 700), inter(14, 500), inter(14, 500), inter(14, 500), inter(14, 500)], K.ink);
      yy += rowH;
    });
    rect(c, x + 24, yy, w - 48, 1, G.faint);
    text(c, 'Extras', inter(14, 500), K.muted, x + 24, yy + 6);
    text(c, g.extrasText || '', inter(13, 400), K.muted, x + 240, yy + 7, 400);
    gCols(c, cols, right, yy + 4, [g.extras, '', '', '', ''], grot(17, 700), K.ink);
    yy += extraH;
    if (g.dnb) {
      text(c, 'Did not bat', inter(14, 500), '#8A9691', x + 24, yy + 3);
      text(c, g.dnb, inter(13, 400), '#8A9691', x + 140, yy + 4, w - 164);
      yy += 24;
    }
    if (fowH) {
      rect(c, x, yy, w, 1, G.faint);
      gLab(c, 'Fall of wickets', x + 24, yy + 10);
      text(c, g.fow, inter(13, 400), K.muted, x + 150, yy + 8, w - 174);
      yy += fowH;
    }
    gFoot(c, x, yy, w, g.foot, g.footSub, true);
  }

  function gBowling(c, x, w, g) {
    var rows = (g.rows || []).slice(0, 8), rowH = 27, chartH = 120;
    var h = 58 + 26 + rows.length * rowH + 14 + chartH + 14 + 38;
    var y = GBOTTOM - h;
    gPanel(c, x, y, w, h);
    var yy = y + gHead(c, x, y, w, g);
    var cols = [44, 40, 46, 40, 66, 50, 40, 40, 44, 44], right = x + w - 24;
    rect(c, x, yy, w, 26, K.g50);
    text(c, 'BOWLER', inter(11, 700), K.muted, x + 24, yy + 8, 2000, 1);
    gCols(c, cols, right, yy + 8, ['O', 'M', 'R', 'W', 'ECON', '0s', '4s', '6s', 'WD', 'NB'], inter(11, 700), K.muted);
    yy += 26;
    rows.forEach(function (r, i) {
      if (r.top) rect(c, x, yy, w, rowH, G.hi);
      if (i) rect(c, x + 24, yy, w - 48, 1, G.faint);
      text(c, r.name + (r.on ? ' •' : ''), inter(15, r.top ? 700 : 500), K.ink, x + 24, yy + 6, 380);
      var n = inter(14, 500);
      gCols(c, cols, right, yy + 5, [r.o, r.m, r.r, r.w, r.econ, r.dots, r['4s'], r['6s'], r.wd, r.nb],
        [n, n, n, grot(17, 700), n, n, n, n, n, n], K.ink);
      yy += rowH;
    });
    rect(c, x, yy, w, 1, G.faint);
    yy += 14;
    var cw = 600;
    gLab(c, 'Runs per over', x + 24, yy);
    manhattan(c, x + 16, yy + 16, cw, chartH - 16, g.perOver, g.wkOvers, 0);
    var fx = x + 24 + cw + 24;
    gLab(c, 'Best moments', fx, yy);
    (g.facts || []).forEach(function (f, i) {
      var lw = text(c, f[0] + ' ', inter(14, 400), K.muted, fx, yy + 24 + i * 28);
      text(c, f[1], inter(15, 700), K.ink, fx + lw, yy + 23 + i * 28, x + w - 24 - fx - lw);
    });
    yy += chartH + 14;
    gFoot(c, x, yy, w, g.foot, '● ' + (g.footSub || ''), false);
    // The red dot in the foot.
    var sw = measure(c, '● ' + (g.footSub || ''), inter(14, 500));
    textC(c, '●', inter(14, 500), '#E04848', x + w - 24 - sw, yy + 19);
  }

  function gStats(c, x, y, w, stats, h) {
    var n = Math.max(1, (stats || []).length), cw = w / n;
    rect(c, x, y, w, 1, G.faint);
    (stats || []).forEach(function (s, i) {
      if (i) rect(c, x + i * cw, y + 10, 1, h - 20, G.faint);
      gLab(c, s[0], x + i * cw + 24, y + 12);
      text(c, s[1], grot(20, 700), K.ink, x + i * cw + 24, y + 30, cw - 36);
    });
    return h;
  }

  function gOver(c, x, w, g) {
    // A narrower card on the left, like the TV end-of-over panel.
    w = 640; x = 32;
    var footH = Array.isArray(g.foot) && g.foot.length ? 38 : 0;
    var chartH = 110, h = 58 + 58 + chartH + 12 + 64 + footH;
    var y = GBOTTOM - h;
    gPanel(c, x, y, w, h);
    var yy = y + gHead(c, x, y, w, { kind: 'over', tag: g.tag, title: g.title, score: g.score });
    gLab(c, 'This over', x + 24, yy + 23);
    // The whole row is for the balls (an over with extras can run to 12 or
    // more); the partnership sits with the stats below.
    ballRow(c, (g.balls || []).map(String), x + 120, yy + 29, w - 144, 8);
    yy += 58;
    gLab(c, 'Runs per over', x + 24, yy);
    manhattan(c, x + 16, yy + 14, w - 40, chartH - 14, g.perOver, g.wkOvers, 0);
    yy += chartH + 12;
    gStats(c, x, yy, w, (g.stats || []).concat(g.partnership ? [['Partnership', g.partnership]] : []), 64);
    if (footH) gFoot(c, x, yy + 64, w, g.foot, '', false);
  }

  function gProjected(c, x, w, g) {
    var chartH = 330, h = 58 + 10 + chartH + 38;
    var y = GBOTTOM - h;
    gPanel(c, x, y, w, h);
    var yy = y + gHead(c, x, y, w, g);
    var cum = g.cum || [0], now = cum[cum.length - 1];
    var proj = g.proj || g.projections || [], max = now;
    proj.forEach(function (p) { max = Math.max(max, p.runs); });
    var colors = ['#0F5C46', K.six, G.blue, '#8A9691'];
    // The live score may be part way through an over.
    var sc = parseInt(String(g.score || '0'), 10) || now, ov = cum.length - 1;
    var part = sc !== now ? ov + 0.5 : ov;
    var line = cum.slice(); if (sc !== now) line = line.concat([sc]);
    overChart(c, x + 16, yy + 10, w - 32, chartH, {
      overs: g.overs || 20, max: max * 1.08, powerplay: g.powerplay, rightRoom: 170, from: [part, sc],
      lines: [{ cum: line, color: '#0F5C46', fill: true, wk: g.wkOvers, end: g.score }],
      proj: proj.map(function (p, i) {
        return { runs: p.runs, color: p.main ? '#0F5C46' : colors[i] || '#8A9691', label: p.runs + ' ' + p.label, main: p.main };
      })
    });
    gFoot(c, x, y + h - 38, w, g.foot, '● wicket', false);
    var sw = measure(c, '● wicket', inter(14, 500));
    textC(c, '●', inter(14, 500), '#E04848', x + w - 24 - sw, y + h - 19);
  }

  function gChase(c, x, w, g) {
    var chartH = 330, h = 58 + 10 + chartH + 38;
    var y = GBOTTOM - h;
    gPanel(c, x, y, w, h);
    var yy = y + gHead(c, x, y, w, g);
    var ch = g.chase || {}, fi = g.first || {}, cum = ch.cum || [0];
    var sc = parseInt(String(g.score || '0'), 10), ov = cum.length - 1, now = cum[cum.length - 1];
    var line = cum.slice(); if (sc !== now) line = line.concat([sc]);
    var part = sc !== now ? ov + 0.5 : ov, max = Math.max(g.target || 0, g.projection || 0, fi.score || 0);
    var sideW = 250, cw = w - sideW;
    overChart(c, x + 16, yy + 10, cw - 16, chartH, {
      overs: g.overs || 20, max: max * 1.08, rightRoom: 110, from: [part, sc], target: g.target,
      lines: [
        { cum: fi.cum, color: '#8A9691', width: 2.5, alpha: 0.9, end: String(fi.team || '').split(' ')[0] + ' ' + (fi.score || '') },
        { cum: line, color: G.blue, fill: true, wk: ch.wkOvers, end: g.score }
      ],
      proj: [
        { runs: g.target, color: K.red, faint: true },
        { runs: g.projection, color: G.blue, label: g.projection + ' at this rate', main: true }
      ]
    });
    var sx = x + cw;
    rect(c, sx, yy, 1, chartH + 10, G.faint);
    var sy = yy + 16;
    (g.side || []).forEach(function (s) {
      if (s[0]) { gLab(c, s[0], sx + 20, sy); sy += 18; }
      var big = /^[0-9.\-]+$/.test(s[1]);
      var col = s[0] === 'At this rate' ? (g.reaches ? K.green : K.red) : !s[0] ? (g.ahead >= 0 ? K.green : K.red) : K.ink;
      text(c, s[1], big ? grot(26, 700) : grot(16, 700), col, sx + 20, sy, sideW - 36);
      sy += big ? 32 : 22;
      if (s[2]) { text(c, s[2], inter(13, 400), K.muted, sx + 20, sy, sideW - 36); sy += 20; }
      sy += 10;
    });
    gFoot(c, x, y + h - 38, w, g.foot, '', false);
  }

  function gPredictor(c, x, w, g) {
    var wormH = 190, h = 58 + 70 + 24 + wormH + 64 + 38;
    var y = GBOTTOM - h;
    gPanel(c, x, y, w, h);
    var yy = y + gHead(c, x, y, w, g);
    var pc = Math.max(1, Math.min(99, g.pct || 50)), bl = 100 - pc;
    text(c, g.setter || '', inter(15, 600), K.ink, x + 24, yy + 14);
    var cwid = measure(c, g.chasing || '', inter(15, 600));
    text(c, g.chasing || '', inter(15, 600), K.ink, x + w - 24 - cwid, yy + 14);
    var bx = x + 24, bw = w - 48, by = yy + 38, split = bx + bw * bl / 100;
    clip(c, bx, by, bw, 32, 8);
    rect(c, bx, by, split - bx, 32, '#0F5C46'); rect(c, split, by, bx + bw - split, 32, G.blue);
    c.restore();
    textC(c, bl + '%', grot(17, 700), K.white, bx + 12, by + 16);
    var pw = measure(c, pc + '%', grot(17, 700));
    textC(c, pc + '%', grot(17, 700), K.white, bx + bw - 12 - pw, by + 16);
    yy += 70 + 8;
    gLab(c, 'Win chance through the chase', x + 24, yy);
    yy += 16;
    // The worm: the chasing side's chance after each over.
    var pl = x + 64, pr = x + w - 190, pt = yy + 6, pb = yy + wormH - 26, worm = g.worm || [];
    var n = Math.max(g.overs || worm.length - 1, 1);
    var X = function (i) { return pl + (pr - pl) * i / n; };
    var Y = function (v) { return pb - (pb - pt) * v / 100; };
    [0, 25, 50, 75, 100].forEach(function (v) {
      if (v === 50) dashed(c, pl, Y(v), pr, Y(v), G.axis, 1, [4, 4]); else rect(c, pl, Y(v), pr - pl, 1, G.faint);
      var lw = measure(c, v + '%', inter(10, 500));
      text(c, v + '%', inter(10, 500), G.tick, pl - 8 - lw, Y(v) - 6);
    });
    text(c, (g.chasing || '') + ' more likely ↑', inter(11, 500), K.muted, pl + 6, pt + 2);
    text(c, (g.setter || '') + ' more likely ↓', inter(11, 500), K.muted, pl + 6, pb - 16);
    var ostep = n > 30 ? 10 : n > 12 ? 5 : 2;
    for (var o = 0; o <= n; o += ostep) textM(c, o ? 'Over ' + o : 'Start', inter(10, 500), G.tick, X(o), pb + 12);
    var pts = worm.map(function (v, i) { return [X(i), Y(v)]; });
    area(c, pts, Y(50), G.blue);
    poly(c, pts, G.blue, 2.5);
    (g.wkPoints || []).forEach(function (i) { if (pts[i]) wicketDot(c, pts[i][0], pts[i][1]); });
    if (pts.length) {
      var e = pts[pts.length - 1];
      circle(c, e[0], e[1], 7, K.white); circle(c, e[0], e[1], 5.5, G.blue);
      text(c, (g.chasing || '') + ' ' + pc + '% now', inter(12, 700), K.ink, e[0] + 12, e[1] - 8, x + w - e[0] - 30);
    }
    yy += wormH;
    yy += gStats(c, x, yy, w, g.stats, 64);
    gFoot(c, x, yy, w, g.foot, '', false);
  }

  function gSummary(c, x, w, g) {
    var inns = g.innings || [], rowH = 88;
    x = 170; w = 940;
    var h = 66 + inns.length * rowH + (g.pom ? 60 : 0) + 38;
    var y = GBOTTOM - h;
    gPanel(c, x, y, w, h);
    var grad = c.createLinearGradient(x, 0, x + w, 0); grad.addColorStop(0, K.g700); grad.addColorStop(1, K.g900);
    rect(c, x, y, w, 66, grad);
    var col = gTag('summary'), tw = measure(c, g.tag || '', inter(13, 700), 1);
    rect(c, x + 24, y + 18, tw + 22, 30, col[0], 6);
    textC(c, g.tag || '', inter(13, 700), col[1], x + 35, y + 33, 2000, 1);
    var sw = measure(c, g.sub || '', inter(14, 500));
    textC(c, g.sub || '', inter(14, 500), G.soft, x + w - 24 - sw, y + 33);
    textC(c, g.title || '', grot(26, 700), K.white, x + 24 + tw + 22 + 16, y + 33, w - tw - sw - 120);
    var yy = y + 66;
    inns.forEach(function (r, i) {
      if (i) rect(c, x, yy, w, 1, G.faint);
      text(c, r.team, inter(16, 600), K.ink, x + 24, yy + 14, 210);
      var scw = text(c, r.score, grot(32, 700), K.ink, x + 24, yy + 36);
      text(c, r.overs, inter(14, 500), K.muted, x + 24 + scw + 8, yy + 50);
      var c1 = x + 270, c2 = x + 600, cw = 300;
      (r.bat || []).forEach(function (b, j) {
        text(c, b[0], inter(15, 500), K.ink, c1, yy + 18 + j * 28, cw - 100);
        var bw = measure(c, b[1], inter(15, 700)); text(c, b[1], inter(15, 700), K.ink, c1 + cw - 20 - bw, yy + 18 + j * 28);
      });
      rect(c, c2 - 20, yy + 14, 1, rowH - 28, G.faint);
      (r.bowl || []).forEach(function (b, j) {
        text(c, b[0], inter(15, 500), K.ink, c2, yy + 18 + j * 28, cw - 100);
        var bw = measure(c, b[1], inter(15, 700)); text(c, b[1], inter(15, 700), K.ink, x + w - 24 - bw, yy + 18 + j * 28);
      });
      yy += rowH;
    });
    if (g.pom) {
      rect(c, x, yy, w, 60, G.hi);
      rect(c, x, yy, w, 1, '#F1E2B5');
      circle(c, x + 46, yy + 30, 20, K.gold);
      textM(c, initials(g.pom), inter(14, 700), K.g900, x + 46, yy + 30);
      gLab(c, 'Player of the match', x + 80, yy + 12);
      text(c, g.pom, grot(19, 700), K.ink, x + 80, yy + 28, w - 110);
      yy += 60;
    }
    gFoot(c, x, yy, w, g.foot, '', true);
  }

  // A wagon wheel: the field from behind the batter, a line for each
  // scoring shot (0° straight back past the bowler, clockwise).
  function wagon(c, cx, cy, r, shots) {
    c.save();
    circle(c, cx, cy, r, '#3E8E4A');
    circle(c, cx, cy, r * 0.97, '#4C9B57');
    c.setLineDash([4, 4]); c.strokeStyle = 'rgba(255,255,255,0.5)'; c.lineWidth = 1.2;
    c.beginPath(); c.arc(cx, cy, r * 0.5, 0, Math.PI * 2); c.stroke(); c.setLineDash([]);
    rect(c, cx - 5, cy - r * 0.16, 10, r * 0.2, '#D9C58F', 2);
    (shots || []).forEach(function (s) {
      var a = (s[0] - 90) * Math.PI / 180, runs = s[1];
      var len = runs >= 6 ? r : runs >= 4 ? r * 0.94 : r * (0.3 + 0.12 * runs);
      c.strokeStyle = runs >= 6 ? '#F29A4A' : runs >= 4 ? '#7FB0FF' : 'rgba(255,255,255,0.85)';
      c.lineWidth = runs >= 4 ? 2.2 : 1.4;
      c.beginPath(); c.moveTo(cx, cy); c.lineTo(cx + Math.cos(a) * len, cy + Math.sin(a) * len); c.stroke();
    });
    circle(c, cx, cy, 4, K.white);
    c.restore();
  }
  function wagonLegend(c, x, y, shots) {
    var n = [0, 0, 0];
    (shots || []).forEach(function (s) { n[s[1] >= 6 ? 2 : s[1] >= 4 ? 1 : 0] += 1; }); // shots, not runs
    [['1s-3s', '#B9C6C0', n[0]], ['Fours', G.blue, n[1]], ['Sixes', K.six, n[2]]].forEach(function (l, i) {
      circle(c, x + 5, y + 8 + i * 20, 5, l[1]);
      text(c, l[0] + ' ' + l[2], inter(12, 500), K.muted, x + 16, y + 1 + i * 20);
    });
  }

  function statTiles(c, x, y, w, tiles) {
    var tw = w / tiles.length;
    tiles.forEach(function (t, i) {
      rect(c, x + i * tw + (i ? 4 : 0), y, tw - 4, 56, K.g50, 8);
      text(c, String(t[1]), grot(22, 700), K.ink, x + i * tw + (i ? 4 : 0) + 12, y + 8, tw - 24);
      text(c, t[0], inter(11, 600), K.muted, x + i * tw + (i ? 4 : 0) + 12, y + 35, tw - 24);
    });
  }

  // How the runs came: dots, 1s, 2s, 3s, 4s, 6s as one bar of balls.
  function mixBar(c, x, y, w, mix) {
    var cols = ['#C9D6D0', '#7FC2A6', '#3E9B7A', '#157A5C', G.blue, K.six];
    var names = ['Dots', '1s', '2s', '3s', '4s', '6s'];
    var total = 0; (mix || []).forEach(function (v) { total += v; });
    if (!total) return;
    var bx = x;
    clip(c, x, y, w, 14, 7);
    mix.forEach(function (v, i) { var bw = w * v / total; rect(c, bx, y, bw, 14, cols[i]); bx += bw; });
    c.restore();
    var lx = x;
    mix.forEach(function (v, i) {
      if (!v) return;
      circle(c, lx + 5, y + 28, 5, cols[i]);
      lx += 14 + text(c, names[i] + ' ' + v, inter(12, 500), K.muted, lx + 14, y + 21) + 14;
    });
  }

  // Each ball faced as a small block, coloured by the runs off it.
  function ballStrip(c, x, y, w, balls) {
    balls = balls || [];
    var n = balls.length; if (!n) return;
    // A long innings (80+ balls) packs tighter instead of losing its end.
    var gap = n > 60 ? 1 : 2, bw = Math.min(12, (w - (n - 1) * gap) / n);
    for (var i = 0; i < n; i++) {
      var r = balls[i];
      var col = r >= 6 ? K.six : r >= 4 ? G.blue : r > 0 ? '#3E9B7A' : '#C9D6D0';
      var h = r >= 6 ? 26 : r >= 4 ? 22 : r > 0 ? 10 + r * 3 : 6;
      rect(c, x + i * (bw + gap), y + 26 - h, bw, h, col, Math.min(2, bw / 2));
    }
  }

  function careerRow(c, x, y, w, k) {
    rect(c, x, y, w, 1, G.faint);
    gLab(c, 'For the club', x + 24, y + 12);
    var items = [['Matches', k.matches], ['Runs', k.runs], ['Average', k.avg], ['Strike rate', k.sr], ['Best', k.best], ['50s / 100s', k.fifties + ' / ' + k.hundreds]];
    var cw = (w - 48) / items.length;
    items.forEach(function (t, i) {
      text(c, String(t[1]), grot(20, 700), K.ink, x + 24 + i * cw, y + 30, cw - 10);
      text(c, t[0], inter(11, 500), K.muted, x + 24 + i * cw, y + 54, cw - 10);
    });
  }

  function gBatter(c, x, w, g, wicket) {
    var hasWheel = (g.shots || []).length > 0, k = g.career;
    var bodyH = wicket ? 236 : 236, h = 58 + bodyH + (k ? 76 : 0) + 38;
    var y = GBOTTOM - h;
    gPanel(c, x, y, w, h);
    var yy = y + gHead(c, x, y, w, g);
    var lw = hasWheel ? w - 300 : w;
    var ly = yy + 16;
    if (wicket) {
      text(c, g.how || '', grot(24, 700), K.red, x + 24, ly, lw - 48);
      ly += 34;
      var parts = [g.bowler ? 'Bowler ' + g.bowler : '', g.fow ? 'Fall of wicket ' + g.fow : ''].filter(Boolean).join('   ·   ');
      text(c, parts, inter(14, 500), K.muted, x + 24, ly, lw - 48);
      ly += 26;
    } else {
      text(c, (g.team || '') + ' · ' + (g.how || ''), inter(14, 500), K.muted, x + 24, ly, lw - 48);
      ly += 26;
    }
    statTiles(c, x + 24, ly, lw - 48, [['Fours', g.fours], ['Sixes', g.sixes], ['Strike rate', g.sr], ['Dot balls', (g.mix || [0])[0]]]);
    ly += 72;
    gLab(c, 'How the runs came', x + 24, ly);
    mixBar(c, x + 24, ly + 18, lw - 48, g.mix);
    ly += 62;
    if (!wicket) {
      gLab(c, 'Ball by ball', x + 24, ly);
      ballStrip(c, x + 24, ly + 14, lw - 48, g.byBall);
    } else if (g.broke) {
      text(c, 'Partnership broken: ' + g.broke, inter(14, 600), K.ink, x + 24, ly + 4, lw - 48);
    }
    if (hasWheel) {
      var wx = x + w - 300;
      rect(c, wx, yy, 1, bodyH, G.faint);
      gLab(c, 'Wagon wheel', wx + 20, yy + 14);
      var r = Math.min(86, (bodyH - 40) / 2);
      wagon(c, wx + 20 + r, yy + 34 + r, r, g.shots);
      wagonLegend(c, wx + 40 + 2 * r, yy + 50, g.shots);
    }
    yy += bodyH;
    if (k) { careerRow(c, x, yy, w, k); yy += 76; }
    if (Array.isArray(g.foot)) gFoot(c, x, yy, w, g.foot, '', true);
    else gFoot(c, x, yy, w, wicket ? g.teamScore : (g.team || ''), wicket ? '' : 'Runs ' + g.runs + ' · Balls ' + g.balls, wicket);
  }

  function gPartnership(c, x, w, g) {
    var list = (g.list || []).slice(0, 10), cur = g.current || {};
    var bodyH = Math.max(200, 40 + list.length * 26), h = 58 + bodyH + 38;
    var y = GBOTTOM - h;
    gPanel(c, x, y, w, h);
    var yy = y + gHead(c, x, y, w, g);
    var lw = 440;
    gLab(c, 'This stand', x + 24, yy + 16);
    var tot = Math.max(1, (cur.a || {}).runs + (cur.b || {}).runs);
    [cur.a, cur.b].forEach(function (p, i) {
      if (!p) return;
      var py = yy + 42 + i * 62;
      text(c, p.name, inter(16, 600), K.ink, x + 24, py, 260);
      var sc = p.runs + ' (' + p.balls + ')', sw = measure(c, sc, grot(18, 700));
      text(c, sc, grot(18, 700), K.ink, x + lw - 24 - sw, py - 1);
      rect(c, x + 24, py + 26, lw - 48, 12, K.g50, 6);
      rect(c, x + 24, py + 26, Math.max(6, (lw - 48) * p.runs / tot), 12, i ? G.blue : '#0F5C46', 6);
      if (p.sr != null) text(c, 'SR ' + p.sr + '  ·  ' + p.pct + '% of stand', inter(12, 500), K.muted, x + 24, py + 42, lw - 48);
    });
    text(c, ['RR ' + (cur.rate || '-')].concat(cur.fours != null ? ['4s ' + cur.fours] : [], cur.sixes != null ? ['6s ' + cur.sixes] : []).join('   ·   '),
      inter(14, 600), K.ink, x + 24, yy + 172);
    var rx = x + lw;
    rect(c, rx, yy, 1, bodyH, G.faint);
    gLab(c, 'Every stand this innings', rx + 24, yy + 16);
    var max = 1; list.forEach(function (p) { max = Math.max(max, p.runs); });
    var bx = rx + 24 + 200, bw = x + w - 24 - 70 - bx;
    list.forEach(function (p, i) {
      var py = yy + 40 + i * 26;
      if (p.now) rect(c, rx + 8, py - 3, x + w - rx - 16, 24, G.hi, 4);
      text(c, p.wkt, inter(12, 600), K.muted, rx + 24, py + 2);
      text(c, p.names, inter(14, p.now ? 700 : 500), K.ink, rx + 64, py, 150);
      rect(c, bx, py + 4, Math.max(3, bw * p.runs / max), 12, p.now ? K.gold : '#3E9B7A', 3);
      var t = p.runs + ' (' + p.balls + ')', tw = measure(c, t, inter(13, 700));
      text(c, t, inter(13, 700), K.ink, x + w - 24 - tw, py + 1);
    });
    gFoot(c, x, yy + bodyH, w, g.foot, '', false);
  }

  // A sponsor: logo, name and a line, small and centred above the strip.
  // On air for 5 seconds at most (Facebook's branded content rules).
  function gSponsor(c, x0, w0, g) {
    var w = 640, h = 124, x = (W - w) / 2, y = GBOTTOM - h, r = 44;
    gPanel(c, x, y, w, h);
    rect(c, x, y, 8, h, K.gold);
    badge(c, x + 32 + r, y + h / 2, r, g.initials || initials(g.name || ''), g.logo, K.g700, K.white);
    var tx = x + 32 + 2 * r + 24, tw = x + w - 28 - tx, line = g.line || '';
    var top = y + h / 2 - (line ? 44 : 32);
    text(c, (g.tag || 'SPONSOR'), inter(12, 700), K.muted, tx, top, tw, 1.5);
    text(c, g.name || '', grot(30, 700), K.ink, tx, top + 20, tw);
    if (line) text(c, line, inter(17, 500), K.muted, tx, top + 60, tw);
  }

  function gPanel(c, x, y, w, h) {
    c.save();
    c.shadowColor = 'rgba(0,0,0,0.35)'; c.shadowBlur = 36; c.shadowOffsetY = 12;
    rect(c, x, y, w, h, K.white, 14);
    c.restore();
    clip(c, x, y, w, h, 14);
    rect(c, x, y, w, h, K.white);
  }

  // Draws a graphic; it rises in and fades, and sinks out when replaced.
  function graphic(c, g, a) {
    a = a || STILL;
    var p = easeOut(seg(a.t, 0, 520));
    if (a.out >= 0) p *= 1 - easeIn(seg(a.out, 0, EXIT));
    if (p <= 0.001) return;
    c.save();
    c.globalAlpha = p; c.translate(0, (1 - p) * 40);
    var f = { batting: gBatting, bowling: gBowling, over: gOver, projected: gProjected,
      chase: gChase, predictor: gPredictor, summary: gSummary, partnership: gPartnership,
      batter: gBatter, wicket: function (c, x, w, g) { gBatter(c, x, w, g, true); }, sponsor: gSponsor }[g.kind];
    if (f) { f(c, GX, GW, g); c.restore(); }
    c.restore();
  }

  function draw(c, d, opt) {
    opt = opt || {};
    var st = opt.stage, now = opt.now || Date.now();
    if (st) st.update(d, opt, now);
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
      // The innings break and result card rises into place.
      var ca = st ? st.anim('card', now) : STILL, cp = easeOut(seg(ca.t, 0, 600)), cardTop = 0;
      c.save(); c.globalAlpha = cp; c.translate(0, (1 - cp) * 48);
      cardTop = card(c, d.card);
      c.restore();
      // Fan stats only when the scorer shows reactions or comments, or ran a poll.
      var set = d.fans || {};
      if (opt.fans && (set.reactions === true || set.comments === 'all' || (d.poll && d.poll.until))) {
        fansCard(c, d, opt.fans, 1248 - 420, cardTop - 16, 420);
      }
    } else if (d.graphic) {
      // A graphic over the strip: no pop-ups or fan cards meanwhile.
      strip(c, d, st ? { ball: now - st.ballAt, score: now - st.scoreAt } : null);
      if (st) leaving(c, st, now, 1248, opt, true);
      graphic(c, d.graphic, st ? st.anim('graphic', now) : STILL);
    } else {
      fanLayer(c, d, opt);
      // On the studio's score screen the big board carries the score, so
      // the strip stays off until a card needs it.
      if (!opt.noStrip) strip(c, d, st ? { ball: now - st.ballAt, score: now - st.scoreAt } : null);
      // The over summary sits on the right; the pop-up or milestone on the
      // left keeps clear of it. On the score screen both go in the lane
      // under the board, never over it.
      var lane = opt.noStrip ? SS.lane : null, right = bannerRight(lane);
      var maxRight = d.overSummary && opt.popups !== false ? right - OVER_W - 16 : right;
      if (opt.popups !== false) {
        if (d.overSummary) overSummary(c, d.overSummary, st ? st.anim('over', now) : STILL, lane);
        var ba = st ? st.anim('banner', now) : STILL;
        if (d.popup) popup(c, d.popup, maxRight, ba, lane);
        else if (d.moment) moment(c, d.moment, maxRight, ba, lane);
      }
      if (st) leaving(c, st, now, maxRight, opt, false, lane);
    }
  }

  // What just left, on its way out.
  function leaving(c, st, now, maxRight, opt, onlyGraphic, lane) {
    for (var i = 0; i < st.leaving.length; i++) {
      var l = st.leaving[i], la = { t: now - l.at, out: now - l.out };
      if (l.kind === 'graphic') graphic(c, l.v, la);
      else if (onlyGraphic) continue;
      else if (l.kind === 'popup') popup(c, l.v, maxRight, la, lane);
      else if (l.kind === 'moment') moment(c, l.v, maxRight, la, lane);
      else if (l.kind === 'over') overSummary(c, l.v, la, lane);
      else if (l.kind === 'shout' && l.y != null) slide(c, la, function () { shout(c, l.v, 1248 - 440, l.y, 440); });
      else if (l.kind === 'poll' && l.y != null) slide(c, la, function () { poll(c, l.v, (opt.fans || {}).poll, 1248 - 460, l.y, 460); });
    }
  }

  // ---------------------------------------------------------------- studio
  // Score screen layout, top to bottom: the board, a lane for pop-ups,
  // milestones and the over summary, then the ticker. Each has its own
  // space, so a pop-up never covers the score. The board and the lane are
  // centred together between the top badges (70) and the ticker.
  var SS = (function () {
    var h = 350, gap = 16, laneH = 116, ticker = H - 24 - 36, room = ticker - 12 - 70;
    var top = 70 + Math.round((room - (h + gap + laneH)) / 2);
    return { x: 120, w: W - 240, h: h, top: top, lane: top + h + gap, ticker: ticker };
  })();

  // The relay's studio draws these when there is no camera picture: the
  // club background, a big clean scoreboard, and a small status note at the
  // top centre ("Camera reconnecting", "Pictures back").
  function background(c) {
    var g = c.createRadialGradient(W * 0.75, 0, 40, W * 0.75, 0, W);
    g.addColorStop(0, '#16694F'); g.addColorStop(0.3, K.g700); g.addColorStop(0.7, K.g900); g.addColorStop(1, '#082A20');
    c.fillStyle = g; c.fillRect(0, 0, W, H);
    c.save(); c.globalAlpha = 0.05; c.strokeStyle = K.white; c.lineWidth = 2;
    for (var x = -H; x < W; x += 26) { c.beginPath(); c.moveTo(x, H); c.lineTo(x + H, 0); c.stroke(); }
    c.restore();
    c.save(); c.globalAlpha = 0.04; c.strokeStyle = K.white; c.lineWidth = 60;
    c.beginPath(); c.arc(W + 140, -140, 290, 0, Math.PI * 2); c.stroke(); c.restore();
  }

  var GLASS_LIGHT = 'rgba(255,255,255,0.08)';
  function box(c, x, y, w, h, label) {
    rect(c, x, y, w, h, GLASS_LIGHT, 12);
    if (label) text(c, label, inter(13, 700), '#9CC8B6', x + 22, y + 16, w - 40, 1.3);
  }

  function scoreScreen(c, d) {
    var w = SS.w, h = SS.h, x = SS.x, y = SS.top;
    rect(c, x, y, w, h, 'rgba(255,255,255,0.06)', 18);
    rr(c, x + 0.5, y + 0.5, w - 1, h - 1, 18); c.strokeStyle = 'rgba(255,255,255,0.12)'; c.lineWidth = 1; c.stroke();
    var px = x + 40, py = y + 34;
    circle(c, px + 32, py + 62, 32, K.white);
    textM(c, d.teamShort || initials(d.team), inter(22, 800), K.g700, px + 32, py + 62);
    text(c, (String(d.team || '').toUpperCase() + (d.innings ? ' · ' + d.innings : '')), inter(18, 700), 'rgba(255,255,255,0.85)', px + 84, py + 4, 620, 1.4);
    var sc = (d.score || 0) + '/' + (d.wickets || 0);
    var sw = text(c, sc, grot(110, 700), K.white, px + 80, py + 24);
    text(c, (d.overs || '0') + ' ov', inter(26, 500), 'rgba(255,255,255,0.8)', px + 80 + sw + 12, py + 86, 260);
    var rx = x + w - 40;
    if (d.equation) { var ew = measure(c, d.equation, grot(26, 700)); text(c, d.equation, grot(26, 700), K.gold, rx - ew, py + 40, 560); }
    if (d.rates) { var tw = measure(c, d.rates, inter(16, 500)); text(c, d.rates, inter(16, 500), 'rgba(255,255,255,0.8)', rx - Math.min(tw, 560), py + 76, 560); }
    var by = py + 170, bh = 120, gap = 20, cw = (w - 80 - 2 * gap);
    var w1 = cw * 0.4, w2 = cw * 0.3, w3 = cw * 0.3;
    // batting
    box(c, px, by, w1, bh, 'BATTING');
    function bat(b, on, yy) {
      if (!b) return;
      var name = (on ? '▶ ' : '') + b.name;
      var runs = String(b.runs || 0), balls = '(' + (b.balls || 0) + ')';
      var bw2 = measure(c, balls, inter(15, 500));
      text(c, balls, inter(15, 500), 'rgba(255,255,255,0.7)', px + w1 - 22 - bw2, yy + 6);
      var rw = measure(c, runs, grot(24, 700));
      text(c, runs, grot(24, 700), K.white, px + w1 - 28 - bw2 - rw, yy);
      text(c, name, inter(22, on ? 600 : 400), K.white, px + 22, yy + 2, w1 - 80 - bw2 - rw);
    }
    bat(d.striker, true, by + 44); bat(d.nonStriker, false, by + 80);
    // bowling
    var bx = px + w1 + gap;
    box(c, bx, by, w2, bh, 'BOWLING');
    text(c, d.bowlerName || '', inter(22, 500), K.white, bx + 22, by + 46, w2 - 120);
    if (d.bowlerFigures) { var fw = measure(c, d.bowlerFigures, grot(24, 700)); text(c, d.bowlerFigures, grot(24, 700), K.white, bx + w2 - 22 - fw, by + 44); }
    if (d.bowlerOvers) text(c, d.bowlerOvers + ' overs', inter(15, 500), 'rgba(255,255,255,0.7)', bx + 22, by + 84, w2 - 44);
    // this over
    var ox = bx + w2 + gap;
    box(c, ox, by, w3, bh, 'THIS OVER');
    var all = (d.thisOver || []).map(String);
    var legal = all.filter(function (l) { return l.indexOf('wd') < 0 && l.indexOf('nb') < 0; }).length;
    var row = ballRow(c, all, ox + 22, by + 76, w3 - 44, 8, null), cx = row.x, s2 = row.s;
    for (var j = legal; j < (d.ballsPerOver || 6) && cx + 34 * s2 <= ox + w3 - 16; j++) {
      c.beginPath(); c.arc(cx + 14 * s2, by + 76, 13.5 * s2, 0, Math.PI * 2);
      c.strokeStyle = 'rgba(255,255,255,0.4)'; c.lineWidth = 1.5; c.stroke();
      cx += 34 * s2;
    }
    // ticker
    var ty = SS.ticker;
    rect(c, x, ty, w, 36, K.night, 8);
    var brand = 'Scored live with Club Manager', bw3 = measure(c, brand, inter(15, 500));
    textC(c, brand, inter(15, 500), K.grey, x + w - 16 - bw3, ty + 18);
    textC(c, d.ticker || 'Live score from the scorer’s phone', inter(15, 600), K.gold, x + 16, ty + 18, w - 64 - bw3);
  }

  // kind: 'amber' | 'dark' | 'green'
  function note(c, t, kind, alpha) {
    if (!t) return;
    var font = inter(16, 600), tw = measure(c, t, font), w = tw + 40, h = 38, x = (W - w) / 2, y = 22;
    var bg = kind === 'amber' ? '#FFF3D6' : kind === 'green' ? '#E3F4EA' : 'rgba(11,26,20,0.82)';
    var fg = kind === 'amber' ? '#6B4300' : kind === 'green' ? '#0B5C34' : K.white;
    c.save(); c.globalAlpha = alpha == null ? 1 : alpha;
    shadowed(c, x, y, w, h, 19);
    rect(c, x, y, w, h, bg, 19);
    textC(c, t, font, fg, x + 20, y + h / 2);
    c.restore();
  }

  var Strip = {
    W: W, H: H, draw: draw, initials: initials, countdown: countdown, fmt: fmt,
    background: background, scoreScreen: scoreScreen, note: note,
    stage: function () { return new Stage(); },
    weightFamilies: function (on) { byWeight = on !== false; }
  };
  if (typeof module !== 'undefined' && module.exports) module.exports = Strip;
  else root.Strip = Strip;
})(this);
