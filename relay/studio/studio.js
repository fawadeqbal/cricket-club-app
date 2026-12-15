'use strict';
/*
 * Cricket live studio.
 *
 * One Studio per camera link that is on air. It owns the stream to Facebook
 * from the first time the camera goes live until the link ends, whatever
 * the camera does in between:
 *
 *   camera page ──WebRTC──▶ MediaMTX ──RTSP──▶ camera decoder (ffmpeg, restartable)
 *                                                    │ raw frames + sound
 *                                                    ▼
 *   backend studio feed ─── score, cards ─▶ compositor (30 fps, this file)
 *                                                    │ raw frames + sound, never stops
 *                                                    ▼
 *                                             encoder (ffmpeg) ──RTMPS──▶ Facebook
 *                                                    (up to 3 places: one picture, sent to each)
 *
 * The compositor draws four layers each frame:
 *   1. background: camera picture, the last picture held (camera dropped,
 *      up to HOLD_MS), or the club background with a big scoreboard
 *   2. score: the strip (strip.js, same drawing as the camera page)
 *   3. cards, 4. moments: also strip.js
 * plus a small status note at the top centre.
 *
 * A drone (DJI Fly's RTMP, or any app that streams RTMP) publishes to
 * live/<drone key>. When the scorer cuts to it (drone_show: full or
 * corner), layer 1 is the drone's picture, or the ground camera with the
 * drone small in the corner, until drone_left runs out, the scorer switches
 * back, or the drone stops sending. The ground camera's sound stays on.
 *
 * The drone's connection, as the scorer's app shows it (studio.drone_state):
 *   none        nothing has come (Waiting in the app)
 *   connecting  RTMP accepted, no picture yet (up to 10 s)
 *   nopicture   connected 10 s and still no picture (codec, app setting)
 *   ready       picture arriving at 20 fps or more
 *   weak        picture arriving, but under 20 fps (back to ready after 5 s steady)
 *   lost        had a picture, none for STALL_MS; waits for DJI Fly to reconnect
 *   gone        lost for 2 minutes
 * A drone lost while on screen ends that cut (studio.drone_cut_lost = the
 * cut's drone_cut_at): it doesn't come back on by itself when it reconnects.
 *
 * Camera loss only changes layer 1. The encoder keeps getting frames and
 * silence, so Facebook keeps the same live video.
 *
 * Settings come from the environment (see relay/README.md). RELAY_BACKEND
 * picks the backend: supabase (the default: its RPCs) or api (the NestJS API
 * at API_URL, /v1/relay/*, with RELAY_SECRET in x-relay-secret).
 */

const { spawn } = require('child_process');
const path = require('path');
const fs = require('fs');
const crypto = require('crypto');
const { createCanvas, ImageData, GlobalFonts } = require('@napi-rs/canvas');

const Strip = require(process.env.STRIP_JS || path.join(__dirname, 'strip.js'));

const SUPABASE_URL = (process.env.SUPABASE_URL || '').replace(/\/$/, '');
const SUPABASE_KEY = process.env.SUPABASE_KEY || '';
const RELAY_SECRET = process.env.RELAY_SECRET || '';
const RELAY_BACKEND = (process.env.RELAY_BACKEND || 'supabase').trim().toLowerCase();
const API_URL = (process.env.API_URL || '').replace(/\/$/, '');
const API = (process.env.MEDIAMTX_API || 'http://cricket-relay-mediamtx:9997').replace(/\/$/, '');
const RTSP = (process.env.MEDIAMTX_RTSP || 'rtsp://cricket-relay-mediamtx:8554').replace(/\/$/, '');
const FPS = +(process.env.FPS || 30);
const VIDEO_KBPS = +(process.env.VIDEO_KBPS || 2500);
const X264_PRESET = process.env.X264_PRESET || 'veryfast';
const KEYINT_S = +(process.env.KEYINT_S || 2);
const HOLD_MS = +(process.env.HOLD_MS || 15000); // last picture held this long, then the score screen
const STALL_MS = +(process.env.STALL_MS || 1500); // no new camera frame this long = camera dropped
// Keeping the strip in step with the picture. The camera's picture can fall
// behind real time (a phone on a slow uplink queues it up); the score from
// the scorer's app doesn't. The studio measures how far the picture has
// fallen behind since its decoder started (wall clock against the stream's
// own timestamps) and shows each score update that much later, so a four
// lands on the strip as the ball reaches the rope, not seconds before.
// STRIP_DELAY_MS adds a fixed delay on top; SYNC_MAX_MS caps the total.
const STRIP_SYNC = process.env.STRIP_SYNC !== '0';
const STRIP_DELAY_MS = +(process.env.STRIP_DELAY_MS || 0);
const SYNC_MAX_MS = +(process.env.SYNC_MAX_MS || 4000);
// A camera picture more than JUMP_MS behind for JUMP_HOLD_MS straight (a
// phone's bad patch queued video up, and the reader only keeps pace, never
// gains) is dropped and read again from live: a second of held picture
// instead of a stream that stays seconds late. At most every JUMP_GAP_MS.
const JUMP_MS = +(process.env.JUMP_MS || 2500);
const JUMP_HOLD_MS = +(process.env.JUMP_HOLD_MS || 4000);
const JUMP_GAP_MS = +(process.env.JUMP_GAP_MS || 20000);
const STABLE_MS = +(process.env.STABLE_MS || 20000); // after flapping, camera must be steady this long
const FEED_MS = +(process.env.FEED_MS || 500);
// How often supervise() asks Supabase for links and phone lives: every 2 s
// while something runs, slower while idle so an empty relay doesn't make
// ~86k calls a day. A new Go live or stand-in starts within IDLE_MS.
const BUSY_MS = +(process.env.BUSY_MS || 2000);
const IDLE_MS = +(process.env.IDLE_MS || 10000);
// Each finished supervise() pass touches this file; the Docker healthcheck
// marks the studio unhealthy when it is older than 90 s.
const HEARTBEAT_FILE = process.env.HEARTBEAT_FILE || '/tmp/studio-heartbeat';
// Each address check makes Supabase call Facebook while the relay waits.
// While every place is sending, check every TARGET_OK_MS; otherwise every
// 30 s, or 10 s while failing.
const TARGET_OK_MS = +(process.env.TARGET_OK_MS || 120000);
// The club's own live page: the same picture, also published to MediaMTX as
// watch_<id> for browsers to play over WebRTC with under a second of delay.
const WATCH = process.env.WATCH !== '0';
const FB_STREAM = (process.env.FB_STREAM || 'https://streaming-graph.facebook.com').replace(/\/$/, '');
// For tests: send to this address (several split by |) instead of asking
// Supabase, and use this fixed feed instead of studio_feed().
const TARGET_OVERRIDE = process.env.TARGET_OVERRIDE || '';
const FEED_FILE = process.env.FEED_FILE || '';
const ONLY_TOKEN = process.env.ONLY_TOKEN || '';

const W = 1280, H = 720, FRAME = W * H * 4;
const SAMPLES = Math.round(48000 / FPS), AUDIO_FRAME = SAMPLES * 4; // s16le stereo

/** A raw RGBA frame as ImageData, without copying it. */
function frameImage(buf) { return new ImageData(new Uint8ClampedArray(buf.buffer, buf.byteOffset, FRAME), W, H); }

const NAME = /^cam_([0-9A-Z]{10})$/;
const DRONE = /^live\/[a-z0-9]{16}$/;

function log(...a) { console.log(new Date().toISOString().slice(11, 19), ...a); }
function short(t) { return t.slice(0, 3) + '…'; }

// Fonts the strip uses. The Dockerfile puts them in /app/fonts. Each Inter
// weight is registered as its own family ("Inter 500"): given the whole
// family, the canvas picked thin italic faces and the text on the stream
// was faint. Upright faces only; a missing weight takes the nearest one.
const FONT_DIR = process.env.FONT_DIR || path.join(__dirname, 'fonts');
const INTER = { 400: 'Regular', 500: 'Medium', 600: 'SemiBold', 700: 'Bold', 800: 'ExtraBold', 900: 'Black' };
function registerFonts() {
  const have = Object.keys(INTER).map(Number)
    .filter((w) => fs.existsSync(path.join(FONT_DIR, `Inter-${INTER[w]}.otf`)));
  if (!have.length) return log('fonts: no Inter in', FONT_DIR);
  for (const w of Object.keys(INTER).map(Number)) {
    const near = have.reduce((a, b) => (Math.abs(b - w) < Math.abs(a - w) ? b : a));
    GlobalFonts.registerFromPath(path.join(FONT_DIR, `Inter-${INTER[near]}.otf`), `Inter ${w}`);
  }
  const grot = path.join(FONT_DIR, 'SpaceGrotesk.ttf');
  for (const w of [500, 700]) {
    if (fs.existsSync(grot)) GlobalFonts.registerFromPath(grot, `Space Grotesk ${w}`);
  }
  Strip.weightFamilies(true);
  log(`fonts: Inter ${have.join('/')}`);
}
try { registerFonts(); } catch (e) { log('fonts:', e.message); }

// ------------------------------------------------------------------ backend

async function rpc(fn, args, timeoutMs = 8000) {
  const ctl = new AbortController();
  const t = setTimeout(() => ctl.abort(), timeoutMs);
  try {
    const r = await fetch(`${SUPABASE_URL}/rest/v1/rpc/${fn}`, {
      method: 'POST', signal: ctl.signal,
      headers: { apikey: SUPABASE_KEY, 'Content-Type': 'application/json' },
      body: JSON.stringify(args),
    });
    const body = await r.text();
    if (!r.ok) throw new Error(`${fn} ${r.status} ${body.slice(0, 160)}`);
    return body ? JSON.parse(body) : null;
  } finally { clearTimeout(t); }
}

/** The NestJS API: /v1/relay/<path>, with the shared secret. */
async function api(method, path, body, timeoutMs = 8000) {
  const ctl = new AbortController();
  const t = setTimeout(() => ctl.abort(), timeoutMs);
  try {
    const r = await fetch(`${API_URL}/v1/relay/${path}`, {
      method, signal: ctl.signal,
      headers: { 'x-relay-secret': RELAY_SECRET, 'Content-Type': 'application/json' },
      body: body === undefined ? undefined : JSON.stringify(body),
    });
    const text = await r.text();
    if (!r.ok) throw new Error(`${path} ${r.status} ${text.slice(0, 160)}`);
    return text ? JSON.parse(text) : null;
  } finally { clearTimeout(t); }
}

/** fooBar -> foo_bar, the top level only (overlay and fans are kept as stored). */
function snakeTop(o) {
  if (!o || typeof o !== 'object' || Array.isArray(o)) return o;
  const out = {};
  for (const [k, v] of Object.entries(o)) out[k.replace(/[A-Z]/g, (c) => `_${c.toLowerCase()}`)] = v;
  return out;
}

/**
 * What the studio asks the backend, with Supabase's answers from either one:
 * the feed in snake_case, the comment source as {live_id, access_token}.
 */
const backend = RELAY_BACKEND === 'api'
  ? {
    links: async () => ((await api('GET', 'studio/links')) || {}).tokens || [],
    feed: async (token) => snakeTop(await api('POST', 'studio/feed', { token })),
    report: (token, state) => api('POST', 'studio/report', { token, state }),
    output: (token, state, note) => api('POST', 'facebook/report', { token, state, note }),
    targets: (token) => api('POST', 'facebook/targets', { token }, 40000),
    target: async (token) => ((await api('POST', 'facebook/target', { token }, 25000)) || {}).url || null,
    fans: (token) => api('POST', 'facebook/fans', { token }),
    comments: (token, items) => api('POST', 'facebook/comments', { token, items }),
    commentSource: async (token) => {
      const s = ((await api('POST', 'facebook/comment-source', { token })) || {}).source;
      return s ? { live_id: s.liveId, access_token: s.accessToken } : null;
    },
  }
  : {
    links: () => rpc('studio_links', { p_secret: RELAY_SECRET }),
    feed: (token) => rpc('studio_feed', { p_token: token, p_secret: RELAY_SECRET }),
    report: (token, state) => rpc('studio_report', { p_token: token, p_secret: RELAY_SECRET, p_state: state }),
    output: (token, state, note) => rpc('relay_report', { p_token: token, p_secret: RELAY_SECRET, p_state: state, p_note: note }),
    targets: (token) => rpc('relay_targets', { p_token: token, p_secret: RELAY_SECRET }, 40000),
    target: (token) => rpc('relay_target', { p_token: token, p_secret: RELAY_SECRET }, 25000),
    fans: (token) => rpc('studio_fans', { p_token: token, p_secret: RELAY_SECRET }),
    comments: (token, items) => rpc('studio_comments', { p_token: token, p_secret: RELAY_SECRET, p_items: items }),
    commentSource: (token) => rpc('studio_comment_source', { p_token: token, p_secret: RELAY_SECRET }),
  };

async function mediamtxReady() {
  const r = await fetch(`${API}/v3/paths/list?itemsPerPage=200`);
  const j = await r.json();
  const ready = new Set();
  for (const it of j.items || []) {
    const m = NAME.exec(it.name || '');
    if (m && it.ready) ready.add(m[1]);
    if (DRONE.test(it.name || '') && it.ready) ready.add(it.name);
  }
  return ready;
}

// ------------------------------------------------------------------ camera

/** Reads one camera (or the drone) from MediaMTX: raw 1280x720 RGBA frames and 48 kHz sound. */
class CameraIn {
  constructor(token, name = `cam_${token}`, what = 'camera', sound = true) {
    this.token = token;
    this.name = name;
    this.what = what;
    this.sound = sound; // the drone: picture only (many send no sound track)
    this.proc = null;
    this.frame = null; // latest full frame (Buffer)
    this.frameAt = 0;
    this.audio = []; // queued s16le chunks
    this.audioBytes = 0;
    this.startedAt = 0;
    this.frameTimes = []; // when each frame came, last 3 s (the drone's fps)
    this.size = ''; // "1280x720", the source picture (drone only)
    // How far the picture is behind real time, beyond where it started:
    // wall time since the first progress report minus the stream time
    // since then (ffmpeg -progress, twice a second). The smallest gap seen
    // is the base, so only a picture falling behind counts.
    this.lag = 0;
    this.lagBase = null;
  }

  /** Frames a second over the 2 s before the latest frame, from the source
   *  (drone only: the camera's decoder evens its frames out to FPS). Null
   *  before 2 s of picture. A stream that stops doesn't read as slow: that
   *  is a loss, not a weak signal. */
  fps() {
    const t = this.frameTimes;
    if (!t.length) return null;
    const last = t[t.length - 1];
    if (last - t[0] < 2000) return null;
    return t.filter((x) => last - x < 2000).length / 2;
  }

  get running() { return !!this.proc; }

  start() {
    if (this.proc) return;
    // The drone keeps its own frame rate (to measure it) and logs its
    // stream info once (to read its picture size).
    const drone = this.what === 'drone';
    const args = ['-hide_banner', '-nostdin', '-nostats', '-loglevel', drone ? 'info' : 'error',
      // Stream time of the latest frame, twice a second (the picture's lag).
      '-progress', 'pipe:4', '-stats_period', '0.5',
      '-fflags', 'nobuffer', '-flags', 'low_delay',
      '-rtsp_transport', 'tcp', '-timeout', '5000000',
      '-i', `${RTSP}/${this.name}`,
      '-map', '0:v:0', '-sws_flags', 'fast_bilinear',
      '-vf', `scale=${W}:${H}:force_original_aspect_ratio=increase,crop=${W}:${H}${drone ? '' : `,fps=${FPS}`}`,
      '-pix_fmt', 'rgba', '-f', 'rawvideo', 'pipe:1',
      ...(this.sound ? ['-map', '0:a:0?', '-ar', '48000', '-ac', '2', '-f', 's16le', 'pipe:3'] : [])];
    const p = spawn('ffmpeg', args, { stdio: ['ignore', 'pipe', 'pipe', 'pipe', 'pipe'] });
    this.proc = p; this.startedAt = Date.now(); this.frameTimes = [];
    this.lag = 0; this.lagBase = null;
    let progress = '';
    p.stdio[4].on('data', (chunk) => {
      progress += chunk;
      let i;
      while ((i = progress.indexOf('\n')) >= 0) {
        const line = progress.slice(0, i); progress = progress.slice(i + 1);
        const m = /^out_time_us=(\d+)/.exec(line);
        if (!m) continue;
        const gap = Date.now() - Number(m[1]) / 1000;
        if (this.lagBase === null || gap < this.lagBase) this.lagBase = gap;
        this.lag = gap - this.lagBase;
      }
      if (progress.length > 4096) progress = '';
    });
    p.stdio[4].on('error', () => {});
    // Each chunk is copied once, straight into the frame it belongs to (a
    // new Buffer per frame: the studio keeps the last one as the held picture).
    let cur = Buffer.allocUnsafe(FRAME), have = 0;
    p.stdout.on('data', (chunk) => {
      let off = 0;
      while (off < chunk.length) {
        const n = Math.min(FRAME - have, chunk.length - off);
        chunk.copy(cur, have, off, off + n);
        have += n; off += n;
        if (have === FRAME) {
          this.frame = cur;
          this.frameAt = Date.now();
          this.frameTimes.push(this.frameAt);
          while (this.frameTimes.length && this.frameAt - this.frameTimes[0] > 3000) this.frameTimes.shift();
          cur = Buffer.allocUnsafe(FRAME); have = 0;
        }
      }
    });
    p.stdio[3].on('data', (chunk) => {
      this.audio.push(chunk); this.audioBytes += chunk.length;
      // Never more than half a second behind.
      while (this.audioBytes > 48000 * 4 / 2) this.audioBytes -= this.audio.shift().length;
    });
    p.stderr.on('data', (d) => {
      const s = String(d).trim();
      if (!s) return;
      if (drone) {
        // Input stream info: keep the picture size; log only trouble.
        const m = /Stream #0:\d+.*Video:.*?\b(\d{3,4})x(\d{3,4})\b/.exec(s);
        if (m && !this.size) this.size = `${m[1]}x${m[2]}`;
        if (!/error|invalid|fail/i.test(s)) return;
      }
      log(short(this.token), `${this.what}:`, s.slice(0, 200));
    });
    p.on('exit', (code) => {
      log(short(this.token), this.what, 'decoder exited', code);
      if (this.proc === p) this.proc = null; // not a newer one started since
    });
    log(short(this.token), this.what, 'decoder started');
  }

  stop() { if (this.proc) { try { this.proc.kill('SIGKILL'); } catch (e) { /* gone */ } this.proc = null; } }

  /** One frame's worth of sound, or silence. */
  takeAudio() {
    if (this.audioBytes < AUDIO_FRAME) return null;
    const out = Buffer.alloc(AUDIO_FRAME);
    let off = 0;
    while (off < AUDIO_FRAME) {
      const c = this.audio[0];
      const n = Math.min(c.length, AUDIO_FRAME - off);
      c.copy(out, off, 0, n); off += n;
      if (n === c.length) this.audio.shift(); else this.audio[0] = c.subarray(n);
    }
    this.audioBytes -= AUDIO_FRAME;
    return out;
  }
}

// ------------------------------------------------------------------ encoder

/** The one ffmpeg that sends to Facebook: one picture encode, sent to each
 *  place (a page or profile) the link goes live on. Restarted only if it
 *  fails itself, or to bring back a place that dropped out. */
class Encoder {
  constructor(studio) {
    this.studio = studio;
    this.proc = null;
    this.attempts = 0;
    this.nextTry = 0;
    this.startedAt = 0;
    this.tail = [];
  }

  get up() { return !!this.proc; }

  /** [targets]: [{dest, url, main}], the main place first. */
  start(targets) {
    const g = Math.max(1, Math.round(FPS * KEYINT_S));
    const args = ['-hide_banner', '-nostdin', '-loglevel', 'warning',
      // Tiny probes: both inputs are raw and fully described here, and a
      // long probe of one pipe would stall the other.
      '-probesize', '32', '-analyzeduration', '0', '-thread_queue_size', '64',
      '-f', 'rawvideo', '-pix_fmt', 'rgba', '-s', `${W}x${H}`, '-r', String(FPS), '-i', 'pipe:0',
      '-probesize', '32', '-analyzeduration', '0', '-thread_queue_size', '64',
      '-f', 's16le', '-ar', '48000', '-ac', '2', '-i', 'pipe:3',
      '-map', '0:v', '-map', '1:a',
      // Main profile, no B-frames (zerolatency): Facebook takes it, and so
      // do browsers over WebRTC on the club's live page.
      '-c:v', 'libx264', '-preset', X264_PRESET, '-tune', 'zerolatency', '-profile:v', 'main', '-level', '4.0',
      '-pix_fmt', 'yuv420p', '-b:v', `${VIDEO_KBPS}k`, '-maxrate', `${VIDEO_KBPS}k`, '-bufsize', `${VIDEO_KBPS}k`,
      '-g', String(g), '-keyint_min', String(g), '-sc_threshold', '0', '-threads', '2'];
    const watchUrl = WATCH && this.studio.watchPath ? `${RTSP}/${this.studio.watchPath}` : '';
    if (!targets.length) {
      // The club's live page only (the studio's Facebook places copy from
      // it, see Pusher): Opus sound, which WebRTC needs.
      args.push('-c:a', 'libopus', '-b:a', '96k', '-ar', '48000', '-ac', '2',
        '-f', 'rtsp', '-rtsp_transport', 'tcp', watchUrl);
    } else {
      args.push('-c:a:0', 'aac', '-b:a:0', '128k', '-ar', '48000', '-ac', '2');
      const fmtOf = (url) => (/\.(mp4|mkv|flv)$/.test(url) ? (url.endsWith('.mp4') ? 'mp4' : url.endsWith('.mkv') ? 'matroska' : 'flv') : 'flv');
      // One picture encode, one output per place (AAC sound), and the club
      // page (Opus sound, which WebRTC needs). The first place keeps the
      // encoder going: if it fails the encoder restarts, as with one place.
      // Another place, or the club page, may fail without taking it down.
      // (tee reads the quotes twice, hence the backslashes.)
      const outs = targets.map((t, i) => {
        const fmt = fmtOf(t.url);
        return `[f=${fmt}:onfail=${i === 0 ? 'abort' : 'ignore'}:select=\\'v:0,a:0\\'` +
          `${fmt === 'flv' ? ':flvflags=no_duration_filesize' : ''}]${t.url}`;
      });
      if (watchUrl) {
        args.push('-map', '1:a', '-c:a:1', 'libopus', '-b:a:1', '96k');
        outs.push(`[f=rtsp:rtsp_transport=tcp:onfail=ignore:select=\\'v:0,a:1\\']${watchUrl}`);
      }
      if (outs.length > 1) {
        // tee doesn't ask the encoders for the headers its outputs need.
        args.push('-flags', '+global_header', '-f', 'tee', outs.join('|'));
      } else {
        args.push('-flvflags', 'no_duration_filesize', '-f', fmtOf(targets[0].url), targets[0].url);
      }
    }
    this.targets = targets;
    const p = spawn('ffmpeg', args, { stdio: ['pipe', 'ignore', 'pipe', 'pipe'] });
    this.proc = p; this.startedAt = Date.now(); this.tail = [];
    p.stdin.on('error', () => {});
    p.stdio[3].on('error', () => {});
    p.stderr.on('data', (d) => {
      const s = this.studio.clean(String(d).trim());
      if (s) { this.tail.push(s); if (this.tail.length > 8) this.tail.shift(); }
      // "Slave muxer #1 failed: ..., continuing with 2/3 slaves": that place
      // dropped out; the others go on.
      for (const m of String(d).matchAll(/Slave muxer #(\d+) failed/g)) this.studio.placeFailed(+m[1]);
    });
    p.on('exit', (code) => {
      if (this.proc !== p && this.proc !== null) return; // replaced on purpose
      const last = this.tail[this.tail.length - 1] || `encoder stopped (${code})`;
      log(short(this.studio.token), 'encoder exited', code, '|', this.tail.slice(-3).join(' / '));
      const wanted = this.stopped === p;
      this.proc = null;
      if (!wanted && !this.studio.ended && !stopping) this.fail(last.slice(0, 200));
    });
    log(short(this.studio.token), 'encoder started, attempt', this.attempts + 1);
  }

  fail(note) {
    this.attempts += 1;
    // Straight away the first time, then every 2 s, up to 30 s apart.
    const wait = this.attempts <= 1 ? 0 : Math.min(2000 * (this.attempts - 1), 30000);
    this.nextTry = Date.now() + wait;
    if (this.studio.encoderFailed) this.studio.encoderFailed(note);
    else this.studio.setOutput('retrying', note);
  }

  write(video, audio) {
    const p = this.proc;
    if (!p) return;
    // If ffmpeg (or Facebook) can't keep up, drop frames rather than queue them.
    // Picture and sound are dropped together so they stay in step.
    if (p.stdin.writableLength > FRAME * 4 || p.stdio[3].writableLength > AUDIO_FRAME * 60) return;
    p.stdin.write(video);
    p.stdio[3].write(audio);
  }

  stop() {
    const p = this.proc;
    this.proc = null;
    if (!p) return;
    this.stopped = p;
    try { p.stdin.end(); p.stdio[3].end(); } catch (e) { /* closed */ }
    setTimeout(() => { try { p.kill('SIGKILL'); } catch (e) { /* gone */ } }, 4000);
  }
}

// ------------------------------------------------------------------ Facebook

/** Copies the club page's stream (watch_<id> on MediaMTX) to one Facebook
 *  place: the picture as it is, the sound as AAC. One per place, each on its
 *  own, so Facebook failing (rate limit, timeout, an ended video) never
 *  touches the club page or the other places. Tried again on its own:
 *  after 3 s, then 5, 10, 20, 30, up to a minute apart, or straight away
 *  at the scorer's Retry. */
class Pusher {
  constructor(studio, target) {
    this.studio = studio;
    this.target = target; // {dest, url, main}
    this.proc = null;
    this.attempts = 0;
    this.nextTry = 0;
    this.startedAt = 0;
    this.failedAt = 0;
    this.note = '';
    this.tail = [];
  }

  get up() { return !!this.proc; }

  /** starting | sending | failed, as the scorer's phone shows it. */
  get state() {
    if (this.proc) return Date.now() - this.startedAt > 8000 ? 'sending' : 'starting';
    return this.failedAt ? 'failed' : 'starting';
  }

  start() {
    const url = this.target.url;
    const fmt = /\.mkv$/.test(url) ? 'matroska' : /\.mp4$/.test(url) ? 'mp4' : 'flv';
    const args = ['-hide_banner', '-nostdin', '-loglevel', 'warning',
      '-rtsp_transport', 'tcp', '-i', `${RTSP}/${this.studio.watchPath}`,
      '-map', '0:v:0', '-map', '0:a:0?',
      '-c:v', 'copy', '-c:a', 'aac', '-b:a', '128k', '-ar', '48000', '-ac', '2'];
    if (fmt === 'flv') args.push('-flvflags', 'no_duration_filesize');
    args.push('-f', fmt, url);
    const p = spawn('ffmpeg', args, { stdio: ['ignore', 'ignore', 'pipe'] });
    this.proc = p; this.startedAt = Date.now(); this.tail = [];
    p.stderr.on('data', (d) => {
      for (const line of String(d).split('\n')) {
        const s = this.studio.clean(line.trim());
        if (s) { this.tail.push(s); if (this.tail.length > 8) this.tail.shift(); }
      }
    });
    p.on('exit', (code) => {
      if (this.proc !== p) return; // stopped on purpose
      this.proc = null;
      const ran = Date.now() - this.startedAt;
      const last = this.tail[this.tail.length - 1] || `stopped (${code})`;
      // A good long run starts the waits over.
      if (ran > 60000) this.attempts = 0;
      this.attempts += 1;
      this.failedAt = Date.now();
      this.note = last.slice(0, 200);
      const wait = [3000, 5000, 10000, 20000, 30000][this.attempts - 1] || 60000;
      this.nextTry = Date.now() + wait;
      if (this.attempts <= 3 || this.attempts % 10 === 0) {
        log(short(this.studio.token), `Facebook place ${this.label} stopped (${code}), again in ${wait / 1000}s |`, this.tail.slice(-2).join(' / '));
      }
      this.studio.placesChanged();
    });
    log(short(this.studio.token), `Facebook place ${this.label} starting, attempt ${this.attempts + 1}`);
  }

  get label() { return this.target.main ? 'main' : String(this.target.dest || '').slice(0, 8); }

  /** The club page's stream must be up first: there's nothing to copy before. */
  tick(now, webSince) {
    if (this.proc || stopping || now < this.nextTry || !webSince || now - webSince < 2000) return;
    this.start();
  }

  retryNow() {
    if (this.proc) return;
    this.attempts = 0;
    this.nextTry = 0;
  }

  stop() {
    const p = this.proc;
    this.proc = null;
    if (!p) return;
    try { p.kill('SIGTERM'); } catch (e) { /* gone */ }
    setTimeout(() => { try { p.kill('SIGKILL'); } catch (e) { /* gone */ } }, 3000);
  }

  /** For a relay restart: cut the connection without saying goodbye. A clean
   *  stop tells Facebook the broadcast is over, and it ends the video; a cut
   *  one is kept open for a few minutes, so the studio that comes back up
   *  carries on in the same video instead of posting a new one. */
  drop() {
    const p = this.proc;
    this.proc = null;
    if (!p) return;
    try { p.kill('SIGKILL'); } catch (e) { /* gone */ }
  }
}

// ------------------------------------------------------------------ fans

/** Follows the live video's comments as Facebook streams them (Server-Sent
 *  Events from streaming-graph) and hands them to Supabase about once a
 *  second, so the scorer and the video see a comment within seconds rather
 *  than at the next once-a-minute read. Also asks Supabase to read viewers
 *  and reactions every 20 s, camera or not. */
class FanFollower {
  constructor(studio) {
    this.studio = studio;
    this.abort = null;
    this.source = null; // {live_id, access_token}
    this.sourceAt = 0;
    this.batch = [];
    this.failures = 0;
    this.nextTry = 0;
    this.fansAt = 0;
    this.connected = false;
  }

  async tick() {
    const st = this.studio, now = Date.now();
    if (st.ended || TARGET_OVERRIDE) return;
    if (now - this.fansAt > 20000) {
      this.fansAt = now;
      backend.fans(st.token).catch(() => {});
    }
    if (this.batch.length) {
      const items = this.batch.splice(0, 200);
      backend.comments(st.token, items)
        .catch((e) => log(short(st.token), 'studio_comments failed:', e.message));
    }
    if (this.abort || now < this.nextTry) return;
    if (!this.source || now - this.sourceAt > 60000) {
      this.sourceAt = now;
      try { this.source = await backend.commentSource(st.token); } catch (e) { this.source = null; }
    }
    if (this.source && this.source.live_id && !this.abort) this.follow(this.source);
  }

  async follow(src) {
    const ctl = new AbortController();
    this.abort = ctl;
    const url = `${FB_STREAM}/${encodeURIComponent(src.live_id)}/live_comments` +
      `?access_token=${encodeURIComponent(src.access_token)}&comment_rate=ten_per_second` +
      `&fields=${encodeURIComponent('from{name,id},message,created_time')}`;
    try {
      const res = await fetch(url, { signal: ctl.signal, headers: { Accept: 'text/event-stream' } });
      if (!res.ok || !res.body) throw new Error(`HTTP ${res.status}`);
      if (!this.connected) log(short(this.studio.token), 'following comments live');
      this.connected = true;
      this.failures = 0;
      const dec = new TextDecoder();
      let buf = '';
      for await (const chunk of res.body) {
        buf += dec.decode(chunk, { stream: true });
        let i;
        while ((i = buf.indexOf('\n')) >= 0) {
          const line = buf.slice(0, i).trim();
          buf = buf.slice(i + 1);
          if (!line.startsWith('data:')) continue;
          try {
            const c = JSON.parse(line.slice(5).trim());
            if (c && c.id) this.batch.push({ id: c.id, message: c.message || '', created_time: c.created_time, from: c.from || null });
          } catch (e) { /* keep-alive or partial */ }
        }
      }
      throw new Error('stream closed');
    } catch (e) {
      if (ctl.signal.aborted) return;
      this.failures++;
      this.connected = false;
      // A token or video that no longer works: ask Supabase again next time.
      this.source = null;
      this.nextTry = Date.now() + Math.min(60000, 2000 * 2 ** Math.min(this.failures, 5));
      if (this.failures <= 3 || this.failures % 10 === 0) log(short(this.studio.token), 'comment stream:', e.message.slice(0, 120));
    } finally {
      if (this.abort === ctl) this.abort = null;
    }
  }

  stop() {
    if (this.abort) { try { this.abort.abort(); } catch (e) { /* done */ } }
    this.abort = null;
  }
}

// ------------------------------------------------------------------ studio

const SILENCE = Buffer.alloc(AUDIO_FRAME);
// The camera's corner during the innings break and result card: clear of
// the LIVE chips (top left) and the fans card (right), above the card.
const PIP = { x: 32, y: 84, w: 512, h: 288 };

class Studio {
  constructor(token) {
    this.token = token;
    this.ended = false;
    // Not the token (that lets a camera in): a name only the studio and
    // Supabase's public_watch() can work out from it.
    this.watchPath = 'watch_' + crypto.createHash('sha256').update(token).digest('hex').slice(0, 16);
    this.target = null; // the main place's address (kept out of the logs)
    this.targets = []; // every place: [{dest, url, main}], the main one first
    this.targetKey = '';
    this.asking = false; // asking Supabase for the addresses now
    this.failed = new Map(); // encoder output index → when that place dropped out
    this.rejoins = 0;
    this.rejoinAt = 0;
    this.retryAt = undefined; // the scorer's last Retry, as the feed says
    this.places = undefined; // how many places the link goes live on
    this.feed = null; // last studio_feed answer
    // The strip's recent answers, to show each one as late as the picture
    // is (see STRIP_SYNC): [{at, f}], oldest first; shownAt: the one on
    // screen, which never goes back in time.
    this.feeds = [];
    this.shownAt = 0;
    this.seq = -1;
    this.stage = Strip.stage ? Strip.stage() : null;
    this.camera = new CameraIn(token);
    this.drone = null; // CameraIn for live/<drone key>, made once the feed gives the key
    this.droneCanvas = createCanvas(W, H);
    this.droneCtx = this.droneCanvas.getContext('2d');
    this.droneView = 'off'; // what the drone adds now: off | full | corner
    this.droneSince = 0; // when the drone came on screen
    this.droneUntil = null; // when it goes back by itself (null: when the scorer says)
    this.droneState = 'none'; // see the top of this file
    this.droneUp = false; // MediaMTX has the drone (RTMP connected)
    this.droneUpAt = 0; // when it last connected
    this.droneHad = false; // a picture has come since the studio started
    this.weakUntil = 0; // weak until then (5 s steady at 20+ fps)
    this.droneCutLost = null; // drone_cut_at of the cut a drone loss ended
    this.encoder = new Encoder(this);
    this.fans = new FanFollower(this);
    this.canvas = createCanvas(W, H);
    this.ctx = this.canvas.getContext('2d');
    this.held = createCanvas(W, H); // the last good camera picture
    this.heldCtx = this.held.getContext('2d');
    this.hasHeld = false;
    // The last camera frame (a Buffer; each frame is a new one) and the one
    // the held canvas shows: the held canvas is filled only when something
    // draws it (a drop, the corner, the fade), not on every frame.
    this.heldFrame = null;
    this.heldShown = null;
    // background: camera | held | score ; mode: auto | camera | score (scorer's choice)
    this.bg = 'score';
    this.lostAt = 0; // when the camera picture stopped
    this.backAt = 0; // when the camera picture came back
    this.drops = []; // times the camera dropped, for flapping
    this.cameraReady = false; // MediaMTX has the camera
    this.output = { state: 'starting', note: '' }; // what Facebook gets
    // Website first: the encoder sends only the club's live page, and each
    // Facebook place copies from it on its own (Pusher). Facebook failing
    // then never stops or hides the club page. WATCH=0: the encoder sends
    // to Facebook itself, as before.
    this.split = WATCH;
    this.pushers = new Map(); // Facebook address → Pusher
    this.web = 'starting'; // the club page's stream: starting | sending | retrying
    this.webSince = 0;
    this.reported = '';
    this.frames = 0;
    this.lastFeedAt = 0;
    this.started = Date.now();
    this.targetAt = 0; // when the Facebook address was last asked for
  }

  clean(line) {
    for (const t of this.targets) line = line.split(t.url).join('rtmps://…/***');
    if (this.target) line = line.split(this.target).join('rtmps://…/***');
    return line.replace(/(rtmps?:\/\/[^\s/]+(?::\d+)?\/[^\s/]+\/)\S+/g, '$1***');
  }

  setOutput(state, note) {
    if (this.output.state === state && this.output.note === note) return;
    this.output = { state, note: note || '' };
    log(short(this.token), 'output', state, note || '');
    if (!TARGET_OVERRIDE) {
      backend.output(this.token, state, note || '')
        .catch((e) => log(short(this.token), 'relay_report failed:', e.message));
    }
  }

  /** The club page's stream stopped (split mode): tried again by the encoder. */
  encoderFailed(note) {
    if (!this.split) return this.setOutput('retrying', note);
    this.webSince = 0;
    if (this.web !== 'retrying') {
      this.web = 'retrying';
      log(short(this.token), 'club page stream stopped:', note || '');
      if (this.websiteOnly) this.setOutput('retrying', note || '');
      this.report(true);
    }
  }

  /** The live goes to the club's website only (no Facebook place on the
   *  link): what viewers get is the website's stream. */
  get websiteOnly() { return this.split && this.places === 0; }

  /** Website only: the output is the club page's stream. */
  webOutput() {
    if (this.web === 'sending') this.setOutput('sending', '');
    else if (this.web === 'retrying') this.setOutput('retrying', this.output.note);
    else this.setOutput('starting', '');
  }

  /** No Facebook address to send to (yet). */
  noTargets(note) {
    if (this.split) this.setOutput('retrying', note);
    else this.encoder.fail(note);
  }

  /** Moves the Facebook places to this list: a place whose address is the
   *  same keeps going, a new one starts, one no longer listed stops. */
  setPushers(list) {
    const keep = new Map();
    for (const t of list) {
      const p = this.pushers.get(t.url) || new Pusher(this, t);
      p.target = t;
      keep.set(t.url, p);
    }
    for (const [url, p] of this.pushers) if (!keep.has(url)) p.stop();
    this.pushers = keep;
    this.placesChanged();
  }

  /** A Facebook place started or stopped: says what Facebook gets. */
  placesChanged() {
    if (this.ended || !this.split) return;
    const ps = [...this.pushers.values()];
    if (ps.some((p) => p.state === 'sending')) this.setOutput('sending', '');
    else if (ps.length && ps.every((p) => p.state === 'failed')) {
      const main = ps.find((p) => p.target.main) || ps[0];
      this.setOutput('retrying', main.note);
    }
    this.report(true);
  }

  /** Every place's address: [{dest, url, main}], the main one first. */
  async getTargets() {
    if (TARGET_OVERRIDE === 'none') return [];
    if (TARGET_OVERRIDE) return TARGET_OVERRIDE.split('|').map((url, i) => ({ dest: `t${i}`, url, main: i === 0 }));
    if (this.multi !== false) {
      try {
        const r = await backend.targets(this.token);
        this.multi = true;
        return Array.isArray(r) ? r.filter((t) => t && typeof t.url === 'string' && t.url) : [];
      } catch (e) {
        // A database from before several places: the main one only.
        if (RELAY_BACKEND === 'api' || !/relay_targets 404|PGRST202/.test(e.message)) throw e;
        this.multi = false;
      }
    }
    const url = await backend.target(this.token);
    return url ? [{ dest: null, url, main: true }] : [];
  }

  /** Asks for the addresses (in the background: it may take Facebook a
   *  few seconds per place) and moves the encoder to them when they change. */
  async refreshTargets() {
    this.asking = true;
    this.targetAt = Date.now();
    try {
      const list = await this.getTargets();
      const key = list.map((t) => t.url).join('|');
      if (list.length && key !== this.targetKey) {
        if (this.targetKey) log(short(this.token), `Facebook gave new addresses (${list.length} place${list.length === 1 ? '' : 's'}), moving to them`);
        else if (list.length > 1) log(short(this.token), `going live on ${list.length} places`);
        this.targets = list;
        this.targetKey = key;
        this.target = list[0].url;
        this.failed.clear();
        if (this.split) this.setPushers(list);
        else if (this.encoder.up) { this.encoder.stop(); this.encoder.nextTry = 0; }
        this.report(true);
      } else if (!list.length && !this.targets.length && !this.websiteOnly) this.noTargets('No Facebook destination for this link');
    } catch (e) {
      if (!this.targets.length) this.noTargets(`Couldn't get the Facebook address (${e.message.slice(0, 120)})`);
    } finally {
      this.asking = false;
    }
  }

  /** A place other than the first dropped out (its connection to Facebook
   *  failed). The others go on; it is tried again in a minute, then less
   *  often, or at the scorer's Retry. */
  placeFailed(i) {
    if (i >= this.targets.length || this.failed.has(i)) return;
    this.failed.set(i, Date.now());
    const t = this.targets[i];
    log(short(this.token), `place ${i + 1} of ${this.targets.length} dropped out`);
    this.rejoinAt = Date.now() + Math.min(60000 * 2 ** this.rejoins, 600000);
    this.rejoins += 1;
    if (t) this.report(true);
  }

  async pullFeed() {
    if (FEED_FILE) {
      try { this.applyFeed(JSON.parse(fs.readFileSync(FEED_FILE, 'utf8'))); } catch (e) { /* being written */ }
      return;
    }
    try {
      const f = await backend.feed(this.token);
      this.lastFeedAt = Date.now();
      this.applyFeed(f);
    } catch (e) {
      log(short(this.token), 'studio_feed failed:', e.message);
    }
  }

  applyFeed(f) {
    if (!f) return;
    this.feed = f;
    const now = Date.now();
    this.feeds.push({ at: now, f });
    // Keep what the largest delay can still need, plus the one before it.
    while (this.feeds.length > 2 && now - this.feeds[1].at > SYNC_MAX_MS + 2000) this.feeds.shift();
    if (f.stop) this.end('Link ended');
    // The scorer tapped Retry: ask for the addresses now, and bring back a
    // place that dropped out.
    const retry = f.retry_at || null;
    if (this.retryAt !== undefined && retry !== this.retryAt) {
      log(short(this.token), 'retry asked');
      this.targetAt = 0;
      this.rejoins = 0;
      for (const p of this.pushers.values()) p.retryNow();
      if (!this.split && this.failed.size && this.encoder.up) { this.encoder.stop(); this.encoder.nextTry = 0; }
    }
    this.retryAt = retry;
    if (typeof f.places === 'number') {
      if (this.places !== undefined && f.places !== this.places) this.targetAt = 0;
      this.places = f.places;
      // Website only now (the scorer took Facebook off, or never picked
      // it): no Facebook place to send to, and nothing to ask for.
      if (this.websiteOnly && (this.pushers.size || this.targets.length)) {
        log(short(this.token), 'website only: Facebook places stopped');
        this.targets = [];
        this.targetKey = '';
        this.target = null;
        this.setPushers([]);
      }
      if (this.websiteOnly) this.webOutput();
    }
    if (typeof f.drone_key === 'string' && /^[a-z0-9]{16}$/.test(f.drone_key) &&
        (!this.drone || this.drone.name !== `live/${f.drone_key}`)) {
      if (this.drone) this.drone.stop();
      this.drone = new CameraIn(this.token, `live/${f.drone_key}`, 'drone', false);
    }
    this.droneUntil = typeof f.drone_left === 'number' ? Date.now() + f.drone_left * 1000 : null;
  }

  /** The drone's picture is coming in now. */
  get droneFresh() { return !!(this.drone && this.drone.frame && Date.now() - this.drone.frameAt < STALL_MS); }

  /** What the drone adds this frame: the scorer's choice while the drone
   *  sends and the time hasn't run out; otherwise off, straight away. */
  updateDrone(now) {
    const f = this.feed || {};
    const show = f.drone_show === 'full' || f.drone_show === 'corner' ? f.drone_show : 'off';
    const timeUp = this.droneUntil !== null && now >= this.droneUntil;
    const cut = f.drone_cut_at || null;
    // A cut the drone's loss ended stays ended (the scorer starts a new one).
    const ended = cut !== null && cut === this.droneCutLost;
    const want = show !== 'off' && !timeUp && !ended && this.droneFresh ? show : 'off';
    if (want === 'off' && this.droneView !== 'off' && !this.droneFresh && show !== 'off' && !timeUp) {
      this.droneCutLost = cut || 'lost';
      log(short(this.token), 'drone lost on screen: cut ended');
      this.report(true);
    }
    if (want !== this.droneView) {
      log(short(this.token), 'drone', this.droneView, '→', want);
      if (want !== 'off' && this.droneView === 'off') this.droneSince = now;
      this.droneView = want;
    }
  }

  get mode() { return (this.feed && this.feed.background) || 'auto'; }

  /** Decides layer 1 from the camera's health and the scorer's choice. */
  updateBackground(now) {
    const fresh = this.camera.frame && now - this.camera.frameAt < STALL_MS;
    if (fresh) {
      if (this.lostAt) { this.lostAt = 0; }
    } else if (!this.lostAt && (this.bg === 'camera')) {
      this.lostAt = now;
      this.drops.push(now);
    }
    this.drops = this.drops.filter((t) => now - t < 120000);
    const flapping = this.drops.length >= 3;
    let want;
    if (this.mode === 'score') want = 'score';
    else if (fresh) {
      // After 3 drops in 2 minutes the camera must be steady a while first.
      const steadyFor = now - Math.max(this.camera.startedAt, this.drops[this.drops.length - 1] || 0);
      want = flapping && this.bg !== 'camera' && steadyFor < STABLE_MS ? this.bg : 'camera';
    } else if (this.bg === 'camera' || this.bg === 'held') {
      want = this.hasHeld && now - this.lostAt < HOLD_MS ? 'held' : 'score';
    } else want = 'score';
    if (want !== this.bg) {
      log(short(this.token), 'background', this.bg, '→', want);
      if (want === 'camera' && this.bg === 'score' && this.hasHeld) this.backAt = now;
      if (want === 'camera' && this.bg === 'held') this.backAt = 0;
      this.bg = want;
    }
  }

  drawFrame(now) {
    this.updateBackground(now);
    const sf = this.stripFeed(now);
    const c = this.ctx, d = sf && sf.overlay;
    this.updateDrone(now);
    c.globalAlpha = 1;
    let scoreScreen = false;
    if (this.droneView !== 'off') {
      this.droneCtx.putImageData(frameImage(this.drone.frame), 0, 0);
    }
    if (this.bg === 'camera' && this.camera.frame) {
      // Kept up to date under the drone too, for a camera drop afterwards.
      this.heldFrame = this.camera.frame;
      this.hasHeld = true;
    }
    if (this.droneView === 'full') {
      // The drone takes the screen; at the break or result, the corner.
      if (d && d.card) {
        Strip.background(c);
        this.drawPip(c, this.droneCanvas);
      } else c.drawImage(this.droneCanvas, 0, 0);
    } else if (this.bg === 'camera') {
      if (d && d.card) {
        // Innings break or result: the card takes the screen and the
        // camera goes small, top left, above the card.
        Strip.background(c);
        c.save();
        c.shadowColor = 'rgba(0,0,0,0.45)'; c.shadowBlur = 24; c.shadowOffsetY = 6;
        c.beginPath(); c.roundRect(PIP.x, PIP.y, PIP.w, PIP.h, 12);
        c.fillStyle = '#000'; c.fill();
        c.restore();
        c.save(); c.beginPath(); c.roundRect(PIP.x, PIP.y, PIP.w, PIP.h, 12); c.clip();
        c.drawImage(this.heldCanvas(), PIP.x, PIP.y, PIP.w, PIP.h);
        c.restore();
      } else {
        // The common case, every frame of a live: the camera picture goes
        // straight into the canvas (one copy, no second full-frame draw).
        c.putImageData(frameImage(this.heldFrame), 0, 0);
        // Coming back from the score screen: the picture fades in over 1 s.
        const fade = (now - this.backAt) / 1000;
        if (this.backAt && fade < 1) {
          c.save(); c.globalAlpha = 1 - fade;
          Strip.background(c); if (d) Strip.scoreScreen(c, d);
          c.restore();
        }
      }
    } else if (this.bg === 'held') {
      c.drawImage(this.heldCanvas(), 0, 0);
      c.fillStyle = 'rgba(0,0,0,0.32)'; c.fillRect(0, 0, W, H);
    } else {
      Strip.background(c);
      // The big board, unless a card, the break or result, or starting soon
      // takes the stage.
      scoreScreen = !!d && !d.graphic && !d.card && !d.pre;
      if (scoreScreen) Strip.scoreScreen(c, d);
    }
    // Corner: the ground camera (or score screen) stays, the drone small,
    // top left (the card's corner is taken at the break or result).
    if (this.droneView === 'corner' && !(d && d.card)) this.drawPip(c, this.droneCanvas);
    if (d) {
      const f = sf;
      Strip.draw(c, d, {
        strip: f.show_strip !== false, popups: f.show_popups !== false,
        fans: f.fans || null, now, stage: this.stage, noStrip: scoreScreen,
      });
    }
    if (!d) Strip.note(c, 'Starting soon', 'dark');
    // Status note, top centre: the camera's state first, then the scorer's
    // note for viewers (rain, drinks), then "pictures back soon".
    const note = this.feed && typeof this.feed.note === 'string' ? this.feed.note.trim().slice(0, 80) : '';
    if (this.droneView === 'full' && now - this.droneSince < 3000) {
      Strip.note(c, 'Drone view', 'dark', Math.min(1, (3000 - (now - this.droneSince)) / 500));
    } else if (this.droneView === 'full') { /* the picture says it */ }
    else if (this.bg === 'held') Strip.note(c, 'Camera reconnecting… score stays live', 'amber');
    else if (this.bg === 'score' && note) Strip.note(c, note, 'dark');
    else if (this.bg === 'score' && this.mode !== 'score' && this.hasHeld) Strip.note(c, 'Pictures back soon · live score continues', 'dark');
    else if (this.bg === 'camera' && this.backAt && now - this.backAt < 3000) {
      Strip.note(c, '✓ Pictures back', 'green', Math.min(1, (3000 - (now - this.backAt)) / 500));
    }
    return this.canvas.data();
  }

  /** How late the strip is shown now: as late as the camera's picture,
   *  while the picture is on screen. */
  stripDelay() {
    if (!STRIP_SYNC || this.bg !== 'camera') return 0;
    return Math.max(0, Math.min(SYNC_MAX_MS, this.camera.lag + STRIP_DELAY_MS));
  }

  /** The studio_feed answer to draw the strip from: the newest one that is
   *  at least stripDelay() old, never older than the one already shown. */
  stripFeed(now) {
    if (!this.feeds.length) return this.feed;
    const cut = now - this.stripDelay();
    let pick = this.feeds[0];
    for (const e of this.feeds) if (e.at <= cut) pick = e;
    if (pick.at < this.shownAt) pick = this.feeds.find((e) => e.at === this.shownAt) || pick;
    this.shownAt = pick.at;
    return pick.f;
  }

  /** The held canvas, showing the last camera frame. */
  heldCanvas() {
    if (this.heldFrame && this.heldShown !== this.heldFrame) {
      this.heldCtx.putImageData(frameImage(this.heldFrame), 0, 0);
      this.heldShown = this.heldFrame;
    }
    return this.held;
  }

  /** A picture small in the top left corner, with a shadow. */
  drawPip(c, img) {
    c.save();
    c.shadowColor = 'rgba(0,0,0,0.45)'; c.shadowBlur = 24; c.shadowOffsetY = 6;
    c.beginPath(); c.roundRect(PIP.x, PIP.y, PIP.w, PIP.h, 12);
    c.fillStyle = '#000'; c.fill();
    c.restore();
    c.save(); c.beginPath(); c.roundRect(PIP.x, PIP.y, PIP.w, PIP.h, 12); c.clip();
    c.drawImage(img, PIP.x, PIP.y, PIP.w, PIP.h);
    c.restore();
  }

  /** Called FPS times a second. */
  tick(now) {
    if (this.ended) return;
    if (this.split) {
      // The club page's stream runs from Go live, whatever Facebook does.
      if (!stopping && !this.encoder.up && now >= this.encoder.nextTry) this.encoder.start([]);
      if (this.encoder.up && !this.webSince && now - this.encoder.startedAt > 3000) {
        this.encoder.attempts = 0;
        this.webSince = this.encoder.startedAt;
        if (this.web !== 'sending') log(short(this.token), 'club page live');
        this.web = 'sending';
        if (this.websiteOnly) this.setOutput('sending', '');
        this.report(true);
      }
      for (const p of this.pushers.values()) p.tick(now, this.webSince);
      if (this.output.state !== 'sending' && [...this.pushers.values()].some((p) => p.state === 'sending')) this.placesChanged();
      if (!this.encoder.up) return;
      this.encoder.write(this.drawFrame(now), this.takeAudio());
      this.frames += 1;
      return;
    }
    if (!stopping && !this.encoder.up && this.targets.length && now >= this.encoder.nextTry) {
      this.failed.clear();
      this.encoder.start(this.targets);
    }
    // A place that dropped out comes back with an encoder restart (about a
    // second's gap for the others), once the first place is steady.
    if (this.encoder.up && this.failed.size && now >= this.rejoinAt && now - this.encoder.startedAt > 20000) {
      log(short(this.token), 'bringing back the places that dropped out');
      this.encoder.stop();
      this.encoder.nextTry = 0;
      return;
    }
    if (this.encoder.up && this.output.state !== 'sending' && now - this.encoder.startedAt > 8000) {
      this.encoder.attempts = 0;
      this.setOutput('sending', '');
    }
    if (!this.encoder.up) return;
    this.encoder.write(this.drawFrame(now), this.takeAudio());
    this.frames += 1;
  }

  takeAudio() {
    // The ground camera's sound, under the drone too (the drone's own
    // isn't read: propellers, or the pilot's phone).
    const audio = (this.bg === 'camera' && this.camera.takeAudio()) || SILENCE;
    if (this.bg !== 'camera') this.camera.takeAudio(); // keep the queue short
    return audio;
  }

  /** Reads the camera again from live when its picture stays far behind. */
  catchUp(now) {
    const cam = this.camera;
    if (!cam.running || cam.lag < JUMP_MS) { this.lateSince = 0; return; }
    if (!this.lateSince) this.lateSince = now;
    if (now - this.lateSince < JUMP_HOLD_MS || now - (this.jumpedAt || 0) < JUMP_GAP_MS) return;
    log(short(this.token), `camera picture ${(cam.lag / 1000).toFixed(1)} s behind: reading it again from live`);
    this.jumpedAt = now; this.lateSince = 0;
    cam.stop();
    cam.start();
  }

  /** Every couple of seconds: camera in or out, the feed, the report. */
  async slow(readySet) {
    if (this.ended) return;
    const ready = readySet.has(this.token);
    if (ready && !this.camera.running) this.camera.start();
    if (!ready && this.camera.running && Date.now() - this.camera.frameAt > 5000) this.camera.stop();
    this.catchUp(Date.now());
    if (this.drone) {
      const up = readySet.has(this.drone.name);
      if (up && !this.droneUp) { this.droneUpAt = Date.now(); this.drone.size = ''; }
      this.droneUp = up;
      if (up && !this.drone.running) this.drone.start();
      if (!up && this.drone.running && Date.now() - this.drone.frameAt > 5000) this.drone.stop();
    }
    this.updateDroneState(Date.now());
    // The Facebook address: at the start, every 30 s (if Facebook ended the
    // live video itself, relay_target makes a new one and the encoder moves
    // to it), and before retrying a failing encoder.
    // The Facebook addresses: at the start, every 30 s (if Facebook ended a
    // live video itself, relay_targets makes a new one and the encoder
    // moves to it), and before retrying a failing encoder.
    // With none yet (Facebook busy), every 10 s: the server waits longer
    // itself before asking Facebook again.
    const failing = this.split
      ? [...this.pushers.values()].some((p) => !p.up && p.attempts >= 2)
      : !this.encoder.up && this.encoder.attempts >= 2;
    const since = Date.now() - this.targetAt;
    const allSending = this.targets.length && !failing && this.output.state === 'sending';
    const due = since > (allSending ? TARGET_OK_MS : 30000) || ((!this.targets.length || failing) && since > 10000);
    if (due && !this.asking && !this.websiteOnly) this.refreshTargets();
    this.report();
    this.fans.tick().catch(() => {});
  }

  /** The drone's connection, from MediaMTX and its decoder (see the top). */
  updateDroneState(now) {
    const d = this.drone;
    let st = 'none';
    if (d) {
      const fresh = this.droneFresh;
      if (fresh) this.droneHad = true;
      const fps = d.fps();
      if (fresh) {
        if (fps !== null && fps < 20) this.weakUntil = now + 5000;
        st = now < this.weakUntil ? 'weak' : 'ready';
      } else if (this.droneUp && this.droneUpAt > d.frameAt) {
        st = now - this.droneUpAt < 10000 ? 'connecting' : 'nopicture';
      } else if (this.droneHad) {
        st = now - d.frameAt < 120000 ? 'lost' : 'gone';
      }
    }
    if (st !== this.droneState) {
      log(short(this.token), 'drone', this.droneState, '→', st);
      this.droneState = st;
    }
  }

  /** Tells the scorer's phone what viewers see: on a change, and every 20 s
   *  so the phone knows the studio is alive. */
  report(force = false) {
    if (TARGET_OVERRIDE) return;
    // Each place, by its destination id: sending, starting or failed.
    const targets = {};
    if (this.split) {
      for (const p of this.pushers.values()) if (p.target.dest) targets[p.target.dest] = p.state;
    } else this.targets.forEach((t, i) => {
      if (!t.dest) return;
      targets[t.dest] = this.failed.has(i) ? 'failed'
        : this.encoder.up && this.output.state === 'sending' ? 'sending' : 'starting';
    });
    // drone: sending | off, for apps from before the drone's states.
    const drone = this.droneFresh ? 'sending' : 'off';
    const background = this.droneView === 'full' ? 'drone' : this.bg;
    // How far the camera's picture is behind (whole seconds here, so a
    // change of a second or more is reported straight away).
    const lag = this.camera.running && this.bg === 'camera' ? Math.round(this.camera.lag / 100) / 10 : null;
    const state = JSON.stringify({ bg: background, mode: this.mode, out: this.output.state, web: this.web, targets, drone,
      dv: this.droneView, ds: this.droneState, dl: this.droneCutLost, lag: lag === null ? null : Math.round(lag) });
    const d = this.drone;
    const fps = d ? d.fps() : null;
    if (!force && state === this.reported && Date.now() - (this.reportedAt || 0) < 20000) return;
    this.reported = state;
    this.reportedAt = Date.now();
    backend.report(this.token, {
      // web: the club's live page (public_watch shows it while sending).
      // drone: whether the drone sends now; drone_view: off | full | corner.
      // drone_state: none | connecting | nopicture | ready | weak | lost | gone,
      // with the drone's fps, picture size and last picture; drone_cut_lost:
      // the cut (drone_cut_at) a drone loss ended.
      background, drone, drone_view: this.droneView, drone_state: this.droneState,
      drone_fps: fps === null ? null : Math.round(fps), drone_size: d && d.size ? d.size : null,
      drone_seen: d && d.frameAt ? new Date(d.frameAt).toISOString() : null,
      drone_cut_lost: this.droneCutLost, mode: this.mode, output: this.output.state, note: this.output.note,
      web: this.split ? this.web : this.output.state,
      lost_at: this.lostAt ? new Date(this.lostAt).toISOString() : null, targets,
      // camera_lag: seconds the camera's picture is behind (the strip waits
      // as long, see STRIP_SYNC); null while no camera picture is shown.
      camera_lag: lag,
    }).catch((e) => log(short(this.token), 'studio_report failed:', e.message));
  }

  end(why) {
    if (this.ended) return;
    this.ended = true;
    log(short(this.token), 'studio ending:', why);
    this.camera.stop();
    if (this.drone) this.drone.stop();
    this.encoder.stop();
    for (const p of this.pushers.values()) p.stop();
    this.fans.stop();
    this.web = 'idle';
    this.setOutput('idle', why);
    this.report(true);
  }
}

// ------------------------------------------------------------------ main loop

const studios = new Map();
let stopping = false;

async function links() {
  if (ONLY_TOKEN) return [ONLY_TOKEN];
  const r = await backend.links();
  return Array.isArray(r) ? r.map((x) => (typeof x === 'string' ? x : x.studio_links || x.token)).filter(Boolean) : [];
}

async function supervise() {
  let ready = new Set();
  try { ready = await mediamtxReady(); } catch (e) { log('mediamtx api:', e.message); }
  let want = null;
  try { want = new Set(await links()); } catch (e) { log('studio_links failed:', e.message); }
  if (want) {
    for (const t of want) if (!studios.has(t)) { log(short(t), 'studio starting'); studios.set(t, new Studio(t)); }
    for (const [t, s] of studios) if (!want.has(t)) s.end('Link ended');
  }
  for (const [t, s] of studios) {
    if (s.ended) { studios.delete(t); continue; }
    await s.slow(ready);
  }
}

function frameLoop() {
  const step = 1000 / FPS;
  let next = Date.now();
  let skips = 0, lagAt = Date.now();
  const run = () => {
    const now = Date.now();
    for (const s of studios.values()) {
      try { s.tick(now); } catch (e) { log(short(s.token), 'frame error:', e.stack || e.message); }
    }
    next += step;
    // Fell far behind (machine busy): skip ahead rather than rush.
    if (Date.now() - next > 500) { next = Date.now() + step; skips++; }
    // Once a minute, say so: the server is short of CPU for this many lives.
    if (now - lagAt > 60000) {
      if (skips) log(`frames fell behind ${skips} time${skips === 1 ? '' : 's'} in the last minute with ${studios.size} studio(s): the server is short of CPU`);
      // The camera's picture behind real time (the strip waits for it).
      for (const s of studios.values()) {
        if (s.camera.running && s.camera.lag >= 500) log(short(s.token), `camera picture ${(s.camera.lag / 1000).toFixed(1)} s behind; strip shown ${(s.stripDelay() / 1000).toFixed(1)} s later to match`);
      }
      skips = 0; lagAt = now;
    }
    setTimeout(run, Math.max(0, next - Date.now()));
  };
  run();
}

function main() {
  if (!['supabase', 'api'].includes(RELAY_BACKEND)) { log(`RELAY_BACKEND must be supabase or api, not ${RELAY_BACKEND}`); process.exit(1); }
  const missing = [];
  if (!TARGET_OVERRIDE) {
    const need = RELAY_BACKEND === 'api'
      ? [['API_URL', API_URL], ['RELAY_SECRET', RELAY_SECRET]]
      : [['SUPABASE_URL', SUPABASE_URL], ['SUPABASE_KEY', SUPABASE_KEY], ['RELAY_SECRET', RELAY_SECRET]];
    for (const [k, v] of need) if (!v) missing.push(k);
  }
  if (missing.length) { log('missing settings:', missing.join(', ')); process.exit(1); }
  log(`studio: backend ${RELAY_BACKEND === 'api' ? `API (${API_URL})` : 'Supabase'}`);
  log(`studio: ${W}x${H} ${FPS} fps, ${VIDEO_KBPS}k ${X264_PRESET}, keyframe ${KEYINT_S}s, hold ${HOLD_MS} ms`);
  frameLoop();
  const feeds = async () => {
    try { await Promise.all([...studios.values()].map((s) => s.pullFeed())); } catch (e) { log('feeds:', e.stack || e.message); }
    setTimeout(feeds, FEED_MS);
  };
  feeds();
  const sup = async () => {
    try { await supervise(); } catch (e) { log('supervise:', e.stack || e.message); }
    try { fs.writeFileSync(HEARTBEAT_FILE, String(Date.now())); } catch (e) { /* healthcheck will notice */ }
    setTimeout(sup, studios.size ? BUSY_MS : IDLE_MS);
  };
  sup();
  const bye = () => {
    stopping = true;
    for (const s of studios.values()) { s.camera.stop(); if (s.drone) s.drone.stop(); s.encoder.stop(); for (const p of s.pushers.values()) p.drop(); }
    setTimeout(() => process.exit(0), 300);
  };
  process.on('SIGTERM', bye); process.on('SIGINT', bye);
}

if (require.main === module) main();
module.exports = { Studio, CameraIn, Encoder, Pusher, backend, snakeTop };
