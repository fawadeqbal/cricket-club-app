# Camera relay

Lets anyone film a match from a web page (`/cam/#<token>`) while the scorer's
phone only scores. Browsers can only send WebRTC and Facebook only takes
RTMP(S), so this small server sits in between.

```
camera page ──WebRTC (WHIP)──▶ MediaMTX ──RTSP──▶ ffmpeg ──RTMPS──▶ Facebook
     │                              │                 ▲
     └── camera_report() ──▶ Supabase ◀── relay_check / relay_target / relay_report ── worker
```

* **mediamtx** takes the camera page's WebRTC. Signalling (`POST /cam_<token>/whip`)
  comes through the server's Caddy on 443; media goes straight to port 8189
  (UDP, with TCP as a fallback).
* **worker** (`worker/relay.py`) answers MediaMTX's auth calls (a page may
  publish while Supabase's `relay_check(token)` says yes) and runs one ffmpeg
  per camera on air. ffmpeg re-encodes to 1280×720, 30 fps, 2.5 Mbps H.264
  with a keyframe every 2 s and AAC audio, and pushes to the Facebook address
  from `relay_target(token, secret)`. The stream key never reaches the page.
* The relay secret lives only in `/opt/cricket-relay/.env`. Supabase keeps its
  SHA-256 in `relay_private.config`, with the relay's https address, which the
  camera page gets from `camera_join()`.

## Install or update (on the server)

```
bash install.sh                 # copies to /opt/cricket-relay, builds, starts
```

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
3. Open 8189 in firewalld and in the Oracle VCN security list (ingress, TCP and UDP):
   ```
   sudo firewall-cmd --permanent --add-port=8189/udp --add-port=8189/tcp && sudo firewall-cmd --reload
   ```

## Checking it

```
docker logs -f cricket-relay-worker     # publish ok/refused, ffmpeg started, sending/retrying
docker logs -f cricket-relay-mediamtx
curl -si -X OPTIONS https://cam.145-241-156-60.sslip.io/cam_ABCDEFGHJK/whip   # 204 with CORS headers
```

Settings in `.env`: `VIDEO_MODE=x264|copy` (copy skips re-encoding when the
camera sends H.264, but Facebook then gets the browser's irregular
keyframes), `X264_PRESET` (superfast; ultrafast for less CPU),
`VIDEO_KBPS` (2500).
