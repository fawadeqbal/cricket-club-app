/* Which backend the public pages talk to, and the NestJS API adapter.
 *
 * The pages were written against Supabase: they call RPC functions by name
 * with p_ arguments and read snake_case answers. The NestJS API (backend/)
 * has REST routes with camelCase JSON. This file maps each function the pages
 * use to its route and gives back the answer in the old shape, so the pages
 * keep one code path for drawing.
 *
 * Settings (window.PUBLIC_CFG on match and camera pages, window.SITE_CFG on
 * the marketing site), written by tool/public_site/build.mjs:
 *   api      the API's address, without /v1 (e.g. https://api.example.com)
 *   backend  'api' to use it; anything else keeps Supabase (the default)
 * While the API is set but not the default, one browser can try it with
 * ?backend=api (kept in this browser; ?backend=supabase or =default undoes it).
 *
 * Plain ES5 so it runs in every browser the pages support.
 */
(function (g) {
  'use strict';
  var STORE = 'cm.backend';

  function cfgOf(cfg) { return cfg || g.PUBLIC_CFG || g.SITE_CFG || {}; }
  function base(cfg) { return String(cfgOf(cfg).api || '').replace(/\/+$/, ''); }

  // ------------------------------------------------------------ the switch
  var override = null;
  try {
    var q = (g.location && g.location.search || '').match(/[?&]backend=(api|nest|supabase|default)(?=&|$)/);
    if (q && g.localStorage) {
      if (q[1] === 'default') g.localStorage.removeItem(STORE); else g.localStorage.setItem(STORE, q[1] === 'nest' ? 'api' : q[1]);
    }
    override = g.localStorage ? g.localStorage.getItem(STORE) : null;
  } catch (e) { /* private mode or a worker */ }

  /** True when this page should use the NestJS API. */
  function nest(cfg) {
    var c = cfgOf(cfg);
    if (!/^https?:\/\//.test(c.api || '') || !g.fetch) return false;
    if (override === 'api') return true;
    if (override === 'supabase' && c.url && c.key) return false;
    return c.backend === 'api';
  }
  /** Some backend is configured (either one). */
  function on(cfg) {
    var c = cfgOf(cfg);
    return nest(c) || !!(c.url && c.key);
  }

  // ------------------------------------------------------------ shapes
  function snake(k) { return k.replace(/[A-Z]/g, function (c) { return '_' + c.toLowerCase(); }); }
  function isObj(v) { return v !== null && typeof v === 'object' && !Array.isArray(v); }
  /** Top-level keys only: blobs the app saved (card, overlay, camera ...) keep their keys. */
  function shallow(v) {
    if (!isObj(v)) return v;
    var out = {};
    for (var k in v) if (Object.prototype.hasOwnProperty.call(v, k)) out[snake(k)] = v[k];
    return out;
  }
  /** Every level: for answers the API camelCased all the way down. */
  function deep(v) {
    if (Array.isArray(v)) return v.map(deep);
    if (!isObj(v)) return v;
    var out = {};
    for (var k in v) if (Object.prototype.hasOwnProperty.call(v, k)) out[snake(k)] = deep(v[k]);
    return out;
  }
  function enc(s) { return encodeURIComponent(String(s == null ? '' : s)); }

  // ------------------------------------------------------------ requests
  function request(cfg, method, path, body, opt) {
    opt = opt || {};
    var init = { method: method, cache: 'no-store', headers: { Accept: 'application/json' } };
    if (opt.keepalive) init.keepalive = true;
    if (body !== undefined) {
      if (typeof FormData !== 'undefined' && body instanceof FormData) init.body = body;
      else { init.headers['Content-Type'] = 'application/json'; init.body = JSON.stringify(body); }
    }
    return g.fetch(base(cfg) + '/v1' + path, init).then(function (r) {
      if (opt.raw && r.ok) return r;
      return r.text().then(function (s) {
        var d = null;
        try { d = s ? JSON.parse(s) : null; } catch (e) { /* not JSON */ }
        if (!r.ok) throw fail(r.status, d);
        return d;
      });
    });
  }
  // The API's error: { statusCode, code, message, details? }. The pages
  // only show `message` when `server` is set, like the Supabase errors.
  function fail(status, d) {
    var e = new Error(d && typeof d.message === 'string' && d.message ? d.message : 'HTTP ' + status);
    e.status = status;
    e.server = !!(d && typeof d.message === 'string' && d.message);
    e.code = d && d.code;
    e.details = d && d.details;
    return e;
  }
  function nullWhen404(e) { if (e && e.status === 404) return null; throw e; }

  // What each Supabase function the pages call is on the API.
  var ROUTES = {
    // Public match and tournament pages (web_public/pub/app.js, live-sw.js).
    public_match: function (c, a) { return request(c, 'GET', '/public/matches/' + enc(a.code)).then(shallow); },
    public_tournament: function (c, a) {
      return request(c, 'GET', '/public/tournaments/' + enc(a.code)).then(function (d) {
        d = shallow(d);
        if (d && Array.isArray(d.matches)) d.matches = d.matches.map(shallow);
        return d;
      });
    },
    public_watch: function (c, a) { return request(c, 'GET', '/public/watch/' + enc(a.code)); },
    web_push_key: function (c) { return request(c, 'GET', '/public/web-push-key').then(function (d) { return (d && d.publicKey) || null; }); },
    // Supabase answered { ok, why }; the API refuses with details.why.
    follow_match: function (c, a) {
      return request(c, 'POST', '/public/live-follows', { code: a.p_code, token: a.p_token, platform: a.p_platform })
        .then(function (d) { var o = shallow(d) || {}; o.ok = true; return o; }, function (e) {
          if (e && e.status && e.status < 500) return { ok: false, why: (e.details && e.details.why) || e.code || 'error' };
          throw e;
        });
    },
    unfollow_match: function (c, a) { return request(c, 'POST', '/public/live-follows/unfollow', { code: a.p_code, token: a.p_token }); },

    // Camera page (web_public/pub/cam.js).
    camera_studio: function (c) { return request(c, 'GET', '/public/cameras/studio').then(function (d) { return !!(d && d.studio); }); },
    camera_join: function (c, a) {
      return request(c, 'POST', '/public/cameras/join', { token: a.p_token, key: a.p_key, device: a.p_device }).then(shallow);
    },
    camera_pair: function (c, a) {
      return request(c, 'POST', '/public/cameras/pair', { code: a.p_code, key: a.p_key, device: a.p_device }).then(shallow);
    },
    camera_report: function (c, a) {
      return request(c, 'POST', '/public/cameras/report', {
        token: a.p_token, state: a.p_state, camera: a.p_camera, seq: a.p_seq, key: a.p_key
      }).then(shallow);
    },
    club_camera_report: function (c, a) {
      return request(c, 'POST', '/public/cameras/club-report', { token: a.p_token, camera: a.p_camera }).then(shallow);
    },
    camera_fans: function (c, a) {
      return request(c, 'GET', '/public/facebook/cameras/' + enc(a.p_token) + '/fans').then(function (d) { return deep(d && d.fans); });
    },

    // Marketing site (web_site/site.js).
    public_site_config: function (c) { return request(c, 'GET', '/public/site-config').then(deep); },
    site_track: function (c, a) { return request(c, 'POST', '/public/site/track', { p: a.p }, { keepalive: true }); },
    public_invite: function (c, a) { return request(c, 'GET', '/public/invites/' + enc(a.p_code)).then(shallow, nullWhen404); },

    // Contact us and the ticket page. These answers were camelCase already.
    support_web_open: function (c, a) {
      return request(c, 'POST', '/public/support/tickets', {
        name: a.p_name, email: a.p_email, subject: a.p_subject, body: a.p_body,
        category: a.p_category, phone: a.p_phone, website: a.p_website
      });
    },
    support_web_ticket: function (c, a) { return request(c, 'POST', '/public/support/tickets/view', { token: a.p_token }).then(null, nullWhen404); },
    support_web_reply: function (c, a) {
      return request(c, 'POST', '/public/support/tickets/replies', { token: a.p_token, body: a.p_body, files: a.p_files });
    },
    support_web_attach: function (c, a) {
      return request(c, 'POST', '/public/support/tickets/attach', { token: a.p_token, messageId: a.p_message, files: a.p_files });
    },
    support_web_close: function (c, a) { return request(c, 'POST', '/public/support/tickets/close', { token: a.p_token }); }
  };

  /** Calls a Supabase function's counterpart on the API; the answer comes back in the old shape. */
  function call(fn, args, cfg) {
    var r = ROUTES[fn];
    if (!r) return Promise.reject(new Error('No API route for ' + fn));
    return r(cfgOf(cfg), args || {});
  }

  /** Uploads one file into a website ticket's folder: { path, name, size, type }. */
  function uploadTicketFile(token, file, name, cfg) {
    var f = new FormData();
    f.append('token', token);
    f.append('file', file, name || file.name);
    return request(cfgOf(cfg), 'POST', '/public/support/files', f);
  }
  /** A website ticket's file as a link this page can show (object URL). */
  function ticketFileUrl(token, path, cfg) {
    return request(cfgOf(cfg), 'POST', '/public/support/files/download', { token: token, path: path }, { raw: true })
      .then(function (r) { return r.blob(); })
      .then(function (b) { return URL.createObjectURL(b); });
  }

  // ------------------------------------------------------------ realtime
  // Socket.IO at <api>/realtime. Rooms: match:<id>, tournament:<id> (public
  // ones need no sign-in). onEvent gets every { room, type, data } message;
  // onStatus gets SUBSCRIBED, CHANNEL_ERROR or CLOSED, like a Supabase channel.
  function loadScript(src) {
    return new Promise(function (ok, no) {
      var s = document.createElement('script');
      s.src = src; s.async = true; s.onload = ok; s.onerror = no;
      document.head.appendChild(s);
    });
  }
  function live(rooms, onEvent, onStatus, cfg) {
    var c = cfgOf(cfg);
    var src = c.socketVendor || 'pub/vendor/socket.io.min.js';
    var handle = { socket: null, closed: false, close: function () { handle.closed = true; if (handle.socket) handle.socket.close(); } };
    (g.io ? Promise.resolve() : loadScript(src)).then(function () {
      if (handle.closed) return;
      var sock = g.io(base(c) + '/realtime', {
        path: c.socketPath || '/socket.io',
        transports: ['websocket', 'polling'],
        reconnectionDelayMax: 15000
      });
      handle.socket = sock;
      sock.on('connect', function () {
        var left = rooms.length, bad = false;
        rooms.forEach(function (room) {
          sock.timeout(10000).emit('subscribe', { room: room }, function (err, res) {
            if (err || !res || !res.ok) bad = true;
            if (--left === 0) onStatus(bad ? 'CHANNEL_ERROR' : 'SUBSCRIBED');
          });
        });
      });
      sock.on('event', function (m) { if (m && rooms.indexOf(m.room) >= 0) onEvent(m); });
      sock.on('connect_error', function () { onStatus('CHANNEL_ERROR'); });
      sock.on('disconnect', function () { if (!handle.closed) onStatus('CLOSED'); });
    }).catch(function () { onStatus('CHANNEL_ERROR'); });
    return handle;
  }

  g.CMApi = {
    nest: nest, on: on, base: base, call: call, live: live,
    uploadTicketFile: uploadTicketFile, ticketFileUrl: ticketFileUrl,
    shallow: shallow, deep: deep
  };
})(typeof self !== 'undefined' ? self : this);
