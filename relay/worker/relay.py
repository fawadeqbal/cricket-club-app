"""Cricket camera relay worker.

Two jobs, both small:

1. Answers MediaMTX's auth calls (POST /auth). A camera page may publish
   WebRTC to cam_<token> while Supabase says the token is usable. Reading and
   the API are only allowed from the private Docker network (this worker).

2. Every 10 s, drops a camera or drone whose link ended or whose device was
   removed in Manage.

The studio (relay/studio) is the one path to the website and Facebook: it
reads each camera, draws the strip and sends the finished picture on. A
camera page publishes WebRTC to cam_<token>; the scorer's own phone publishes
RTMP there (rtmp://<server>/cam_<token>?key=<device key>); a drone publishes
RTMP to live/<drone key>.

Only the Python standard library is used.
"""

import ipaddress
import json
import os
import re
import signal
import sys
import threading
import time
import urllib.error
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs

SUPABASE_URL = os.environ.get("SUPABASE_URL", "").rstrip("/")
SUPABASE_KEY = os.environ.get("SUPABASE_KEY", "")
API = os.environ.get("MEDIAMTX_API", "http://cricket-relay-mediamtx:9997").rstrip("/")
PORT = int(os.environ.get("PORT", "9000"))

NAME = re.compile(r"^cam_([0-9A-Z]{10})$")
WATCH = re.compile(r"^watch_[0-9a-f]{16}$")
# A drone streams RTMP to live/<drone key> (the key is per camera link).
DRONE = re.compile(r"^live/([a-z0-9]{16})$")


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
        # The camera page sends WebRTC; the scorer's own phone sends RTMP.
        if not m or (body.get("protocol") or "webrtc") not in ("webrtc", "rtmp"):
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
            late = stale()
            if late:
                return self._send(503, "stuck: " + ", ".join(late))
            return self._send(200, "ok")
        self._send(404)


# ------------------------------------------------------------------ guard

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


# ------------------------------------------------------------------ heartbeat
#
# Each loop notes when it last finished a pass. /health answers 503 when one
# is late, and the watchdog ends the process when one is very late, so Docker
# (restart: unless-stopped) starts a fresh worker instead of one that only
# answers auth calls while nothing guards the cameras.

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
    """Every 10 s: each camera on air must still be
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
            keys.pop(token, None)
    return 10


def main():
    missing = [k for k, v in (("SUPABASE_URL", SUPABASE_URL), ("SUPABASE_KEY", SUPABASE_KEY)) if not v]
    if missing:
        log("missing settings:", ", ".join(missing))
        sys.exit(1)
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
    TRUSTED[:] = trusted_networks()
    if TRUSTED:
        log("reading and the API allowed from", ", ".join(map(str, TRUSTED)))
    else:
        log("relay network unknown: reading and the API allowed from any private address")
    threading.Thread(target=forever, args=("guard", guard_once), daemon=True).start()
    threading.Thread(target=watchdog, daemon=True).start()
    log(f"relay worker on :{PORT}: auth and guard (the studio sends to the website and Facebook)")
    ThreadingHTTPServer(("0.0.0.0", PORT), Handler).serve_forever()


if __name__ == "__main__":
    main()
