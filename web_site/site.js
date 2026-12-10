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
