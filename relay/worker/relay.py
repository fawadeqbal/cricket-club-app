"""Cricket camera relay worker.

Two jobs, both small:

1. Answers MediaMTX's auth calls (POST /auth). A camera page may publish
   WebRTC to cam_<token> while Supabase says the token is usable. Reading and
   the API are only allowed from the private Docker network (this worker).

2. Watches MediaMTX for cameras that are on air and runs one ffmpeg per camera
   that reads it over RTSP and sends it to Facebook over RTMPS. The Facebook
   address (with the stream key) comes from Supabase's relay_target(), which
   needs RELAY_SECRET, so the camera page never sees the key. Whether Facebook
   is taking the video goes back to Supabase through relay_report(), and from
   there to the camera page and the scorer's phone.

Only the Python standard library and ffmpeg are used.
"""

import ipaddress
import json
import os
import re
import signal
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.request
from collections import deque
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs

SUPABASE_URL = os.environ.get("SUPABASE_URL", "").rstrip("/")
SUPABASE_KEY = os.environ.get("SUPABASE_KEY", "")
RELAY_SECRET = os.environ.get("RELAY_SECRET", "")
API = os.environ.get("MEDIAMTX_API", "http://cricket-relay-mediamtx:9997").rstrip("/")
RTSP = os.environ.get("MEDIAMTX_RTSP", "rtsp://cricket-relay-mediamtx:8554").rstrip("/")
PORT = int(os.environ.get("PORT", "9000"))
VIDEO_MODE = os.environ.get("VIDEO_MODE", "x264")  # x264 | copy
X264_PRESET = os.environ.get("X264_PRESET", "superfast")
VIDEO_KBPS = int(os.environ.get("VIDEO_KBPS", "2500"))
FPS = int(os.environ.get("FPS", "30"))

NAME = re.compile(r"^cam_([0-9A-Z]{10})$")
WATCH = re.compile(r"^watch_[0-9a-f]{16}$")
# A drone streams RTMP to live/<drone key> (the key is per camera link).
DRONE = re.compile(r"^live/([a-z0-9]{16})$")
AUDIO = ("opus", "mpeg-4 audio", "aac", "g711", "g722", "lpcm", "mpeg-1/2 audio", "ac-3")


def log(*a):
    print(time.strftime("%H:%M:%S"), *a, flush=True)


def short(token):
    return token[:3] + "…"


# ------------------------------------------------------------------ Supabase

def rpc(fn, args, timeout=6):
    req = urllib.request.Request(
        f"{SUPABASE_URL}/rest/v1/rpc/{fn}",
        data=json.dumps(args).encode(),
        headers={"apikey": SUPABASE_KEY, "Content-Type": "application/json"},
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=timeout) as r:
        body = r.read()
        return json.loads(body) if body else None


_checks = {}  # (token, key) -> (ok, at)
_checks_lock = threading.Lock()
keys = {}  # token -> the device key its page published with


def check(token, key):
    """relay_check(): with the device key when the page sent one (secure
    links need it); the old one-argument call if Supabase doesn't know the
    two-argument one yet."""
    if key:
        try:
            return rpc("relay_check", {"p_token": token, "p_key": key}) is True
        except urllib.error.HTTPError as e:
            if e.code != 404:
                raise
    return rpc("relay_check", {"p_token": token}) is True


def token_ok(token, key=None, max_age=20):
    at = (token, key or "")
    with _checks_lock:
        hit = _checks.get(at)
    if hit and hit[0] and time.time() - hit[1] < max_age:
        return True
    try:
        ok = check(token, key)
    except Exception as e:  # Supabase down: keep a stream that was allowed going
        log("relay_check failed:", e)
        ok = bool(hit and hit[0] and time.time() - hit[1] < 300)
    with _checks_lock:
        _checks[at] = (ok, time.time())
    return ok


_drones = {}  # drone key -> (ok, at)


def drone_ok(key, max_age=20):
    """drone_check(): the key belongs to a camera link that is still usable."""
    hit = _drones.get(key)
    if hit and hit[0] and time.time() - hit[1] < max_age:
        return True
    try:
        ok = rpc("drone_check", {"p_key": key}) is True
    except Exception as e:  # Supabase down: keep a drone that was allowed going
        log("drone_check failed:", e)
        ok = bool(hit and hit[0] and time.time() - hit[1] < 300)
    _drones[key] = (ok, time.time())
    return ok


def report(token, state, note=""):
    try:
        rpc("relay_report", {"p_token": token, "p_secret": RELAY_SECRET, "p_state": state, "p_note": note})
    except Exception as e:
        log(short(token), "relay_report failed:", e)


# ------------------------------------------------------------------ auth

def route_networks(path="/proc/net/route"):
    """The networks this container is on, from its routing table. The worker
    is only on the relay network, so that is the studio's and MediaMTX's
    network, and not Caddy's shared network."""
    nets = []
    try:
        with open(path) as f:
            next(f, None)
            for line in f:
                cols = line.split()
                if len(cols) < 8 or cols[1] == "00000000":
                    continue  # the default route
                dest = ipaddress.IPv4Address(int(cols[1], 16).to_bytes(4, "little"))
                mask = ipaddress.IPv4Address(int(cols[7], 16).to_bytes(4, "little"))
                nets.append(ipaddress.ip_network(f"{dest}/{mask}", strict=False))
    except (OSError, ValueError) as e:
        log("couldn't read the routing table:", e)
    return nets


def trusted_networks():
    """TRUSTED_NETS (comma separated) if set, else the relay network. Empty
    means any private address, as before."""
    env = [n.strip() for n in os.environ.get("TRUSTED_NETS", "").split(",") if n.strip()]
    if env:
        return [ipaddress.ip_network(n, strict=False) for n in env]
    return route_networks()


TRUSTED = []


def private_ip(ip):
    try:
        a = ipaddress.ip_address((ip or "").split("%")[0])
    except ValueError:
        return False
    if a.is_loopback:
        return True
    if TRUSTED:
        return any(a in n for n in TRUSTED if n.version == a.version)
    return a.is_private


def allowed(body):
    action = body.get("action")
    path = body.get("path") or ""
    ip = body.get("ip") or ""
    proto = body.get("protocol") or ""
    # The club's live page: anyone may watch the studio's picture over WebRTC;
    # only the studio (private network) may publish it.
    if WATCH.match(path):
        if action == "read":
            return proto == "webrtc" or private_ip(ip)
        if action == "publish":
            return private_ip(ip)
        return False
    if action in ("read", "api"):
        return private_ip(ip)
    d = DRONE.match(path)
    if d:
        return action == "publish" and proto == "rtmp" and drone_ok(d.group(1))
    if action == "publish":
        m = NAME.match(path)
        if not m or (body.get("protocol") or "webrtc") != "webrtc":
            return False
        key = (parse_qs(body.get("query") or "").get("key") or [""])[0][:128]
        ok = token_ok(m.group(1), key)
        if ok:
            keys[m.group(1)] = key
        return ok
    return False


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def _send(self, code, text=""):
        data = text.encode()
        self.send_response(code)
        self.send_header("Content-Type", "text/plain")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_POST(self):
        if self.path != "/auth":
            return self._send(404)
        try:
            n = int(self.headers.get("Content-Length") or 0)
            body = json.loads(self.rfile.read(n) or b"{}")
        except Exception:
            return self._send(400)
        ok = allowed(body)
        if body.get("action") == "publish":
            log("publish", body.get("path", "")[:7] + "…", "from", body.get("ip"), "->", "ok" if ok else "refused")
        self._send(200 if ok else 401)

    def do_GET(self):
        if self.path == "/health":
            with streams_lock:
                n = len(streams)
            late = stale()
            if late:
                return self._send(503, "stuck: " + ", ".join(late))
            return self._send(200, f"ok {n}")
        self._send(404)


# ------------------------------------------------------------------ streams

class Stream:
    """One camera on air: an ffmpeg that sends it to Facebook."""

    def __init__(self, name, token):
        self.name, self.token = name, token
        self.proc = None
        self.started = 0.0
        self.attempts = 0
        self.next_try = 0.0
        self.state = None
        self.tail = deque(maxlen=12)
        self.target = None
        self.checked = time.time()

    def set_state(self, state, note=""):
        if state != self.state:
            self.state = state
            log(short(self.token), state, note)
            threading.Thread(target=report, args=(self.token, state, note), daemon=True).start()

    def clean(self, line):
        if self.target:
            line = line.replace(self.target, "rtmps://…/***")
        return re.sub(r"(rtmps?://[^\s/]+(?::\d+)?/[^\s/]+/)\S+", r"\1***", line)

    def _read(self, pipe):
        for raw in iter(pipe.readline, b""):
            line = self.clean(raw.decode(errors="replace").rstrip())
            if line:
                self.tail.append(line)

    def command(self, tracks):
        has_audio = any(t.lower().startswith(AUDIO) for t in tracks)
        is_h264 = any(t.upper() == "H264" for t in tracks)
        cmd = ["ffmpeg", "-hide_banner", "-nostdin", "-loglevel", "warning",
               "-rtsp_transport", "tcp", "-timeout", "10000000",
               "-i", f"{RTSP}/{self.name}"]
        if not has_audio:
            cmd += ["-f", "lavfi", "-i", "anullsrc=r=48000:cl=stereo"]
        cmd += ["-map", "0:v:0", "-map", "0:a:0" if has_audio else "1:a:0"]
        if VIDEO_MODE == "copy" and is_h264:
            cmd += ["-c:v", "copy"]
        else:
            cmd += ["-vf", f"scale=1280:720:force_original_aspect_ratio=decrease,"
                           f"pad=1280:720:(ow-iw)/2:(oh-ih)/2,fps={FPS},format=yuv420p",
                    "-c:v", "libx264", "-preset", X264_PRESET, "-profile:v", "high", "-level", "4.0",
                    "-b:v", f"{VIDEO_KBPS}k", "-maxrate", f"{VIDEO_KBPS}k", "-bufsize", f"{VIDEO_KBPS * 2}k",
                    "-g", str(FPS * 2), "-keyint_min", str(FPS * 2), "-sc_threshold", "0", "-threads", "2"]
        cmd += ["-c:a", "aac", "-b:a", "128k", "-ar", "48000", "-ac", "2"]
        if not has_audio:
            cmd += ["-shortest"]
        cmd += ["-f", "flv", self.target]
        return cmd

    def start(self, tracks):
        try:
            self.target = rpc("relay_target", {"p_token": self.token, "p_secret": RELAY_SECRET})
        except Exception as e:
            self.target = None
            self.fail(f"Couldn't get the Facebook address ({e})")
            return
        if not self.target:
            self.fail("No Facebook destination for this link")
            return
        self.tail.clear()
        self.proc = subprocess.Popen(self.command(tracks), stdin=subprocess.DEVNULL,
                                     stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
        threading.Thread(target=self._read, args=(self.proc.stderr,), daemon=True).start()
        self.started = time.time()
        log(short(self.token), "ffmpeg started, tracks", tracks, "attempt", self.attempts + 1)

    def fail(self, note):
        self.attempts += 1
        wait = min(2 * self.attempts, 30)
        self.next_try = time.time() + wait
        self.set_state("retrying", note)

    def stop(self):
        if self.proc and self.proc.poll() is None:
            self.proc.terminate()
            try:
                self.proc.wait(5)
            except subprocess.TimeoutExpired:
                self.proc.kill()
        self.proc = None

    def tick(self, tracks):
        if self.proc is None:
            if time.time() >= self.next_try:
                self.start(tracks)
            return
        code = self.proc.poll()
        if code is None:
            if time.time() - self.started > 8 and self.state != "sending":
                self.attempts = 0
                self.set_state("sending")
            return
        last = self.tail[-1] if self.tail else f"ffmpeg stopped ({code})"
        log(short(self.token), "ffmpeg exited", code, "|", " / ".join(list(self.tail)[-3:]))
        self.proc = None
        self.fail(last[:200])


streams = {}
streams_lock = threading.Lock()


def api_get(path):
    with urllib.request.urlopen(API + path, timeout=5) as r:
        return json.loads(r.read())


def kick(item):
    src = item.get("source") or {}
    kind = {"webRTCSession": "webrtcsessions", "rtmpConn": "rtmpconns"}.get(src.get("type"))
    if kind and src.get("id"):
        try:
            req = urllib.request.Request(f"{API}/v3/{kind}/kick/{src['id']}", method="POST")
            urllib.request.urlopen(req, timeout=5).read()
        except Exception as e:
            log("kick failed:", e)


_studio = [False, 0.0]  # on, checked at


def studio_on():
    """With the studio (relay/studio) on, it sends to Facebook and this worker
    only answers MediaMTX's auth calls. Supabase's camera_studio() says."""
    if time.time() - _studio[1] > 30:
        try:
            _studio[0] = rpc("camera_studio", {}) is True
        except Exception as e:
            log("camera_studio failed:", e)
        _studio[1] = time.time()
    return _studio[0]


dropped = set()  # paths the guard kicked off

# ------------------------------------------------------------------ heartbeat
#
# Each loop notes when it last finished a pass. /health answers 503 when one
# is late, and the watchdog ends the process when one is very late, so Docker
# (restart: unless-stopped) starts a fresh worker instead of one that only
# answers auth calls while nothing is sent to Facebook.

STUCK_AFTER = int(os.environ.get("STUCK_AFTER", "120"))
beats = {}  # loop name -> time.time() of its last finished pass


def beat(name):
    beats[name] = time.time()


def stale(limit=60):
    now = time.time()
    return [n for n, at in beats.items() if now - at > limit]


def watchdog():
    while True:
        time.sleep(15)
        late = stale(STUCK_AFTER)
        if late:
            log("loop stuck for over", STUCK_AFTER, "s:", ", ".join(late), "- exiting so Docker restarts the worker")
            os._exit(1)


def forever(name, step):
    """Runs step() again and again. An error in one pass is logged and the
    loop goes on, so one bad reply can't stop the loop for good."""
    beat(name)
    while True:
        try:
            pause = step()
        except Exception as e:
            log(f"{name} pass failed:", repr(e))
            pause = 5
        beat(name)
        time.sleep(pause)


def guard_once():
    """Every 10 s, studio on or off: each camera on air must still be
    allowed (link not ended, device not removed in Manage). One that isn't is
    kicked off MediaMTX at once."""
    try:
        items = api_get("/v3/paths/list?itemsPerPage=200").get("items") or []
    except Exception as e:
        log("mediamtx api:", e)
        return 10
    for it in items:
        d = DRONE.match(it.get("name") or "")
        if d and it.get("ready"):
            # A drone whose link ended: off at once.
            if not drone_ok(d.group(1), max_age=0):
                log("drone of an ended link kicked")
                kick(it)
            continue
        m = NAME.match(it.get("name") or "")
        if not m or not it.get("ready"):
            continue
        token = m.group(1)
        if not token_ok(token, keys.get(token), max_age=0):
            log(short(token), "not allowed any more (link ended or camera removed), dropping it")
            kick(it)
            dropped.add(it["name"])
            keys.pop(token, None)
    return 10


def supervise_once():
    if studio_on():
        dropped.clear()
        with streams_lock:
            for name in list(streams):
                s = streams.pop(name)
                s.stop()
        return 5
    try:
        items = api_get("/v3/paths/list?itemsPerPage=200").get("items") or []
    except Exception as e:
        log("mediamtx api:", e)
        return 3
    ready = {}
    for it in items:
        m = NAME.match(it.get("name") or "")
        if m and it.get("ready"):
            ready[it["name"]] = (m.group(1), it)
    with streams_lock:
        for name, (token, it) in ready.items():
            s = streams.get(name)
            if s is None:
                s = streams[name] = Stream(name, token)
            # The guard below drops a camera whose link ended or whose
            # device was removed; stop sending it too.
            if name in dropped:
                dropped.discard(name)
                s.stop()
                s.set_state("idle", "Link ended")
                del streams[name]
                continue
            tracks = [t if isinstance(t, str) else (t.get("codec") or "") for t in (it.get("tracks") or [])]
            s.tick(tracks)
        for name in [n for n in streams if n not in ready]:
            s = streams.pop(name)
            s.stop()
            s.set_state("idle", "Camera disconnected")
    return 2


def main():
    missing = [k for k, v in (("SUPABASE_URL", SUPABASE_URL), ("SUPABASE_KEY", SUPABASE_KEY),
                              ("RELAY_SECRET", RELAY_SECRET)) if not v]
    if missing:
        log("missing settings:", ", ".join(missing))
        sys.exit(1)
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
    TRUSTED[:] = trusted_networks()
    if TRUSTED:
        log("reading and the API allowed from", ", ".join(map(str, TRUSTED)))
    else:
        log("relay network unknown: reading and the API allowed from any private address")
    threading.Thread(target=forever, args=("supervise", supervise_once), daemon=True).start()
    threading.Thread(target=forever, args=("guard", guard_once), daemon=True).start()
    threading.Thread(target=watchdog, daemon=True).start()
    log(f"relay worker on :{PORT}, video {VIDEO_MODE}/{X264_PRESET} {VIDEO_KBPS}k (off while the studio is on)")
    ThreadingHTTPServer(("0.0.0.0", PORT), Handler).serve_forever()


if __name__ == "__main__":
    main()
