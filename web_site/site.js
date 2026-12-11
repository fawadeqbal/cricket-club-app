// Marketing site. The build bakes in the download details and the Free and Pro
// plans from Supabase (public_site_config, edited in the admin panel). This
// refreshes them on load, so a change there shows without a rebuild. It also
// runs the phone menu, the monthly/yearly switch and the help search.
(function () {
  var doc = document, root = doc.documentElement;
  var UR = root.lang === 'ur';
  var WORDS = UR ? { unlimited: 'لامحدود', yes: 'شامل', no: 'شامل نہیں' } : { unlimited: 'Unlimited', yes: 'Included', no: 'Not included' };
  var CHECK = '<span class="ck"><svg class="i" viewBox="0 0 24 24" aria-hidden="true"><path d="M5 12.5l4.5 4.5L19 7.5"/></svg><span class="sr">' + WORDS.yes + '</span></span>';
  var DASH = '<span class="dash">—<span class="sr">' + WORDS.no + '</span></span>';
  function all(sel) { return Array.prototype.slice.call(doc.querySelectorAll(sel)); }

  // Phone menu.
  var top = doc.getElementById('top');
  var btn = top && top.querySelector('.menu-btn');
  if (btn) btn.addEventListener('click', function () {
    var open = top.classList.toggle('menu-open');
    btn.setAttribute('aria-expanded', open ? 'true' : 'false');
  });

  // Monthly or yearly prices.
  all('[data-billing]').forEach(function (b) {
    b.addEventListener('click', function () {
      var year = b.getAttribute('data-billing') === 'year';
      all('[data-billing]').forEach(function (o) { o.setAttribute('aria-pressed', o === b ? 'true' : 'false'); });
      all('[data-period]').forEach(function (el) { el.hidden = (el.getAttribute('data-period') === 'year') !== year; });
    });
  });

  // Help search: hides questions that don't match.
  var q = doc.getElementById('help-q');
  if (q) q.addEventListener('input', function () {
    var s = q.value.trim().toLowerCase(), any = false;
    all('.help-group').forEach(function (g) {
      var hit = 0;
      g.querySelectorAll('details').forEach(function (d) {
        var ok = !s || d.textContent.toLowerCase().indexOf(s) >= 0;
        d.hidden = !ok; if (ok) hit++;
        if (s && ok) d.open = true;
      });
      g.hidden = !hit; if (hit) any = true;
    });
    var none = doc.getElementById('help-none');
    if (none) none.hidden = any;
  });

  // Screen tour: tabs switch the panel. Without this script every panel shows,
  // one under the other, and the tab row stays hidden.
  all('[data-tour]').forEach(function (tour) {
    var tabs = Array.prototype.slice.call(tour.querySelectorAll('[role=tab]'));
    var list = tour.querySelector('[role=tablist]');
    if (!tabs.length || !list) return;
    function pick(tab, focus) {
      tabs.forEach(function (t) {
        var on = t === tab, panel = doc.getElementById(t.getAttribute('aria-controls'));
        t.setAttribute('aria-selected', on ? 'true' : 'false');
        t.tabIndex = on ? 0 : -1;
        if (panel) panel.hidden = !on;
      });
      if (focus) tab.focus();
      if (list.scrollWidth > list.clientWidth) {
        list.scrollTo({ left: tab.offsetLeft - (list.clientWidth - tab.offsetWidth) / 2, behavior: 'smooth' });
      }
    }
    tabs.forEach(function (t, i) {
      t.addEventListener('click', function () { pick(t); });
      t.addEventListener('keydown', function (e) {
        var d = { ArrowRight: 1, ArrowLeft: -1 }[e.key];
        if (!d) return;
        if (root.dir === 'rtl') d = -d;
        e.preventDefault();
        pick(tabs[(i + d + tabs.length) % tabs.length], true);
      });
    });
    list.hidden = false;
    tour.classList.add('tour-js');
    pick(tabs[0]);
  });

  // Net run rate calculator (guides/net-run-rate/). ICC method: runs and
  // balls are added up across matches, and a side bowled out counts its full
  // quota of overs.
  var calc = doc.getElementById('nrr-calc');
  if (calc) {
    var rows = calc.querySelector('[data-rows]'), tpl = calc.querySelector('template[data-row]');
    var outN = calc.querySelector('[data-nrr]'), outD = calc.querySelector('[data-detail]'), err = calc.querySelector('[data-err]');
    function balls(v) {
      v = String(v || '').trim();
      if (!v) return null;
      var m = /^(\d+)(?:\.(\d))?$/.exec(v);
      if (!m || +(m[2] || 0) > 5) return NaN;
      return +m[1] * 6 + +(m[2] || 0);
    }
    function ov(b) { return Math.floor(b / 6) + (b % 6 ? '.' + (b % 6) : ''); }
    function sum() {
      var rf = 0, bf = 0, ra = 0, bb = 0, used = 0, bad = '';
      Array.prototype.forEach.call(rows.children, function (row, i) {
        var f = function (k) { return row.querySelector('[data-f=' + k + ']'); };
        row.querySelector('[data-n]').textContent = i + 1;
        var q = +f('quota').value * 6, a = f('rf').value, b = balls(f('of').value), c = f('ra').value, d = balls(f('ob').value);
        if (a === '' && b === null && c === '' && d === null) return;
        if (a === '' || c === '' || b === null || d === null) { bad = bad || 'Match ' + (i + 1) + ': fill in runs and overs for both sides.'; return; }
        if (isNaN(b) || isNaN(d)) { bad = bad || 'Match ' + (i + 1) + ': overs need 0 to 5 balls after the dot, like 16.3.'; return; }
        if (q && (b > q || d > q)) { bad = bad || 'Match ' + (i + 1) + ': more overs than the match allows.'; return; }
        rf += +a; ra += +c;
        bf += f('out1').checked && q ? q : b;
        bb += f('out2').checked && q ? q : d;
        used++;
      });
      err.hidden = !bad; err.textContent = bad;
      if (!used || !bf || !bb) { outN.textContent = '–'; outD.textContent = 'Fill in a match to see it.'; outN.className = ''; return; }
      var n = rf * 6 / bf - ra * 6 / bb;
      outN.textContent = (n > 0 ? '+' : '') + n.toFixed(3);
      outN.className = n > 0 ? 'up' : n < 0 ? 'down' : '';
      outD.textContent = rf + ' runs in ' + ov(bf) + ' overs, ' + ra + ' conceded in ' + ov(bb) + ' overs';
    }
    function add() {
      var node = tpl.content.firstElementChild.cloneNode(true);
      var last = rows.lastElementChild;
      if (last) node.querySelector('[data-f=quota]').value = last.querySelector('[data-f=quota]').value;
      node.querySelector('[data-del]').addEventListener('click', function () { if (rows.children.length > 1) { node.remove(); sum(); } });
      rows.appendChild(node);
      sum();
    }
    calc.addEventListener('input', sum);
    calc.addEventListener('change', sum);
    calc.querySelector('[data-add]').addEventListener('click', function () { add(); rows.lastElementChild.querySelector('[data-f=rf]').focus(); });
    add();
  }

  // Live values from the admin panel.
  var CFG = window.SITE_CFG || {};
  if (!CFG.url || !CFG.key) return;

  function fmt(v) { return typeof v === 'number' ? v.toLocaleString('en-US') : String(v); }
  function values(plans) {
    var p = { free: plans.free || {}, pro: plans.pro || {} };
    var m = +p.pro.price_month_pkr || 0, y = +p.pro.price_year_pkr || 0;
    p.calc = { save_pct: m > 0 && y > 0 && y < m * 12 ? Math.round((1 - y / (m * 12)) * 100) : 0, year_month: y > 0 ? Math.round(y / 12) : 0 };
    return p;
  }
  function get(o, path) {
    return path.split('.').reduce(function (a, k) { return a == null ? undefined : a[k]; }, o);
  }
  // Only keys the server sent are applied; anything missing keeps the value
  // the build baked in.
  function has(o, path) {
    var parts = path.split('.'), last = parts.pop(), obj = get(o, parts.join('.'));
    return obj != null && Object.prototype.hasOwnProperty.call(obj, last);
  }

  function apply(c) {
    if (!c) return;
    window.__site = c;
    all('a[data-apk]').forEach(function (a) {
      if (/^https:\/\//.test(c.apk_url || '')) a.href = c.apk_url;
    });
    all('a[data-play]').forEach(function (a) {
      var ok = /^https:\/\//.test(c.play_url || '');
      if (ok) a.href = c.play_url;
      a.hidden = !ok;
    });
    var flat = { version: c.version, apk_size: c.apk_size };
    all('[data-opt]').forEach(function (el) { if (flat[el.getAttribute('data-opt')]) el.hidden = false; });
    var v = values(c.plans || {});
    all('[data-k]').forEach(function (el) {
      var k = el.getAttribute('data-k');
      var val = k in flat ? flat[k] : (k.indexOf('calc.') === 0 || has(v, k) ? get(v, k) : undefined);
      if (val !== undefined && val !== null && val !== '') el.textContent = fmt(val);
    });
    all('[data-lim]').forEach(function (el) {
      var k = el.getAttribute('data-lim');
      if (!has(v, k)) return;
      var val = get(v, k);
      el.textContent = val === null
        ? (el.getAttribute('data-u') || WORDS.unlimited)
        : ((val === 1 && el.getAttribute('data-n1')) || el.getAttribute('data-n') || '{n}').replace('{n}', fmt(val));
    });
    all('[data-feat]').forEach(function (el) {
      var k = el.getAttribute('data-feat');
      if (has(v, k)) el.innerHTML = get(v, k) ? CHECK : DASH;
    });
    all('[data-show]').forEach(function (el) {
      var k = el.getAttribute('data-show');
      if (k.indexOf('calc.') === 0 || has(v, k)) el.hidden = !get(v, k);
    });
    all('[data-plus]').forEach(function (el) {
      var k = el.getAttribute('data-plus');
      if (k in v.pro || k in v.free) el.hidden = !(v.pro[k] && !v.free[k]);
    });
  }

  fetch(CFG.url + '/rest/v1/rpc/public_site_config', {
    method: 'POST',
    headers: { apikey: CFG.key, 'Content-Type': 'application/json' },
    body: '{}',
    cache: 'no-store'
  }).then(function (r) { return r.ok ? r.json() : null; })
    .then(apply)
    .catch(function () { /* keep the values baked in at build time */ });
})();

// Visit counter for admin → Marketing site (supabase: site_track). No cookies
// and no third parties: a random visitor id and the current visit live in this
// browser only. A visit ends after 30 minutes with nothing happening. Counts
// page views, presses of the Download / Google Play buttons (data-b names
// them) and time on the site. ?notrack=1 stops counting this browser (the
// admin panel's "Ignore my visits"), ?notrack=0 starts it again.
(function () {
  var CFG = window.SITE_CFG || {};
  if (!CFG.url || !CFG.key || !window.fetch || /^(localhost|127\.|0\.0\.0\.0|\[::1\])/.test(location.hostname)) return;
  var VISITOR = 'cm.visitor', VISIT = 'cm.visit', OFF = 'cm.notrack', IDLE = 30 * 60000;
  function get(k) { try { return localStorage.getItem(k); } catch (e) { return null; } }
  function set(k, v) { try { if (v === null) localStorage.removeItem(k); else localStorage.setItem(k, v); } catch (e) {} }
  var flag = (location.search.match(/[?&]notrack=([01])/) || [])[1];
  if (flag === '1') set(OFF, '1');
  if (flag === '0') set(OFF, null);
  if (get(OFF) === '1' || navigator.webdriver) return;

  function rid(p) {
    var a = new Uint8Array(12), s = p;
    (window.crypto || window.msCrypto).getRandomValues(a);
    for (var i = 0; i < a.length; i++) s += (a[i] % 36).toString(36);
    return s;
  }
  var visitor = get(VISITOR);
  if (!/^u_[a-z0-9]{8,40}$/.test(visitor || '')) { visitor = rid('u_'); set(VISITOR, visitor); }
  function visit() {
    var now = Date.now(), v = null;
    try { v = JSON.parse(get(VISIT) || 'null'); } catch (e) {}
    var fresh = !v || !/^v_[a-z0-9]{8,40}$/.test(v.id || '') || now - v.last > IDLE;
    var next = fresh ? { id: rid('v_'), start: now, last: now } : { id: v.id, start: v.start, last: now };
    set(VISIT, JSON.stringify(next));
    next.fresh = fresh;
    return next;
  }
  function send(e) {
    e.u = visitor;
    try {
      fetch(CFG.url + '/rest/v1/rpc/site_track', {
        method: 'POST', keepalive: true, cache: 'no-store',
        headers: { apikey: CFG.key, 'Content-Type': 'application/json' },
        body: JSON.stringify({ p: e })
      }).catch(function () {});
    } catch (err) {}
  }

  // Country when the network doesn't tell (most visitors are in a few zones).
  var TZ = { Karachi: 'PK', Dubai: 'AE', Riyadh: 'SA', Qatar: 'QA', Muscat: 'OM', Kuwait: 'KW', Bahrain: 'BH', Kolkata: 'IN', Calcutta: 'IN',
    Dhaka: 'BD', Kabul: 'AF', Colombo: 'LK', Kathmandu: 'NP', Tehran: 'IR', London: 'GB', Dublin: 'IE', Toronto: 'CA', Vancouver: 'CA',
    New_York: 'US', Chicago: 'US', Denver: 'US', Los_Angeles: 'US', Sydney: 'AU', Melbourne: 'AU', Brisbane: 'AU', Perth: 'AU',
    Auckland: 'NZ', Johannesburg: 'ZA', Berlin: 'DE', Paris: 'FR', Rome: 'IT', Madrid: 'ES', Amsterdam: 'NL', Oslo: 'NO', Stockholm: 'SE',
    Kuala_Lumpur: 'MY', Singapore: 'SG', Hong_Kong: 'HK', Shanghai: 'CN', Tokyo: 'JP', Istanbul: 'TR', Port_of_Spain: 'TT', Barbados: 'BB', Jamaica: 'JM' };
  var tz = '';
  try { tz = Intl.DateTimeFormat().resolvedOptions().timeZone || ''; } catch (e) {}
  var country = TZ[tz.split('/').pop()];

  // Links the app shares say where they came from with ?via=<kind> (short, so
  // the WhatsApp message stays readable); an invite page link (/invite/?c=)
  // is always a club invite. Both count as source "app", medium "share".
  var search = location.search;
  if (!/[?&]utm_source=/.test(search)) {
    var via = (search.match(/[?&]via=([a-z0-9_]{1,40})/) || [])[1];
    if (!via && /\/invite\/?$/.test(location.pathname) && /[?&]c=/.test(search)) via = 'club_invite';
    if (via) search += (search ? '&' : '?') + 'utm_source=app&utm_medium=share&utm_campaign=' + via;
  }
  var v = visit();
  var view = { k: 'view', v: v.id, p: location.pathname + (v.fresh ? search : ''), l: navigator.language || '', h: location.hostname };
  if (v.fresh && document.referrer) view.r = document.referrer;
  if (country) view.c = country;
  send(view);

  function target(a) {
    var h = a.getAttribute('href') || '';
    if (/play\.google\.com|^market:/.test(h)) return 'play';
    if (/download\/?$/.test(h)) return 'download';
    return 'apk';
  }
  function press(b, t) { send({ k: 'click', v: visit().id, p: location.pathname, b: b, t: t }); }
  // The download page starts the APK by itself.
  if (document.getElementById('go') && /download\/?$/.test(location.pathname)) press('download_auto', 'apk');
  document.addEventListener('click', function (e) {
    var a = e.target && e.target.closest ? e.target.closest('a[data-b]') : null;
    if (a) press(a.getAttribute('data-b'), target(a));
  }, true);

  function leave() {
    var c = null;
    try { c = JSON.parse(get(VISIT) || 'null'); } catch (e) {}
    if (c && c.id) send({ k: 'leave', v: c.id, s: Math.round((Date.now() - c.start) / 1000) });
  }
  // Time on the site: at 10 seconds, then every 30 while the page is in
  // front (a request while leaving the page doesn't always get out), and once
  // more when it is hidden or closed.
  var beats = 0, timer = null;
  function beat() {
    timer = null;
    if (document.visibilityState === 'hidden' || beats >= 60) return;
    beats++;
    leave();
    timer = setTimeout(beat, 30000);
  }
  function wake() { if (!timer && document.visibilityState !== 'hidden') timer = setTimeout(beat, beats ? 30000 : 10000); }
  document.addEventListener('visibilitychange', function () {
    if (document.visibilityState === 'hidden') { leave(); if (timer) { clearTimeout(timer); timer = null; } } else wake();
  });
  window.addEventListener('pagehide', leave);
  wake();
})();

// Invite page (/invite/?c=<code>, from "Invite clubs" in the app): shows the
// club that sent it, the discount and the code to copy, from
// supabase public_invite(). With no code, an unknown one or no network it
// stays a plain download page.
(function () {
  var doc = document;
  if (!doc.querySelector('.inv')) return;
  function all(sel) { return Array.prototype.slice.call(doc.querySelectorAll(sel)); }
  var m = location.search.match(/[?&]c=([A-Za-z0-9]{6,12})(?=&|$)/) || location.hash.match(/^#([A-Za-z0-9]{6,12})$/);
  var code = m ? m[1].toUpperCase() : '';
  if (!code) return;
  // The language switch keeps the code.
  all('a[hreflang]').forEach(function (a) {
    if (/invite\/$/.test(a.getAttribute('href') || '')) a.setAttribute('href', a.getAttribute('href') + '?c=' + code);
  });
  var CFG = window.SITE_CFG || {};
  if (!CFG.url || !CFG.key || !window.fetch) return;

  function show(d) {
    if (!d || !d.club || !d.code) return;
    var vals = { club: d.club, city: d.city || '', code: d.code, pct: String(d.discount_pct || 0) };
    all('[data-inv]').forEach(function (el) {
      var k = el.getAttribute('data-inv');
      if (k === 'city-line') el.hidden = !vals.city;
      else if (k in vals) el.textContent = vals[k];
    });
    all('[data-inv-show]').forEach(function (el) { el.hidden = false; });
    all('[data-inv-hide]').forEach(function (el) { el.hidden = true; });
    if (!(d.discount_pct > 0)) all('.inv-gift-k').forEach(function (el) { el.hidden = true; });
    if (/^https:\/\//.test(d.logo || '')) {
      var box = doc.querySelector('[data-inv-logo]'), img = box && box.querySelector('img');
      if (img) { img.onload = function () { box.hidden = false; }; img.src = d.logo; }
    }
    var h = doc.querySelector('.inv h1 [data-inv-show]');
    if (h) doc.title = h.textContent + ' · Club Manager';
    all('[data-inv-copy]').forEach(function (b) {
      var label = b.textContent;
      b.addEventListener('click', function () {
        function done() {
          b.textContent = b.getAttribute('data-copied') || label;
          setTimeout(function () { b.textContent = label; }, 1800);
        }
        if (navigator.clipboard && navigator.clipboard.writeText) navigator.clipboard.writeText(d.code).then(done, done);
        else {
          var t = doc.createElement('textarea');
          t.value = d.code; doc.body.appendChild(t); t.select();
          try { doc.execCommand('copy'); } catch (e) {}
          t.remove(); done();
        }
      });
    });
  }

  fetch(CFG.url + '/rest/v1/rpc/public_invite', {
    method: 'POST',
    headers: { apikey: CFG.key, 'Content-Type': 'application/json' },
    body: JSON.stringify({ p_code: code }),
    cache: 'no-store'
  }).then(function (r) { return r.ok ? r.json() : null; }).then(show).catch(function () {});
})();
