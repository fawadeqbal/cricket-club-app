/* Public match (/m/<code>) and tournament (/t/<code>) pages.
 *
 * The scorer's app saves a ready-made `public_card` with every ball. This page
 * reads it through the public_match / public_tournament functions, then
 * listens to Supabase Realtime and fetches the card again whenever the match
 * row changes, so the score moves without a refresh. If the live connection
 * drops it falls back to polling. With the NestJS API switched on (api.js),
 * the same calls go to its /v1/public routes and the live updates come over
 * its Socket.IO rooms (match:<id>, tournament:<id>).
 */
(function () {
  'use strict';
  var CFG = window.PUBLIC_CFG || {};
  var API = window.CMApi && window.CMApi.nest(CFG) ? window.CMApi : null;
  var ON = API ? true : !!CFG.url;
  var app = document.getElementById('app');
  if (!app) { app = document.createElement('div'); app.id = 'app'; document.body.appendChild(app); }

  // ------------------------------------------------------------ helpers

  function esc(s) {
    return String(s == null ? '' : s).replace(/[&<>"']/g, function (c) {
      return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c];
    });
  }
  function first(name) { return String(name || '').trim().split(/\s+/)[0]; }
  function initials(name) {
    var p = String(name || '').trim().split(/\s+/).filter(Boolean);
    if (!p.length) return '?';
    return (p.length === 1 ? p[0].slice(0, 2) : p[0][0] + p[p.length - 1][0]).toUpperCase();
  }
  var ICONS = {
    lock: '<rect x="5" y="11" width="14" height="10" rx="2"/><path d="M8 11V8a4 4 0 0 1 8 0v3"/>',
    vol: '<path d="M4 9v6h4l5 4V5L8 9zM16 9a4 4 0 0 1 0 6M18.5 6.5a8 8 0 0 1 0 11"/>',
    search: '<circle cx="11" cy="11" r="7"/><path d="M20 20l-4-4"/>',
    wifi: '<path d="M2 2l20 20M8.5 16.5a5 5 0 0 1 7 0M5 12.5a10 10 0 0 1 5-2.7M12 20h.01"/>',
    clock: '<circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/>',
    info: '<circle cx="12" cy="12" r="9"/><path d="M12 8v5M12 16h.01"/>',
    check: '<path d="M5 12l5 5 9-10"/>',
    cal: '<rect x="3" y="5" width="18" height="16" rx="2"/><path d="M3 10h18M8 3v4M16 3v4"/>',
    pin: '<path d="M12 21s-7-6.5-7-12a7 7 0 0 1 14 0c0 5.5-7 12-7 12z"/><circle cx="12" cy="9" r="2.5"/>',
    wa: '<path d="M4 20l1.3-4A8 8 0 1 1 8 18.7z"/>',
    img: '<rect x="3" y="4" width="18" height="16" rx="2"/><circle cx="9" cy="10" r="2"/><path d="M21 17l-5-5-9 8"/>',
    copy: '<rect x="8" y="8" width="12" height="12" rx="2"/><path d="M16 8V5a1 1 0 0 0-1-1H5a1 1 0 0 0-1 1v10a1 1 0 0 0 1 1h3"/>',
    trophy: '<path d="M8 4h8v5a4 4 0 0 1-8 0zM8 6H5a3 3 0 0 0 3 4M16 6h3a3 3 0 0 1-3 4M12 13v4M8 20h8"/>',
    refresh: '<path d="M20 11a8 8 0 1 0-2.3 5.7M20 4v7h-7"/>',
    fs: '<path d="M4 9V4h5M15 4h5v5M20 15v5h-5M9 20H4v-5"/>',
    fsx: '<path d="M9 4v5H4M15 4v5h5M20 15h-5v5M4 15h5v5"/>',
    pip: '<rect x="3" y="5" width="18" height="14" rx="2"/><rect x="12" y="12" width="6" height="4" rx="1"/>',
    bell: '<path d="M6 9a6 6 0 0 1 12 0c0 6.5 2.5 8.5 2.5 8.5h-17S6 15.5 6 9M10 20.5a2.2 2.2 0 0 0 4 0"/>',
    belloff: '<path d="M2 2l20 20M8.2 4.2A6 6 0 0 1 18 9c0 2.4.4 4.2.9 5.5M17 17.5H3.5S6 15.5 6 9M10 20.5a2.2 2.2 0 0 0 4 0"/>',
    camoff: '<path d="M2 2l20 20M15 15.5V17a1 1 0 0 1-1 1H4a1 1 0 0 1-1-1V8a1 1 0 0 1 1-1h2M10 7h4a1 1 0 0 1 1 1v3l5-3v9"/>'
  };
  function icon(n, cls) { return '<svg class="i ' + (cls || 's') + '" viewBox="0 0 24 24" aria-hidden="true">' + ICONS[n] + '</svg>'; }

  function ago(iso) {
    var t = Date.parse(iso);
    if (!t) return '';
    var s = Math.max(0, Math.round((Date.now() - t) / 1000));
    if (s < 5) return 'just now';
    if (s < 60) return s + ' seconds ago';
    var m = Math.round(s / 60);
    if (m < 60) return m + ' min ago';
    var h = Math.round(m / 60);
    if (h < 24) return h + (h === 1 ? ' hour ago' : ' hours ago');
    return fmt(iso, { day: 'numeric', month: 'short' });
  }
  // Dates read "Sat 12 Dec 2026", times "9:00 AM", in the viewer's time zone.
  function fmt(iso, o, locale) {
    try { return new Intl.DateTimeFormat(locale || 'en-GB', o).format(new Date(iso)).replace(',', ''); } catch (e) { return ''; }
  }
  function time(iso, zone) {
    return fmt(iso, zone ? { hour: 'numeric', minute: '2-digit', hour12: true, timeZoneName: 'short' } : { hour: 'numeric', minute: '2-digit', hour12: true }, 'en-US');
  }
  function when(iso) {
    return fmt(iso, { weekday: 'short', day: 'numeric', month: 'short', year: 'numeric' }) + ' · ' + time(iso, true);
  }
  function shortWhen(iso) {
    return fmt(iso, { weekday: 'short', day: 'numeric', month: 'short' }) + ' · ' + time(iso);
  }
  function countdown(iso) {
    var s = Math.round((Date.parse(iso) - Date.now()) / 1000);
    if (!(s > 0)) return null;
    var d = Math.floor(s / 86400), h = Math.floor(s % 86400 / 3600), m = Math.floor(s % 3600 / 60), x = s % 60;
    if (d > 0) return d + 'd ' + h + 'h ' + m + 'm';
    if (h > 0) return h + 'h ' + m + 'm';
    return m + 'm ' + (x < 10 ? '0' : '') + x + 's';
  }
  function site() { var s = CFG.site || (location.origin + '/'); return s.charAt(s.length - 1) === '/' ? s : s + '/'; }
  function pageUrl(kind, code) { return site() + kind + '/' + code; }
  function apk() { return CFG.apk || 'https://github.com/fawadeqbal/cricket-club-app/releases/latest'; }

  function rpc(fn, args) {
    if (window.PUBLIC_MOCK) return Promise.resolve(window.PUBLIC_MOCK(fn, args));
    if (API) return API.call(fn, args, CFG);
    return fetch(CFG.url + '/rest/v1/rpc/' + fn, {
      method: 'POST',
      headers: { apikey: CFG.key, 'Content-Type': 'application/json' },
      body: JSON.stringify(args),
      cache: 'no-store'
    }).then(function (r) {
      if (!r.ok) throw new Error('HTTP ' + r.status);
      return r.json();
    });
  }

  function loadScript(src) {
    return new Promise(function (ok, fail) {
      var s = document.createElement('script');
      s.src = src; s.async = true; s.onload = ok; s.onerror = fail;
      document.head.appendChild(s);
    });
  }

  // ------------------------------------------------------------- state

  function route() {
    var p = location.pathname, q = new URLSearchParams(location.search);
    var m = p.match(/\/(m|t)\/([A-Za-z0-9-]{4,40})\/?(?:index\.html)?$/);
    if (m) return { kind: m[1], code: m[2].toLowerCase() };
    if (q.get('m')) return { kind: 'm', code: q.get('m').toLowerCase() };
    if (q.get('t')) return { kind: 't', code: q.get('t').toLowerCase() };
    var k = p.match(/\/(m|t)\/?(?:index\.html)?$/);
    return { kind: k ? k[1] : 'm', code: '' };
  }

  var mq = window.matchMedia('(min-width: 900px)');
  var S = {
    r: route(),
    data: null,      // last good answer from the server
    err: null,       // last fetch error (kept while showing older data)
    tab: null,
    inn: null,       // innings picked on the scorecard tab
    conn: 'idle',    // idle | live | lost | none
    lastFetch: 0,
    flash: null,     // {text, until}
    wide: mq.matches
  };

  window.__public = S; // read by the smoke test

  function card() { return S.data && S.data.card; }
  function legalBalls(c) {
    return (c && c.innings || []).reduce(function (a, i) { return a + (i.balls || 0); }, 0);
  }

  // ------------------------------------------------------------- loading

  var loading = null;
  function load() {
    if (!S.r.code) { S.data = { state: 'missing' }; render(); return Promise.resolve(); }
    if (loading) return loading;
    var fn = S.r.kind === 't' ? 'public_tournament' : 'public_match';
    loading = rpc(fn, { code: S.r.code }).then(function (d) {
      S.lastFetch = Date.now();
      var hadErr = !!S.err;
      S.err = null;
      var old = S.data;
      if (old && old.state === d.state && old.updated_at === d.updated_at &&
          JSON.stringify(old.matches || null) === JSON.stringify(d.matches || null)) {
        if (hadErr) renderBanners();
        return;
      }
      // A jump of several balls at once means the scorer was offline and
      // just synced, or this page missed updates.
      if (old && old.card && d.card && S.r.kind === 'm') {
        var n = legalBalls(d.card) - legalBalls(old.card);
        if (n >= 2) S.flash = { text: 'Back live · ' + n + ' new balls added', until: Date.now() + 6000 };
      }
      S.data = d;
      render();
    }).catch(function (e) {
      S.err = e || new Error('failed');
      S.lastFetch = Date.now();
      if (!S.data) render(); else renderBanners();
    }).then(function () { loading = null; });
    return loading;
  }

  var debounce = null;
  function changed() {
    S.events = (S.events || 0) + 1;
    clearTimeout(debounce);
    debounce = setTimeout(load, S.r.kind === 't' ? 1200 : 250);
  }

  var channel = null;
  function connect() {
    if (channel || CFG.noRealtime || window.PUBLIC_MOCK || !S.data || S.data.state !== 'ok' || !S.data.id) return;
    S.conn = 'connecting';
    if (API) {
      var rid = S.data.id;
      channel = API.live([(S.r.kind === 't' ? 'tournament:' : 'match:') + rid], changed, status, CFG);
      return;
    }
    var src = (CFG.vendor || 'pub/vendor/supabase.js');
    (window.supabase ? Promise.resolve() : loadScript(src)).then(function () {
      var sb = window.supabase.createClient(CFG.url, CFG.key, {
        auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false }
      });
      var id = S.data.id;
      channel = sb.channel('public-' + S.r.kind + '-' + id);
      if (S.r.kind === 'm') {
        channel.on('postgres_changes', { event: '*', schema: 'public', table: 'matches', filter: 'id=eq.' + id }, changed);
      } else {
        channel.on('postgres_changes', { event: '*', schema: 'public', table: 'tournaments', filter: 'id=eq.' + id }, changed);
        channel.on('postgres_changes', { event: '*', schema: 'public', table: 'matches', filter: 'tournament_id=eq.' + id }, changed);
      }
      channel.subscribe(status);
    }).catch(function () { S.conn = 'none'; });
  }
  function status(st) {
    if (st === 'SUBSCRIBED') {
      var was = S.conn;
      S.conn = 'live';
      if (was === 'lost') load();
      renderBanners();
    } else if (st === 'CHANNEL_ERROR' || st === 'TIMED_OUT' || st === 'CLOSED') {
      S.conn = 'lost';
      renderBanners();
    }
  }

  // Polling backs up the live connection: often when it is down, rarely
  // when it is up, and never while the tab is hidden.
  function pollEvery() {
    var st = S.data && S.data.status;
    var live = S.r.kind === 't' || st === 'live';
    var up = S.conn === 'live';
    if (live) return up ? 60000 : 15000;
    if (st === 'upcoming') return up ? 120000 : 60000;
    return 300000;
  }
  setInterval(function () {
    if (document.hidden || !S.data || S.data.state === 'missing') return;
    if (Date.now() - S.lastFetch > pollEvery()) load();
  }, 5000);
  document.addEventListener('visibilitychange', function () {
    if (!document.hidden && Date.now() - S.lastFetch > 8000) load();
  });
  window.addEventListener('online', function () { load(); });
  window.addEventListener('offline', function () { S.err = new Error('offline'); renderBanners(); });
  var onMq = function () { if (S.wide !== mq.matches) { S.wide = mq.matches; render(); } };
  if (mq.addEventListener) mq.addEventListener('change', onMq); else mq.addListener(onMq);

  // Ticking text: "Updated 12 seconds ago" and the countdown.
  setInterval(function () {
    var a = app.querySelectorAll('[data-ago]');
    for (var i = 0; i < a.length; i++) a[i].textContent = 'Updated ' + ago(a[i].getAttribute('data-ago'));
    var c = app.querySelectorAll('[data-countdown]');
    for (var j = 0; j < c.length; j++) {
      var left = countdown(c[j].getAttribute('data-countdown'));
      c[j].textContent = left || 'Starting soon';
    }
    if (S.flash && Date.now() > S.flash.until) { S.flash = null; renderBanners(); }
    else if (S.data && S.data.status === 'live') renderBanners(true);
  }, 1000);

  // ------------------------------------------------------------- banners

  var lastBanners = '';
  function bannersHtml() {
    var out = '';
    var d = S.data;
    if (S.err && d && d.state === 'ok') {
      out += '<div class="banner offline" role="status">' + icon('wifi') +
        '<span class="grow">Connection lost. Showing score from ' + esc(ago(d.updated_at)) + '.</span>' +
        '<button type="button" data-act="retry">Retry</button></div>';
    } else if (d && d.status === 'live' && d.card && !inningsBreak(d.card) &&
               Date.now() - Date.parse(d.updated_at) > 5 * 60000) {
      out += '<div class="banner idle" role="status">' + icon('clock') +
        '<span class="grow">Scorer is offline. Balls will appear when they reconnect.</span></div>';
    }
    if (S.flash) out += '<div class="banner ok" role="status">' + icon('check') + '<span class="grow">' + esc(S.flash.text) + '</span></div>';
    return out;
  }
  function renderBanners(quiet) {
    var el = app.querySelector('.banners');
    if (!el) return;
    var html = bannersHtml();
    if (html === lastBanners && quiet) return;
    lastBanners = html;
    el.innerHTML = html;
  }

  // ------------------------------------------------------------- pieces

  function header(club, extra) {
    var name = (club && club.name) || (S.data && S.data.club) || 'Club Manager';
    return '<header class="top"><div class="in">' +
      '<div class="avatar" aria-hidden="true">' + esc((club && club.initials) || initials(name)) + '</div>' +
      '<div class="who"><div class="club">' + esc(name) + '</div><div class="tag">Club Manager · public scorecard</div></div>' +
      (extra || '') +
      '<a class="btn secondary sm" href="#get">Get the app</a></div></header>';
  }
  function footer() {
    var tz = '';
    try { tz = Intl.DateTimeFormat().resolvedOptions().timeZone; } catch (e) { /* ignore */ }
    return '<footer class="foot"><div class="in">' +
      (S.wide
        ? '<span>Scored live with Club Manager · <a href="' + esc(apk()) + '">Score your own matches free</a></span><span>Times shown in your time zone' + (tz ? ' (' + esc(tz) + ')' : '') + '</span>'
        : 'Scored live with Club Manager · <a href="' + esc(apk()) + '">Score your own matches free</a>') +
      '</div></footer>';
  }
  function getCard() {
    return '<div class="card dark-card ' + (S.wide ? 'stack' : 'row') + '" id="get">' +
      '<div class="grow"><div class="t">Run your own club?</div><div class="sub">' +
      (S.wide ? 'Free live scoring, team money with WhatsApp statements, and tournaments.' : 'Free scoring, team money and tournaments') +
      '</div></div><a class="btn gold ' + (S.wide ? 'md' : 'sm') + '" href="' + esc(apk()) + '">' + (S.wide ? 'Get the app' : 'Get app') + '</a></div>';
  }
  function ballChip(b) {
    var k = { four: 'b4', six: 'b6', wicket: 'bw', extra: 'bx' }[b.kind] || '';
    return '<span class="ball ' + k + '">' + esc(b.label) + '</span>';
  }
  function tabsHtml(tabs) {
    return '<nav class="tabs" aria-label="Sections"><div class="in" role="tablist">' + tabs.map(function (t) {
      if (t.href) return '<a class="tab" href="' + esc(t.href) + '">' + esc(t.label) + '</a>';
      return '<button type="button" role="tab" class="tab' + (S.tab === t.id ? ' on' : '') + '" aria-selected="' + (S.tab === t.id) +
        '" data-tab="' + t.id + '">' + esc(t.label) + '</button>';
    }).join('') + '</div></nav>';
  }
  function stateCard(ill, title, text, btn) {
    return '<div class="card empty">' + ill + '<div class="h2">' + esc(title) + '</div><div class="sub">' + esc(text) + '</div>' + (btn || '') + '</div>';
  }
  function page(head, hero, nav, body) {
    return head + (hero || '') + (nav || '') +
      '<div class="content"><div class="in">' + '<div class="banners">' + bannersHtml() + '</div>' + body + '</div></div>' + footer();
  }

  // ------------------------------------------------------------- match

  function inningsOf(c, side) {
    var r = null;
    // The match's own innings: a Super Over is shown apart.
    (c.innings || []).forEach(function (i) { if (i.side === side && !i.super_over) r = i; });
    return r;
  }
  function soName(k) { return k > 1 ? 'Super Over ' + k : 'Super Over'; }
  // Between innings: after the first of a pair the chase is next; after the
  // second, scores level means a Super Over, otherwise the result is coming.
  function breakInfo(c) {
    var inn = c.innings, last = inn[inn.length - 1], prev = inn[inn.length - 2];
    var other = last.side === 'A' ? 'B' : 'A';
    var label = last.super_over ? soName(last.super_over) : 'Innings break';
    if (last.n % 2 === 1) return { label: label, need: teamName(c, other) + ' need ' + (last.score + 1) + ' to win', sub: 'This page goes on as soon as the chase starts.' };
    if (prev && prev.score === last.score) return { label: last.super_over ? soName(last.super_over) + ' tied' : 'Match tied', line: 'Scores level', sub: 'This page goes on if a Super Over is played.' };
    return { label: 'Match over', line: 'Result coming', sub: 'The result shows here in a moment.' };
  }
  function innName(i) { return i.super_over ? soName(i.super_over) + ' · ' + i.team : i.team + ' innings'; }
  function inningsBreak(c) {
    if (c.status !== 'live' || c.live) return false;
    var inn = c.innings || [];
    return inn.length > 0 && inn[inn.length - 1].complete;
  }
  function teamName(c, side) { return (c.teams && c.teams[side] && c.teams[side].name) || side; }
  function needLine(need) {
    var m = String(need).match(/^(.*? need )(.*)$/);
    return m ? esc(m[1]) + '<b>' + esc(m[2]) + '</b>' : '<b>' + esc(need) + '</b>';
  }

  function heroLine(c) {
    var l = c.live;
    if (c.status === 'completed') {
      if (c.no_result) return '<div class="line"><span class="badge void">No result</span> ' + esc(c.result) + '</div>';
      return '<div class="line"><span class="result">' + esc(c.result) + '</span></div>';
    }
    if (c.status === 'live') {
      var so = l && l.super_over ? '<span class="badge paid">' + esc(soName(l.super_over)) + '</span> ' : '';
      if (l && l.need) return '<div class="line">' + so + needLine(l.need) + (l.rrr && !so ? ' · RRR ' + esc(l.rrr) : '') + (so ? '' : ' · CRR ' + esc(l.crr)) + '</div>';
      if (l && so) return '<div class="line">' + so + 'Scores level · one over each</div>';
      if (l) return '<div class="line">CRR ' + esc(l.crr) + (c.toss && (c.innings || []).length === 1 ? ' · ' + esc(c.toss) : '') + '</div>';
      if (inningsBreak(c)) {
        var b = breakInfo(c);
        return '<div class="line">' + esc(b.label) + ' · ' + (b.need ? needLine(b.need) : esc(b.line)) + '</div>';
      }
      return '<div class="line">' + esc(c.toss || 'Waiting for the first ball') + '</div>';
    }
    return '';
  }

  function badgeFor(c) {
    if (c.status === 'live') return '<span class="badge live">● Live</span>';
    if (c.status === 'completed') return '<span class="badge light">' + (c.no_result ? 'No result' : 'Result') + '</span>';
    return '<span class="badge light">Upcoming</span>';
  }

  function matchHero(c, d) {
    var comp = c.comp + (c.status === 'completed' ? ' · ' + fmt(c.starts_at, { day: 'numeric', month: 'short', year: 'numeric' }) : '');
    if (c.status === 'upcoming') {
      var A = c.teams.A, B = c.teams.B;
      var side = function (t) {
        var col = t.color || '#0F5C46';
        return '<div class="side"><div class="avatar" style="color:' + esc(col) + '">' + esc(t.short || initials(t.name)) + '</div><div class="nm">' + esc(t.name) + '</div></div>';
      };
      return '<section class="hero"><div class="in">' +
        '<div class="between"><span class="comp">' + esc(c.comp) + '</span>' + badgeFor(c) + '</div>' +
        '<div class="vs">' + side(A) + '<span class="mid">vs</span>' + side(B) + '</div>' +
        '<div class="line">' + esc(c.no_date ? 'Date to be announced' : when(c.starts_at)) + (c.venue ? ' · ' + esc(c.venue) : '') + '</div>' +
        (followPill(c) ? '<div>' + followPill(c) + '</div>' : '') +
        '</div></section>';
    }
    var lead = (c.summary && c.summary.lead) || 'A';
    var other = lead === 'A' ? 'B' : 'A';
    var i1 = inningsOf(c, lead), i2 = inningsOf(c, other);
    var notBatted = c.status === 'completed' ? 'Did not bat' : 'Yet to bat';
    var upd = c.status === 'live'
      ? '<div class="upd"><span class="dot pulse' + (Date.now() - Date.parse(d.updated_at) > 300000 ? ' stale' : '') + '"></span><span data-ago="' + esc(d.updated_at) + '">Updated ' + esc(ago(d.updated_at)) + '</span></div>'
      : '';
    if (S.wide) {
      var l = c.live;
      var box = l ? '<div class="overbox"><div class="between"><span class="lbl">' + esc(l.over_label) + '</span><span class="upd">' +
          '<span data-ago="' + esc(d.updated_at) + '">Updated ' + esc(ago(d.updated_at)) + '</span></span></div>' +
          '<div class="balls">' + (l.this_over || []).map(ballChip).join('') + (l.this_over && l.this_over.length ? '' : '<span class="sub">New over</span>') + '</div>' +
          '<div class="sub">' + overSub(l) + '</div></div>' : '';
      var otherLine = i2 ? esc(teamName(c, other)) + ' ' + esc(i2.score + '/' + i2.wkts) + ' (' + esc(i2.overs) + ')' : '';
      var ln = heroLine(c).replace('<div class="line">', '<div class="line">' + (otherLine ? otherLine + ' · ' : ''));
      return '<section class="hero"><div class="in"><div class="main">' +
        '<div class="row" style="gap:10px;flex-wrap:wrap"><span class="comp">' + esc(comp) + (c.venue ? ' · ' + esc(c.venue) : '') + '</span>' + badgeFor(c) + followPill(c) + '</div>' +
        '<div class="big"><span class="team">' + esc(teamName(c, lead)) + '</span>' +
        (i1 ? '<span class="score num">' + esc(i1.score + '/' + i1.wkts) + '</span><span class="ov">(' + esc(i1.overs) + ' ov)</span>' : '<span class="ov">' + notBatted + '</span>') +
        '</div>' + ln + (l ? '' : upd) + '</div>' + box + '</div></section>';
    }
    function teamRow(side, inn, cls) {
      return '<div class="between ' + cls + '"><span class="team">' + esc(teamName(c, side)) + '</span>' +
        (inn ? '<span class="score num">' + esc(inn.score + '/' + inn.wkts) + ' <small>(' + esc(inn.overs) + ')</small></span>' : '<span class="ov">' + notBatted + '</span>') + '</div>';
    }
    return '<section class="hero"><div class="in">' +
      '<div class="between"><span class="comp">' + esc(comp) + '</span>' + badgeFor(c) + '</div>' +
      teamRow(lead, i1, '') + teamRow(other, i2, 'second') + heroLine(c) +
      (followPill(c) ? '<div class="between">' + (upd || '<span></span>') + followPill(c) + '</div>' : upd) +
      '</div></section>';
  }

  function overSub(l) {
    var parts = [];
    if (l.partnership) parts.push('Partnership ' + esc(l.partnership));
    if (l.last_wicket) parts.push('Last wicket: ' + esc(l.last_wicket));
    return parts.join(' · ');
  }

  function battingTable(rows, title, withHow) {
    return '<div class="tw' + (withHow ? ' join' : '') + '"><table class="tbl"><thead><tr><th scope="col">' + esc(title) + '</th><th>R</th><th>B</th><th>4s</th><th>6s</th><th>SR</th></tr></thead><tbody>' +
      rows.map(function (b) {
        return '<tr><td class="nm"><b>' + esc(b.name) + (b.star ? '*' : '') + '</b>' + (withHow ? '<span class="how">' + esc(b.how) + '</span>' : '') + '</td>' +
          '<td><b>' + esc(b.r) + '</b></td><td>' + esc(b.b) + '</td><td>' + esc(b['4s']) + '</td><td>' + esc(b['6s']) + '</td><td>' + esc(b.sr) + '</td></tr>';
      }).join('') + '</tbody></table></div>';
  }
  function bowlingTable(rows, title, full) {
    return '<div class="tw"><table class="tbl"><thead><tr><th scope="col">' + esc(title) + '</th><th>O</th><th>M</th><th>R</th><th>W</th>' + (full ? '<th>NB</th><th>WD</th>' : '') + '<th>Econ</th></tr></thead><tbody>' +
      rows.map(function (b) {
        return '<tr><td class="nm"><b>' + esc(b.name) + '</b></td><td>' + esc(b.o) + '</td><td>' + esc(b.m) + '</td><td>' + esc(b.r) + '</td><td><b>' + esc(b.w) + '</b></td>' +
          (full ? '<td>' + esc(b.nb) + '</td><td>' + esc(b.wd) + '</td>' : '') + '<td>' + esc(b.econ) + '</td></tr>';
      }).join('') + '</tbody></table></div>';
  }

  // A small field with one shot: degrees clockwise from straight, runs off
  // the bat, and how far it went (percent of the way to the rope).
  function miniWheel(shot) {
    var deg = +shot[0] || 0, runs = +shot[1] || 0, dist = shot.length > 2 ? +shot[2] : null;
    var reach = runs >= 4 ? 0.97 : dist != null ? Math.max(0.08, Math.min(0.97, 0.97 * dist / 100)) : 0.3 + 0.12 * runs;
    var a = (deg - 90) * Math.PI / 180, x = 22 + Math.cos(a) * 21 * reach, y = 22 + Math.sin(a) * 21 * reach;
    var col = runs >= 6 ? '#F29A4A' : runs >= 4 ? '#7FB0FF' : '#FFFFFFD9';
    return '<svg class="mini" width="44" height="44" viewBox="0 0 44 44" aria-hidden="true">' +
      '<circle cx="22" cy="22" r="22" fill="#3E8E4A"/><circle cx="22" cy="22" r="21" fill="#4C9B57"/>' +
      '<circle cx="22" cy="22" r="10.5" fill="none" stroke="#FFFFFF80" stroke-dasharray="1.5 2"/>' +
      '<rect x="20.9" y="17.6" width="2.2" height="5.3" rx="1" fill="#D9C58F"/>' +
      '<line x1="22" y1="22" x2="' + x.toFixed(1) + '" y2="' + y.toFixed(1) + '" stroke="' + col + '" stroke-width="' + (runs >= 4 ? 1.8 : 1.2) + '" stroke-linecap="round"/>' +
      '<circle cx="22" cy="22" r="2" fill="#fff"/></svg>';
  }

  // A fan's comment from the Facebook live, between the balls: pale blue,
  // with why it's there and the club's answer under a question.
  function fanRow(e) {
    var words = String(e.name || 'A fan').trim().split(/\s+/);
    var ini = (words[0] || '?').charAt(0) + (words.length > 1 ? words[1].charAt(0) : (words[0] || '').charAt(1));
    var why = e.why === 'pinned' ? ['pin', '\uD83D\uDCCC Pinned'] :
      e.why === 'question' ? ['q', 'Question'] :
      e.why === 'popular' ? ['pop', '\uD83D\uDC4D ' + (e.likes || 0) + ' likes'] :
      e.why === 'liked' ? ['club', 'Liked by the club'] : ['club', 'Club replied'];
    return '<div class="li fan top-al"><span class="av">' + esc(ini.toUpperCase()) + '</span><div class="grow">' +
      '<div class="who"><b>' + esc(e.name || 'A fan') + '</b> <span class="tag ' + why[0] + '">' + esc(why[1]) + '</span></div>' +
      '<div class="ink body">' + esc(e.text) + '</div>' +
      (e.reply ? '<div class="reply"><b>Club:</b> ' + esc(e.reply) + '</div>' : '') + '</div></div>';
  }

  function commentaryRows(list, limit) {
    var c = card(), out = '', lastInn = null;
    // The short list on the Live tab is balls only.
    var items = limit ? list.filter(function (e) { return e.kind !== 'fan'; }).slice(0, limit) : list;
    items.forEach(function (e) {
      if (!limit && e.inn !== lastInn) {
        var inn = (c.innings || [])[e.inn - 1];
        out += '<div class="li inn">' + esc(inn ? innName(inn) + ' · ' + inn.score + '/' + inn.wkts + ' (' + inn.overs + ')' : 'Innings ' + e.inn) + '</div>';
        lastInn = e.inn;
      }
      if (e.kind === 'fan') {
        out += fanRow(e);
        return;
      }
      if (e.end_over && !limit) {
        out += '<div class="li band"><div><b>' + esc(e.end_over) + '</b>' +
          (e.over_detail ? '<div class="sub">' + esc(e.over_detail) + '</div>' : '') + '</div></div>';
      }
      if (e.ms && !limit) e.ms.forEach(function (t) { out += '<div class="li mile">★ ' + esc(t) + '</div>'; });
      var text = esc(e.text).replace(/\b(FOUR!?|SIX!?|OUT!?)(?=\W|$)/g, function (w) {
        var k = w.indexOf('FOUR') === 0 ? 'c4' : w.indexOf('SIX') === 0 ? 'c6' : 'cw';
        return '<b class="' + k + '">' + w + '</b>';
      });
      out += '<div class="li top-al comm' + (e.kind === 'wicket' ? ' wkt' : '') + '"><span class="ov num">' + esc(e.over) + '</span>' + ballChip(e) +
        '<div class="grow"><div class="ink head">' + text + (e.free_hit ? ' <span class="badge paid">Free hit</span>' : '') + '</div>' +
        (e.body ? '<div class="sub ink body">' + esc(e.body) + '</div>' : '') +
        (e.dis ? '<div class="dis">' + esc(e.dis) + '</div>' : '') + '</div>' +
        (e.shot ? miniWheel(e.shot) : '') + '</div>';
    });
    return out || '<div class="li"><span class="sub">No balls yet.</span></div>';
  }

  function shareButtons(c, label) {
    return '<button type="button" class="btn wa block" data-act="share">' + icon('wa') + esc(label) + '</button>';
  }

  function liveTab(c) {
    var l = c.live, out = '';
    if (inningsBreak(c)) {
      var last = c.innings[c.innings.length - 1], b = breakInfo(c);
      out += '<div class="card stack"><div class="label">' + esc(b.label) + '</div><div class="t">' + esc(last.team) + ' ' + esc(last.score + '/' + last.wkts) + ' (' + esc(last.overs) + ' ov)</div>' +
        '<div class="sub">' + esc((b.need ? b.need + '. ' : '') + b.sub) + '</div></div>';
    } else if (!l) {
      out += '<div class="card stack"><div class="label">About to start</div><div class="sub ink">' + esc(c.toss || 'The toss is done. Waiting for the first ball.') + '</div></div>';
    }
    if (l) {
      var bats = [];
      if (l.striker) bats.push(Object.assign({ star: true }, l.striker));
      if (l.non_striker) bats.push(l.non_striker);
      if (bats.length) out += battingTable(bats, 'Batsman', false);
      if (l.bowler) out += bowlingTable([l.bowler], 'Bowler', false);
      out += '<div class="card tight stack"><div class="between"><span class="label">' + esc(l.over_label) + '</span><span class="sub">' + esc(l.this_over_runs) + ' run' + (l.this_over_runs === 1 ? '' : 's') + '</span></div>' +
        '<div class="balls">' + ((l.this_over || []).map(ballChip).join('') || '<span class="sub">New over</span>') + '</div>' +
        (l.free_hit ? '<div><span class="badge paid">Free hit next ball</span></div>' : '') +
        '<div class="sub">' + overSub(l) + '</div></div>';
    }
    if (c.commentary) {
      out += '<div class="label">Commentary</div><div class="list">' + commentaryRows(c.commentary, 6) + '</div>';
      if (c.commentary.length > 6) out += '<button type="button" class="btn ghost" data-tab="commentary">All commentary ›</button>';
    }
    if (!S.wide) out += followCard(c);
    out += shareButtons(c, 'Share live score');
    out += getCard();
    return out;
  }

  function pickInnings(c) {
    var inn = c.innings || [];
    if (S.inn != null && inn[S.inn]) return S.inn;
    return Math.max(0, inn.length - 1);
  }

  // A result the club typed in after the match: totals only, no ball by ball.
  function manualCard(c) {
    var rows = (c.innings || []).map(function (i) {
      return '<div class="between"><span class="t">' + esc(i.team) + '</span><span class="num t">' + esc(i.score + '/' + i.wkts) +
        ' <small class="sub">(' + esc(i.overs) + ' ov)</small></span></div>';
    }).join('');
    return '<div class="card stack">' + rows + (c.result ? '<div class="t">' + esc(c.result) + '</div>' : '') +
      '<div class="sub">The club entered this result after the match, so there is no ball-by-ball scorecard.</div></div>';
  }

  function scorecardTab(c, withSquads) {
    var inns = c.innings || [];
    if (c.manual) return manualCard(c);
    if (!inns.length) return '<div class="card"><div class="sub">The scorecard starts with the first ball.</div></div>';
    var k = pickInnings(c), i = inns[k], out = '';
    if (inns.length > 1) {
      out += '<div class="chips" role="tablist">' + inns.map(function (x, n) {
        return '<button type="button" class="chip' + (n === k ? ' on' : '') + '" data-inn="' + n + '">' + esc((x.super_over ? soName(x.super_over) + ' · ' : '') + x.team + ' ' + x.score + '/' + x.wkts) + '</button>';
      }).join('') + '</div>';
    }
    out += inningsHero(c, inns, k);
    var bats = (i.batting || []).map(function (b) { return Object.assign({ star: b.striker }, b); });
    var e = i.extras || {};
    var ex = ['b', 'lb', 'w', 'nb', 'pen'].filter(function (x) { return e[x]; }).map(function (x) { return x + ' ' + e[x]; }).join(', ');
    out += '<div>' + battingTable(bats, S.wide ? i.team + ' batting' : 'Batsman', true) +
      '<div class="tfoot">Extras <b>' + esc(e.total || 0) + '</b>' + (ex ? ' (' + esc(ex) + ')' : '') + '</div>' +
      '<div class="tfoot"><b>Total ' + esc(i.score + '/' + i.wkts) + '</b> <span class="sub">(' + esc(i.overs) + ' ov, RR ' + esc(i.rr) + ')</span></div>' +
      ((i.dnb || []).length ? '<div class="tfoot sub">' + (i.complete ? 'Did not bat: ' : 'Yet to bat: ') + esc(i.dnb.join(', ')) + '</div>' : '') +
      '</div>';
    if ((i.fow || []).length) {
      out += '<div><div class="band">Fall of wickets</div><div class="tfoot" style="line-height:20px">' + esc(i.fow.map(function (f) {
        return f.n + '-' + f.score + ' (' + first(f.name) + ', ' + f.over + ' ov)';
      }).join(', ')) + '</div></div>';
    }
    if ((i.bowling || []).length) out += bowlingTable(i.bowling, S.wide ? (teamName(c, i.side === 'A' ? 'B' : 'A') + ' bowling') : 'Bowler', true);
    if ((i.partnerships || []).length) {
      out += '<div><div class="band">Partnerships</div><div class="tfoot" style="line-height:22px">' + esc(i.partnerships.map(function (p) {
        return ordinal(p.n) + ' ' + p.runs + ' (' + p.balls + ') ' + p.a + '–' + p.b;
      }).join(' · ')) + '</div></div>';
    }
    if (c.toss) out += '<div class="sub">Toss: ' + esc(c.toss) + '</div>';
    if (withSquads && c.squads) out += squadsCard(c, true);
    return out;
  }
  // The same innings summary as the app: a green hero with a badge, the team,
  // the big score and the target or result, then four highlight tiles.
  function inningsLine(c, inns, k) {
    var i = inns[k], prev = inns[k - 1], last = k === inns.length - 1;
    if (k % 2 === 0) {
      if (!i.complete) return null;
      var next = inns[k + 1];
      return { head: 'Target ' + (i.score + 1), sub: next ? next.team + ' chasing' : null };
    }
    if (!prev) return null;
    var t = prev.score + 1;
    if (!i.complete) return { head: i.team + ' need ' + Math.max(0, t - i.score) + ' to win', sub: null };
    if (last && c.result) return { head: c.result, sub: null };
    if (i.score === prev.score) return { head: i.super_over ? 'Super Over tied' : 'Match tied', sub: null };
    if (i.score > prev.score) return { head: i.team + ' won', sub: null };
    var d = prev.score - i.score;
    return { head: prev.team + ' won by ' + d + ' run' + (d === 1 ? '' : 's'), sub: null };
  }
  function inningsHero(c, inns, k) {
    var i = inns[k], l = inningsLine(c, inns, k);
    var badge = i.super_over ? soName(i.super_over) : 'Innings ' + (k + 1);
    var bat = i.batting || [], bowl = i.bowling || [];
    var top = bat.reduce(function (a, b) { return !a || b.r > a.r || (b.r === a.r && b.b < a.b) ? b : a; }, null);
    var best = bowl.reduce(function (a, b) { return !a || b.w > a.w || (b.w === a.w && b.r < a.r) ? b : a; }, null);
    var fours = bat.reduce(function (a, b) { return a + (b['4s'] || 0); }, 0);
    var sixes = bat.reduce(function (a, b) { return a + (b['6s'] || 0); }, 0);
    var tiles = [
      ['Top score', top ? top.name + ' ' + top.r + (top.out ? '' : '*') + ' (' + top.b + ')' : '-'],
      ['Best bowling', best ? best.name + ' ' + best.w + '-' + best.r + ' (' + best.o + ')' : '-'],
      ['Boundaries', fours + ' fours · ' + sixes + ' sixes'],
      ['Extras', String((i.extras || {}).total || 0)]
    ];
    return '<div class="ihero"><span class="ibadge">' + esc(badge) + '</span>' +
      '<div class="iteam">' + esc(i.team) + '</div>' +
      '<div class="iscore"><b>' + esc(i.score + '/' + i.wkts) + '</b> <span>(' + esc(i.overs) + ' ov) · RR ' + esc(i.rr) + '</span></div>' +
      (l ? '<div class="iline"><b>' + esc(l.head) + '</b>' + (l.sub ? '<span>' + esc(l.sub) + '</span>' : '') + '</div>' : '') +
      '</div>' +
      (bat.length ? '<div class="itiles">' + tiles.map(function (t) {
        return '<div class="itile"><span>' + esc(t[0]) + '</span><b>' + esc(t[1]) + '</b></div>';
      }).join('') + '</div>' : '');
  }
  function ordinal(n) {
    var s = ['th', 'st', 'nd', 'rd'], v = n % 100;
    return n + (s[(v - 20) % 10] || s[v] || s[0]);
  }

  function commentaryTab(c) {
    if (!c.commentary) return '<div class="card"><div class="sub">The club has turned commentary off for this match.</div></div>';
    return '<div class="list">' + commentaryRows(c.commentary, 0) + '</div>';
  }

  function squadsCard(c, playing) {
    var sq = c.squads || {};
    function side(s) {
      var x = sq[s] || { count: 0, names: [] };
      var names = x.names || [];
      var shown = playing || names.length <= 7 ? names : names.slice(0, 6).concat(['+' + (names.length - 6)]);
      return '<div class="between"><span class="sub">' + esc(teamName(c, s)) + '</span><span class="sub">' +
        (x.count ? esc(x.count) + (x.squad ? ' in squad' : (playing ? ' players' : ' confirmed')) : 'Not announced') + '</span></div>' +
        (names.length ? '<div class="sub ink">' + esc(shown.join(', ')) + '</div>' : '');
    }
    return '<div class="card stack"><div class="t">' + (playing ? 'Playing XI' : 'Squads') + '</div>' + side('A') +
      '<div style="height:1px;background:var(--line)"></div>' + side('B') + '</div>';
  }

  // "08:30" -> "8:30 AM" (the organiser's own clock time).
  function clock(hm) {
    var m = String(hm).match(/^(\d{1,2}):(\d{2})$/);
    if (!m) return String(hm);
    var h = +m[1];
    return (h % 12 || 12) + ':' + m[2] + (h < 12 ? ' AM' : ' PM');
  }

  // Overs, ball and the optional set-up the organiser filled in.
  function detailsCard(c) {
    var d = c.details || {}, rows = [];
    var ov = (c.overs ? c.overs + ' overs' : '') + (c.bpo && c.bpo !== 6 ? ' · ' + c.bpo + ' balls an over' : '');
    if (ov) rows.push(['Format', ov]);
    if (c.ball) rows.push(['Ball', c.ball === 'hard' ? 'Hard ball' : c.ball === 'tape' ? 'Tape ball' : c.ball]);
    if (typeof c.free_hit === 'boolean') rows.push(['Free hit', c.free_hit ? 'After a no-ball' : 'No']);
    if (d.report_at) rows.push(['Report by', clock(d.report_at)]);
    if (d.umpires) rows.push(['Umpires', d.umpires]);
    if (d.scorer) rows.push(['Scorer', d.scorer]);
    if (!rows.length) return '';
    return '<div class="card stack" style="gap:8px"><div class="t">Match details</div>' + rows.map(function (r) {
      return '<div class="between" style="gap:12px"><span class="sub">' + esc(r[0]) + '</span><span class="ink" style="text-align:right">' + esc(r[1]) + '</span></div>';
    }).join('') + '</div>';
  }

  function upcomingBody(c) {
    var out;
    if (c.no_date) {
      out = '<div class="card stack" style="text-align:center;gap:6px"><div class="label">Date</div>' +
        '<div class="t">To be announced</div>' +
        '<div class="sub">The organiser hasn\'t set the date yet. This page updates by itself.</div></div>';
      if (c.venue) out += '<div class="btns"><a class="btn secondary" target="_blank" rel="noopener" href="https://www.google.com/maps/search/?api=1&query=' + encodeURIComponent(c.venue) + '">' + icon('pin') + 'Directions</a></div>';
    } else {
      var left = countdown(c.starts_at);
      out = '<div class="card stack" style="text-align:center;gap:6px"><div class="label">Starts in</div>' +
        '<div class="count num" data-countdown="' + esc(c.starts_at) + '">' + esc(left || 'Starting soon') + '</div>' +
        '<div class="sub">This page turns live when the first ball is scored. No refresh needed.</div></div>';
      out += '<div class="btns"><button type="button" class="btn secondary" data-act="ics">' + icon('cal') + 'Add to calendar</button>' +
        (c.venue ? '<a class="btn secondary" target="_blank" rel="noopener" href="https://www.google.com/maps/search/?api=1&query=' + encodeURIComponent(c.venue) + '">' + icon('pin') + 'Directions</a>' : '') + '</div>';
    }
    out += detailsCard(c);
    if (c.squads) out += squadsCard(c, false);
    if (c.h2h) out += '<div class="card stack" style="gap:6px"><div class="t">Head to head</div><div class="sub">' + esc(c.h2h) + '</div></div>';
    if (c.toss) out += '<div class="card"><div class="sub ink">' + esc(c.toss) + '</div></div>';
    if (!S.wide) out += followCard(c) + shareButtons(c, 'Share this match') + getCard();
    return out;
  }

  function summaryTab(c) {
    var out = '';
    if (c.no_result) out += '<div class="card row"><span class="badge void">No result</span><div class="grow sub ink">' + esc(c.result) + '</div></div>';
    if (c.manual) out += '<div class="card row"><span class="badge grey">Result only</span><div class="grow sub ink">The club entered this result after the match. There is no ball-by-ball scorecard.</div></div>';
    if (c.pom) {
      out += '<div class="card pom row"><div class="ph">' + esc(c.pom.initials || initials(c.pom.name)) + '</div><div class="grow">' +
        '<div class="k">PLAYER OF THE MATCH</div><div class="nm">' + esc(c.pom.name) + '</div><div class="ln">' +
        esc([c.pom.team, c.pom.line].filter(Boolean).join(' · ')) + '</div></div></div>';
    }
    if (c.top_batter || c.best_bowling) {
      var box = function (lbl, x) {
        return x ? '<div class="card tight"><div class="label">' + lbl + '</div><div class="t">' + esc(x.name) + '</div><div class="sub">' + esc(x.team + ' · ' + x.line) + '</div></div>' : '<div></div>';
      };
      out += '<div class="grid2">' + box('Top batsman', c.top_batter) + box('Best bowling', c.best_bowling) + '</div>';
    }
    if ((c.awards || []).length) {
      out += '<div class="list">' + c.awards.map(function (a) {
        return '<div class="li"><div class="grow"><div class="label">' + esc(a.title) + '</div><div class="t">' + esc(a.name) + '</div></div></div>';
      }).join('') + '</div>';
    }
    if (c.summary_text) out += '<div class="card tight stack" style="gap:6px"><div class="t">Match summary</div><div class="sub ink" style="line-height:20px">' + esc(c.summary_text) + '</div></div>';
    if (c.standing) {
      var t = c.tournament;
      out += '<div class="card tight row"><div class="grow"><div class="t">' + esc(c.standing.name || 'Group ' + c.standing.group) + ' after this match</div><div class="sub">' + esc(c.standing.line) + '</div></div>' +
        (t && t.public ? '<a class="chip" href="' + esc(pageUrl('t', t.code)) + '">Table</a>' : '') + '</div>';
    }
    if (!S.wide) {
      out += '<div class="btns"><button type="button" class="btn secondary" data-act="image">' + icon('img') + 'Result image</button>' +
        '<button type="button" class="btn wa" data-act="share">' + icon('wa') + 'Share</button></div>';
      out += getCard();
    }
    return out;
  }

  function asideHtml(c) {
    var out = followCard(c);
    if (c.status === 'live' && c.commentary && S.tab !== 'commentary') {
      out += '<div class="card stack" style="gap:10px"><div class="t">Commentary</div>' +
        '<div class="list" style="border:0;border-radius:0">' + commentaryRows(c.commentary, 5) + '</div>' +
        '<button type="button" class="btn ghost sm" data-tab="commentary" style="align-self:flex-start;padding:0">All commentary ›</button></div>';
    }
    out += '<div class="card stack" style="gap:10px"><div class="t">Share this match</div><div class="btns">' +
      '<a class="btn wa md" target="_blank" rel="noopener" href="' + esc(waLink()) + '">' + icon('wa') + 'WhatsApp</a>' +
      '<button type="button" class="btn secondary md" data-act="copy">' + icon('copy') + 'Copy link</button></div>' +
      (c.status === 'completed' ? '<button type="button" class="btn secondary md" data-act="image">' + icon('img') + 'Result image</button>' : '') +
      '</div>';
    out += getCard();
    return out;
  }

  function matchView(d) {
    var c = d.card;
    var tour = c.tournament && c.tournament.public
      ? '<a class="btn ghost md" href="' + esc(pageUrl('t', c.tournament.code)) + '">' + esc(c.tournament.name) + '</a>' : '';
    var head = header(c.club, S.wide ? tour : '');
    var hero = matchHero(c, d);
    if (c.status === 'upcoming') {
      var body = upcomingBody(c);
      if (S.wide) body = '<div class="cols"><div class="mainc">' + body + '</div><aside>' + asideHtml(c) + '</aside></div>';
      return page(head, hero, '', body);
    }
    var tabs = c.status === 'live'
      ? [{ id: 'live', label: 'Live' }, { id: 'scorecard', label: 'Scorecard' }]
      : [{ id: 'summary', label: 'Summary' }, { id: 'scorecard', label: S.wide ? 'Scorecard' : 'Scorecard' }];
    if (c.commentary && !c.manual) tabs.push({ id: 'commentary', label: 'Commentary' });
    if (S.wide && c.squads) tabs.push({ id: 'squads', label: 'Squads' });
    if (S.wide && c.tournament && c.tournament.public) tabs.push({ label: 'Points table', href: pageUrl('t', c.tournament.code) });
    if (!tabs.some(function (t) { return t.id === S.tab; })) S.tab = tabs[0].id;
    var main;
    switch (S.tab) {
      case 'scorecard': main = scorecardTab(c, !S.wide); break;
      case 'commentary': main = commentaryTab(c); break;
      case 'squads': main = squadsCard(c, true); break;
      case 'summary': main = summaryTab(c); break;
      default: main = S.wide ? scorecardTab(c, false) : liveTab(c);
    }
    if (S.wide) main = '<div class="cols"><div class="mainc">' + main + '</div><aside>' + asideHtml(c) + '</aside></div>';
    else if (S.tab === 'scorecard' || S.tab === 'commentary') main += shareButtons(c, c.status === 'live' ? 'Share live score' : 'Share');
    // The club's live video, when the studio is sending this match.
    if (c.status === 'live' && (W.url || W.off)) main = '<div class="watch-slot"></div>' + main;
    return page(head, hero, tabsHtml(tabs), main);
  }

  function matchTitle(c) {
    var s = c.summary || {};
    var a = s.a || {}, b = s.b || {};
    var lead = s.lead === 'B' ? b : a;
    if (c.status === 'live') return (lead.score ? lead.name + ' ' + lead.score + ' (' + lead.overs + ') · ' : '') + 'LIVE · ' + a.name + ' v ' + b.name;
    if (c.status === 'completed') return c.result + ' · ' + a.name + ' v ' + b.name;
    return a.name + ' v ' + b.name + ' · ' + (c.no_date ? 'Date to be announced' : shortWhen(c.starts_at));
  }

  function shareText() {
    var c = card();
    if (!c) return document.title;
    if (S.r.kind === 't') return c.name + ': fixtures, results and points table';
    var s = c.summary || {}, a = s.a || {}, b = s.b || {};
    var score = function (x) { return x.score ? x.name + ' ' + x.score + ' (' + x.overs + ')' : ''; };
    if (c.status === 'live') {
      var lead = s.lead === 'B' ? b : a;
      return a.name + ' v ' + b.name + ' is LIVE. ' + (lead.score ? score(lead) + '. ' : '') + (c.live && c.live.need ? c.live.need + '. ' : '') + 'Follow ball by ball:';
    }
    if (c.status === 'completed') return c.result + '. ' + [score(a), score(b)].filter(Boolean).join(', ') + '. Full scorecard:';
    return a.name + ' v ' + b.name + ' · ' + (c.no_date ? 'Date to be announced' : shortWhen(c.starts_at)) + (c.venue ? ' · ' + c.venue : '') + '. Watch live here:';
  }
  function shareUrl() { return pageUrl(S.r.kind, (S.data && S.data.code) || S.r.code); }
  function waLink() { return 'https://wa.me/?text=' + encodeURIComponent(shareText() + '\n' + shareUrl()); }

  // ------------------------------------------------------------- tournament

  function mergedFixtures(d) {
    var c = d.card, byCode = {};
    (d.matches || []).forEach(function (m) { byCode[m.code] = m; });
    return (c.fixtures || []).map(function (f) {
      var m = f.match_code && byCode[f.match_code];
      if (!m) return f;
      var s = m.summary || {}, x = Object.assign({}, f);
      if (m.status === 'live') x.status = 'live';
      if (s.a && s.b) {
        var swap = s.a.name === f.b && s.b.name === f.a;
        var A = swap ? s.b : s.a, B = swap ? s.a : s.b;
        if (A.score) { x.a_score = A.score; x.a_overs = A.overs; }
        if (B.score) { x.b_score = B.score; x.b_overs = B.overs; }
        x.lead_is_b = (s.lead === 'B') !== swap;
      }
      if (m.status === 'live') x.line = s.line;
      if (m.status === 'completed' && s.line && !x.result) x.result = s.line;
      return x;
    });
  }

  function tournamentView(d) {
    var c = d.card;
    var fx = mergedFixtures(d);
    var live = fx.filter(function (f) { return f.status === 'live'; });
    var done = fx.filter(function (f) { return f.status === 'done'; }).reverse();
    var next = fx.filter(function (f) { return f.status !== 'done' && f.status !== 'live'; });
    var pct = c.total ? Math.round(100 * c.played / c.total) : 0;
    var hero = '<section class="hero dark"><div class="in" style="gap:8px">' +
      '<div class="row" style="gap:8px">' + '<span style="color:var(--gold)">' + icon('trophy', '') + '</span><h1 class="sg" style="margin:0;font-size:20px">' + esc(c.name) + '</h1></div>' +
      '<div class="sub" style="color:#C9D6D0">' + esc([c.teams_count + ' teams', c.format, c.dates, 'organised by ' + c.organiser].filter(Boolean).join(' · ')) + '</div>' +
      '<div class="bar" role="progressbar" aria-valuenow="' + pct + '" aria-valuemin="0" aria-valuemax="100"><span style="width:' + pct + '%"></span></div>' +
      '<div style="font-size:12px;color:#C9D6D0">' + esc(c.played + ' of ' + c.total + ' matches played') + '</div>' +
      (c.champion ? '<div class="row" style="gap:6px;color:var(--gold);font-weight:700">' + icon('trophy') + 'Champions: ' + esc(c.champion) + '</div>' +
        (c.runner_up ? '<div style="font-size:12px;color:#C9D6D0">Runners-up: ' + esc(c.runner_up) + '</div>' : '') : '') +
      '</div></section>';

    function link(f, inner, cls) {
      return f.match_code
        ? '<a class="' + cls + '" href="' + esc(pageUrl('m', f.match_code)) + '">' + inner + '</a>'
        : '<div class="' + cls + '">' + inner + '</div>';
    }
    function sc(score, overs) { return score ? esc(score) + (overs ? ' <span class="sub">(' + esc(overs) + ')</span>' : '') : '<span class="sub">Yet to bat</span>'; }
    var matches = '';
    live.forEach(function (f) {
      var rows = [['a', f.a, f.a_score, f.a_overs], ['b', f.b, f.b_score, f.b_overs]];
      if (f.lead_is_b) rows.reverse();
      matches += link(f, '<div class="between"><span class="sub">' + esc(f.stage) + ' · now</span><span class="badge live">● Live</span></div>' +
        rows.map(function (r, n) { return '<div class="between"><span class="t"' + (n ? ' style="color:var(--muted)"' : '') + '>' + esc(r[1]) + '</span><span class="num t">' + sc(r[2], r[3]) + '</span></div>'; }).join('') +
        (f.line ? '<div class="sub">' + esc(f.line) + '</div>' : ''), 'card stack live-card');
    });
    if (done.length) {
      matches += '<div class="label">Results</div><div class="list">' + done.map(function (f) {
        return link(f, '<div class="grow"><div class="t">' + esc(f.a) + ' ' + esc(f.a_score) + '</div><div class="t">' + esc(f.b) + ' ' + esc(f.b_score) + '</div>' +
          '<div class="sub">' + esc([f.stage, f.result, f.no_date ? '' : fmt(f.starts_at, { weekday: 'short', day: 'numeric', month: 'short' })].filter(Boolean).join(' · ')) + '</div></div>' +
          '<span class="badge paid">Result</span>', 'li top-al');
      }).join('') + '</div>';
    }
    if (next.length) {
      matches += '<div class="label">Upcoming</div><div class="list">' + next.map(function (f) {
        return link(f, '<div class="grow"><div class="t">' + esc(f.a + ' vs ' + f.b) + '</div><div class="sub">' +
          esc([f.stage, f.no_date ? 'Date not set' : shortWhen(f.starts_at), f.venue].filter(Boolean).join(' · ')) + '</div></div><span class="badge grey">Upcoming</span>', 'li');
      }).join('') + '</div>';
    }
    if (!fx.length) matches += '<div class="card"><div class="sub">Fixtures will appear here once the organiser adds them.</div></div>';

    var table = (c.tables || []).map(function (g) {
      return '<div><div class="band">' + esc(g.name || 'Group ' + g.group) + ' table</div><div class="tw" style="border-radius:0 0 10px 10px;border-top:0"><table class="tbl"><thead><tr><th scope="col">Team</th><th>P</th><th>W</th><th>L</th><th>NR</th><th>Pts</th><th>NRR</th></tr></thead><tbody>' +
        g.rows.map(function (r) {
          return '<tr><td><b>' + esc(r.pos) + '</b> ' + esc(r.team) + '</td><td>' + esc(r.p) + '</td><td>' + esc(r.w) + '</td><td>' + esc(r.l) + '</td><td>' + esc(r.nr) + '</td><td><b>' + esc(r.pts) + '</b></td><td>' + esc(r.nrr) + '</td></tr>';
        }).join('') + '</tbody></table></div></div>';
    }).join('') || '<div class="card"><div class="sub">The points table appears after the first group match.</div></div>';

    function leaders(title, rows) {
      if (!rows || !rows.length) return '';
      return '<div class="label">' + esc(title) + '</div><div class="list">' + rows.map(function (p, n) {
        return '<div class="li"><span class="rank">' + (n + 1) + '</span><div class="grow"><div class="t">' + esc(p.name) + '</div><div class="sub">' + esc(p.team) + '</div></div><span class="num t">' + esc(p.value) + '</span></div>';
      }).join('') + '</div>';
    }
    var stats = '';
    if ((c.awards || []).length) {
      stats += '<div class="label">Awards</div><div class="list">' + c.awards.map(function (a) {
        return '<div class="li"><div class="grow"><div class="label" style="color:var(--g700)">' + esc(a.title) + '</div><div class="t">' + esc(a.name) + '</div><div class="sub">' + esc([a.team, a.line].filter(Boolean).join(' · ')) + '</div></div></div>';
      }).join('') + '</div>';
    }
    stats += leaders('Top run scorers', c.top_runs) + leaders('Top wicket takers', c.top_wickets);
    if (!stats) stats = '<div class="card"><div class="sub">Player stats appear after the first match.</div></div>';

    var head = header(c.club);
    var share = '<button type="button" class="btn wa block" data-act="share">' + icon('wa') + 'Share tournament</button>';
    if (S.wide) {
      return page(head, hero, '', '<div class="cols"><div class="mainc">' + matches + '</div><aside>' + table + stats + share + getCard() + '</aside></div>');
    }
    var tabs = [{ id: 'matches', label: 'Matches' }, { id: 'table', label: 'Table' }, { id: 'stats', label: 'Stats' }];
    if (!tabs.some(function (t) { return t.id === S.tab; })) S.tab = 'matches';
    var body = S.tab === 'table' ? table : S.tab === 'stats' ? stats : matches;
    return page(head, hero, tabsHtml(tabs), body + share + getCard());
  }

  // ------------------------------------------------------------- states

  function skeleton() {
    return header(null) +
      '<section class="hero"><div class="in"><div class="skel" style="height:14px;width:50%;background:#2E7A62"></div>' +
      '<div class="skel" style="height:28px;width:70%;background:#2E7A62"></div><div class="skel" style="height:12px;width:40%;background:#2E7A62"></div></div></section>' +
      '<div class="content"><div class="in">' +
      '<div class="card stack"><div class="skel" style="height:14px;width:50%"></div><div class="skel" style="height:28px;width:70%"></div><div class="skel" style="height:12px;width:40%"></div></div>' +
      '<div class="card stack"><div class="skel" style="height:12px"></div><div class="skel" style="height:12px;width:85%"></div><div class="skel" style="height:12px;width:70%"></div></div>' +
      '</div></div>' + footer();
  }

  function stateView(d) {
    var what = S.r.kind === 't' ? 'tournament' : 'match';
    var body;
    if (!d) {
      body = stateCard('<div class="ill">' + icon('wifi', 'l') + '</div>', 'Can\'t load the score', 'Check your internet connection and try again.',
        '<button type="button" class="btn secondary" data-act="retry">' + icon('refresh') + 'Try again</button>');
    } else if (d.state === 'private') {
      body = stateCard('<div class="ill">' + icon('lock', 'l') + '</div>', 'This ' + what + ' is private',
        (d.club || 'The club') + ' hasn\'t made this ' + (what === 'match' ? 'scorecard' : 'tournament') + ' public. Ask the club to share it.',
        '<a class="btn secondary" href="' + esc(apk()) + '">Open in the app</a>');
    } else if (d.state === 'ok' && !d.card) {
      body = stateCard('<div class="ill">' + icon('clock', 'l') + '</div>', 'Scorecard coming soon',
        'This page fills in the next time the scorer saves the ' + what + ' with the latest app. It updates by itself.', '');
    } else {
      body = stateCard('<div class="ill red">' + icon('search', 'l') + '</div>', (what === 'match' ? 'Match' : 'Tournament') + ' not found',
        'The link may be wrong or the ' + what + ' was deleted. Check the link in your WhatsApp message.',
        '<a class="btn secondary" href="' + esc(apk()) + '">Get the app</a>');
    }
    return page(header(null), '', '', body);
  }

  // ------------------------------------------------------------- render

  function render() {
    // Redrawing would take the full-screen player out of the page and close
    // full screen; it redraws when the viewer comes out.
    if (watchFull()) { W.later = true; return; }
    var d = S.data, html, title = 'Club Manager';
    document.body.classList.toggle('wide', S.wide);
    if (!d && !S.err) html = skeleton();
    else if (!d || d.state !== 'ok' || !d.card) html = stateView(d);
    else if (S.r.kind === 't') { html = tournamentView(d); title = d.card.name + ' · Club Manager'; }
    else { html = matchView(d); title = matchTitle(d.card) + ' · Club Manager'; }
    document.title = title;
    var y = window.scrollY;
    app.innerHTML = html;
    placeWatch();
    lastBanners = bannersHtml();
    if (Math.abs(window.scrollY - y) > 2) window.scrollTo(0, y);
    connect();
  }

  // ------------------------------------------------------------- live video
  // The club's own live page: the studio's picture straight from the relay
  // over WebRTC (WHEP), under a second behind the ground. Facebook is 8 to
  // 15 seconds behind. Asked for every 15 s while the match is live; the
  // player element lives outside the page HTML so a new ball doesn't restart it.
  //
  // Full screen, the button, a double tap, a double click or the F key:
  //  - Chrome, Edge, Firefox, Android, iPad: the whole player goes full
  //    screen (Fullscreen API), and a phone turns to landscape where it can.
  //  - iPhone Safari has no full screen for a page element, only for a video,
  //    so the video opens in Safari's own full-screen player. The score strip
  //    is drawn into the picture, so it comes along.
  //  - Anywhere else, or if the browser says no: the player fills the window
  //    and the Back button, Esc or the button close it.
  // While the player is full screen the page under it is not redrawn, because
  // taking the player out of the page would close full screen. The score
  // strip in the picture keeps moving, and the page catches up on exit.
  //
  // When the picture isn't moving there is always a button over it:
  //  - paused (autoplay blocked, Low Power Mode, back from picture in
  //    picture): a play button;
  //  - connection lost or the picture froze: Reload video, while it also
  //    tries again by itself (3 s, then longer, up to 15 s);
  //  - still connecting after 10 s: Try again;
  //  - the club stopped the video while the match goes on: a slim bar with
  //    Check again in place of the picture, and it still checks every 15 s.

  var W = {
    url: '', pc: null, el: null, video: null, retry: null, muted: true,
    state: 'idle',    // idle | connecting | playing | paused | lost
    off: false,       // the club stopped the video; the match is still live
    tries: 0, retryAt: 0, since: 0, frames: -1, stall: 0, pauseT: null, coverKey: '',
    max: false, hideT: null, tapT: 0, ptr: 'mouse', later: false
  };
  var FS_API = !!(document.fullscreenEnabled || document.webkitFullscreenEnabled);
  var PIP = !!(document.pictureInPictureEnabled || (window.HTMLVideoElement && 'webkitSetPresentationMode' in HTMLVideoElement.prototype));
  function noop() { /* ignore */ }
  function fsEl() { return document.fullscreenElement || document.webkitFullscreenElement || null; }
  function nativeFull() { return !!(W.video && W.video.webkitDisplayingFullscreen); }
  function watchFull() { return !!W.el && (W.max || fsEl() === W.el || nativeFull()); }

  function watchEl() {
    if (W.el) return W.el;
    var el = document.createElement('div');
    el.className = 'watch';
    el.innerHTML = '<div class="watch-frame"><video playsinline webkit-playsinline autoplay muted></video>' +
      '<div class="watch-cover" hidden></div></div>' +
      '<div class="watch-bar"><span class="watch-live"><i></i><span>Live<span class="watch-from"> from the ground</span></span></span><span class="watch-ctl">' +
      '<button type="button" class="watch-sound">' + icon('vol') + '<span>Tap for sound</span></button>' +
      (PIP ? '<button type="button" class="watch-btn watch-pip" aria-label="Picture in picture" title="Picture in picture">' + icon('pip') + '</button>' : '') +
      '<button type="button" class="watch-btn watch-fs" aria-label="Full screen" title="Full screen (F)">' + icon('fs') + '</button>' +
      '</span></div>' +
      '<div class="watch-off"><span class="ic">' + icon('camoff') + '</span><div class="t"><b>Video has stopped</b><span>The score keeps updating</span></div>' +
      '<button type="button" class="watch-retry" data-w="check">' + icon('refresh') + '<span>Check again</span></button></div>';
    var v = W.video = el.querySelector('video');
    var frame = el.querySelector('.watch-frame');
    v.addEventListener('playing', function () { clearTimeout(W.pauseT); W.state = 'playing'; W.tries = 0; watchUi(); watchWake(); });
    // Paused by the browser or the phone (not by a reconnect, which comes
    // back within a moment): offer a play button.
    v.addEventListener('pause', function () {
      clearTimeout(W.pauseT);
      W.pauseT = setTimeout(function () {
        if (v.paused && W.state === 'playing' && !nativeFull()) { W.state = 'paused'; watchUi(); }
      }, 700);
    });
    v.addEventListener('volumechange', function () { if (W.muted !== v.muted) { W.muted = v.muted; watchUi(); } });
    // iPhone: Safari's own full-screen player.
    v.addEventListener('webkitbeginfullscreen', watchChanged);
    v.addEventListener('webkitendfullscreen', function () {
      watchChanged();
      setTimeout(function () { v.play().catch(noop); }, 0); // Safari pauses it on the way out
    });
    el.querySelector('.watch-sound').addEventListener('click', watchSound);
    el.querySelector('.watch-fs').addEventListener('click', watchToggle);
    if (PIP) el.querySelector('.watch-pip').addEventListener('click', watchPip);
    el.addEventListener('click', function (e) {
      var b = e.target.closest && e.target.closest('[data-w]');
      if (!b) return;
      var a = b.getAttribute('data-w');
      if (a === 'play') watchPlay();
      else if (a === 'reload') { W.tries = 0; whepStart(); }
      else if (a === 'check') watchCheck(b);
    });

    // A double tap or double click goes full screen and back. One tap in
    // full screen shows or hides the buttons.
    frame.addEventListener('pointerdown', function (e) { W.ptr = e.pointerType || 'mouse'; });
    frame.addEventListener('pointerup', function (e) {
      if ((e.pointerType || 'mouse') === 'mouse' || (e.target.closest && e.target.closest('button'))) return;
      var now = Date.now();
      if (now - W.tapT < 350) { W.tapT = 0; watchToggle(); return; }
      W.tapT = now;
      if (watchFull()) {
        if (el.classList.contains('idle')) watchWake(); else watchIdle();
      }
    });
    frame.addEventListener('dblclick', function (e) {
      e.preventDefault();
      if (W.ptr === 'mouse' && !(e.target.closest && e.target.closest('button'))) watchToggle();
    });
    el.addEventListener('mousemove', watchWake);
    el.addEventListener('focusin', watchWake);
    W.el = el;
    return el;
  }
  function watchUi() {
    if (!W.el) return;
    W.el.classList.toggle('on', W.state === 'playing');
    W.el.classList.toggle('off', W.off);
    W.el.querySelector('.watch-sound span').textContent = W.muted ? 'Tap for sound' : 'Sound on';
    var cover = W.el.querySelector('.watch-cover');
    var slow = W.state === 'connecting' && Date.now() - W.since > 10000;
    var key = W.off ? '' : W.state === 'connecting' ? (slow ? 'slow' : 'connecting') : W.state === 'lost' || W.state === 'paused' ? W.state : '';
    if (key !== W.coverKey) {
      W.coverKey = key;
      cover.className = 'watch-cover' + (key === 'paused' ? ' paused' : '');
      cover.innerHTML = key === 'paused'
        ? '<button type="button" class="watch-play" data-w="play" aria-label="Play">' + PLAY + '</button><span>Tap to play</span>'
        : key === 'lost'
          ? '<b>Video stopped</b><span class="watch-when"></span>' +
            '<button type="button" class="watch-retry" data-w="reload">' + icon('refresh') + 'Reload video</button>'
          : key === 'slow'
            ? '<div class="watch-spin" aria-hidden="true"></div><span>Still connecting to the ground…</span>' +
              '<button type="button" class="watch-retry" data-w="reload">' + icon('refresh') + 'Try again</button>'
            : key === 'connecting' ? '<div class="watch-spin" aria-hidden="true"></div><span>Connecting to the ground…</span>' : '';
      cover.hidden = !key;
      // Keep the buttons up in full screen while the picture isn't moving.
      if (key) watchWake();
    }
    if (key === 'lost') {
      var n = Math.ceil((W.retryAt - Date.now()) / 1000);
      cover.querySelector('.watch-when').textContent = n > 0 ? 'Trying again in ' + n + ' s' : 'Trying again…';
    }
  }
  var PLAY = '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M8 5v14l11-7z"/></svg>';
  // The countdown and "still connecting" move on their own.
  setInterval(function () { if (W.el && (W.state === 'lost' || W.state === 'connecting')) watchUi(); }, 1000);
  function watchPlay() {
    var p = W.video.play();
    if (p && p.catch) p.catch(function () { W.tries = 0; whepStart(); });
  }
  // Check again, in the slim bar: ask the server now instead of in 15 s.
  function watchCheck(b) {
    var label = b.querySelector('span');
    b.disabled = true; label.textContent = 'Checking…';
    var done = function () {
      b.disabled = false; label.textContent = 'Check again';
      if (W.off) toast('No video from the ground right now');
    };
    checkWatch(true).then(done, done);
  }
  function watchSound() {
    W.muted = !W.muted; W.video.muted = W.muted; W.video.play().catch(noop); watchUi();
  }
  function watchToggle() {
    if (!W.el) return;
    if (watchFull()) watchExit(); else watchEnter();
  }
  function watchEnter() {
    var el = W.el, v = W.video;
    if (FS_API && (el.requestFullscreen || el.webkitRequestFullscreen)) {
      var p;
      try {
        p = el.requestFullscreen ? el.requestFullscreen({ navigationUI: 'hide' }) : el.webkitRequestFullscreen();
      } catch (e) { watchMax(true); return; }
      Promise.resolve(p).then(landscape, function () { watchMax(true); });
      return;
    }
    if (v.webkitEnterFullscreen && v.webkitSupportsFullscreen) {
      try { v.webkitEnterFullscreen(); return; } catch (e) { /* not ready yet: fill the window instead */ }
    }
    watchMax(true);
  }
  function watchExit() {
    if (W.max) { watchMax(false); return; }
    if (fsEl()) {
      var p = document.exitFullscreen ? document.exitFullscreen() : document.webkitExitFullscreen();
      if (p && p.catch) p.catch(noop);
      return;
    }
    if (nativeFull()) W.video.webkitExitFullscreen();
  }
  // Phones turn to landscape for a landscape picture (Android Chrome; other
  // browsers refuse, and the phone's own rotation still works).
  function landscape() {
    var o = screen.orientation, v = W.video;
    if (!o || !o.lock || !window.matchMedia('(pointer: coarse)').matches) return;
    if (v.videoWidth && v.videoWidth < v.videoHeight) return;
    o.lock('landscape').catch(noop);
  }
  // The fallback: the player fills the window. A history entry lets the
  // phone's Back button close it instead of leaving the page.
  function watchMax(on, fromHistory) {
    if (W.max === on) return;
    W.max = on;
    document.documentElement.classList.toggle('watch-lock', on);
    if (on) { try { history.pushState({ watchFull: 1 }, ''); } catch (e) { /* ignore */ } }
    else if (!fromHistory && history.state && history.state.watchFull) history.back();
    watchChanged();
  }
  window.addEventListener('popstate', function () { if (W.max) watchMax(false, true); });
  document.addEventListener('fullscreenchange', watchChanged);
  document.addEventListener('webkitfullscreenchange', watchChanged);
  document.addEventListener('keydown', function (e) {
    if (!W.el || !W.url || e.ctrlKey || e.metaKey || e.altKey) return;
    var t = e.target, tag = t && t.tagName;
    if (tag === 'INPUT' || tag === 'TEXTAREA' || tag === 'SELECT' || (t && t.isContentEditable)) return;
    if (e.key === 'f' || e.key === 'F') { e.preventDefault(); watchToggle(); }
    else if (e.key === 'm' || e.key === 'M') { e.preventDefault(); watchSound(); }
    else if (e.key === 'Escape' && W.max) { e.preventDefault(); watchMax(false); }
  });
  function watchChanged() {
    if (!W.el) return;
    var full = watchFull();
    W.el.classList.toggle('full', full && !nativeFull());
    var b = W.el.querySelector('.watch-fs');
    b.innerHTML = icon(full ? 'fsx' : 'fs');
    b.setAttribute('aria-label', full ? 'Exit full screen' : 'Full screen');
    b.title = (full ? 'Exit full screen' : 'Full screen') + ' (F)';
    if (full) watchWake();
    else {
      clearTimeout(W.hideT);
      W.el.classList.remove('idle');
      if (screen.orientation && screen.orientation.unlock) { try { screen.orientation.unlock(); } catch (e) { /* ignore */ } }
      if (W.later) { W.later = false; render(); }
    }
  }
  // In full screen the buttons fade out after 3 s of no touch or mouse.
  function watchWake() {
    if (!W.el) return;
    W.el.classList.remove('idle');
    clearTimeout(W.hideT);
    if (watchFull()) W.hideT = setTimeout(watchIdle, 3000);
  }
  function watchIdle() {
    clearTimeout(W.hideT);
    if (W.el && watchFull() && W.state === 'playing' && !keyFocus()) W.el.classList.add('idle');
  }
  // Keep the buttons up while someone is moving through them with the keyboard.
  function keyFocus() {
    try { return !!W.el.querySelector(':focus-visible'); } catch (e) { return W.el.contains(document.activeElement); }
  }
  function watchPip() {
    var v = W.video;
    var p;
    try {
      if (document.pictureInPictureElement) p = document.exitPictureInPicture();
      else if (document.pictureInPictureEnabled && v.requestPictureInPicture) p = v.requestPictureInPicture();
      else if (v.webkitSetPresentationMode) v.webkitSetPresentationMode(v.webkitPresentationMode === 'picture-in-picture' ? 'inline' : 'picture-in-picture');
    } catch (e) { p = Promise.reject(e); }
    if (p && p.catch) p.catch(function () { toast(W.state === 'playing' ? 'Picture in picture isn\'t available here' : 'Wait for the picture, then try again'); });
  }
  function placeWatch() {
    var slot = app.querySelector('.watch-slot');
    if (slot && (W.url || W.off)) { slot.appendChild(watchEl()); watchUi(); }
  }
  function whepStop() {
    clearTimeout(W.retry);
    if (W.pc) { try { W.pc.close(); } catch (e) { /* closed */ } }
    W.pc = null;
  }
  // Lost: say so, and try again by itself, a little later each time.
  function whepLost(pc) {
    if (W.pc !== pc || W.state === 'lost') return; // 'disconnected' then 'failed': once
    clearTimeout(W.retry);
    W.tries++;
    var wait = Math.min(3000 * W.tries, 15000);
    W.state = 'lost'; W.retryAt = Date.now() + wait; watchUi();
    W.retry = setTimeout(function () { if (W.pc === pc) whepStart(); }, wait);
  }
  function whepStart() {
    whepStop();
    if (!W.url || !window.RTCPeerConnection) return;
    var url = W.url, pc = new RTCPeerConnection();
    W.pc = pc; W.state = 'connecting'; W.since = Date.now(); W.frames = -1; W.stall = 0; watchUi();
    pc.addTransceiver('video', { direction: 'recvonly' });
    pc.addTransceiver('audio', { direction: 'recvonly' });
    var ms = new MediaStream();
    pc.ontrack = function (e) {
      ms.addTrack(e.track);
      W.video.srcObject = ms;
      W.video.muted = W.muted;
      W.video.play().catch(function (err) {
        // Autoplay refused (Low Power Mode, data saver): a tap starts it.
        if (W.pc === pc && err && err.name === 'NotAllowedError') { W.state = 'paused'; watchUi(); }
      });
    };
    pc.onconnectionstatechange = function () {
      if (pc.connectionState === 'failed' || pc.connectionState === 'disconnected') whepLost(pc);
    };
    pc.createOffer().then(function (o) { return pc.setLocalDescription(o); }).then(function () {
      return new Promise(function (ok) {
        if (pc.iceGatheringState === 'complete') return ok();
        var t = setTimeout(ok, 1500);
        pc.addEventListener('icegatheringstatechange', function () {
          if (pc.iceGatheringState === 'complete') { clearTimeout(t); ok(); }
        });
      });
    }).then(function () {
      return fetch(url, { method: 'POST', headers: { 'Content-Type': 'application/sdp' }, body: pc.localDescription.sdp });
    }).then(function (r) {
      if (!r.ok) throw new Error('HTTP ' + r.status);
      return r.text();
    }).then(function (sdp) {
      if (W.pc === pc) return pc.setRemoteDescription({ type: 'answer', sdp: sdp });
    }).catch(function () { whepLost(pc); });
  }
  // A picture that stops moving while "playing" (the connection stays up
  // but nothing arrives): start the connection again.
  setInterval(function () {
    var pc = W.pc;
    if (!pc || !pc.getStats || W.state !== 'playing' || document.hidden) { W.stall = 0; return; }
    pc.getStats().then(function (r) {
      var n = -1;
      r.forEach(function (x) { if (x.type === 'inbound-rtp' && (x.kind || x.mediaType) === 'video') n = x.framesDecoded || 0; });
      if (W.pc !== pc || n < 0) return;
      if (n !== W.frames) { W.frames = n; W.stall = 0; return; }
      if (++W.stall >= 3) whepLost(pc);
    }).catch(noop);
  }, 3000);
  window.addEventListener('online', function () { if (W.url && W.state === 'lost') { W.tries = 0; whepStart(); } });

  function checkWatch(now) {
    var d = S.data;
    if (S.r.kind !== 'm' || !d || d.state !== 'ok' || d.status !== 'live' || (document.hidden && now !== true)) {
      if ((W.url || W.off) && (!d || d.status !== 'live')) { watchExit(); W.url = ''; W.off = false; whepStop(); render(); }
      return Promise.resolve();
    }
    return rpc('public_watch', { code: S.r.code }).then(function (w) {
      var url = (w && w.whep) || '';
      if (url === W.url) return;
      var shown = !!W.url || W.off;
      if (url) { W.url = url; W.off = false; W.tries = 0; whepStart(); }
      else {
        // The club stopped the video: keep a slim bar with Check again
        // where the picture was, until it's back or the match ends.
        watchExit(); W.off = true; W.url = ''; whepStop(); W.state = 'idle';
      }
      if (shown !== (!!W.url || W.off)) render(); else watchUi();
    }).catch(function () { /* keep what plays */ });
  }
  setInterval(checkWatch, 15000);
  setTimeout(checkWatch, 1500);

  // ------------------------------------------------------------- actions

  function toast(text) {
    var t = document.createElement('div');
    t.className = 'toast'; t.setAttribute('role', 'status'); t.textContent = text;
    document.body.appendChild(t);
    setTimeout(function () { t.remove(); }, 2500);
  }

  // ------------------------------------------------------------- follow
  // Follow a live or upcoming match: alerts in this browser (Chrome on
  // Android, desktop browsers, or an iPhone with the page on the home
  // screen). The worker (pub/live-sw.js) gets an empty push each time
  // something happens and fetches the score itself. In the app, the score
  // is pinned to the phone's notifications instead.
  var FW = { busy: false, msg: '', on: null };
  var FOLLOW_KEY = 'cc.follow';

  function canPush() {
    return 'serviceWorker' in navigator && 'PushManager' in window && 'Notification' in window && window.isSecureContext !== false;
  }
  function isIOS() { return /iP(hone|od|ad)/.test(navigator.userAgent) || (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1); }
  function homeScreen() { return navigator.standalone === true || (window.matchMedia && matchMedia('(display-mode: standalone)').matches); }
  function isAndroid() { return /Android/i.test(navigator.userAgent); }
  function followed() {
    try { return JSON.parse(localStorage.getItem(FOLLOW_KEY) || '[]'); } catch (e) { return []; }
  }
  // Where the match is now, so the first alert after following doesn't buzz
  // about things that happened before (same keys as live-sw.js).
  function seedOf(c) {
    var t = (c.commentary || []).filter(function (e) { return e.kind !== 'fan'; })[0];
    return {
      st: c.status,
      wk: (c.innings || []).reduce(function (a, i) { return a + (+i.wkts || 0); }, 0),
      inn: (c.innings || []).length,
      top: t ? [t.inn, t.over, t.label, t.text].join('|') : ''
    };
  }
  function setFollowed(list, seed) {
    try { localStorage.setItem(FOLLOW_KEY, JSON.stringify(list.slice(0, 10))); } catch (e) { /* private mode */ }
    // The worker reads the same list, with where to fetch scores from.
    if (!('caches' in window)) return Promise.resolve();
    return caches.open('live-follow').then(function (c) {
      return c.match(site() + 'pub/state').then(function (r) { return r ? r.json() : {}; }).catch(function () { return {}; }).then(function (st) {
        st.codes = list.slice(0, 10);
        st.last = st.last || {};
        Object.keys(st.last).forEach(function (k) { if (st.codes.indexOf(k) < 0) delete st.last[k]; });
        if (seed) st.last[seed.code] = seed.at;
        st.url = CFG.url; st.key = CFG.key; st.site = site();
        st.api = API ? API.base(CFG) : '';
        return c.put(new Request(site() + 'pub/state'), new Response(JSON.stringify(st), { headers: { 'content-type': 'application/json' } }));
      });
    }).catch(function () { /* ignore */ });
  }
  function matchCode() { return (S.data && S.data.code) || S.r.code; }
  function following() {
    if (FW.on == null) FW.on = followed().indexOf(matchCode()) >= 0 && canPush() && Notification.permission === 'granted';
    return FW.on;
  }
  function keyBytes(b64) {
    var s = atob(b64.replace(/-/g, '+').replace(/_/g, '/') + '==='.slice((b64.length + 3) % 4));
    var out = new Uint8Array(s.length);
    for (var i = 0; i < s.length; i++) out[i] = s.charCodeAt(i);
    return out;
  }
  function sameKey(sub, key) {
    try {
      var a = new Uint8Array(sub.options.applicationServerKey), b = keyBytes(key);
      if (a.length !== b.length) return false;
      for (var i = 0; i < a.length; i++) if (a[i] !== b[i]) return false;
      return true;
    } catch (e) { return true; }
  }
  function ready(reg) {
    if (reg.active) return Promise.resolve(reg);
    return new Promise(function (ok) {
      var w = reg.installing || reg.waiting;
      if (!w) return ok(reg);
      w.addEventListener('statechange', function () { if (w.state === 'activated') ok(reg); });
      setTimeout(function () { ok(reg); }, 4000);
    });
  }
  function rpcVoid(fn, args) {
    if (API) return API.call(fn, args, CFG).then(function () {});
    return fetch(CFG.url + '/rest/v1/rpc/' + fn, {
      method: 'POST', headers: { apikey: CFG.key, 'Content-Type': 'application/json' }, body: JSON.stringify(args)
    }).then(function (r) { if (!r.ok) throw new Error('HTTP ' + r.status); });
  }

  function follow() {
    if (FW.busy) return;
    var code = matchCode();
    FW.busy = true; FW.msg = ''; render();
    Notification.requestPermission().then(function (p) {
      if (p !== 'granted') throw new Error(p === 'denied' ? 'blocked' : 'later');
      return Promise.all([
        navigator.serviceWorker.register(site() + 'pub/live-sw.js', { scope: site() + 'pub/' }).then(ready),
        rpc('web_push_key', {})
      ]);
    }).then(function (r) {
      var reg = r[0], key = r[1];
      if (!key) throw new Error('off');
      return reg.pushManager.getSubscription().then(function (sub) {
        if (sub && sameKey(sub, key)) return sub;
        return (sub ? sub.unsubscribe() : Promise.resolve()).then(function () {
          return reg.pushManager.subscribe({ userVisibleOnly: true, applicationServerKey: keyBytes(key) });
        });
      }).then(function (sub) {
        return rpc('follow_match', { p_code: code, p_token: sub.endpoint, p_platform: 'web' });
      }).then(function (res) {
        if (!res || !res.ok) throw new Error((res && res.why) || 'error');
        var list = followed().filter(function (c) { return c !== code; });
        list.unshift(code);
        return setFollowed(list, card() ? { code: code, at: seedOf(card()) } : null).then(function () {
          // Shows the alert straight away, so people see what they'll get.
          var w = reg.active || navigator.serviceWorker.controller;
          if (w) w.postMessage({ type: 'refresh' });
        });
      });
    }).then(function () {
      FW.busy = false; FW.on = true; FW.msg = '';
      render();
      toast(card() && card().status === 'live' ? 'Following. The score is in your notifications.' : 'Following. You\'ll get the score when it starts.');
    }).catch(function (e) {
      FW.busy = false;
      FW.msg = String(e && e.message || e);
      render();
      toFollowCard();
    });
  }

  function unfollow() {
    var code = matchCode();
    FW.on = false; FW.msg = ''; render();
    setFollowed(followed().filter(function (c) { return c !== code; }));
    navigator.serviceWorker.getRegistration(site() + 'pub/').then(function (reg) {
      if (!reg) return null;
      reg.getNotifications({ tag: 'live-' + code }).then(function (l) { l.forEach(function (n) { n.close(); }); });
      return reg.pushManager.getSubscription().then(function (sub) {
        return sub ? rpcVoid('unfollow_match', { p_code: code, p_token: sub.endpoint }) : null;
      });
    }).catch(function () { /* the server drops it after the match anyway */ });
    toast('Alerts off for this match');
  }

  // The small Follow button in the score header.
  function followPill(c) {
    if (!c || (c.status !== 'live' && c.status !== 'upcoming') || !ON) return '';
    var on = following();
    var direct = !on && canPush() && !(isIOS() && !homeScreen());
    return '<button type="button" class="hfollow' + (on ? ' on' : '') + '" data-act="' + (direct ? 'follow' : 'tofollow') + '"' +
      (FW.busy ? ' disabled' : '') + '>' + icon(on ? 'check' : 'bell') + (on ? 'Following' : FW.busy ? 'Turning on…' : 'Follow') + '</button>';
  }
  function toFollowCard() {
    var f = document.getElementById('follow');
    if (f) f.scrollIntoView({ behavior: 'smooth', block: 'center' });
  }

  // On an iPhone, alerts need the page on the Home Screen as a web app: give
  // Safari a manifest that opens this very match.
  var manifestDone = false;
  function iosManifest(c) {
    if (manifestDone || !isIOS() || homeScreen()) return;
    manifestDone = true;
    try {
      var s = c.summary || {}, a = s.a || {}, b = s.b || {};
      var m = {
        name: (a.name || 'Match') + ' v ' + (b.name || '') + ' · Live score',
        short_name: 'Live score',
        start_url: location.href.split('#')[0],
        scope: site(),
        display: 'standalone',
        background_color: '#F4F6F5',
        theme_color: '#0F5C46',
        icons: [{ src: site() + 'img/app-icon.png', sizes: '168x168', type: 'image/png' }]
      };
      var l = document.createElement('link');
      l.rel = 'manifest';
      l.href = 'data:application/manifest+json,' + encodeURIComponent(JSON.stringify(m));
      document.head.appendChild(l);
    } catch (e) { /* ignore */ }
  }

  function followCard(c) {
    if (!c || (c.status !== 'live' && c.status !== 'upcoming') || !ON) return '';
    iosManifest(c);
    var on = following();
    var bell = '<span class="fico' + (on ? ' on' : '') + '">' + icon(on ? 'check' : 'bell') + '</span>';
    var title, sub, btn = '', note = '';
    if (on) {
      title = 'Following this match';
      sub = c.status === 'live' ? 'The score is in your notifications. Wickets, fifties and the result will buzz.' : 'You\'ll get the score here when the first ball is bowled.';
      btn = '<button type="button" class="btn ghost sm fstop" data-act="unfollow">' + icon('belloff') + 'Stop alerts</button>';
    } else {
      title = 'Live score alerts';
      sub = 'Wickets, fifties and the result. One alert that updates itself, no app needed.';
      if (isIOS() && !homeScreen()) {
        note = '<div class="fnote">On iPhone, add this page to your Home Screen first: tap ' +
          '<b>Share</b>, then <b>Add to Home Screen</b>. Open it from there and tap Follow.</div>';
      } else if (!canPush()) {
        note = '<div class="fnote">This browser can\'t show alerts. Open the link in Chrome to follow.</div>';
      } else {
        var m = FW.msg;
        if (m === 'blocked' || (Notification.permission === 'denied' && !FW.busy)) {
          note = '<div class="fnote warn">Notifications are blocked for this site. Allow them in your browser\'s site settings, then try again.</div>';
        } else if (m === 'later') {
          note = '<div class="fnote">Tap Allow when your browser asks, so the score can reach you.</div>';
        } else if (m === 'ended') {
          note = '<div class="fnote">This match has ended.</div>';
        } else if (m) {
          note = '<div class="fnote warn">Couldn\'t turn on alerts. Check your connection and try again.</div>';
        }
        btn = '<button type="button" class="btn primary block" data-act="follow"' + (FW.busy ? ' disabled' : '') + '>' +
          icon('bell') + (FW.busy ? 'Turning on…' : 'Follow this match') + '</button>';
      }
    }
    var app = isAndroid() && !on ? '<div class="fapp">In the app, the score stays pinned. <a href="' + esc(apk()) + '">Get the app</a></div>' : '';
    return '<div class="card follow stack" id="follow"><div class="row" style="gap:12px;align-items:flex-start">' + bell +
      '<div class="grow"><div class="t">' + esc(title) + '</div><div class="sub">' + esc(sub) + '</div></div>' +
      (on ? btn : '') + '</div>' + note + (on ? '' : btn) + app + '</div>';
  }

  function copyLink() {
    var url = shareUrl();
    var done = function () { toast('Link copied'); };
    if (navigator.clipboard && navigator.clipboard.writeText) navigator.clipboard.writeText(url).then(done, function () { prompt('Copy this link', url); });
    else prompt('Copy this link', url);
  }

  function share() {
    var text = shareText(), url = shareUrl();
    if (navigator.share) {
      navigator.share({ title: document.title, text: text, url: url }).catch(function () { /* closed */ });
    } else {
      window.open(waLink(), '_blank', 'noopener');
    }
  }

  function resultImage() {
    var c = card();
    if (!c || !window.PublicOG) return;
    var cv = document.createElement('canvas');
    cv.width = PublicOG.W; cv.height = PublicOG.H;
    var ready = document.fonts && document.fonts.load
      ? Promise.all(['700 40px "Space Grotesk"', '600 30px Inter', '400 30px Inter'].map(function (f) { return document.fonts.load(f); })).catch(function () { })
      : Promise.resolve();
    ready.then(function () {
      PublicOG.drawMatch(cv.getContext('2d'), Object.assign({ initials: c.club && c.club.initials }, c.summary));
      cv.toBlob(function (blob) {
        if (!blob) return;
        var name = 'score-' + (S.data.code || S.r.code) + '.png';
        var file = typeof File === 'function' ? new File([blob], name, { type: 'image/png' }) : null;
        if (file && navigator.canShare && navigator.canShare({ files: [file] })) {
          navigator.share({ files: [file], text: shareText() + ' ' + shareUrl() }).catch(function () { });
          return;
        }
        var a = document.createElement('a');
        a.href = URL.createObjectURL(blob); a.download = name;
        document.body.appendChild(a); a.click(); a.remove();
        setTimeout(function () { URL.revokeObjectURL(a.href); }, 4000);
      }, 'image/png');
    });
  }

  function ics() {
    var c = card();
    if (!c) return;
    var start = new Date(c.starts_at);
    var mins = Math.max(120, Math.round((c.overs || 20) * 2 * 5.5 + 30));
    var end = new Date(start.getTime() + mins * 60000);
    var z = function (d) { return d.toISOString().replace(/[-:]/g, '').replace(/\.\d{3}/, ''); };
    var t = function (s) { return String(s || '').replace(/([,;\\])/g, '\\$1').replace(/\n/g, '\\n'); };
    var body = ['BEGIN:VCALENDAR', 'VERSION:2.0', 'PRODID:-//Club Manager//Public scorecard//EN', 'BEGIN:VEVENT',
      'UID:' + (S.data.code || S.r.code) + '@club-manager', 'DTSTAMP:' + z(new Date()), 'DTSTART:' + z(start), 'DTEND:' + z(end),
      'SUMMARY:' + t(c.teams.A.name + ' v ' + c.teams.B.name), 'LOCATION:' + t(c.venue),
      'DESCRIPTION:' + t(c.comp + '. Live score: ' + shareUrl()), 'URL:' + shareUrl(), 'END:VEVENT', 'END:VCALENDAR'].join('\r\n');
    var a = document.createElement('a');
    a.href = URL.createObjectURL(new Blob([body], { type: 'text/calendar' }));
    a.download = 'match-' + (S.data.code || S.r.code) + '.ics';
    document.body.appendChild(a); a.click(); a.remove();
  }

  app.addEventListener('click', function (e) {
    var t = e.target.closest('[data-tab],[data-inn],[data-act]');
    if (!t) return;
    if (t.hasAttribute('data-tab')) {
      S.tab = t.getAttribute('data-tab');
      render();
      var nav = app.querySelector('.tabs');
      if (nav && nav.getBoundingClientRect().top < 0) nav.scrollIntoView();
    } else if (t.hasAttribute('data-inn')) {
      S.inn = +t.getAttribute('data-inn');
      render();
    } else {
      var a = t.getAttribute('data-act');
      if (a === 'retry') { S.err = null; render(); load(); }
      else if (a === 'share') share();
      else if (a === 'copy') copyLink();
      else if (a === 'image') resultImage();
      else if (a === 'ics') ics();
      else if (a === 'follow') follow();
      else if (a === 'unfollow') unfollow();
      else if (a === 'tofollow') toFollowCard();
    }
  });

  // Keyboard: arrow keys move between tabs.
  app.addEventListener('keydown', function (e) {
    if (!e.target.classList || !e.target.classList.contains('tab') || (e.key !== 'ArrowRight' && e.key !== 'ArrowLeft')) return;
    var tabs = Array.prototype.slice.call(app.querySelectorAll('button.tab'));
    var i = tabs.indexOf(e.target) + (e.key === 'ArrowRight' ? 1 : -1);
    if (tabs[i]) { tabs[i].click(); var n = app.querySelectorAll('button.tab')[i]; if (n) n.focus(); }
  });

  render();
  load();
})();
