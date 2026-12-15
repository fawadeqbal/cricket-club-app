# Camera relay

Lets anyone film a match from a web page (`/cam/#<token>`), the scorer's own
phone, or a drone. The studio draws the strip on the picture and sends it to
the club website and Facebook: one path for every camera.

```
camera page ──WebRTC (WHIP)──┐
scorer's phone ──RTMP :1935──┼─▶ MediaMTX cam_<token> ──RTSP──▶ studio ──▶ website and Facebook
drone ──RTMP :1935───────────┘   (live/<drone key>)
                worker: who may publish (relay_check, drone_check), and drops ended links
```

* **mediamtx** takes the camera page's WebRTC. Signalling (`POST /cam_<token>/whip`)
  comes through the server's Caddy on 443; media goes straight to port 8189
  (UDP, with TCP as a fallback).
* **worker** (`worker/relay.py`) answers MediaMTX's auth calls (a page or the
  scorer's phone may publish while Supabase's `relay_check(token, key)` says
  yes) and every 10 s drops a camera whose link ended. It sends nothing
  itself: the studio is the one path to the website and Facebook.
* The relay secret lives only in `/opt/cricket-relay/.env`. Supabase keeps its
  SHA-256 in `relay_private.config`, with the relay's https address, which the
  camera page gets from `camera_join()`.

## Studio (always-on stream)

With the studio on, the camera page sends only the picture, and
`studio/studio.js` owns the stream to Facebook from the first time a link's
camera goes live until the link ends:

```
camera page ─WebRTC─▶ MediaMTX ─RTSP─▶ camera decoder ─raw frames─▶ studio (30 fps mixer) ─▶ encoder ─RTMPS─▶ Facebook
                                                                       ▲
                                     Supabase studio_feed(): strip, cards, fans, background choice
```

* Each frame it draws the background (camera picture; the last picture held
  for up to 15 s after the camera drops; or the club background with a big
  scoreboard), then the strip, cards and moments with the same `strip.js` the
  camera page uses, then a small status note.
* The encoder gets frames and sound every 33 ms whatever the camera does, so
  Facebook keeps one live video through camera drops. Only the encoder's own
  failure restarts it (straight away, then every 2 s), on the same video.
* The scorer's choice in `live_cameras.background` (auto, camera, score)
  forces the camera or the score screen. What the studio shows goes back in
  `live_cameras.studio`, at least every 20 s.
* `live_cameras.on_air_at` (the app's Go live) starts the stream before any
  camera joins: "Starting soon", then the score screen.
* The scorer's `live_cameras.note` ("Rain delay, back at 4:30") shows at the
  top of the score screen.
* At the innings break and the result, the card takes the screen and the
  camera goes small, top left.
* Known cameras: a link the app makes is secure. The camera page keeps a
  random device key and sends it with the WHIP request (`?key=`); the worker
  lets it publish only if `relay_check(token, key)` says that device is
  allowed (paired by the app's QR, or approved by the scorer). Every 10 s the
  worker checks each camera on air again and kicks one whose link ended or
  whose device the scorer removed.
* Website first: the encoder publishes the finished picture (with Opus
  sound) only to MediaMTX as `watch_<first 16 hex of sha256(token)>`, from
  Go live on, whether or not Facebook has given an address. Anyone may play
  it over WebRTC (WHEP) through the same Caddy address. The public match
  page asks `public_watch(code)` every 15 s and plays it while
  `live_cameras.studio.web` is `sending`, about a second behind the ground.
* Facebook copies from it: one small ffmpeg per place (page or profile)
  reads `watch_<id>` back over RTSP and sends it to Facebook (picture as it
  is, sound as AAC). The studio asks `relay_targets(token, secret)` for
  every Facebook address (main first; the server makes each place's live
  video and leaves out one Facebook won't let go live yet or that is busy).
  A place that fails (rate limit, timeout, ended video) is tried again on
  its own after 3 s, then 5, 10, 20, 30, then every minute, or straight
  away when the scorer taps Retry (`live_cameras.retry_at`). It never stops
  the website stream or the other places. Each place's state goes back in
  `live_cameras.studio.targets` (sending, starting, failed).
* Facebook's request limits ((#4) and friends): the server waits 2, 4, 8,
  then 15 minutes before asking Facebook for a new live video again, checks
  a running one at most every 90 s, and pauses viewer and comment reading
  for 5 minutes. The website live is not affected.
* `WATCH=0` in `.env` turns the website stream off; the encoder then sends
  to Facebook itself through ffmpeg's tee muxer, as before (the main place
  stops the encoder if it fails; another is brought back after a minute,
  then 2, 4 ... up to 10 minutes). A server without `relay_targets` gets
  the main place only, from `relay_target`.
* One scorer's phone at a time writes the strip, through `camera_direct()`.
  Another scorer's phone is view only until it takes over, or until the
  director's phone has been quiet for a minute.
* The scorer's own phone films the same way as any camera: the app makes a
  camera link, registers itself as its camera (`camera_self()`), and sends
  RTMP to `rtmp://<relay host>/cam_<token>?key=<device key>`. While the
  phone is away (app closed, no internet), the studio shows the score screen
  on the same live, as it does for any camera.
* The studio is always on: `studio_links()` no longer looks at
  `relay_private.config.studio`.

## Drone

A drone (or any app that streams RTMP) is a second picture for a link:

```
DJI Fly ──RTMP :1935──▶ MediaMTX live/<drone key> ──RTSP──▶ studio (drone decoder) ─▶ mixer
```

* Each link has its own `live_cameras.drone_key`; the app shows
  `rtmp://<relay host>/live/<drone key>` from `drone_address()`. The worker
  lets a drone publish only over RTMP and only while `drone_check(key)` says
  the link is in use, and kicks it within 10 s of the link ending.
* The scorer cuts to it with `drone_show` (full or corner) and `drone_until`.
  The studio shows the drone full screen (in the corner at the break or
  result card), or the drone small in the top left over the ground camera,
  then goes back when the time is up, the scorer taps Back, or no drone
  frame came for `STALL_MS`. The ground camera's sound stays on throughout.
* The studio reports `studio.drone` (sending | off) and
  `studio.drone_view` (off | full | corner); the app's Drone button shows
  only while the drone sends.
* The drone's connection goes back in `studio.drone_state`, with
  `drone_fps` (measured from the source), `drone_size` and `drone_seen`:
  `none` (nothing yet), `connecting` (RTMP up, no picture, up to 10 s),
  `nopicture` (connected 10 s, still no picture), `ready` (20 fps or more),
  `weak` (under 20 fps; back to ready after 5 s steady), `lost` (no picture
  for `STALL_MS`, waits for a reconnect) and `gone` (lost 2 minutes).
  `drone: sending | off` stays for apps from before.
* Each cut has its own `drone_cut_at` (the app sets it; a swap between full
  and corner keeps it). A drone lost on screen ends that cut for good: the
  studio reports it in `studio.drone_cut_lost`, the app tells the scorer, and
  the drone doesn't come back on by itself when it reconnects.
* Studio only: a link with the studio off, or a phone that streams itself,
  has no drone.
* Open 1935/tcp once, in firewalld and the Oracle VCN security list:
  ```
  sudo firewall-cmd --permanent --add-port=1935/tcp && sudo firewall-cmd --reload
  ```

CPU priority: on a server shared with other apps (pingcrood-server runs the
API, Postgres and other apps too) the studio has `cpu_shares` 8192 and
MediaMTX 4096 against Docker's default 1024, so when the CPU is full the live
video gets it first. Change with `STUDIO_CPU_SHARES` / `RELAY_CPU_SHARES` in
`.env`. On a running server the same takes effect without a restart:
`docker update --cpu-shares 8192 cricket-relay-studio` (and 4096 for
`cricket-relay-mediamtx`).

Settings in `.env` (all optional): `FEED_MS` (500, how often it reads the
score), `FPS` (30), `VIDEO_KBPS` (2500),
`X264_PRESET` (veryfast), `KEYINT_S` (2, Facebook wants 2 to 4), `HOLD_MS`
(15000), `STALL_MS` (1500).

Testing it on a laptop without Supabase or Facebook: run MediaMTX, publish a
test camera to `cam_ABCDEFGHJK` over RTSP, and start the studio with
`ONLY_TOKEN=ABCDEFGHJK TARGET_OVERRIDE=/tmp/out.mkv FEED_FILE=feed.json`
(feed.json = a `studio_feed()` answer). Stop and start the test camera and
look at /tmp/out.mkv. Several places: separate them with `|`, as in
`TARGET_OVERRIDE="/tmp/a.mkv|/tmp/b.mkv|rtmp://127.0.0.1:9/x"` (the last
one fails and is tried again on its own while the others and the website
stream go on). `TARGET_OVERRIDE=none` tests a live with no Facebook at all:
`watch_<id>` must still be published.

## Accounts (Facebook calls)

The `accounts` container is the only part that calls Facebook's Graph API
for the relay's work: making, checking and ending videos, reading viewers and
comments, posting the first comment. Supabase queues each call in
`fb_private.jobs`; the service takes them with `accounts_claim`, adds the
page's token, calls Facebook and hands the answer back with `accounts_done`,
and Supabase finishes the step.

While the service is down for more than 30 s, Supabase makes the calls
itself as before, so a stopped container never strands a live. Its log shows
only calls Facebook refused:

    docker logs --tail 50 cricket-relay-accounts

## Backend: Supabase or the new API

The worker, studio and accounts service talk to one backend, picked in
`.env` by `RELAY_BACKEND`:

| `RELAY_BACKEND` | What they call | Settings it needs |
| --- | --- | --- |
| `supabase` (the default, also when unset) | the Supabase RPCs (`relay_check`, `studio_feed`, `accounts_claim` ...) | `SUPABASE_URL`, `SUPABASE_KEY`, `RELAY_SECRET` |
| `api` | the NestJS backend (`backend/`) at `API_URL`, under `/v1/relay/*`, with `RELAY_SECRET` sent as `x-relay-secret` | `API_URL`, `RELAY_SECRET` |

Each call has the same answer from either backend (see
`backend/docs/legacy-api-surface.md` and the `live` and `facebook` module
READMEs for the mapping), so nothing else changes. The API must have the
same `RELAY_SECRET` in its own environment, or every call gets 401.

To switch a server, one command on the server (install.sh copies it to
`/opt/cricket-relay`):

```
bash /opt/cricket-relay/switch-backend.sh api https://api.example.com   # to the API (address without /v1)
bash /opt/cricket-relay/switch-backend.sh supabase                      # back to Supabase
bash /opt/cricket-relay/switch-backend.sh status                        # which one is in use
bash /opt/cricket-relay/switch-backend.sh check https://api.example.com # only the pre-check, changes nothing
```

It sets `RELAY_BACKEND` (and `API_URL`) in `.env` and restarts the worker,
studio and accounts service. Before switching to the API it checks that the
API answers `/v1/relay/studio/links` with this relay's secret, and refuses
to switch if not, so a wrong address or secret can't take the relay off the
air. Each container logs the backend it uses when it starts
(`backend: API (...)`). The Supabase settings stay in `.env`, so switching
back needs nothing else.

## Install or update (on the server)

```
SUPABASE_KEY=sb_secret_... bash install.sh   # first install: copies to /opt/cricket-relay, builds, starts
bash install.sh                              # updates keep the existing .env
PULL_MEDIAMTX=1 bash install.sh              # also pulls the MediaMTX image (after changing MEDIAMTX_VERSION)
```

The relay needs the project's secret key (`sb_secret_...`): the relay
functions are only granted to `service_role`. install.sh refuses to make a
`.env` with the publishable key, and warns when an existing one has it.
Pin MediaMTX by adding `MEDIAMTX_VERSION=1.x.y` (the version you tested) to
`.env`; without it the image is `:latest`, and install.sh only pulls it with
`PULL_MEDIAMTX=1`.

It prints the public IP and the SHA-256 of the relay secret. Then, once:

1. Save the relay in Supabase (SQL editor or MCP):
   ```sql
   insert into relay_private.config (id, url, secret_hash)
   values (1, 'https://cam.145-241-156-60.sslip.io', '<sha256 from install.sh>')
   on conflict (id) do update set url = excluded.url, secret_hash = excluded.secret_hash, updated_at = now();
   ```
2. Add `Caddyfile.snippet` to `/opt/global-proxy/Caddyfile` (append, which keeps
   the bind-mounted file's inode), then validate and reload:
   ```
   docker exec global-caddy caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile
   docker exec global-caddy caddy reload --config /etc/caddy/Caddyfile --adapter caddyfile
   ```
3. Open 8189 (TCP and UDP) and 1935 (TCP, drones and the scorer's phone) in firewalld and in the Oracle VCN security list (ingress):
   ```
   sudo firewall-cmd --permanent --add-port=8189/udp --add-port=8189/tcp --add-port=1935/tcp && sudo firewall-cmd --reload
   ```

## Checking it

```
docker compose -f /opt/cricket-relay/docker-compose.yml ps   # worker and studio show (healthy)
docker logs -f cricket-relay-worker     # publish ok/refused, links dropped
docker logs -f cricket-relay-mediamtx
curl -si -X OPTIONS https://cam.145-241-156-60.sslip.io/cam_ABCDEFGHJK/whip   # 204 with CORS headers
```

Health: the worker's `/health` answers 503 when its guard loop
hasn't finished a pass for 60 s, and the worker exits after 120 s stuck
(`STUCK_AFTER`), so Docker restarts it. The studio touches
`/tmp/studio-heartbeat` on each supervise pass (healthcheck: under 90 s old),
and each `studio_links` call notes `relay_private.config.studio_seen_at` in
Supabase. While the studio is on, a cron job alerts the platform admins when
it hasn't been seen for 3 minutes. The studio asks Supabase every 2 s while a
link or stand-in runs and every 10 s while idle (`BUSY_MS`, `IDLE_MS`).
While every place is sending, it asks for the Facebook addresses every 2
minutes (`TARGET_OK_MS`; 30 s otherwise, 10 s while failing), since each ask
makes Supabase call Facebook. When the frame loop falls behind, the studio
logs it once a minute ("the server is short of CPU").

Reading streams and MediaMTX's API are allowed only from the relay network
(the worker reads it from its routing table at start; `TRUSTED_NETS` overrides
it, comma separated). Caddy's shared network is not trusted.

Settings in `.env`: `VIDEO_MODE=x264|copy` (copy skips re-encoding when the
camera sends H.264, but Facebook then gets the browser's irregular
keyframes), `X264_PRESET` (superfast; ultrafast for less CPU),
`VIDEO_KBPS` (2500).
