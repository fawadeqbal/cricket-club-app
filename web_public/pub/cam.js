/* Camera page (/cam/#<token>): film a match from any phone or laptop browser.
 *
 * The scorer's app makes the link. This page:
 *  - shows the camera, draws the score strip (strip.js) onto each frame of a
 *    1280 x 720 canvas, and sends the canvas plus the microphone over WebRTC
 *    (WHIP) to the club's relay server, which passes it on to Facebook;
 *  - every 1.5 s calls camera_report(), which tells the scorer how the stream
 *    is going and brings back the strip whenever the scorer taps a ball;
 *  - reconnects by itself until the scorer ends the stream in the app.
 *    Only the scorer starts and ends the stream: with the studio on, this
 *    page sends its picture once the scorer has tapped Go live, and has no
 *    Go live or End stream button of its own.
 * The page never sees the Facebook stream key: only the relay can ask for it.
 */
(function () {
  'use strict';
  var CFG = window.PUBLIC_CFG || {};
  // The NestJS API when it is switched on (api.js), else Supabase.
  var API = window.CMApi && window.CMApi.nest(CFG) ? window.CMApi : null;
  var app = document.getElementById('app');

  // ------------------------------------------------------------- helpers
  function esc(s) {
    return String(s == null ? '' : s).replace(/[&<>"']/g, function (c) {
      return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c];
    });
  }
  var ICONS = {
    fb: '<path d="M14 8h3V4h-3a4 4 0 0 0-4 4v3H7v4h3v6h4v-6h3l1-4h-4V8a0 0 0 0 1 0 0z"/>',
    mic: '<rect x="9" y="3" width="6" height="11" rx="3"/><path d="M5 11a7 7 0 0 0 14 0M12 18v3"/>',
    micOff: '<path d="M3 3l18 18M9 9v2a3 3 0 0 0 5 2.2M15 10V6a3 3 0 0 0-5.7-1.3M5 11a7 7 0 0 0 11.5 5.4M19 11a7 7 0 0 1-.6 2.8M12 18v3"/>',
    flip: '<path d="M4 7h11l-3-3M20 17H9l3 3"/>',
    stop: '<rect x="6" y="6" width="12" height="12" rx="2"/>',
    check: '<path d="M5 12l5 5 9-10"/>',
    wifi: '<path d="M2 9a15 15 0 0 1 20 0M5 12.5a10 10 0 0 1 14 0M8.5 16a5 5 0 0 1 7 0M12 20h.01"/>',
    battery: '<rect x="2" y="7" width="18" height="10" rx="2"/><path d="M22 11v2"/>',
    phone: '<rect x="7" y="2" width="10" height="20" rx="2"/><path d="M11 18h2"/>',
    rotate: '<rect x="3" y="7" width="18" height="10" rx="2"/><path d="M8 3h8M12 3v2"/>',
    info: '<circle cx="12" cy="12" r="9"/><path d="M12 8v5M12 16h.01"/>',
    lock: '<rect x="5" y="11" width="14" height="10" rx="2"/><path d="M8 11V8a4 4 0 0 1 8 0v3"/>',
    full: '<path d="M4 9V4h5M20 9V4h-5M4 15v5h5M20 15v5h-5"/>',
    unfull: '<path d="M9 4v5H4M15 4v5h5M9 20v-5H4M15 20v-5h5"/>',
    reload: '<path d="M20 11a8 8 0 1 0-2.3 5.7M20 4v7h-7"/>',
    camOff: '<path d="M2 2l20 20M15 15.5V17a1 1 0 0 1-1 1H4a1 1 0 0 1-1-1V8a1 1 0 0 1 1-1h2M10 7h4a1 1 0 0 1 1 1v3l5-3v9"/>'
  };
  function icon(n, cls) { return '<svg class="i ' + (cls || '') + '" viewBox="0 0 24 24" aria-hidden="true">' + ICONS[n] + '</svg>'; }
  function clock(ms) {
    var s = Math.max(0, Math.floor(ms / 1000)), h = Math.floor(s / 3600), m = Math.floor(s % 3600 / 60), x = s % 60;
    return (h ? h + ':' + (m < 10 ? '0' : '') : '') + m + ':' + (x < 10 ? '0' : '') + x;
  }
  function rpc(fn, args) {
    if (window.CAM_MOCK) return Promise.resolve().then(function () { return window.CAM_MOCK(fn, args); });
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
  // This device's key: random, kept in this browser. A secure link only
  // goes live from a device the scorer allowed (by QR or by approving it),
  // and the relay checks the key before taking the picture.
  function deviceKey() {
    var k = '';
    try { k = localStorage.getItem('cam_key') || ''; } catch (e) { /* private mode */ }
    if (/^[0-9a-f]{64}$/.test(k)) return k;
    var a = new Uint8Array(32);
    crypto.getRandomValues(a);
    k = Array.prototype.map.call(a, function (b) { return ('0' + b.toString(16)).slice(-2); }).join('');
    try { localStorage.setItem('cam_key', k); } catch (e) { /* kept for this visit */ }
    return k;
  }
  var KEY = deviceKey();
  function deviceName() {
    var ua = navigator.userAgent;
    var dev = /iPhone/.test(ua) ? 'iPhone' : /iPad/.test(ua) ? 'iPad' : /Android/.test(ua) ? 'Android phone'
      : /Mac OS X/.test(ua) ? 'Mac' : /Windows/.test(ua) ? 'Windows laptop' : 'Browser';
    var br = /Edg\//.test(ua) ? 'Edge' : /SamsungBrowser/.test(ua) ? 'Samsung Internet' : /CriOS|Chrome\//.test(ua) ? 'Chrome'
      : /FxiOS|Firefox\//.test(ua) ? 'Firefox' : /Safari\//.test(ua) ? 'Safari' : '';
    return br ? dev + ' · ' + br : dev;
  }
  // The pairing QR on the scorer's phone opens /cam/#pair-XXXXXXXX.
  function pairCode() {
    var m = /^#?pair[-=]([0-9A-Za-z]{8})$/.exec(location.hash || '');
    return m ? m[1].toUpperCase() : '';
  }
  // Calls the keyed version of a function; the old one if Supabase doesn't
  // have it yet.
  function rpcKeyed(fn, args, oldArgs) {
    return rpc(fn, args).catch(function (e) {
      if (oldArgs && !API && /HTTP 404/.test(String(e && e.message))) return rpc(fn, oldArgs);
      throw e;
    });
  }
  function token() {
    var h = (location.hash || '').replace(/^#/, '');
    var q = new URLSearchParams(location.search).get('k');
    return String(h || q || '').toUpperCase().replace(/[^0-9A-Z]/g, '').slice(0, 12);
  }

  // ------------------------------------------------------------- state
  var QUALITY = {
    auto: { label: 'Auto, up to 720p', kbps: 2500, scale: 1 },
    saver: { label: 'Data saver, up to 480p', kbps: 1200, scale: 1.5 }
  };
  var S = {
    pair: pairCode(),
    device: null,       // {status: waiting | allowed | denied | removed, code} on a secure link
    token: pairCode() ? '' : token(),
    full: false,        // picture fills the screen
    screen: 'loading',  // loading | missing | ended | unsupported | setup | live | done
    info: null,         // camera_join answer
    overlay: null, seq: -1, overlayAt: 0,
    strip: true, popups: true,
    camErr: null, cams: [], camId: '', facing: 'environment',
    camStopped: false,  // the camera went away: another app took it, or the phone locked
    quality: 'auto', mic: true, micErr: null,
    phase: 'idle',      // idle | connecting | live | reconnecting
    attempt: 0, reconnects: 0, everLive: false, liveSince: 0, onAir: 0, lastLiveAt: 0,
    retryAt: 0, lastError: '',
    stats: { kbps: 0, height: 0, fps: 0, limit: '', loss: 0, rtt: 0, weak: false, cap: 0 }, maxHeight: 0,
    relay: {}, reportOk: 0, reportErr: 0,
    endedBy: null, battery: null, backAt: 0,
    // Whether the scorer has gone live, from camera_report: undefined until
    // it answers, null when the server is too old to say.
    aired: undefined,
    // Club camera: a 12-character link the filming phone keeps. It waits on
    // the Ready screen and joins each match's link by itself.
    club: '', clubInfo: null, joining: false, done: {}, last: null, soundOff: false
  };
  if (S.token.length === 12) { S.club = S.token; S.token = ''; }
  window.__cam = S; // read by tests

  // ------------------------------------------------------------- media
  var out = document.createElement('canvas');
  out.width = 1280; out.height = 720;
  var ctx = out.getContext('2d', { alpha: false });
  var ovl = document.createElement('canvas');
  ovl.width = 1280; ovl.height = 720;
  var octx = ovl.getContext('2d');
  var video = document.createElement('video');
  video.muted = true; video.playsInline = true; video.setAttribute('playsinline', ''); video.autoplay = true;
  var camStream = null, micStream = null, audioCtx = null, gain = null, audioDest = null;
  var outTrack = null, pc = null, whipUrl = null, videoSender = null;

  // With the relay's studio on, the strip is drawn on the server, so the
  // page sends the camera's own track: the phone's hardware encoder takes
  // it as it comes, with no canvas redraw and read-back 30 times a second
  // (smoother, cooler, and it keeps its frame rate when the page is in the
  // background). Without the studio the canvas, with the strip, is sent.
  function direct() { return S.studio === true && !!camStream && !!camStream.getVideoTracks()[0]; }
  function cameraTrack() { return camStream && camStream.getVideoTracks()[0]; }
  function sendTrack() {
    if (direct()) return cameraTrack();
    if (!outTrack || outTrack.readyState === 'ended') outTrack = out.captureStream(30).getVideoTracks()[0];
    return outTrack;
  }
  // Sport: keep the motion smooth and let the picture soften first when the
  // network is short, rather than dropping frames.
  function tuneTrack(t) { try { if (t && 'contentHint' in t) t.contentHint = 'motion'; } catch (e) {} }
  function tuneSender(sender) {
    try {
      var prm = sender.getParameters();
      prm.degradationPreference = 'maintain-framerate';
      sender.setParameters(prm).catch(function () {});
    } catch (e) {}
  }

  // Banners wipe in and out like on TV: while anything moves, the overlay is
  // drawn again about 30 times a second.
  var animTimer = null;
  function drawOverlay() {
    octx.clearRect(0, 0, 1280, 720);
    if (S.overlay && window.Strip) {
      if (!S.stage && window.Strip.stage) S.stage = window.Strip.stage();
      var now = Date.now();
      window.Strip.draw(octx, S.overlay, { strip: S.strip, popups: S.popups, fans: S.fans, bubbles: S.bubbles, now: now, stage: S.stage });
      if (S.stage && !animTimer && S.stage.busy(now)) {
        animTimer = setTimeout(function () { animTimer = null; drawOverlay(); }, 33);
      }
    }
  }

  // Viewers, reactions and comments from Facebook, through the server. New
  // reactions float up from the count for a couple of seconds.
  S.fans = null; S.bubbles = [];
  function setFans(f) {
    if (!f || typeof f !== 'object') return false;
    var before = S.fans && S.fans.reactions, now = Date.now();
    if (before != null && f.reactions > before) {
      for (var i = 0; i < Math.min(6, f.reactions - before); i++) {
        S.bubbles.push({ t0: now + i * 380, kind: Math.random() < 0.5 ? 'love' : 'like', x: Math.random() });
      }
    }
    var changed = JSON.stringify(f) !== JSON.stringify(S.fans);
    S.fans = f;
    return changed;
  }
  setInterval(function () {
    if (!S.bubbles.length) return;
    var now = Date.now();
    S.bubbles = S.bubbles.filter(function (b) { return now - b.t0 < 2700; });
    drawOverlay();
  }, 60);

  function drawFrame() {
    var vw = video.videoWidth, vh = video.videoHeight;
    if (camStream && vw && vh && video.readyState >= 2) {
      // Fill the 16:9 frame, cropping the camera picture if needed.
      var s = Math.max(1280 / vw, 720 / vh), w = vw * s, h = vh * s;
      ctx.drawImage(video, (1280 - w) / 2, (720 - h) / 2, w, h);
    } else {
      ctx.fillStyle = '#0B1A14'; ctx.fillRect(0, 0, 1280, 720);
    }
    // With the relay's studio on, the strip, cards and moments are added
    // there: this page sends only the picture.
    if (!S.studio) ctx.drawImage(ovl, 0, 0);
  }

  S.studio = null; // unknown until the server says
  rpc('camera_studio', {}).then(function (on) {
    if (S.studio == null) { S.studio = on === true; render(); }
  }).catch(function () {});

  // With the studio on, the scorer starts the stream in the app and this
  // page follows: it sends its picture from then on. Without the studio
  // (or a server too old to say) the picture is the stream, so the page
  // keeps its own Go live.
  function follows() { return S.studio !== false && S.aired !== null; }
  function follow() {
    if (!follows() || !S.aired || !camStream || !S.info || !S.info.relay) return;
    if (S.screen === 'setup' || (S.club && S.screen === 'ready' && S.token)) goLive();
  }

  // 30 frames a second while the page is showing. A hidden page keeps
  // drawing about once a second, so the stream doesn't stop dead.
  var lastDraw = 0;
  function loop(now) {
    // The canvas is only the preview while the camera's own track is sent:
    // 15 a second is plenty for that.
    var fps = pc && direct() ? 15 : 30;
    if (now - lastDraw >= 1000 / fps - 3) { lastDraw = now; drawFrame(); }
    requestAnimationFrame(loop);
  }
  requestAnimationFrame(loop);
  setInterval(function () { if (document.hidden) drawFrame(); }, 1000);
  // The "starting soon" card counts down to the first ball.
  setInterval(function () { if (S.overlay && S.overlay.pre) drawOverlay(); }, 1000);

  function stopTracks(st) { if (st) st.getTracks().forEach(function (t) { t.stop(); }); }

  function openCamera() {
    if (!navigator.mediaDevices || !navigator.mediaDevices.getUserMedia) {
      S.camErr = 'This browser can\'t use the camera here. Open the link in Chrome, Edge or Safari.';
      return Promise.resolve();
    }
    var v = { width: { ideal: 1280 }, height: { ideal: 720 }, frameRate: { ideal: 30 } };
    if (S.camId) v.deviceId = { exact: S.camId }; else v.facingMode = { ideal: S.facing };
    return navigator.mediaDevices.getUserMedia({ video: v, audio: false }).then(function (st) {
      stopTracks(camStream);
      camStream = st;
      video.srcObject = st;
      var p = video.play(); if (p && p.catch) p.catch(function () {});
      S.camErr = null; S.camStopped = false;
      var t = st.getVideoTracks()[0], set = t && t.getSettings ? t.getSettings() : {};
      if (t) watchCamera(st, t);
      // Live with the camera's own track: the new camera takes over on the
      // same connection.
      if (t && pc && videoSender && direct()) {
        tuneTrack(t);
        videoSender.replaceTrack(t).catch(function () {});
      }
      if (set.deviceId) S.camId = set.deviceId;
      return listCameras();
    }).catch(function (e) {
      S.camErr = e && e.name === 'NotAllowedError'
        ? 'Camera blocked. Allow the camera for this site in your browser settings, then reload.'
        : 'Couldn\'t open the camera (' + (e && (e.message || e.name) || 'error') + ').';
    }).then(render);
  }

  // The camera can go away under the page: another app (a call, the
  // phone's own camera) takes it, or the phone locks. The picture then
  // freezes. Show it, offer Restart camera, and try by itself when the page
  // is back in front.
  var muteTimer = null;
  function watchCamera(st, t) {
    function stopped() {
      if (camStream !== st || S.camStopped) return;
      S.camStopped = true; render();
    }
    t.addEventListener('ended', stopped);
    t.addEventListener('mute', function () {
      clearTimeout(muteTimer);
      muteTimer = setTimeout(function () { if (t.muted) stopped(); }, 3000);
    });
    t.addEventListener('unmute', function () {
      clearTimeout(muteTimer);
      if (camStream === st && S.camStopped) { S.camStopped = false; render(); }
    });
  }
  function restartCamera() {
    S.camStopped = false;
    render();
    return openCamera();
  }

  function listCameras() {
    return navigator.mediaDevices.enumerateDevices().then(function (ds) {
      S.cams = ds.filter(function (d) { return d.kind === 'videoinput'; })
        .map(function (d, i) { return { id: d.deviceId, label: d.label || ('Camera ' + (i + 1)) }; });
    }).catch(function () {});
  }

  function openMic() {
    if (micStream || !S.mic) return Promise.resolve();
    return navigator.mediaDevices.getUserMedia({
      audio: { echoCancellation: false, noiseSuppression: false, autoGainControl: true }, video: false
    }).then(function (st) {
      micStream = st; S.micErr = null;
      if (audioCtx) audioCtx.createMediaStreamSource(st).connect(gain);
    }).catch(function () { S.micErr = 'Microphone blocked: the video goes out without sound.'; });
  }

  // The audio sent is a mix: the microphone through a gain we can mute, or
  // silence, so Facebook always gets an audio track.
  function audioTrack() {
    var AC = window.AudioContext || window.webkitAudioContext;
    if (!AC) return micStream ? micStream.getAudioTracks()[0] : null;
    if (!audioCtx) {
      audioCtx = new AC();
      gain = audioCtx.createGain();
      gain.gain.value = S.mic ? 1 : 0;
      audioDest = audioCtx.createMediaStreamDestination();
      gain.connect(audioDest);
      if (micStream) audioCtx.createMediaStreamSource(micStream).connect(gain);
    }
    if (audioCtx.state === 'suspended') audioCtx.resume();
    return audioDest.stream.getAudioTracks()[0];
  }

  // ------------------------------------------------------------- WebRTC (WHIP)
  function whipEndpoint() {
    var base = String((S.info && S.info.relay) || CFG.relay || '').replace(/\/+$/, '');
    return base + '/cam_' + S.token + '/whip' + (S.info && S.info.secure ? '?key=' + KEY : '');
  }

  function gathered(p, ms) {
    return new Promise(function (ok) {
      if (p.iceGatheringState === 'complete') return ok();
      var t = setTimeout(ok, ms);
      p.addEventListener('icegatheringstatechange', function () {
        if (p.iceGatheringState === 'complete') { clearTimeout(t); ok(); }
      });
    });
  }

  function closePc() {
    if (pc) { try { pc.close(); } catch (e) {} pc = null; }
    if (whipUrl) {
      var u = whipUrl; whipUrl = null;
      fetch(u, { method: 'DELETE', keepalive: true }).catch(function () {});
    }
  }

  var dropTimer = null, retryTimer = null;
  function connect() {
    clearTimeout(retryTimer); clearTimeout(dropTimer);
    if (S.screen !== 'live') return;
    closePc();
    S.attempt++;
    S.phase = S.everLive ? 'reconnecting' : 'connecting';
    render();
    var track = sendTrack();
    tuneTrack(track);
    var q = QUALITY[S.quality];
    var p = pc = new RTCPeerConnection({ bundlePolicy: 'max-bundle' });
    var vt = p.addTransceiver(track, {
      direction: 'sendonly',
      sendEncodings: [{ maxBitrate: q.kbps * 1000, maxFramerate: 30, scaleResolutionDownBy: q.scale }]
    });
    videoSender = vt.sender;
    tuneSender(videoSender);
    lastBytes = lastBytesAt = lastLost = lastPkts = badReads = goodReads = 0;
    S.stats.cap = 0; S.stats.weak = false; S.stats.loss = 0;
    var at = audioTrack();
    if (at) p.addTransceiver(at, { direction: 'sendonly' });
    // Phones encode H.264 in hardware; ask for it first.
    try {
      var caps = RTCRtpSender.getCapabilities && RTCRtpSender.getCapabilities('video');
      if (caps && vt.setCodecPreferences) {
        var h264 = caps.codecs.filter(function (c) { return /h264/i.test(c.mimeType); });
        var rest = caps.codecs.filter(function (c) { return !/h264/i.test(c.mimeType); });
        if (h264.length) vt.setCodecPreferences(h264.concat(rest));
      }
    } catch (e) {}
    p.onconnectionstatechange = function () {
      if (p !== pc) return;
      var st = p.connectionState;
      if (st === 'connected') {
        clearTimeout(dropTimer);
        if (S.phase !== 'live') {
          if (S.everLive) S.reconnects++;
          S.phase = 'live'; S.attempt = 0; S.lastError = '';
          S.everLive = true;
          if (!S.liveSince) S.liveSince = Date.now();
          S.lastLiveAt = Date.now();
          render(); report();
        }
      } else if (st === 'disconnected') {
        // Often comes back by itself within a few seconds.
        clearTimeout(dropTimer);
        dropTimer = setTimeout(function () {
          if (p === pc && p.connectionState !== 'connected') retry('The connection dropped');
        }, 5000);
        if (S.phase === 'live') { S.phase = 'reconnecting'; markOffAir(); render(); }
      } else if (st === 'failed' || st === 'closed') {
        if (p === pc) retry('The connection failed');
      }
    };
    var post = window.CAM_WHIP || function (url, sdp) {
      return fetch(url, { method: 'POST', headers: { 'Content-Type': 'application/sdp' }, body: sdp })
        .then(function (r) {
          if (r.status === 401 || r.status === 403) throw new Error('The relay refused this link');
          if (!r.ok) throw new Error('Relay answered ' + r.status);
          var loc = r.headers.get('Location');
          return r.text().then(function (answer) { return { answer: answer, location: loc }; });
        });
    };
    p.createOffer().then(function (o) { return p.setLocalDescription(o); })
      .then(function () { return gathered(p, 2500); })
      .then(function () { return post(whipEndpoint(), p.localDescription.sdp); })
      .then(function (res) {
        if (p !== pc) return;
        if (res.location) whipUrl = new URL(res.location, whipEndpoint()).toString();
        return p.setRemoteDescription({ type: 'answer', sdp: res.answer });
      })
      .then(function () {
        // No media flowing 15 s after the answer: try again.
        dropTimer = setTimeout(function () {
          if (p === pc && p.connectionState !== 'connected') retry('Couldn\'t reach the relay\'s video port');
        }, 15000);
      })
      .catch(function (e) {
        if (p === pc) retry(navigator.onLine === false ? 'No internet on this device' : (e && e.message) || 'Couldn\'t connect');
      });
  }

  function markOffAir() {
    if (S.lastLiveAt) { S.onAir += Date.now() - S.lastLiveAt; S.lastLiveAt = 0; }
  }

  function retry(reason) {
    if (S.screen !== 'live') return;
    clearTimeout(dropTimer); clearTimeout(retryTimer);
    if (S.phase === 'live') markOffAir();
    closePc();
    S.lastError = reason;
    S.phase = S.everLive ? 'reconnecting' : 'connecting';
    var wait = Math.min(2000 * Math.max(1, S.attempt), 20000);
    S.retryAt = Date.now() + wait;
    retryTimer = setTimeout(connect, wait);
    render(); report();
  }

  // Bitrate, height and frame rate, every 2 s. Also how the network is
  // doing (packets lost, round trip): on a weak signal the page lowers its
  // own top bitrate a step at a time and climbs back slowly once it's clean,
  // so a bad patch softens the picture instead of piling up late video
  // (which makes the stream fall behind the score).
  var lastBytes = 0, lastBytesAt = 0, lastLost = 0, lastPkts = 0, badReads = 0, goodReads = 0;
  function topKbps() { return QUALITY[S.quality].kbps; }
  function capTo(kbps) {
    S.stats.cap = kbps >= topKbps() ? 0 : kbps;
    if (!videoSender) return;
    try {
      var prm = videoSender.getParameters();
      if (!prm.encodings || !prm.encodings[0]) return;
      prm.encodings[0].maxBitrate = (S.stats.cap || topKbps()) * 1000;
      videoSender.setParameters(prm).catch(function () {});
    } catch (e) {}
  }
  function judgeNetwork() {
    var st = S.stats;
    var weak = st.loss >= 5 || st.rtt >= 800 || st.limit === 'bandwidth';
    if (weak) { badReads++; goodReads = 0; } else { goodReads++; badReads = 0; }
    var now = st.cap || topKbps();
    // Two weak reads in a row (4 s): a quarter less, never under 600 kbps.
    if (badReads >= 2 && now > 600) { capTo(Math.max(600, Math.round(now * 0.75))); badReads = 0; }
    // Twenty clean seconds: a fifth more, back up to the quality picked.
    else if (goodReads >= 10 && st.cap) { capTo(Math.round(now * 1.2)); goodReads = 0; }
    st.weak = weak || !!st.cap;
  }
  setInterval(function () {
    if (!pc || S.phase !== 'live') return;
    pc.getStats().then(function (r) {
      r.forEach(function (s) {
        if (s.kind !== 'video') return;
        if (s.type === 'remote-inbound-rtp') {
          if (typeof s.roundTripTime === 'number') S.stats.rtt = Math.round(s.roundTripTime * 1000);
          return;
        }
        if (s.type !== 'outbound-rtp') return;
        var now = s.timestamp || Date.now();
        if (lastBytesAt && now > lastBytesAt) S.stats.kbps = Math.round((s.bytesSent - lastBytes) * 8 / (now - lastBytesAt));
        lastBytes = s.bytesSent; lastBytesAt = now;
        S.stats.height = s.frameHeight || S.stats.height;
        S.stats.fps = Math.round(s.framesPerSecond || 0);
        S.stats.limit = s.qualityLimitationReason || '';
        // Retransmitted packets stand for the ones the network lost.
        var lost = s.retransmittedPacketsSent || 0, pkts = s.packetsSent || 0;
        if (pkts > lastPkts) S.stats.loss = Math.round(Math.max(0, lost - lastLost) * 100 / (pkts - lastPkts));
        lastLost = lost; lastPkts = pkts;
        if (S.stats.height > S.maxHeight) S.maxHeight = S.stats.height;
      });
      judgeNetwork();
      render();
    }).catch(function () {});
  }, 2000);

  // ------------------------------------------------------------- reporting
  function reportState() {
    if (S.screen === 'done') return 'ended';
    if (S.screen !== 'live') return 'waiting';
    if (S.phase === 'live') return 'live';
    return S.everLive ? 'reconnecting' : 'waiting';
  }
  function cameraInfo() {
    var cam = S.cams.filter(function (c) { return c.id === S.camId; })[0];
    var ua = navigator.userAgent;
    var device = /iPhone/.test(ua) ? 'iPhone' : /iPad/.test(ua) ? 'iPad' : /Android/.test(ua) ? 'Android phone'
      : /Mac OS X/.test(ua) ? 'Mac' : /Windows/.test(ua) ? 'Windows laptop' : 'Browser';
    return {
      device: device, camera: cam ? cam.label.slice(0, 60) : '',
      height: S.stats.height, kbps: S.stats.kbps, fps: S.stats.fps, limit: S.stats.limit,
      loss: S.stats.loss, rtt: S.stats.rtt, weak: S.stats.weak, cap: S.stats.cap,
      attempt: S.attempt, reconnects: S.reconnects, error: S.lastError.slice(0, 120),
      mic: !!(S.mic && micStream), battery: S.battery
    };
  }
  var reporting = false;
  function report() {
    if (reporting || !S.info || /^(missing|ended|approve|removed|expired|taken|busy)$/.test(S.screen)) return;
    reporting = true;
    var args = { p_token: S.token, p_state: reportState(), p_camera: cameraInfo(), p_seq: S.seq };
    rpcKeyed('camera_report', Object.assign({ p_key: KEY }, args), args)
      .then(function (d) {
        S.reportOk = Date.now();
        if (d && d.device && d.device.status !== 'allowed') {
          // The scorer removed this camera (or never allowed it).
          S.device = d.device;
          if (S.screen === 'live') end('removed');
          else show(d.device.status === 'waiting' ? 'approve' : 'removed');
          return;
        }
        if (!d || d.state === 'missing') {
          if (S.club) { if (S.screen === 'live') end('scorer'); else dropJoin(); } else show('missing');
          return;
        }
        if (d.state === 'ended') { if (S.screen === 'live') end('scorer'); else if (S.club) dropJoin(); return; }
        if (typeof d.studio === 'boolean') S.studio = d.studio;
        S.aired = typeof d.on_air === 'boolean' ? d.on_air : null;
        var redraw = false;
        if (d.overlay && d.overlay_seq !== S.seq) { S.overlay = d.overlay; S.seq = d.overlay_seq; S.overlayAt = Date.now(); redraw = true; }
        if (typeof d.show_strip === 'boolean' && d.show_strip !== S.strip) { S.strip = d.show_strip; redraw = true; }
        if (typeof d.show_popups === 'boolean' && d.show_popups !== S.popups) { S.popups = d.show_popups; redraw = true; }
        if (d.fans && setFans(d.fans)) redraw = true;
        if (redraw) drawOverlay();
        S.relay = d.relay || {};
        if (d.stop && S.screen === 'live') end('scorer');
        else if (d.stop && S.screen === 'setup') show('ended');
        else if (d.stop && S.club) dropJoin();
        else follow();
        render();
      })
      .catch(function () { S.reportErr = Date.now(); render(); })
      .then(function () { reporting = false; });
  }
  setInterval(report, 1500);

  // Every 20 s on air: the server reads the fans from Facebook (at most once
  // a minute, less when the app is near its hourly limit) and sends back
  // viewers, reactions, comments and poll votes.
  var fanning = false;
  setInterval(function () {
    if (fanning || !S.token || reportState() !== 'live') return;
    fanning = true;
    rpc('camera_fans', { p_token: S.token })
      .then(function (f) { if (f && setFans(f)) drawOverlay(); })
      .catch(function () {})
      .then(function () { fanning = false; });
  }, 20000);

  // ------------------------------------------------------------- actions
  var wakeLock = null;
  function keepAwake() {
    if (!('wakeLock' in navigator) || wakeLock || !(S.screen === 'live' || S.screen === 'ready')) return;
    wakeLock = 'asking';
    navigator.wakeLock.request('screen').then(function (w) {
      wakeLock = w;
      w.addEventListener('release', function () { if (wakeLock === w) wakeLock = null; });
    }).catch(function () { wakeLock = null; });
  }
  document.addEventListener('visibilitychange', function () {
    if (!document.hidden) {
      if (S.screen === 'live') S.backAt = Date.now();
      if (S.camStopped || (camStream && camStream.getVideoTracks().every(function (t) { return t.readyState === 'ended'; }))) restartCamera();
      keepAwake(); render();
    }
  });
  window.addEventListener('beforeunload', function (e) {
    if (S.screen === 'live') { e.preventDefault(); e.returnValue = ''; }
  });

  function goLive() {
    if (!camStream || !S.info || !S.info.relay) return;
    show('live');
    S.attempt = 0;
    audioTrack();
    openMic().then(function () {
      keepAwake();
      connect();
    });
  }

  function end(by) {
    if (S.screen !== 'live') return;
    if (S.club) return clubEnd(by);
    S.endedBy = by;
    markOffAir();
    clearTimeout(retryTimer); clearTimeout(dropTimer);
    closePc();
    if (outTrack) { outTrack.stop(); outTrack = null; }
    videoSender = null;
    stopTracks(camStream); camStream = null;
    stopTracks(micStream); micStream = null;
    if (wakeLock && wakeLock.release) { wakeLock.release().catch(function () {}); wakeLock = null; }
    S.phase = 'idle';
    show('done');
    report();
  }

  function setMic(on) {
    S.mic = on;
    if (gain) gain.gain.value = on ? 1 : 0;
    if (on && !micStream) openMic();
    render();
  }

  function flip() {
    if (S.cams.length > 1) {
      var i = S.cams.map(function (c) { return c.id; }).indexOf(S.camId);
      S.camId = S.cams[(i + 1) % S.cams.length].id;
    } else {
      S.camId = '';
      S.facing = S.facing === 'environment' ? 'user' : 'environment';
    }
    openCamera();
  }

  app.addEventListener('click', function (e) {
    var b = e.target.closest('[data-act]');
    if (!b) return;
    var a = b.getAttribute('data-act');
    if (a === 'live') goLive();
    else if (a === 'mic') setMic(!S.mic);
    else if (a === 'flip') flip();
    else if (a === 'strip') { S.strip = !S.strip; drawOverlay(); render(); }
    else if (a === 'retry-now') { if (S.screen === 'live') connect(); }
    else if (a === 'camera') restartCamera();
    else if (a === 'reload') location.reload();
    else if (a === 'wake') wake();
    else if (a === 'fs') setFull(!S.full);
  });
  app.addEventListener('change', function (e) {
    var t = e.target;
    if (t.name === 'cam') { S.camId = t.value; openCamera(); }
    else if (t.name === 'quality') { S.quality = t.value; render(); }
  });


  // ------------------------------------------------------------- club camera
  // The filming phone keeps one link. It reports every few seconds; when the
  // scorer starts a match with Live on Facebook on, the answer names that
  // match's link and the page joins it and goes live by itself.
  var clubBusy = false;
  function clubPoll() {
    if (!S.club || clubBusy) return;
    clubBusy = true;
    rpc('club_camera_report', { p_token: S.club, p_camera: cameraInfo() })
      .then(function (d) {
        if (!d || d.state === 'missing') { if (S.screen !== 'live') show('missing'); return; }
        S.clubInfo = d;
        if (S.screen === 'loading' || S.screen === 'missing') {
          document.title = (d.club || 'Club') + ' camera';
          show('ready');
          openCamera().then(arm);
        }
        var l = d.link;
        if (S.screen === 'ready' && S.token && !S.joining && (!l || l.token !== S.token)) dropJoin();
        if (l && l.token && S.screen === 'ready' && !S.token && !S.done[l.token]) clubJoin(l);
        render();
      })
      .catch(function () {
        S.reportErr = Date.now();
        if (S.screen === 'loading') {
          app.innerHTML = fullPage('Couldn\'t open the camera link', 'Check the internet connection on this device.') +
            '<div class="msg"><button type="button" class="btn primary" data-act="reload">Try again</button></div>';
        } else render();
      })
      .then(function () { clubBusy = false; });
  }

  // Microphone, sound and screen-on, ready before a match starts. Browsers
  // may keep the sound off until someone taps the page once.
  function arm() {
    return openMic().then(function () {
      audioTrack();
      if (audioCtx) {
        audioCtx.onstatechange = function () { S.soundOff = audioCtx.state !== 'running'; render(); };
        S.soundOff = audioCtx.state !== 'running';
      }
      keepAwake();
      render();
    });
  }
  function wake() {
    if (audioCtx && audioCtx.state !== 'running') audioCtx.resume().catch(function () {});
    keepAwake();
  }

  function clubJoin(l) {
    if (S.joining || !camStream) return;
    S.joining = true; render();
    rpc('camera_join', { p_token: l.token }).then(function (d) {
      if (!d || d.state === 'missing' || d.state === 'ended') { S.done[l.token] = true; return; }
      if (S.screen !== 'ready') return;
      S.token = l.token; S.info = d; S.last = null;
      S.overlay = d.overlay || null; S.seq = d.overlay_seq == null ? -1 : d.overlay_seq;
      S.strip = d.show_strip !== false; S.popups = d.show_popups !== false;
      document.title = 'Camera · ' + (d.title || 'Club Manager');
      drawOverlay();
      // Without the studio the picture is the stream: go now. With it, wait
      // for the scorer's Go live (the next report says).
      if (S.studio === false) goLive(); else report();
    }).catch(function () {}).then(function () { S.joining = false; render(); });
  }

  // The match's link went away before the scorer went live: back to Ready
  // without it.
  function dropJoin() {
    if (!S.token || S.screen !== 'ready') return;
    S.done[S.token] = true;
    S.token = ''; S.info = null; S.aired = undefined;
    S.overlay = null; S.seq = -1;
    document.title = ((S.clubInfo && S.clubInfo.club) || 'Club') + ' camera';
    drawOverlay();
    render();
  }

  // A match ended (by the scorer, by its result, or here): back to Ready,
  // with the camera and microphone still on for the next match.
  function clubEnd(by) {
    markOffAir();
    clearTimeout(retryTimer); clearTimeout(dropTimer);
    closePc();
    var tok = S.token;
    S.done[tok] = true;
    rpc('camera_report', { p_token: tok, p_state: 'ended', p_camera: cameraInfo(), p_seq: S.seq }).catch(function () {});
    S.last = { by: by, onAir: S.onAir, score: S.overlay ? scoreLine() : '', title: (S.info && S.info.title) || '' };
    S.token = ''; S.info = null; S.endedBy = by; S.aired = undefined;
    S.phase = 'idle'; S.attempt = 0; S.reconnects = 0; S.everLive = false;
    S.liveSince = 0; S.onAir = 0; S.lastLiveAt = 0; S.retryAt = 0; S.lastError = '';
    S.overlay = null; S.seq = -1; S.maxHeight = 0; S.relay = {};
    document.title = ((S.clubInfo && S.clubInfo.club) || 'Club') + ' camera';
    drawOverlay();
    show('ready');
    clubPoll();
  }

  // ------------------------------------------------------------- full screen
  // The picture fills the screen and the side panel goes. Where the browser
  // allows it (Android, iPad, laptops) the page also goes into real browser
  // full screen and turns sideways; iPhone Safari can't, so there the page
  // only fills the window. The controls fade after 3 s; a tap brings them back.
  var root = document.documentElement;
  var canNative = !!(root.requestFullscreen || root.webkitRequestFullscreen) && !/iPhone|iPod/.test(navigator.userAgent);
  function nativeEl() { return document.fullscreenElement || document.webkitFullscreenElement || null; }
  function setFull(on, fromHistory) {
    if (on === S.full) return;
    S.full = on;
    // Where the page only fills the window (iPhone), a history entry lets
    // the phone's Back gesture close full screen instead of the page.
    if (!canNative) {
      if (on) { try { history.pushState({ camFull: 1 }, ''); } catch (e) { /* fine */ } }
      else if (!fromHistory && history.state && history.state.camFull) history.back();
    }
    if (canNative) {
      try {
        if (on && !nativeEl()) {
          var p = (root.requestFullscreen || root.webkitRequestFullscreen).call(root, { navigationUI: 'hide' });
          if (p && p.then) {
            p.then(function () {
              if (screen.orientation && screen.orientation.lock) screen.orientation.lock('landscape').catch(function () {});
            }).catch(function () {});
          }
        } else if (!on && nativeEl()) {
          if (screen.orientation && screen.orientation.unlock) { try { screen.orientation.unlock(); } catch (e) {} }
          (document.exitFullscreen || document.webkitExitFullscreen).call(document);
        }
      } catch (e) { /* the page still fills the window */ }
    }
    poke();
    render();
  }
  function onNativeChange() { if (!nativeEl() && S.full) { S.full = false; render(); } }
  window.addEventListener('popstate', function () { if (S.full && !canNative) setFull(false, true); });
  // A double tap (or double click) on the picture goes full screen and back.
  var lastTap = 0;
  app.addEventListener('pointerup', function (e) {
    if (!e.target.closest || !e.target.closest('.stage') || e.target.closest('button,select,a')) return;
    if (S.screen !== 'setup' && S.screen !== 'ready' && S.screen !== 'live') return;
    var now = Date.now();
    if (now - lastTap < 350) { lastTap = 0; setFull(!S.full); } else lastTap = now;
  });
  document.addEventListener('fullscreenchange', onNativeChange);
  document.addEventListener('webkitfullscreenchange', onNativeChange);
  document.addEventListener('keydown', function (e) {
    if (e.target && /^(INPUT|SELECT|TEXTAREA)$/.test(e.target.tagName)) return;
    if (S.screen !== 'setup' && S.screen !== 'ready' && S.screen !== 'live') return;
    if ((e.key === 'f' || e.key === 'F') && !e.ctrlKey && !e.metaKey && !e.altKey) { e.preventDefault(); setFull(!S.full); }
    else if (e.key === 'Escape' && S.full && !nativeEl()) setFull(false);
  });
  var idleTimer = null;
  function poke() {
    if (shell) shell.classList.remove('idle');
    clearTimeout(idleTimer);
    if (S.full) idleTimer = setTimeout(function () { if (shell && S.full) shell.classList.add('idle'); }, 3000);
  }
  window.addEventListener('resize', function () { if (S.full) render(); });
  ['pointerdown', 'pointermove', 'keydown'].forEach(function (t) {
    document.addEventListener(t, function () { if (S.full) poke(); }, { passive: true });
  });

  function hud() {
    if (!S.full) return '';
    var h = '<div class="hud-top">';
    if (S.screen === 'live') {
      if (S.phase === 'live') {
        var k = S.stats.kbps;
        h += '<span class="badge onair">● LIVE <span class="num">' + clock(onAirMs()) + '</span></span>';
        if (k) h += '<span class="pill"><span class="dot ' + (k >= 1500 ? 'ok' : k >= 700 ? 'mid' : 'wait') + '"></span>' +
          (k >= 1500 ? 'Good' : k >= 700 ? 'Fair' : 'Weak') + ' · ' + (k / 1000).toFixed(1) + ' Mbps</span>';
        if (S.stats.weak) h += '<span class="pill warnt">Weak signal</span>';
        var r = S.relay || {};
        if (r.state === 'sending') h += '<span class="pill">' + icon('fb', 's fb') + 'On Facebook</span>';
      } else if (S.phase === 'reconnecting') {
        h += '<span class="badge warn keep">Reconnecting · ' + esc(retryText()) + '</span>' + tryNow('keep');
      } else {
        h += '<span class="badge wait">Connecting…</span>';
      }
    } else if (S.screen === 'ready') {
      h += '<span class="pill">' + (!camStream ? 'Allow the camera' : S.studio === false ? 'Ready · goes live when the match starts'
        : 'Ready · films when the scorer goes live') + '</span>';
    } else {
      h += '<span class="pill">' + (follows() && camStream ? 'Ready · films when the scorer goes live' : 'Not live yet') + '</span>';
    }
    h += '</div><div class="hud-btns">';
    if (S.screen === 'live') {
      h += '<button type="button" class="rb" data-act="mic" aria-label="' + (S.mic ? 'Mute microphone' : 'Turn microphone on') + '">' + icon(S.mic ? 'mic' : 'micOff') + '</button>' +
        '<button type="button" class="rb" data-act="flip" aria-label="Switch camera">' + icon('flip') + '</button>';
    } else if (S.screen === 'setup' && !follows() && S.aired !== undefined) {
      var ready = !!camStream && !!(S.info && S.info.relay);
      h += '<button type="button" class="btn danger end" data-act="live"' + (ready ? '' : ' disabled') + '>● Go live</button>';
    }
    return h + '</div>';
  }

  // ------------------------------------------------------------- views
  var shell = null, side = null, stageMsg = null, stageCover = null, fsBtn = null, hudEl = null;
  function show(screen) {
    S.screen = screen;
    if (S.full && screen !== 'setup' && screen !== 'ready' && screen !== 'live') setFull(false);
    shell = null;
    render(true);
  }

  function dest() {
    var d = S.info && S.info.destination;
    return d ? d.name : 'Facebook';
  }
  function scoreLine() {
    var o = S.overlay;
    if (!o) return 'Waiting for the score from the scorer';
    if (o.pre) return (o.pre.head || '') + ' · starting soon';
    return (o.teamShort || o.team || '') + ' ' + o.score + '/' + o.wickets + ' (' + o.overs + ')';
  }
  function linkOk() { return S.reportOk && Date.now() - S.reportOk < 8000; }

  function setupSide() {
    var i = S.info || {};
    var ready = !!camStream && !!i.relay;
    var h = '<div class="head"><div class="ttl sg">Camera for ' + esc(i.title || 'this match') + '</div>' +
      '<div class="sub">' + icon('fb', 'fb') + 'Posts on <b>' + esc(dest()) + '</b></div>' +
      (i.subtitle ? '<div class="sub">' + esc(i.subtitle) + '</div>' : '') + '</div>';
    if (S.camErr) h += '<div class="note bad">' + icon('info') + '<span>' + esc(S.camErr) + '</span></div>';
    h += '<div class="note hint">' + icon('rotate') + '<span>Turn the phone sideways, then tap Full screen for the biggest picture. Upright works too, cropped.</span></div>';
    if (!i.relay) h += '<div class="note bad">' + icon('info') + '<span>Streaming from a web page isn\'t set up for this club yet.</span></div>';
    h += pickers();
    h += '<button type="button" class="tgl" data-act="mic" aria-pressed="' + S.mic + '"><span>Microphone</span><i class="sw' + (S.mic ? ' on' : '') + '"></i></button>';
    h += '<button type="button" class="tgl" data-act="strip" aria-pressed="' + S.strip + '"><span>Score strip and pop-ups</span><i class="sw' + (S.strip ? ' on' : '') + '"></i></button>';
    h += '<div class="checks">' +
      '<div class="ck"><span class="dot ' + (S.overlay ? 'ok' : 'wait') + '"></span><span>' + (S.overlay ? 'Score connected · ' + esc(scoreLine()) : 'Score appears when the scorer taps a ball') + '</span></div>' +
      batteryLine() + '</div>';
    h += '<div class="grow"></div>';
    if (S.aired === undefined) {
      h += '<div class="ready off"><span class="pulse"></span><div><b>Connecting to the scorer…</b><div>Keep this page open.</div></div></div>';
    } else if (follows()) {
      h += '<div class="ready' + (ready ? '' : ' off') + '"><span class="pulse"></span><div><b>' + (ready ? 'Ready' : 'Not ready yet') + '</b><div>' +
        (ready ? 'Your picture goes out by itself when the scorer goes live in the app.' : 'Allow the camera, then keep this page open.') +
        '</div></div></div>';
      h += '<div class="fine">Only the scorer starts and ends the stream. Keep this page open.</div>';
    } else {
      h += '<button type="button" class="btn danger block golive" data-act="live"' + (ready ? '' : ' disabled') + '>● Go live on Facebook</button>';
      h += '<div class="fine">Keep this page open. The screen stays on while live.</div>';
    }
    return h;
  }

  function batteryLine() {
    var b = S.battery;
    return b ? '<div class="ck">' + icon('battery', 's') + '<span>Battery ' + b.level + '%' + (b.charging ? ', charging' : b.level < 40 ? '. Plug in a power bank' : '') + '</span></div>' : '';
  }

  function pickers() {
    var cams = S.cams.length ? S.cams : [{ id: '', label: 'Back camera' }];
    return '<div class="pair">' +
      '<label class="fld"><span>Camera</span><select name="cam">' + cams.map(function (c) {
        return '<option value="' + esc(c.id) + '"' + (c.id === S.camId ? ' selected' : '') + '>' + esc(c.label) + '</option>';
      }).join('') + '</select></label>' +
      '<label class="fld"><span>Quality</span><select name="quality">' + Object.keys(QUALITY).map(function (k) {
        return '<option value="' + k + '"' + (k === S.quality ? ' selected' : '') + '>' + QUALITY[k].label + '</option>';
      }).join('') + '</select></label></div>';
  }

  function readySide() {
    var c = S.clubInfo || {}, d = c.destination;
    var ok = !!camStream && !!c.relay && !!d;
    var h = '<div class="head"><div class="ttl sg">' + esc((c.club || 'Club') + ' camera') + '</div>' +
      '<div class="sub">' + icon('fb', 'fb') + (d ? 'Posts on <b>' + esc(d.name) + '</b>' : 'No Facebook page saved yet') + '</div></div>';
    if (S.camErr) h += '<div class="note bad">' + icon('info') + '<span>' + esc(S.camErr) + '</span></div>';
    if (!c.relay) h += '<div class="note bad">' + icon('info') + '<span>Streaming from a web page isn\'t set up for this club yet.</span></div>';
    else if (!d) h += '<div class="note bad">' + icon('info') + '<span>Add your Facebook page in the app first: More › Facebook live.</span></div>';
    h += '<div class="ready' + (ok ? '' : ' off') + '"><span class="pulse"></span><div><b>' +
      (S.joining ? 'Starting the match…' : ok && S.token ? 'Ready for ' + esc((S.info && S.info.title) || 'the match') : ok ? 'Ready' : 'Not ready yet') + '</b><div>' +
      (!ok ? 'Allow the camera, then keep this page open.'
        : S.studio === false ? 'Goes live by itself when the scorer starts a match.'
        : 'Films by itself when the scorer goes live in the app.') + '</div></div></div>';
    h += '<div class="note hint">' + icon('rotate') + '<span>Turn the phone sideways, then tap Full screen for the biggest picture.</span></div>';
    if (S.soundOff) h += '<button type="button" class="btn primary block" data-act="wake">' + icon('mic', 's') + 'Tap once to turn the sound on</button>';
    if (S.last) {
      h += '<div class="note last">' + icon('check', 's') + '<span>Last match ended' + (S.last.score ? ': ' + esc(S.last.score) : '') +
        '. On air ' + clock(S.last.onAir) + '.</span></div>';
    }
    h += '<div class="checks">' +
      '<div class="ck"><span class="dot ' + (camStream && !S.camStopped ? 'ok' : 'wait') + '"></span><span>' + (S.camStopped ? 'Camera stopped' : camStream ? 'Camera on' : 'Camera off') + '</span></div>' +
      '<div class="ck"><span class="dot ' + (micStream && S.mic ? 'ok' : 'wait') + '"></span><span>' + (S.micErr ? esc(S.micErr) : micStream && S.mic ? 'Microphone on' : 'Microphone off') + '</span></div>' +
      batteryLine() + '</div>';
    h += pickers();
    h += '<button type="button" class="tgl" data-act="mic" aria-pressed="' + S.mic + '"><span>Microphone</span><i class="sw' + (S.mic ? ' on' : '') + '"></i></button>';
    h += '<div class="grow"></div>';
    h += '<div class="fine">Keep this page open and the phone plugged in. Add it to the home screen to open it fast next time.</div>';
    return h;
  }

  function liveSide() {
    var h = '';
    if (S.phase === 'live') {
      h += '<div class="badge onair">● ON AIR <span class="num" data-onair>' + clock(onAirMs()) + '</span></div>';
      var k = S.stats.kbps, good = k >= 1500 ? 'Good' : k >= 700 ? 'Fair' : k ? 'Weak' : 'Starting';
      h += '<div class="ln"><span class="dot ' + (k >= 1500 ? 'ok' : k >= 700 ? 'mid' : 'wait') + '"></span>' + good +
        (S.stats.height ? ' · ' + S.stats.height + 'p' : '') + '</div>';
      if (k) h += '<div class="ln dim">' + (k / 1000).toFixed(1) + ' Mbps up' + (S.stats.fps ? ' · ' + S.stats.fps + ' fps' : '') + '</div>';
      if (S.stats.weak) h += '<div class="ln warnt">Weak signal' + (S.stats.loss ? ' · ' + S.stats.loss + '% lost' : '') +
        '. The picture is softened to stay on time. Move closer to Wi-Fi or to a spot with better signal.</div>';
    } else if (S.phase === 'reconnecting') {
      h += '<div class="badge warn">Reconnecting · try ' + Math.max(1, S.attempt) + '</div>';
      h += '<div class="ln warnt">' + esc(S.lastError || 'Weak signal') + '. ' + retryText() + '</div>';
      h += tryNow();
    } else {
      h += '<div class="badge wait">Connecting…</div>';
      if (S.lastError) h += '<div class="ln warnt">' + esc(S.lastError) + '. ' + retryText() + '</div>' + tryNow();
    }
    if (S.camStopped) h += '<div class="ln warnt">Camera stopped: viewers see a still picture until it\'s back.</div>';
    var r = S.relay || {};
    if (S.phase === 'live') {
      if (r.state === 'sending') h += '<div class="ln">' + icon('fb', 's fb') + 'Facebook is getting the video</div>';
      else if (r.state === 'retrying') h += '<div class="ln warnt">' + icon('fb', 's') + 'Facebook isn\'t taking it yet: ' + esc(r.note || 'trying again') + '</div>';
      else h += '<div class="ln dim">' + icon('fb', 's') + 'Starting on Facebook…</div>';
    }
    if (S.backAt && Date.now() - S.backAt < 20000) h += '<div class="ln warnt">Keep this page in front: the video pauses when you switch apps.</div>';
    h += '<div class="grow"></div>';
    h += '<div class="score"><div>Score from the scorer</div><div class="dim">' +
      (linkOk() ? esc(scoreLine()) : 'Can\'t reach the score right now') + '</div></div>';
    h += '<div class="btns"><button type="button" class="rb" data-act="mic" aria-label="' + (S.mic ? 'Mute microphone' : 'Turn microphone on') + '">' + icon(S.mic ? 'mic' : 'micOff') + '</button>' +
      '<button type="button" class="rb" data-act="flip" aria-label="Switch camera">' + icon('flip') + '</button></div>';
    h += '<div class="fine">' + (S.studio === false
      ? 'Only the scorer ends the stream, in the app. Keep this page open.'
      : 'Only the scorer ends the stream, in the app. If this page closes, viewers see the score until a camera is back.') + '</div>';
    return h;
  }
  function tryNow(cls) {
    return '<button type="button" class="btn try' + (cls ? ' ' + cls : '') + '" data-act="retry-now">' + icon('reload', 's') + 'Try now</button>';
  }
  function retryText() {
    var s = Math.max(0, Math.ceil((S.retryAt - Date.now()) / 1000));
    return s ? 'Trying again in ' + s + ' s.' : 'Trying again…';
  }
  function onAirMs() { return S.onAir + (S.lastLiveAt ? Date.now() - S.lastLiveAt : 0); }

  function fullPage(title, body, extra) {
    return '<div class="msg"><div class="ill">' + (extra || icon('info', 'l')) + '</div><h1 class="sg">' + esc(title) + '</h1><p>' + body + '</p></div>';
  }

  function render(force) {
    document.body.className = 'cam-body s-' + S.screen;
    if (S.screen === 'loading') { app.innerHTML = fullPage('Opening the camera link…', ''); return; }
    if (S.screen === 'missing') {
      app.innerHTML = S.club
        ? fullPage('This club camera link doesn\'t work', 'Check that you opened the whole link. The club owner finds it in the app under More › Facebook live.')
        : fullPage('This camera link doesn\'t work', 'Check that you opened the whole link, or ask the scorer to send a new one.');
      return;
    }
    if (S.screen === 'approve') {
      var code = (S.device && S.device.code) || '';
      app.innerHTML = '<div class="msg"><div class="ill">' + icon('info', 'l') + '</div>' +
        '<h1 class="sg">Waiting for the scorer to allow this camera</h1>' +
        '<p>The scorer sees <b>' + esc(deviceName()) + '</b> in the app with this code. Check that it matches.</p>' +
        '<div class="sg" style="display:inline-block;margin-top:16px;padding:10px 22px;border-radius:14px;background:#fff;' +
        'box-shadow:0 1px 3px rgba(0,0,0,.08);font-size:44px;font-weight:700;letter-spacing:10px;color:#0F5C46">' + esc(code) + '</div></div>';
      return;
    }
    if (S.screen === 'removed') {
      app.innerHTML = fullPage('This camera isn\'t allowed', 'The scorer didn\'t allow this device, or removed it. Ask them to show you the pairing QR.');
      return;
    }
    if (S.screen === 'expired') {
      app.innerHTML = S.pair
        ? fullPage('This QR code has expired', 'A pairing QR works once, for 2 minutes. Ask the scorer to show a new one.')
        : fullPage('This camera link has expired', 'Ask the scorer to send the link again, or to show you the pairing QR.');
      return;
    }
    if (S.screen === 'taken' || S.screen === 'busy') {
      app.innerHTML = fullPage('Another camera is filming this match', 'Only one camera can film a match. If this phone should take over, the scorer removes the other one in the app first.');
      return;
    }
    if (S.screen === 'unsupported') { app.innerHTML = fullPage('This browser can\'t stream', 'Open the link in Chrome, Edge or Safari, on a phone or laptop.'); return; }
    if (S.screen === 'ended') {
      app.innerHTML = fullPage('This stream has ended', 'The scorer stopped this camera link. Ask them for a new one to film again.');
      return;
    }
    if (S.screen === 'done') {
      var by = S.endedBy === 'scorer' ? 'The scorer stopped the stream.'
        : S.endedBy === 'removed' ? 'The scorer removed this camera.' : 'You ended the stream.';
      app.innerHTML = '<div class="msg done"><div class="ill ok">' + icon('check', 'l') + '</div><h1 class="sg">Stream ended</h1>' +
        '<p>' + by + ' Facebook keeps the video on ' + esc(dest()) + '.</p>' +
        '<div class="tiles"><div><b class="num">' + clock(S.onAir) + '</b><span>On air</span></div>' +
        '<div><b class="num">' + (S.maxHeight ? S.maxHeight + 'p' : '—') + '</b><span>Best quality</span></div>' +
        '<div><b class="num">' + S.reconnects + '</b><span>Reconnects</span></div></div>' +
        (S.overlay ? '<div class="final"><div class="lbl">Last score</div><div>' + esc(scoreLine()) + '</div></div>' : '') +
        '<p class="fine">You can close this page.</p></div>';
      return;
    }
    // setup and live share the picture and a side panel.
    if (!shell || force) {
      app.innerHTML = '<div class="cam"><div class="stage"><div class="frame"></div><div class="stage-msg"></div>' +
        '<div class="stage-cover" hidden><b class="sg">Camera stopped</b><span>Another app may be using the camera, or the phone locked.</span>' +
        '<button type="button" class="btn try" data-act="camera">' + icon('reload', 's') + 'Restart camera</button></div>' +
        '<div class="hud"></div><button type="button" class="fsb" data-act="fs"></button></div><aside class="side"></aside></div>';
      shell = app.querySelector('.cam');
      fsBtn = shell.querySelector('.fsb');
      hudEl = shell.querySelector('.hud');
      shell.querySelector('.frame').appendChild(out);
      side = shell.querySelector('.side');
      stageMsg = shell.querySelector('.stage-msg');
      stageCover = shell.querySelector('.stage-cover');
    }
    stageCover.hidden = !(S.camStopped && /^(setup|ready|live)$/.test(S.screen));
    shell.classList.toggle('is-live', S.screen === 'live');
    shell.classList.toggle('full', S.full);
    if (!S.full) shell.classList.remove('idle');
    document.body.classList.toggle('is-full', S.full);
    var fl = S.full ? 'Exit full screen' : 'Full screen';
    if (fsBtn.__l !== fl) {
      fsBtn.innerHTML = icon(S.full ? 'unfull' : 'full') + '<span>' + fl + '</span>';
      fsBtn.setAttribute('aria-label', fl); fsBtn.title = fl + ' (F)'; fsBtn.__l = fl;
    }
    var hh = hud();
    if (hudEl.__html !== hh) { hudEl.innerHTML = hh; hudEl.__html = hh; }
    var html = S.screen === 'live' ? liveSide() : S.screen === 'ready' ? readySide() : setupSide();
    if (side.__html !== html) {
      // Don't rebuild the setup panel while a menu is open in it.
      var a = document.activeElement;
      if (!(S.screen !== 'live' && a && a.tagName === 'SELECT' && side.contains(a))) { side.innerHTML = html; side.__html = html; }
    }
    var m = '';
    if ((S.screen === 'setup' || S.screen === 'ready') && !camStream && !S.camErr) m = 'Allow the camera to see the picture';
    else if (S.full && window.matchMedia && matchMedia('(orientation: portrait)').matches) m = 'Turn the phone sideways for a bigger picture';
    stageMsg.textContent = m;
    stageMsg.hidden = !m;
  }
  setInterval(function () {
    if (S.screen === 'live') render();
  }, 1000);

  // ------------------------------------------------------------- start
  function start() {
    if (!window.RTCPeerConnection || !out.captureStream) { show('unsupported'); return; }
    if (S.club) { render(); clubStart(); return; }
    if (!S.pair && (!S.token || S.token.length !== 10)) { show('missing'); return; }
    render();
    joinLink().then(function (d) {
      if (!d || d.state === 'missing') return show('missing');
      if (d.state === 'ended') return show('ended');
      if (d.state === 'expired' || d.state === 'taken' || d.state === 'busy') return show(d.state);
      if (d.token) {
        // Paired by QR: from now on this device opens the link itself, and
        // a reload doesn't need the (used) code.
        S.token = d.token; S.pair = '';
        try { history.replaceState(null, '', location.pathname + location.search + '#' + d.token); } catch (e) { /* fine */ }
      }
      S.device = d.device || null;
      if (S.device && S.device.status === 'waiting') { S.info = d; show('approve'); waitApproval(); return; }
      if (S.device && S.device.status !== 'allowed') return show('removed');
      S.info = d;
      S.overlay = d.overlay || null; S.seq = d.overlay_seq == null ? -1 : d.overlay_seq;
      S.strip = d.show_strip !== false; S.popups = d.show_popups !== false;
      document.title = 'Camera · ' + (d.title || 'Club Manager');
      show('setup');
      drawOverlay();
      if (document.fonts && document.fonts.load) {
        Promise.all([document.fonts.load('700 36px "Space Grotesk"'), document.fonts.load('600 16px Inter'), document.fonts.load('700 16px Inter')])
          .then(drawOverlay, drawOverlay);
      }
      openCamera();
      report();
      watchBattery();
    }).catch(function () {
      app.innerHTML = fullPage('Couldn\'t open the camera link', 'Check the internet connection on this device.') +
        '<div class="msg"><button type="button" class="btn primary" data-act="reload">Try again</button></div>';
    });
  }
  function joinLink() {
    var name = deviceName();
    if (S.pair) return rpc('camera_pair', { p_code: S.pair, p_key: KEY, p_device: name });
    return rpcKeyed('camera_join', { p_token: S.token, p_key: KEY, p_device: name }, { p_token: S.token });
  }
  // Waiting for the scorer to allow this device: ask again every 2 s, then
  // carry on to the camera set-up as if just opened.
  function waitApproval() {
    setTimeout(function () {
      if (S.screen !== 'approve') return;
      joinLink().then(function (d) {
        var st = d && d.device && d.device.status;
        if (!d || d.state !== 'ok') { start(); return; }
        if (st === 'waiting') { waitApproval(); return; }
        start();
      }).catch(waitApproval);
    }, 2000);
  }
  function watchBattery() {
    if (navigator.getBattery) navigator.getBattery().then(function (b) {
      function upd() { S.battery = { level: Math.round(b.level * 100), charging: b.charging }; render(); }
      upd(); b.addEventListener('levelchange', upd); b.addEventListener('chargingchange', upd);
    }).catch(function () {});
  }
  function clubStart() {
    drawOverlay();
    watchBattery();
    clubPoll();
    setInterval(clubPoll, 2500);
    // A tap anywhere turns the sound on if the browser held it back.
    document.addEventListener('pointerdown', function () { if (S.screen === 'ready' || S.screen === 'live') wake(); });
  }
  start();
})();
