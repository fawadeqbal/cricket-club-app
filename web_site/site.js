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
  // The NestJS API when it is switched on (pub/api.js), else Supabase.
  var API = window.CMApi && window.CMApi.nest(CFG) ? window.CMApi : null;
  if (!API && (!CFG.url || !CFG.key)) return;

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

  (API ? API.call('public_site_config', {}, CFG) : fetch(CFG.url + '/rest/v1/rpc/public_site_config', {
    method: 'POST',
    headers: { apikey: CFG.key, 'Content-Type': 'application/json' },
    body: '{}',
    cache: 'no-store'
  }).then(function (r) { return r.ok ? r.json() : null; }))
    .then(apply)
    .catch(function () { /* keep the values baked in at build time */ });
})();

// Visit counter for admin → Marketing site (site_track: Supabase or the API). No cookies
// and no third parties: a random visitor id and the current visit live in this
// browser only. A visit ends after 30 minutes with nothing happening. Counts
// page views, presses of the Download / Google Play buttons (data-b names
// them) and time on the site. ?notrack=1 stops counting this browser (the
// admin panel's "Ignore my visits"), ?notrack=0 starts it again.
(function () {
  var CFG = window.SITE_CFG || {};
  var API = window.CMApi && window.CMApi.nest(CFG) ? window.CMApi : null;
  if ((!API && (!CFG.url || !CFG.key)) || !window.fetch || /^(localhost|127\.|0\.0\.0\.0|\[::1\])/.test(location.hostname)) return;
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
      if (API) { API.call('site_track', { p: e }, CFG).catch(function () {}); return; }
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
// public_invite (Supabase or the API). With no code, an unknown one or no network it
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
  var API = window.CMApi && window.CMApi.nest(CFG) ? window.CMApi : null;
  if ((!API && (!CFG.url || !CFG.key)) || !window.fetch) return;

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

  (API ? API.call('public_invite', { p_code: code }, CFG) : fetch(CFG.url + '/rest/v1/rpc/public_invite', {
    method: 'POST',
    headers: { apikey: CFG.key, 'Content-Type': 'application/json' },
    body: JSON.stringify({ p_code: code }),
    cache: 'no-store'
  }).then(function (r) { return r.ok ? r.json() : null; })).then(show).catch(function () {});
})();

// Contact us (contact/). The form opens a support ticket with supabase
// support_web_open (Supabase, or the API's /v1/public/support routes when
// pub/api.js says so) and gets back a private link token; contact/#t=<token> is
// the ticket's page, where the visitor reads our replies and answers
// (support_web_ticket, _reply, _attach, _close). The token stays in the #hash,
// so it never reaches a server log. Files go to the private bucket
// support-files first (t/<fileKey>/...) and the message then lists them. This
// browser keeps the links (localStorage cm.tickets) to list them on the page.
// Everything from the server or the visitor goes in with textContent.
(function () {
  var doc = document, root = doc.documentElement;
  var box = doc.querySelector('[data-contact]');
  if (!box) return;
  var UR = root.lang === 'ur';
  var CFG = window.SITE_CFG || {};
  var API = window.CMApi && window.CMApi.nest(CFG) ? window.CMApi : null;
  var ON = !!((API || (CFG.url && CFG.key)) && window.fetch && window.Promise);
  var KEY = 'cm.tickets', MAX_FILES = 5, MAX_SIZE = 10 * 1048576, MAX_BODY = 5000, POLL = 20000;
  var EXT = { jpg: 'image/jpeg', jpeg: 'image/jpeg', png: 'image/png', webp: 'image/webp', heic: 'image/heic', heif: 'image/heic',
    gif: 'image/gif', pdf: 'application/pdf', txt: 'text/plain', mp4: 'video/mp4' };
  var TYPES = ['image/jpeg', 'image/png', 'image/webp', 'image/heic', 'image/gif', 'application/pdf', 'text/plain', 'video/mp4'];
  var T = UR ? {
    st: { open: 'کھلا', in_progress: 'کام جاری ہے', waiting_on_user: 'آپ کے جواب کا انتظار', resolved: 'حل ہو گیا', closed: 'بند' },
    ex: {
      open: 'آپ کا پیغام ہمیں مل گیا ہے۔ ہم یہیں جواب دیں گے۔',
      in_progress: 'سپورٹ ٹیم اس پر کام کر رہی ہے۔',
      waiting_on_user: 'ہم نے جواب دے دیا ہے۔ نیچے پڑھیں، اور اگر کچھ پوچھا ہے تو جواب دیں۔ 14 دن تک جواب نہ آیا تو یہ خود بند ہو جائے گا۔',
      resolved: 'ہمارے خیال میں مسئلہ حل ہو گیا ہے۔ جواب نہ آیا تو یہ 7 دن بعد خود بند ہو جائے گا۔',
      closed: 'یہ ٹکٹ بند ہو چکا ہے اور اس پر مزید جواب نہیں دیے جا سکتے۔'
    },
    cat: { general: 'عام سوال', account: 'اکاؤنٹ یا سائن اِن', billing: 'پرو اور ادائیگی', scoring: 'اسکورنگ اور میچ',
      live: 'لائیو اسٹریمنگ', bug: 'کچھ کام نہیں کر رہا', other: 'کچھ اور' },
    ticket: 'ٹکٹ \u2066#{n}\u2069', open: 'ٹکٹ \u2066#{n}\u2069 کھل گیا', opened: '{d} کو کھولا', topic: 'موضوع: {c}', you: 'آپ',
    support: 'Club Manager سپورٹ', evMoved: 'حالت: {s}', evReopened: 'ٹکٹ دوبارہ کھلا', evYouClosed: 'آپ نے ٹکٹ بند کیا',
    need: { name: 'اپنا نام لکھیں', email: 'اپنا ای میل لکھیں', subject: 'عنوان لکھیں', body: 'اپنا پیغام لکھیں' },
    badEmail: 'یہ ای میل درست نہیں لگتا، دوبارہ دیکھیں', badPhone: 'فون نمبر دوبارہ دیکھیں، یا خالی چھوڑ دیں',
    tooMany: 'زیادہ سے زیادہ 5 فائلیں لگ سکتی ہیں', badType: '{f}: یہ فائل نہیں لگ سکتی۔ تصویر، پی ڈی ایف، ٹیکسٹ یا ایم پی 4 لگائیں',
    tooBig: '{f} 10 ایم بی سے بڑی ہے', empty: '{f} خالی ہے', remove: '{f} ہٹائیں', forget: 'اس براؤزر سے ہٹائیں',
    filesNote: '{n} میں سے {m} فائلیں', sending: 'بھیجا جا رہا ہے…', uploading: 'فائلیں اپ لوڈ ہو رہی ہیں ({i} / {n})…',
    filesFailed: 'آپ کا پیغام چلا گیا، مگر {n} فائلیں نہیں لگ سکیں۔ انہیں اپنے ٹکٹ کے صفحے سے دوبارہ لگائیں۔',
    replyFailed: '{n} فائلیں اپ لوڈ نہیں ہو سکیں۔', write: 'جواب لکھیں یا فائل لگائیں',
    confirmClose: 'یہ ٹکٹ بند کریں؟ بند ہونے کے بعد اس پر جواب نہیں دیا جا سکتا۔', loading: 'لوڈ ہو رہا ہے…', noMsgs: 'ابھی کوئی پیغام نہیں۔',
    copied: 'کاپی ہو گیا',
    err: {
      'Too many messages. Try again in a while.': 'بہت زیادہ پیغامات۔ کچھ دیر بعد دوبارہ کوشش کریں۔',
      'Check your email address': 'اپنا ای میل دوبارہ دیکھیں',
      'Write your name, a subject and a message': 'اپنا نام، عنوان اور پیغام لکھیں',
      'This ticket is closed. Open a new one if you still need help.': 'یہ ٹکٹ بند ہے۔ مزید مدد چاہیے تو نیا پیغام بھیجیں۔',
      'Write a message or add a file': 'جواب لکھیں یا فائل لگائیں',
      'Up to 5 files in one message': 'ایک پیغام میں زیادہ سے زیادہ 5 فائلیں',
      'File not found': 'ایک فائل اپ لوڈ نہیں ہوئی۔ اسے ہٹا کر دوبارہ کوشش کریں۔',
      generic: 'کچھ غلط ہو گیا۔ اپنا انٹرنیٹ دیکھیں اور دوبارہ کوشش کریں۔'
    }
  } : {
    st: { open: 'Open', in_progress: 'In progress', waiting_on_user: 'Waiting on you', resolved: 'Resolved', closed: 'Closed' },
    ex: {
      open: 'We have your message and will reply here.',
      in_progress: 'Someone from support is working on it.',
      waiting_on_user: "We replied. Read it below and answer if we asked something. With no answer, it closes by itself after 14 days.",
      resolved: "We think this is sorted. If you don't reply, it closes by itself after 7 days.",
      closed: "This ticket is finished and can't take new replies."
    },
    cat: { general: 'General question', account: 'Account or signing in', billing: 'Pro and payments', scoring: 'Scoring and matches',
      live: 'Live streaming', bug: "Something isn't working", other: 'Something else' },
    ticket: 'Ticket #{n}', open: 'Ticket #{n} is open', opened: 'Opened {d}', topic: 'Topic: {c}', you: 'You',
    support: 'Club Manager support', evMoved: 'Moved to {s}', evReopened: 'Ticket reopened', evYouClosed: 'You closed this ticket',
    need: { name: 'Write your name', email: 'Write your email address', subject: 'Write a subject', body: 'Write your message' },
    badEmail: "That email address doesn't look right", badPhone: 'Check the phone number, or leave it empty',
    tooMany: 'You can add up to 5 files', badType: "{f} can't be added. Add a photo, PDF, text file or MP4 video",
    tooBig: '{f} is larger than 10 MB', empty: '{f} is empty', remove: 'Remove {f}', forget: 'Forget on this browser',
    filesNote: '{m} of {n} files added', sending: 'Sending…', uploading: 'Uploading files ({i} of {n})…',
    filesFailed: "Your message was sent, but {n} file(s) couldn't be attached. Add them again from your ticket's page.",
    replyFailed: "{n} file(s) couldn't be uploaded.", write: 'Write a reply or add a file',
    confirmClose: "Close this ticket? You won't be able to reply to it after that.", loading: 'Loading…', noMsgs: 'No messages yet.',
    copied: 'Copied',
    err: {
      'Too many messages. Try again in a while.': 'Too many messages. Try again in a while.',
      'Check your email address': 'Check your email address',
      'Write your name, a subject and a message': 'Write your name, a subject and a message',
      'This ticket is closed. Open a new one if you still need help.': 'This ticket is closed. Send a new message if you still need help.',
      'Write a message or add a file': 'Write a reply or add a file',
      'Up to 5 files in one message': 'Up to 5 files in one message',
      'File not found': "A file didn't upload. Remove it and try again.",
      generic: 'Something went wrong. Check your internet connection and try again.'
    }
  };

  function $(sel, el) { return (el || box).querySelector(sel); }
  function $$(sel, el) { return Array.prototype.slice.call((el || box).querySelectorAll(sel)); }
  function fmt(s, o) { return s.replace(/\{(\w+)\}/g, function (m, k) { return k in o ? o[k] : m; }); }
  function num(n) { return Number(n).toLocaleString('en-US'); }
  function tpl(name) { return $('template[data-tpl="' + name + '"]').content.firstElementChild.cloneNode(true); }
  function f(node, k) { return node.querySelector('[data-f="' + k + '"]'); }
  function size(b) { return b < 1024 ? b + ' B' : b < 1048576 ? Math.round(b / 1024) + ' KB' : (b / 1048576).toFixed(1) + ' MB'; }
  function date(iso, time) {
    var d = new Date(iso);
    if (isNaN(d)) return '';
    var o = { day: 'numeric', month: 'short' };
    if (d.getFullYear() !== new Date().getFullYear()) o.year = 'numeric';
    if (time) { o.hour = '2-digit'; o.minute = '2-digit'; o.hour12 = false; }
    try { return d.toLocaleString(UR ? 'ur-PK' : 'en-GB', o); } catch (e) { return d.toLocaleString(); }
  }
  function cleanType(t) { return TYPES.indexOf(t) >= 0 ? t : ''; }
  function kindOf(file) {
    var ext = (/\.([A-Za-z0-9]+)$/.exec(file.name) || [])[1];
    return cleanType(file.type) || (!file.type || /^application\/octet-stream$/.test(file.type) ? EXT[(ext || '').toLowerCase()] || '' : '');
  }
  function iconFor(type) { return tpl(/^image\//.test(type) ? 'i-image' : /^video\//.test(type) ? 'i-video' : 'i-file'); }
  function showErr(p, msg) { if (!p) return; p.textContent = msg || ''; p.hidden = !msg; }
  function badge(el, s) {
    el.hidden = !T.st[s];
    el.setAttribute('data-s', s);
    el.textContent = T.st[s] || '';
  }

  // ---------------------------------------------------------------- server
  function storageHeaders(type) {
    var h = { apikey: CFG.key };
    if (/^eyJ/.test(CFG.key)) h.Authorization = 'Bearer ' + CFG.key;
    if (type) h['Content-Type'] = type;
    return h;
  }
  function rpc(fn, args) {
    if (API) return API.call(fn, args, CFG);
    return fetch(CFG.url + '/rest/v1/rpc/' + fn, {
      method: 'POST', cache: 'no-store',
      headers: { apikey: CFG.key, 'Content-Type': 'application/json' },
      body: JSON.stringify(args)
    }).then(function (r) {
      return r.text().then(function (s) {
        var d = null;
        try { d = s ? JSON.parse(s) : null; } catch (e) {}
        if (!r.ok) {
          var err = new Error(d && d.message ? String(d.message) : 'HTTP ' + r.status);
          err.server = !!(d && d.message);
          throw err;
        }
        return d;
      });
    });
  }
  // Only the server's own sentences for people are shown; anything else
  // (a network error, a database message) becomes the general one.
  function say(e) {
    var m = e && e.server ? e.message : '';
    return T.err[m] || T.err.generic;
  }
  function rand() {
    var a = new Uint8Array(6), s = '';
    (window.crypto || window.msCrypto).getRandomValues(a);
    for (var i = 0; i < a.length; i++) s += ('0' + a[i].toString(16)).slice(-2);
    return s;
  }
  function safeName(name) {
    var m = /^(.*?)(\.[A-Za-z0-9]{1,5})?$/.exec(String(name || ''));
    var base = (m[1] || '').replace(/[^A-Za-z0-9._-]+/g, '-').replace(/^[-.]+|[-.]+$/g, '').slice(0, 60) || 'file';
    return base + (m[2] || '').toLowerCase();
  }
  // Uploads one after another; resolves with the ones that made it. The API
  // takes the ticket's link token and picks the path itself.
  function uploadAll(fileKey, items, step, token) {
    var done = [], failed = 0, i = 0;
    if (!/^[0-9a-f-]{36}$/.test(String(fileKey || ''))) return Promise.resolve({ ok: [], failed: items.length });
    function next() {
      if (i >= items.length) return Promise.resolve({ ok: done, failed: failed });
      var it = items[i++];
      if (step) step(i, items.length);
      if (API) {
        return API.uploadTicketFile(token, it.file, safeName(it.file.name), CFG).then(function (r) {
          if (r && r.path) done.push({ path: r.path, name: String(it.file.name).slice(0, 120) });
          else failed++;
        }, function () { failed++; }).then(next);
      }
      var path = 't/' + fileKey + '/' + rand() + '-' + safeName(it.file.name);
      return fetch(CFG.url + '/storage/v1/object/support-files/' + path, {
        method: 'POST', headers: storageHeaders(it.kind), body: it.file
      }).then(function (r) {
        if (r.ok) done.push({ path: path, name: String(it.file.name).slice(0, 120) });
        else failed++;
      }, function () { failed++; }).then(next);
    }
    return next();
  }
  // Signed links to read a ticket's files, kept for most of their hour. With
  // the API the page fetches the file itself and links to that copy.
  var signed = {};
  function sign(path) {
    var c = signed[path];
    if (c && c.until > Date.now()) return c.p;
    var p = API ? API.ticketFileUrl(tk.token, path, CFG) : fetch(CFG.url + '/storage/v1/object/sign/support-files/' + path.split('/').map(encodeURIComponent).join('/'), {
      method: 'POST', headers: storageHeaders('application/json'), body: JSON.stringify({ expiresIn: 3600 })
    }).then(function (r) { return r.ok ? r.json() : null; }).then(function (j) {
      var u = j && (j.signedURL || j.signedUrl);
      if (!u || typeof u !== 'string') throw new Error('no link');
      if (u.charAt(0) === '/') u = CFG.url + '/storage/v1' + u;
      if (u.indexOf(CFG.url + '/') !== 0) throw new Error('unexpected link');
      return u;
    });
    signed[path] = { p: p, until: Date.now() + 50 * 60000 };
    p.then(null, function () { delete signed[path]; });
    return p;
  }

  // ------------------------------------------------- tickets on this browser
  function saved() {
    try {
      var a = JSON.parse(localStorage.getItem(KEY) || '[]');
      return Array.isArray(a) ? a.filter(function (x) { return x && /^[0-9a-f]{64}$/.test(x.t); }) : [];
    } catch (e) { return []; }
  }
  function store(a) { try { localStorage.setItem(KEY, JSON.stringify(a.slice(0, 20))); } catch (e) {} }
  function keep(token, info, front) {
    var a = saved(), at = -1;
    for (var i = 0; i < a.length; i++) if (a[i].t === token) at = i;
    var item = at >= 0 ? a[at] : { t: token };
    for (var k in info) if (info[k] !== undefined && info[k] !== null) item[k] = info[k];
    if (at >= 0 && !front) a[at] = item;
    else { if (at >= 0) a.splice(at, 1); a.unshift(item); }
    store(a);
  }
  function forget(token) { store(saved().filter(function (x) { return x.t !== token; })); }
  var here = location.pathname;
  function linkTo(token) { return here + '#t=' + token; }
  function drawSaved() {
    var list = saved(), wrap = $('[data-saved]'), ul = $('[data-saved-list]');
    ul.textContent = '';
    list.forEach(function (x) {
      var li = tpl('saved');
      var a = f(li, 'link');
      a.href = linkTo(x.t);
      f(li, 'number').textContent = x.n ? '#' + x.n : '#';
      f(li, 'subject').textContent = x.s || '';
      f(li, 'date').textContent = x.at ? fmt(T.opened, { d: date(x.at) }) : '';
      if (x.st) badge(f(li, 'badge'), x.st);
      var b = f(li, 'forget');
      b.setAttribute('aria-label', T.forget);
      b.title = T.forget;
      b.addEventListener('click', function () { forget(x.t); drawSaved(); });
      ul.appendChild(li);
    });
    wrap.hidden = !list.length;
  }

  // ------------------------------------------------------------ file picker
  function Picker(input, list, err, note) {
    var items = [];
    var noteText = note ? note.textContent : '';
    function draw() {
      list.textContent = '';
      items.forEach(function (it) {
        var li = tpl('pick'), th = f(li, 'thumb');
        if (/^image\/(jpeg|png|webp|gif)$/.test(it.kind) && window.URL && URL.createObjectURL) {
          var img = doc.createElement('img');
          img.alt = '';
          img.src = it.url || (it.url = URL.createObjectURL(it.file));
          th.appendChild(img);
        } else th.appendChild(iconFor(it.kind));
        f(li, 'name').textContent = it.file.name;
        f(li, 'size').textContent = size(it.file.size);
        var x = f(li, 'remove');
        x.setAttribute('aria-label', fmt(T.remove, { f: it.file.name }));
        x.title = x.getAttribute('aria-label');
        x.addEventListener('click', function () {
          if (it.url) URL.revokeObjectURL(it.url);
          items.splice(items.indexOf(it), 1);
          showErr(err, '');
          draw();
          input.focus();
        });
        list.appendChild(li);
      });
      list.hidden = !items.length;
      if (note) note.textContent = items.length ? fmt(T.filesNote, { m: items.length, n: MAX_FILES }) : noteText;
    }
    input.addEventListener('change', function () {
      var bad = [];
      Array.prototype.forEach.call(input.files || [], function (file) {
        var kind = kindOf(file);
        if (items.length >= MAX_FILES) { if (bad.indexOf(T.tooMany) < 0) bad.push(T.tooMany); }
        else if (!kind) bad.push(fmt(T.badType, { f: file.name }));
        else if (file.size > MAX_SIZE) bad.push(fmt(T.tooBig, { f: file.name }));
        else if (!file.size) bad.push(fmt(T.empty, { f: file.name }));
        else items.push({ file: file, kind: kind });
      });
      input.value = '';
      showErr(err, bad.join('. '));
      draw();
    });
    return {
      items: function () { return items.slice(); },
      clear: function () {
        items.forEach(function (it) { if (it.url) URL.revokeObjectURL(it.url); });
        items = [];
        draw();
      }
    };
  }
  function counter(area, out) {
    function upd() {
      var n = area.value.length;
      out.textContent = num(n) + ' / ' + num(MAX_BODY);
      out.className = 'ct-count' + (n >= MAX_BODY ? ' full' : n > MAX_BODY * 0.9 ? ' near' : '');
    }
    area.addEventListener('input', upd);
    upd();
  }
  function busy(btn, on, label) {
    var l = btn.querySelector('[data-send-l]');
    if (!btn.getAttribute('data-label')) btn.setAttribute('data-label', l.textContent);
    btn.classList.toggle('busy', on);
    btn.setAttribute('aria-busy', on ? 'true' : 'false');
    l.textContent = on && label ? label : btn.getAttribute('data-label');
  }

  // ------------------------------------------------------------------ views
  var views = $$('[data-view]'), head = doc.querySelector('[data-ct-head]');
  function show(name) {
    views.forEach(function (v) { v.hidden = v.getAttribute('data-view') !== name; });
    if (head) head.hidden = name !== 'form';
    $('[data-saved]').hidden = true;
    if (name === 'form') drawSaved();
    box.classList.toggle('ct-solo', name !== 'form');
  }
  // The language switch keeps the open ticket.
  function langLinks(token) {
    Array.prototype.forEach.call(doc.querySelectorAll('a[hreflang]'), function (a) {
      var h = a.getAttribute('href') || '';
      if (/contact\/(#.*)?$/.test(h)) a.setAttribute('href', h.replace(/#.*$/, '') + (token ? '#t=' + token : ''));
    });
  }

  // ------------------------------------------------------------------- form
  var form = doc.getElementById('ct-form');
  var fields = $('[data-fields]');
  if (!ON) {
    $('[data-nocfg]').hidden = false;
  } else {
    fields.disabled = false;
  }
  var inp = {
    name: doc.getElementById('ct-name'), email: doc.getElementById('ct-email'), phone: doc.getElementById('ct-phone'),
    category: doc.getElementById('ct-category'), subject: doc.getElementById('ct-subject'), body: doc.getElementById('ct-body'),
    website: doc.getElementById('ct-website')
  };
  var formErr = $('[data-form-err]', form), sendBtn = $('[data-send]', form);
  var pick = Picker(doc.getElementById('ct-files'), $('[data-picks]', form), doc.getElementById('ct-files-err'), $('[data-drop-note]', form));
  counter(inp.body, $('[data-count]', form));
  var drop = $('[data-drop]', form);
  ['dragenter', 'dragover'].forEach(function (e) { drop.addEventListener(e, function () { drop.classList.add('over'); }); });
  ['dragleave', 'drop'].forEach(function (e) { drop.addEventListener(e, function () { drop.classList.remove('over'); }); });

  function check(k) {
    var v = (inp[k].value || '').trim(), msg = '';
    if (k === 'name' || k === 'subject' || k === 'body' || k === 'email') { if (!v) msg = T.need[k]; }
    if (!msg && k === 'email' && !/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(v)) msg = T.badEmail;
    if (!msg && k === 'phone' && v && !/^\+?[0-9 ()\-]{6,30}$/.test(v)) msg = T.badPhone;
    var p = doc.getElementById('ct-' + k + '-err');
    showErr(p, msg);
    inp[k].setAttribute('aria-invalid', msg ? 'true' : 'false');
    var d = (inp[k].getAttribute('aria-describedby') || '').split(' ').filter(function (x) { return x && x !== p.id; });
    if (msg) d.push(p.id);
    if (d.length) inp[k].setAttribute('aria-describedby', d.join(' ')); else inp[k].removeAttribute('aria-describedby');
    inp[k].closest('.ct-field').classList.toggle('bad', !!msg);
    return !msg;
  }
  var CHECKED = ['name', 'email', 'phone', 'subject', 'body'];
  CHECKED.forEach(function (k) {
    inp[k].addEventListener('blur', function () { if (inp[k].value || inp[k].getAttribute('aria-invalid') === 'true') check(k); });
    inp[k].addEventListener('input', function () { if (inp[k].getAttribute('aria-invalid') === 'true') check(k); });
  });

  function sent(r, failed) {
    var link = location.origin + linkTo(r.token);
    $('[data-sent-title]').textContent = fmt(T.open, { n: r.number });
    $('[data-sent-link]').value = link;
    $('[data-sent-open]').href = linkTo(r.token);
    showErr($('[data-sent-err]'), failed ? fmt(T.filesFailed, { n: failed }) : '');
    show('sent');
    window.scrollTo(0, 0);
    $('[data-sent-title]').focus();
  }
  form.addEventListener('submit', function (e) {
    e.preventDefault();
    if (!ON || sendBtn.classList.contains('busy')) return;
    showErr(formErr, '');
    var bad = CHECKED.filter(function (k) { return !check(k); });
    if (bad.length) { inp[bad[0]].focus(); return; }
    var v = {};
    for (var k in inp) v[k] = inp[k].value.trim();
    var files = pick.items();
    busy(sendBtn, true, T.sending);
    rpc('support_web_open', {
      p_name: v.name, p_email: v.email, p_subject: v.subject, p_body: inp.body.value.replace(/\s+$/, ''),
      p_category: v.category, p_phone: v.phone, p_website: inp.website.value
    }).then(function (r) {
      if (!r || !/^[0-9a-f]{64}$/.test(r.token || '')) throw new Error('no token');
      // Kept before the files go, so a failed upload can't lose the link.
      keep(r.token, { n: r.number, s: v.subject, at: new Date().toISOString(), st: 'open' }, true);
      if (!files.length) return { r: r, failed: 0 };
      return uploadAll(r.fileKey, files, function (i, n) { busy(sendBtn, true, fmt(T.uploading, { i: i, n: n })); }, r.token).then(function (up) {
        if (!up.ok.length) return { r: r, failed: up.failed };
        return rpc('support_web_attach', { p_token: r.token, p_message: r.messageId, p_files: up.ok })
          .then(function () { return { r: r, failed: up.failed }; }, function () { return { r: r, failed: files.length }; });
      });
    }).then(function (o) {
      busy(sendBtn, false);
      form.reset();
      pick.clear();
      inp.body.dispatchEvent(new Event('input'));
      sent(o.r, o.failed);
    }, function (err) {
      busy(sendBtn, false);
      var msg = say(err);
      if (err && err.server && err.message === 'Check your email address') {
        showErr(doc.getElementById('ct-email-err'), msg);
        inp.email.closest('.ct-field').classList.add('bad');
        inp.email.focus();
      } else showErr(formErr, msg);
    });
  });

  $$('[data-copy]').forEach(function (b) {
    var l = b.querySelector('[data-copy-l]'), label = l.textContent;
    b.addEventListener('click', function () {
      var input = $('[data-sent-link]');
      function done() { l.textContent = b.getAttribute('data-copied') || T.copied; setTimeout(function () { l.textContent = label; }, 1800); }
      if (navigator.clipboard && navigator.clipboard.writeText) navigator.clipboard.writeText(input.value).then(done, function () { input.select(); });
      else { input.select(); try { doc.execCommand('copy'); done(); } catch (e) {} }
    });
  });
  $('[data-sent-link]').addEventListener('focus', function () { this.select(); });

  // ---------------------------------------------------------------- ticket
  var tk = { token: '', data: null, stamp: '', timer: null, seq: 0 };
  var tv = $('[data-view="ticket"]');
  function part(k) { return tv.querySelector('[data-tk="' + k + '"]'); }
  var reply = part('reply'), replyBody = doc.getElementById('tk-body'), replyErr = $('[data-reply-err]', reply), replyBtn = $('[data-send]', reply);
  var replyPick = Picker($('input[type=file]', reply), $('[data-picks]', reply), replyErr, null);
  counter(replyBody, $('[data-count]', reply));

  function fileEl(file) {
    var type = String(file.type || ''), path = String(file.path || ''), name = String(file.name || path.replace(/^.*\//, ''));
    var a = doc.createElement('a');
    a.target = '_blank';
    a.rel = 'noopener noreferrer';
    a.title = name;
    if (/^image\/(jpeg|png|webp|gif)$/.test(type)) {
      a.className = 'tk-thumb';
      var img = doc.createElement('img');
      img.alt = name;
      img.loading = 'lazy';
      a.appendChild(img);
      a.appendChild(iconFor(type));
    } else {
      a.className = 'tk-file';
      a.appendChild(iconFor(type));
      var s = doc.createElement('span');
      s.textContent = name;
      s.dir = 'auto';
      a.appendChild(s);
      if (file.size) { var z = doc.createElement('small'); z.textContent = size(file.size); a.appendChild(z); }
    }
    if (/^t\/[0-9a-f-]{36}\/[^/]+$/.test(path)) {
      sign(path).then(function (u) {
        a.href = u;
        if (img) img.src = u;
      }, function () { a.classList.add('gone'); });
    } else a.classList.add('gone');
    return a;
  }
  function eventText(m) {
    if (m.body === 'closed' && !m.fromAdmin) return T.evYouClosed;
    if (m.body === 'open') return T.evReopened;
    return fmt(T.evMoved, { s: T.st[m.body] || m.body });
  }
  function drawThread(d) {
    var th = part('thread');
    th.textContent = '';
    (d.messages || []).forEach(function (m) {
      var node;
      if (m.kind === 'event') {
        node = tpl('event');
        f(node, 'text').textContent = eventText(m);
        f(node, 'at').textContent = date(m.at, true);
        f(node, 'at').setAttribute('datetime', m.at || '');
        th.appendChild(node);
        return;
      }
      node = tpl('msg');
      if (!m.fromAdmin) node.classList.add('me');
      var av = f(node, 'av');
      if (m.fromAdmin) { av.appendChild(tpl('logo')); av.classList.add('sup'); }
      else av.textContent = (String(d.name || T.you).trim().charAt(0) || '?').toUpperCase();
      f(node, 'author').textContent = m.fromAdmin ? T.support : (m.author || d.name || T.you);
      if (m.fromAdmin) f(node, 'author').dir = UR ? 'rtl' : 'ltr';
      f(node, 'at').textContent = date(m.at, true);
      f(node, 'at').setAttribute('datetime', m.at || '');
      var body = f(node, 'body');
      body.textContent = m.body || '';
      body.hidden = !m.body;
      var files = Array.isArray(m.files) ? m.files : [];
      var fl = f(node, 'files');
      files.forEach(function (x) { if (x) fl.appendChild(fileEl(x)); });
      fl.hidden = !files.length;
      th.appendChild(node);
    });
    if (!th.children.length) { var p = doc.createElement('p'); p.className = 'tk-empty'; p.textContent = T.noMsgs; th.appendChild(p); }
  }
  function draw(d) {
    tk.data = d;
    var s = T.st[d.status] ? d.status : 'open';
    part('number').textContent = fmt(T.ticket, { n: d.number });
    part('subject').textContent = d.subject || '';
    part('meta').textContent = [fmt(T.opened, { d: date(d.createdAt) }), T.cat[d.category] ? fmt(T.topic, { c: T.cat[d.category] }) : '']
      .filter(Boolean).join(' · ');
    badge(part('badge'), s);
    part('status').hidden = false;
    var order = ['open', 'in_progress', 'waiting_on_user', 'resolved', 'closed'], at = order.indexOf(s);
    $$('.tk-steps li', tv).forEach(function (li, i) {
      li.className = i < at ? 'done' : i === at ? 'on' : '';
      if (i === at) li.setAttribute('aria-current', 'step'); else li.removeAttribute('aria-current');
    });
    part('explain').textContent = T.ex[s];
    part('resolved').hidden = s !== 'resolved';
    reply.hidden = s === 'closed';
    $('.tk-bar [data-close]', tv).hidden = s === 'resolved';
    part('closed').hidden = s !== 'closed';
    doc.title = fmt(T.ticket, { n: d.number }) + ' · Club Manager';
    // Polling redraws the conversation only when something changed.
    var stamp = [d.updatedAt, d.lastMessageAt, (d.messages || []).length, d.status].join('|');
    if (stamp !== tk.stamp) { tk.stamp = stamp; drawThread(d); }
    keep(tk.token, { n: d.number, s: d.subject, at: d.createdAt, st: s }, false);
  }
  function schedule() {
    clearTimeout(tk.timer);
    tk.timer = null;
    if (tk.token && doc.visibilityState !== 'hidden' && !(tk.data && tk.data.status === 'closed')) tk.timer = setTimeout(load, POLL);
  }
  function load(first) {
    var token = tk.token, seq = ++tk.seq;
    if (!token) return;
    if (!ON) { show('error'); return; }
    rpc('support_web_ticket', { p_token: token }).then(function (d) {
      if (seq !== tk.seq) return;
      if (!d || !d.id) { forget(token); langLinks(''); show('missing'); return; }
      if (first) show('ticket');
      draw(d);
      schedule();
    }, function () {
      if (seq !== tk.seq) return;
      if (first) show('error'); else schedule();
    });
  }
  function act(btn, fn, args) {
    showErr(replyErr, '');
    return rpc(fn, args).then(function (d) {
      if (d && d.id) draw(d);
      return d;
    }, function (e) { showErr(replyErr, say(e)); if (!reply.hidden) replyErr.scrollIntoView({ block: 'nearest' }); throw e; });
  }
  reply.addEventListener('submit', function (e) {
    e.preventDefault();
    if (replyBtn.classList.contains('busy') || !tk.data) return;
    var text = replyBody.value.replace(/\s+$/, ''), files = replyPick.items();
    if (!text.trim() && !files.length) { showErr(replyErr, T.write); replyBody.focus(); return; }
    showErr(replyErr, '');
    busy(replyBtn, true, T.sending);
    var token = tk.token;
    var up = files.length
      ? uploadAll(tk.data.fileKey, files, function (i, n) { busy(replyBtn, true, fmt(T.uploading, { i: i, n: n })); }, token)
      : Promise.resolve({ ok: [], failed: 0 });
    up.then(function (u) {
      if (!text.trim() && !u.ok.length) { var x = new Error('files'); x.failed = u.failed; throw x; }
      return act(replyBtn, 'support_web_reply', { p_token: token, p_body: text, p_files: u.ok }).then(function () { return u; });
    }).then(function (u) {
      busy(replyBtn, false);
      replyBody.value = '';
      replyBody.dispatchEvent(new Event('input'));
      replyPick.clear();
      if (u.failed) showErr(replyErr, fmt(T.replyFailed, { n: u.failed }));
      var th = part('thread');
      if (th.lastElementChild) th.lastElementChild.scrollIntoView({ block: 'nearest' });
      schedule();
    }, function (err) {
      busy(replyBtn, false);
      if (err && err.failed) showErr(replyErr, fmt(T.replyFailed, { n: err.failed }));
    });
  });
  $$('[data-close]', tv).forEach(function (b) {
    b.addEventListener('click', function () {
      if (!tk.data || b.disabled || !window.confirm(T.confirmClose)) return;
      b.disabled = true;
      act(b, 'support_web_close', { p_token: tk.token }).then(function () { b.disabled = false; schedule(); }, function () { b.disabled = false; });
    });
  });
  $('[data-retry]').addEventListener('click', function () { load(true); });
  doc.addEventListener('visibilitychange', function () {
    if (doc.visibilityState === 'hidden') { clearTimeout(tk.timer); tk.timer = null; }
    else if (tk.token && tk.data && !tk.timer) load();
  });

  // ---------------------------------------------------------------- routing
  function route() {
    var h = location.hash, m = /^#t=([0-9a-fA-F]{64})$/.exec(h);
    clearTimeout(tk.timer);
    tk.timer = null;
    tk.seq++;
    if (!/^#t=/.test(h)) { tk.token = ''; tk.data = null; langLinks(''); show($('[data-view="sent"]').hidden ? 'form' : 'sent'); return; }
    if (!m) { tk.token = ''; langLinks(''); show('missing'); return; }
    tk.token = m[1].toLowerCase();
    tk.data = null;
    tk.stamp = '';
    langLinks(tk.token);
    replyBody.value = '';
    replyPick.clear();
    showErr(replyErr, '');
    part('number').textContent = '';
    part('subject').textContent = T.loading;
    part('meta').textContent = '';
    part('badge').hidden = true;
    part('status').hidden = true;
    part('resolved').hidden = true;
    part('closed').hidden = true;
    reply.hidden = true;
    part('thread').textContent = '';
    show('ticket');
    window.scrollTo(0, 0);
    load(true);
  }
  window.addEventListener('hashchange', route);
  route();
})();
