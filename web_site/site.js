// Marketing site: the build bakes in the download link, version and plan
// numbers from Supabase (public_site_config). This refreshes them on load, so
// a change made in the admin panel shows up without a rebuild.
(function () {
  var CFG = window.SITE_CFG || {};
  if (!CFG.url || !CFG.key) return;

  function fmt(v) {
    if (v === null || v === undefined || v === '') return null;
    return typeof v === 'number' ? v.toLocaleString('en-US') : String(v);
  }
  function get(o, path) {
    return path.split('.').reduce(function (a, k) { return a == null ? a : a[k]; }, o);
  }

  function apply(c) {
    if (!c) return;
    window.__site = c;
    if (/^https:\/\//.test(c.apk_url || '')) {
      document.querySelectorAll('a[data-dl]').forEach(function (a) { a.href = c.apk_url; });
    }
    document.querySelectorAll('a[data-play]').forEach(function (a) {
      var ok = /^https:\/\//.test(c.play_url || '');
      if (ok) a.href = c.play_url;
      a.hidden = !ok;
    });
    var flat = { version: c.version, apk_size: c.apk_size };
    // Blank in the admin panel means "use what the build found", so only
    // override when a value is set.
    var plans = c.plans || {};
    document.querySelectorAll('[data-k]').forEach(function (el) {
      var k = el.getAttribute('data-k');
      var v = k in flat ? flat[k] : get(plans, k);
      v = fmt(v);
      if (v !== null) el.textContent = v;
    });
    document.querySelectorAll('[data-opt]').forEach(function (el) {
      var v = flat[el.getAttribute('data-opt')];
      if (v) el.hidden = false;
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
