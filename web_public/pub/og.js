/* Draws the 1200 x 630 score image used for WhatsApp link previews and the
   "Result image" button. The same code runs in the browser (canvas) and in
   the GitHub Action that writes og.png files (@napi-rs/canvas). */
(function (root) {
  'use strict';
  var W = 1200, H = 630;
  var G700 = '#0F5C46', G900 = '#0B3D2E', SUB = '#CFE7DC', DIM = '#9FC9B7', INK = '#13201B', GOLD = '#F6C453';
  var SG = '"Space Grotesk", Inter, sans-serif', IN = 'Inter, sans-serif';

  function font(ctx, weight, size, fam) { ctx.font = weight + ' ' + size + 'px ' + fam; }

  // Largest size (down to min) at which text fits in maxW.
  function fit(ctx, text, maxW, weight, size, fam, min) {
    var s = size;
    font(ctx, weight, s, fam);
    while (s > (min || 18) && ctx.measureText(text).width > maxW) { s -= 2; font(ctx, weight, s, fam); }
    if (ctx.measureText(text).width > maxW) {
      var t = text;
      while (t.length > 1 && ctx.measureText(t + '…').width > maxW) t = t.slice(0, -1);
      return t + '…';
    }
    return text;
  }

  function rrect(ctx, x, y, w, h, r) {
    ctx.beginPath();
    ctx.moveTo(x + r, y);
    ctx.arcTo(x + w, y, x + w, y + h, r);
    ctx.arcTo(x + w, y + h, x, y + h, r);
    ctx.arcTo(x, y + h, x, y, r);
    ctx.arcTo(x, y, x + w, y, r);
    ctx.closePath();
  }

  function header(ctx, initials, comp, badge, dark) {
    ctx.fillStyle = '#fff';
    ctx.beginPath(); ctx.arc(64 + 32, 56 + 32, 32, 0, Math.PI * 2); ctx.fill();
    ctx.fillStyle = dark ? INK : G700;
    font(ctx, 700, 22, IN); ctx.textAlign = 'center'; ctx.textBaseline = 'middle';
    ctx.fillText((initials || '').slice(0, 3).toUpperCase(), 96, 89);
    ctx.textAlign = 'left';
    var bw = 0;
    if (badge) {
      font(ctx, 700, 24, IN);
      bw = ctx.measureText(badge.text).width + 44;
      ctx.fillStyle = badge.bg; rrect(ctx, W - 64 - bw, 64, bw, 48, 24); ctx.fill();
      ctx.fillStyle = badge.fg; ctx.fillText(badge.text, W - 64 - bw + 22, 89);
    }
    ctx.fillStyle = SUB;
    var t = fit(ctx, comp || '', W - 64 - 144 - bw - 24, 500, 26, IN, 18);
    ctx.fillText(t, 144, 89);
  }

  function teamRow(ctx, y, name, score, overs, big) {
    var nameSize = big ? 56 : 40, scoreSize = big ? 88 : 48, ovSize = big ? 32 : 26;
    ctx.textBaseline = 'alphabetic';
    // score on the right
    var right = W - 64, ovText = overs ? ' (' + overs + ')' : '';
    font(ctx, 400, ovSize, IN);
    var ovW = ctx.measureText(ovText).width;
    font(ctx, big ? 700 : 600, scoreSize, SG);
    var sc = score || '';
    var scW = ctx.measureText(sc).width;
    ctx.fillStyle = big ? '#fff' : DIM;
    ctx.fillText(sc, right - ovW - scW, y);
    font(ctx, 400, ovSize, IN);
    ctx.fillStyle = big ? SUB : DIM;
    ctx.fillText(ovText, right - ovW, y);
    // name on the left
    ctx.fillStyle = big ? '#fff' : DIM;
    var n = fit(ctx, name || '', right - ovW - scW - 40 - 64, big ? 700 : 600, nameSize, SG, 28);
    ctx.fillText(n, 64, y);
  }

  function bottom(ctx, text, sub) {
    if (text) {
      ctx.fillStyle = G900; rrect(ctx, 64, 430, W - 128, 88, 16); ctx.fill();
      ctx.fillStyle = '#fff'; ctx.textBaseline = 'middle';
      var t = fit(ctx, text, W - 128 - 56, 600, 32, IN, 20);
      ctx.fillText(t, 92, 474);
    }
    ctx.textBaseline = 'alphabetic';
    font(ctx, 400, 20, IN); ctx.fillStyle = DIM;
    ctx.fillText(sub || 'Club Manager · live scores for club cricket', 64, 574);
  }

  // "Sun 13 Dec · 2:00 PM"
  function when(iso, tz) {
    try {
      var d = new Date(iso);
      var day = { weekday: 'short', day: 'numeric', month: 'short' }, time = { hour: 'numeric', minute: '2-digit', hour12: true };
      if (tz) { day.timeZone = tz; time.timeZone = tz; }
      return new Intl.DateTimeFormat('en-GB', day).format(d).replace(',', '') + ' · ' + new Intl.DateTimeFormat('en-US', time).format(d);
    } catch (e) { return ''; }
  }

  /* s: the match card's `summary` plus club initials:
     {initials, status, comp, lead, a:{name,score,overs}, b:{...}, line, pom, starts_at, venue} */
  function drawMatch(ctx, s, opts) {
    opts = opts || {};
    ctx.fillStyle = G700; ctx.fillRect(0, 0, W, H);
    var st = s.status;
    var badge = st === 'live' ? { text: '● LIVE', bg: '#C62828', fg: '#fff' }
      : st === 'completed' ? { text: 'RESULT', bg: '#fff', fg: G700 }
      : { text: 'UPCOMING', bg: '#fff', fg: G700 };
    header(ctx, s.initials, s.comp, badge);
    var first = s.lead === 'B' ? s.b : s.a, second = s.lead === 'B' ? s.a : s.b;
    if (st === 'upcoming' || (!first.score && !second.score)) {
      ctx.textBaseline = 'alphabetic';
      ctx.fillStyle = '#fff';
      var a = fit(ctx, s.a.name, W - 128, 700, 64, SG, 30);
      ctx.fillText(a, 64, 250);
      font(ctx, 600, 30, IN); ctx.fillStyle = SUB; ctx.fillText('vs', 64, 310);
      ctx.fillStyle = '#fff';
      var b = fit(ctx, s.b.name, W - 128, 700, 64, SG, 30);
      ctx.fillText(b, 64, 384);
      var line = (s.no_date ? 'Date to be announced' : when(s.starts_at, opts.tz)) + (s.venue ? ' · ' + s.venue : '');
      bottom(ctx, line, opts.footer);
      return;
    }
    teamRow(ctx, 260, first.name, first.score, first.overs, true);
    teamRow(ctx, 350, second.name, second.score || 'Yet to bat', second.score ? second.overs : '', false);
    var text = s.line || '';
    if (st === 'completed' && s.pom) text += (text ? ' · ' : '') + 'Player of the match: ' + s.pom;
    bottom(ctx, text, opts.footer);
  }

  /* t: tournament card */
  function drawTournament(ctx, t, opts) {
    opts = opts || {};
    ctx.fillStyle = INK; ctx.fillRect(0, 0, W, H);
    header(ctx, t.club && t.club.initials, t.organiser ? 'Organised by ' + t.organiser : '', t.champion ? { text: 'FINISHED', bg: GOLD, fg: INK } : null, true);
    ctx.textBaseline = 'alphabetic';
    ctx.fillStyle = '#fff';
    var n = fit(ctx, t.name || '', W - 128, 700, 72, SG, 32);
    ctx.fillText(n, 64, 270);
    font(ctx, 400, 30, IN); ctx.fillStyle = '#C9D6D0';
    ctx.fillText(fit(ctx, [t.teams_count ? t.teams_count + ' teams' : '', t.format, t.dates].filter(Boolean).join(' · '), W - 128, 400, 30, IN, 20), 64, 330);
    var total = t.total || 0, played = t.played || 0;
    ctx.fillStyle = '#2C3A34'; rrect(ctx, 64, 370, W - 128, 16, 8); ctx.fill();
    if (total > 0 && played > 0) {
      ctx.fillStyle = GOLD; rrect(ctx, 64, 370, Math.max(16, (W - 128) * played / total), 16, 8); ctx.fill();
    }
    font(ctx, 500, 26, IN); ctx.fillStyle = '#C9D6D0';
    ctx.fillText(total ? played + ' of ' + total + ' matches played' : 'Fixtures coming soon', 64, 425);
    if (t.champion) {
      font(ctx, 700, 34, IN); ctx.fillStyle = GOLD;
      ctx.fillText(fit(ctx, '🏆 Champions: ' + t.champion, W - 128, 700, 34, IN, 22), 64, 490);
    }
    font(ctx, 400, 20, IN); ctx.fillStyle = DIM;
    ctx.fillText(opts.footer || 'Club Manager · live scores for club cricket', 64, 574);
  }

  var api = { W: W, H: H, drawMatch: drawMatch, drawTournament: drawTournament };
  if (typeof module !== 'undefined' && module.exports) module.exports = api;
  root.PublicOG = api;
})(typeof self !== 'undefined' ? self : globalThis);
