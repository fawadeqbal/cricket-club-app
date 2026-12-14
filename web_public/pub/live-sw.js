/* Live score alerts for matches followed on the public page (/m/<code>).
 *
 * The page registers this worker and a push subscription, then tells the
 * server which match to follow (follow_match). Each time something happens
 * the server sends an empty web push (Supabase's push-send, or the API's
 * notifications area); this
 * worker fetches the latest score for every followed match and shows one
 * alert per match that replaces itself. Wickets, fifties, the innings break
 * and the result buzz; other balls update the alert quietly. After the
 * result the match is dropped from the list.
 *
 * What is followed, and the last thing shown for each match, is kept in
 * Cache Storage ("live-follow" / state), which the page writes too.
 */
'use strict';

var STORE = 'live-follow';
var KEY = 'state';

self.addEventListener('install', function () { self.skipWaiting(); });
self.addEventListener('activate', function (e) { e.waitUntil(self.clients.claim()); });

function load() {
  return caches.open(STORE).then(function (c) { return c.match(KEY); }).then(function (r) {
    return r ? r.json() : {};
  }).catch(function () { return {}; }).then(function (s) {
    s.codes = s.codes || [];
    s.last = s.last || {};
    return s;
  });
}
function save(s) {
  return caches.open(STORE).then(function (c) {
    return c.put(KEY, new Response(JSON.stringify(s), { headers: { 'content-type': 'application/json' } }));
  });
}

function fetchMatch(s, code) {
  // The page wrote `api` when it uses the NestJS API (see api.js).
  if (s.api) {
    return fetch(s.api.replace(/\/+$/, '') + '/v1/public/matches/' + encodeURIComponent(code), { cache: 'no-store' })
      .then(function (r) { if (!r.ok) throw new Error('HTTP ' + r.status); return r.json(); })
      .then(function (d) { if (d && 'updatedAt' in d) { d.updated_at = d.updatedAt; delete d.updatedAt; } return d; });
  }
  return fetch(s.url + '/rest/v1/rpc/public_match', {
    method: 'POST',
    headers: { apikey: s.key, Authorization: 'Bearer ' + s.key, 'Content-Type': 'application/json' },
    body: JSON.stringify({ code: code })
  }).then(function (r) { if (!r.ok) throw new Error('HTTP ' + r.status); return r.json(); });
}

function top(c) {
  var list = c.commentary || [];
  for (var i = 0; i < list.length; i++) if (list[i].kind !== 'fan') return list[i];
  return null;
}
function key(e) { return e ? [e.inn, e.over, e.label, e.text].join('|') : ''; }
function sum(c, f) { return (c.innings || []).reduce(function (a, i) { return a + (+i[f] || 0); }, 0); }

// What to show for a match, and whether to buzz (same rules as the
// server's notify_private.live_event).
function noteFor(c, was) {
  var s = c.summary || {}, a = s.a || {}, b = s.b || {};
  var teams = (a.name || 'Team A') + ' vs ' + (b.name || 'Team B');
  var inns = c.innings || [], cur = inns[inns.length - 1], prev = inns[inns.length - 2];
  var score = cur ? cur.team + ' ' + cur.score + '/' + cur.wkts + ' (' + cur.overs + ' ov)' : '';
  var l = c.live || {};
  var need = l.need || (l.crr ? 'Run rate ' + l.crr : '');
  var t = top(c);
  var lines = (c.commentary || []).filter(function (e) { return e.kind !== 'fan' && e.over; }).slice(0, 2).map(function (e) {
    return e.over + '  ' + (e.label ? e.label + ' · ' : '') + (e.dis || e.text || '');
  });
  var now = { st: c.status, wk: sum(c, 'wkts'), inn: inns.length, top: key(t) };
  var n = { title: score || teams, body: need, big: false, final: false, now: now, teams: teams };
  var line = function (x) { return x.score ? x.name + ' ' + x.score + (x.overs ? ' (' + x.overs + ')' : '') : ''; };
  if (c.status === 'completed') {
    n.title = c.result || 'Match over';
    n.body = [line(a), line(b)].filter(Boolean).join(' · ') + (c.pom ? '\nPlayer of the match: ' + c.pom.name : '');
    n.big = was.st !== 'completed';
    n.final = true;
    return n;
  }
  if (c.status !== 'live') {
    n.title = teams;
    n.body = 'Waiting for the first ball';
    return n;
  }
  var both = [score, need].filter(Boolean).join(' · ');
  // Followed while already live: the page saved where it was, so the first
  // alert is just the score.
  if (was.st && was.st !== 'live') { n.title = teams + ' has started'; n.body = c.toss || both; n.big = true; }
  else if (!was.st) { n.title = score || teams; n.body = need; }
  else if (now.inn > (was.inn || 0) && prev) {
    n.title = 'Innings break';
    n.body = [prev.team + ' ' + prev.score + '/' + prev.wkts + ' (' + prev.overs + ' ov)', need].filter(Boolean).join(' · ');
    n.big = true;
  } else if (now.wk > (was.wk || 0)) {
    n.title = 'Wicket! ' + ((t && t.dis) || String(l.last_wicket || '').split(',')[0] || score);
    n.body = both; n.big = true;
  } else if (t && t.ms && t.ms.length && now.top !== was.top) {
    n.title = t.ms[0]; n.body = both; n.big = true;
  }
  if (lines.length) n.body += (n.body ? '\n' : '') + lines.join('\n');
  return n;
}

function show(s, code, n) {
  var site = s.site || self.registration.scope.replace(/pub\/$/, '');
  return self.registration.showNotification(n.title, {
    tag: 'live-' + code,
    body: n.body,
    icon: site + 'img/app-icon.png',
    badge: site + 'pub/badge.png',
    renotify: n.big,
    silent: !n.big,
    requireInteraction: false,
    timestamp: Date.now(),
    data: { url: site + 'm/' + code }
  });
}

function onPush() {
  return load().then(function (s) {
    if (!s.url || !s.codes.length) {
      return self.registration.showNotification('Club Manager', { body: 'Live scores are off for this browser.', tag: 'live-off', silent: true });
    }
    return Promise.all(s.codes.map(function (code) {
      var was = s.last[code] || {};
      return fetchMatch(s, code).then(function (d) {
        if (!d || d.state !== 'ok' || !d.card) {
          s.codes = s.codes.filter(function (x) { return x !== code; });
          return null;
        }
        var n = noteFor(d.card, was);
        // Nothing new for this match: leave its alert as it is.
        if (!n.big && !n.final && was.top === n.now.top && was.wk === n.now.wk && was.st === n.now.st && was.title === n.title) {
          return 'same';
        }
        n.now.title = n.title;
        s.last[code] = n.now;
        if (n.final) s.codes = s.codes.filter(function (x) { return x !== code; });
        return show(s, code, n).then(function () { return 'shown'; });
      }).catch(function () {
        // Offline for a moment: show the last alert again, quietly.
        return self.registration.getNotifications({ tag: 'live-' + code }).then(function (list) {
          if (list.length) return 'same';
          return self.registration.showNotification('Live score', {
            tag: 'live-' + code, body: 'Tap to see the latest score.', silent: true,
            data: { url: (s.site || '') + 'm/' + code }
          }).then(function () { return 'shown'; });
        });
      });
    })).then(function (r) {
      // A push must show something: if every match was unchanged, refresh
      // the first one's alert quietly.
      var shown = r.indexOf('shown') >= 0;
      return save(s).then(function () {
        if (shown) return null;
        return self.registration.getNotifications().then(function (list) {
          if (list.length) return null;
          return self.registration.showNotification('Club Manager', { body: 'Following live scores.', tag: 'live-on', silent: true });
        });
      });
    });
  });
}

self.addEventListener('push', function (e) { e.waitUntil(onPush()); });

self.addEventListener('notificationclick', function (e) {
  e.notification.close();
  var url = (e.notification.data && e.notification.data.url) || self.registration.scope;
  e.waitUntil(self.clients.matchAll({ type: 'window', includeUncontrolled: true }).then(function (list) {
    for (var i = 0; i < list.length; i++) {
      if (list[i].url.split('#')[0] === url && 'focus' in list[i]) return list[i].focus();
    }
    return self.clients.openWindow(url);
  }));
});

// The page asks for a fresh copy of its alert right after following.
self.addEventListener('message', function (e) {
  if (e.data && e.data.type === 'refresh') e.waitUntil(onPush());
});
