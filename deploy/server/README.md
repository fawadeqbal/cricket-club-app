# Server setup (Oracle Cloud)

One VM runs the whole self-hosted stack: the NestJS API (`backend/`), its
PostgreSQL, and the camera relay (`relay/`). Everything runs in Docker, so a
new server is three commands, and a rebuild is the same three commands plus a
database restore.

```
                 ┌──────────────────────── Oracle VM (Ubuntu 24.04, ARM) ────────────────────────┐
 app, admin,     │  :443  Caddy (global-caddy) ── api.<domain> ──▶ cricket-api :3000 ──▶ cricket-postgres
 website ──HTTPS─┼──▶     automatic HTTPS        └ cam.<domain> ──▶ relay MediaMTX :8889 (WHIP/WHEP)   │
 camera page ────┼──▶ :8189 udp/tcp  WebRTC video ─────────────▶ relay MediaMTX ──▶ studio ──▶ Facebook
 drone, phone ───┼──▶ :1935 tcp      RTMP ──────────────────────▶ relay MediaMTX                       │
                 │  Postgres: private network only (+127.0.0.1:5432 for SSH tunnels)                  │
                 │  03:30 nightly: pg_dump ──▶ /var/backups/cricket (──▶ Object Storage, optional)    │
                 └────────────────────────────────────────────────────────────────────────────────┘
```

| Folder on the server | What | Made by |
| --- | --- | --- |
| `/opt/global-proxy` | Caddy, HTTPS for every domain | `install.sh` |
| `/opt/cricket-app` | Postgres, API, `.env` with secrets, `data/` | `install.sh` |
| `/opt/cricket-app/src` | checkout of this repo the API is built from | `install.sh` |
| `/opt/cricket-relay` | camera relay | `relay/install.sh` (via `WITH_RELAY=1`) |
| `/var/backups/cricket` | nightly database and file backups | `cricket-backup.timer` |

## 1. Create the VM (Oracle Cloud console)

Always Free limits (Dec 2026): Ampere A1 is **2 OCPUs and 12 GB RAM** in
total, 200 GB of block storage, 20 GB of Object Storage, 10 TB a month out.

**Quickest way: `oci-launch.sh` from Cloud Shell.** Oracle often answers
"Out of capacity" for the free Ampere shape. In the console open
Developer tools → Cloud Shell and run:

```
curl -fsSLO https://raw.githubusercontent.com/fawadeqbal/cricket-club-app/main/deploy/server/oci-launch.sh
SSH_KEY='ssh-rsa AAAA... your public key' bash oci-launch.sh
```

It makes the network (`cricket-vcn`, internet gateway, the ports below,
public subnet `cricket-public`), then asks for the instance every minute,
alternating 2 OCPU/12 GB and 1 OCPU/6 GB, until Oracle has room. The new
VM runs `cloud-init.sh` on first boot, which does step 3 by itself. It's
safe to run again: it reuses what exists. Grow a half-size VM later in
Instance → Edit → Shape.

By hand instead:

1. **Compute → Instances → Create instance**
   * Image: **Canonical Ubuntu 24.04** (the aarch64 one is picked with the shape)
   * Shape: **Ampere → VM.Standard.A1.Flex, 2 OCPUs, 12 GB**
   * Networking: a VCN with a **public subnet**, and **Assign a public IPv4 address**
   * SSH keys: **Generate a key pair** and download the private key (keep it safe), or paste your own public key
   * Boot volume: **Specify a custom size** at the default 10 VPU (Balanced); higher VPU settings are
     billed. The free 200 GB counts every boot volume: **150 GB** if you keep a free Micro VM (47 GB)
     as well, **200 GB** if this is your only VM
   * Advanced options → Management → Paste cloud-init script: the contents of `cloud-init.sh`, so the
     first boot runs the setup (step 3) by itself
2. Optional but recommended: **Reserve the public IP** (Networking → IP management →
   Reserved public IPs) and attach it to the VM, so the address survives a rebuild.
3. **Open the ports in the VCN security list** (Networking → Virtual cloud networks →
   your VCN → Security → the subnet's security list → Add Ingress Rules), source `0.0.0.0/0`:

   | Protocol | Port | For |
   | --- | --- | --- |
   | TCP | 22 | SSH (already there) |
   | TCP | 80 | HTTPS certificates (Let's Encrypt) and redirect to 443 |
   | TCP | 443 | API, relay signalling, website |
   | UDP | 443 | HTTP/3 |
   | TCP | 1935 | RTMP: drones and the scorer's phone |
   | UDP | 8189 | WebRTC video from the camera page |
   | TCP | 8189 | WebRTC video, fallback |

   Never open 5432 (Postgres) or 9997 (MediaMTX API). Use an SSH tunnel for the database.

## 2. Point the domain (optional)

Without a domain, `install.sh` uses free sslip.io names that already point at
the IP (`api.1-2-3-4.sslip.io`, `cam.1-2-3-4.sslip.io`). With your own domain,
add two **A records** to the VM's public IP first, `api.<domain>` and
`cam.<domain>`, and wait until `nslookup api.<domain>` answers the IP, so
Caddy can get the certificates.

## 3. Set up the server

SSH in (`ubuntu` on Ubuntu images, `opc` on Oracle Linux):

```
ssh -i ~/.ssh/oracle.key ubuntu@<public ip>
git clone https://github.com/fawadeqbal/cricket-club-app.git ~/cricket-club-app
sudo bash ~/cricket-club-app/deploy/server/bootstrap.sh
exit                                   # log in again so docker works without sudo
```

`bootstrap.sh` updates the OS and turns on automatic security updates,
installs Docker, adds 4 GB of swap, sets the time zone (Asia/Karachi), opens
80, 443, 1935 and 8189 in the host firewall (Oracle's Ubuntu image blocks
everything but SSH in iptables, on top of the security list), turns off SSH
password logins and starts fail2ban. It is safe to run again.

```
ssh -i ~/.ssh/oracle.key ubuntu@<public ip>
API_DOMAIN=api.<domain> ACME_EMAIL=<your email> bash ~/cricket-club-app/deploy/server/install.sh
```

`install.sh` checks the repo out in `/opt/cricket-app/src`, makes
`/opt/cricket-app/.env` with new random secrets (Postgres password,
`JWT_ACCESS_SECRET`, `RELAY_SECRET`) and Postgres settings sized from the
RAM, starts Caddy, Postgres and (once `backend/` is on the branch) builds the
API, runs its migrations and starts it, then installs the nightly backup.
Run it again any time: it keeps the `.env`.

Options (environment variables):

| Variable | Default | |
| --- | --- | --- |
| `API_DOMAIN` | `api.<ip>.sslip.io` | the API's address |
| `CAM_DOMAIN` | `cam.<ip>.sslip.io` | the relay's address (with `WITH_RELAY=1`) |
| `ACME_EMAIL` | none | Let's Encrypt expiry notices |
| `BRANCH` | `main` | branch to build from |
| `WITH_RELAY` | `0` | also install the camera relay |

Then fill in what only you know in `/opt/cricket-app/.env` and apply it with
`cd /opt/cricket-app && docker compose up -d api`:

- Email: `SMTP_HOST`, `SMTP_PORT`, `SMTP_USER`, `SMTP_PASS`, `MAIL_FROM`, then
  `MAIL_DRIVER=smtp`. Until then the API writes sign-in codes to its log
  (`docker logs cricket-api`) instead of sending them.
- `CORS_ORIGINS`: the admin panel and website addresses, comma separated.

The full list of the API's settings is in `backend/.env.example`. The compose
file sets `TRUST_PROXY=1` (Caddy is the one proxy in front), so the API sees
each visitor's real address for rate limits and sign-in history.

### The camera relay

The relay in `relay/` still talks to Supabase today, and the current relay
server serves the live app. Installing that version here too would make two
relays pick up the same matches, so `install.sh` skips it until the relay
uses the NestJS API. Once it does:

```
WITH_RELAY=1 bash /opt/cricket-app/src/deploy/server/install.sh
```

It shares `RELAY_SECRET` with the API, adds `cam.<domain>` to Caddy and runs
`relay/install.sh`. Pin MediaMTX with `MEDIAMTX_VERSION=1.x.y` in
`/opt/cricket-relay/.env` (see `relay/README.md`).

## 4. Shipping updates

```
bash /opt/cricket-app/src/deploy/server/deploy.sh               # main
BRANCH=some-branch bash /opt/cricket-app/src/deploy/server/deploy.sh
WITH_RELAY=1 bash /opt/cricket-app/src/deploy/server/deploy.sh  # relay too
```

It pulls, takes a database backup, builds the API, runs migrations, restarts
the API (a few seconds of downtime) and waits until it is healthy.

The API image is built on the server. Node sizes its heap from the RAM, which
on a 1 GB machine can be too small for the TypeScript build, so the build gets
a 2 GB heap (`API_BUILD_HEAP_MB=2048` in `.env` changes it). On the 1 GB
server that comes from swap and the build takes several minutes; on the 12 GB
Ampere server it takes about a minute.

## 5. Backups

Every night at 03:30 (server time) `cricket-pg-backup` writes a compressed
`pg_dump` to `/var/backups/cricket`, checks that it can be read back, saves the
uploaded files as a `.tar.gz`, and keeps 14 days.

```
sudo cricket-pg-backup                    # back up now
sudo cricket-pg-restore                   # list backups
sudo cricket-pg-restore /var/backups/cricket/cricket-2026-12-14_0330.dump
systemctl list-timers cricket-backup.timer
```

A backup on the same disk doesn't survive losing the VM. To keep copies in
Oracle Object Storage (20 GB free):

1. Console: **Storage → Buckets → Create bucket** `cricket-backups` (private).
2. Your profile → **Customer secret keys → Generate** (an S3-style access key and secret).
3. On the server, `sudo rclone config create oci s3 provider=Other env_auth=false
   access_key_id=<key> secret_access_key=<secret>
   endpoint=https://<namespace>.compat.objectstorage.<region>.oraclecloud.com`
   (namespace: Tenancy details → Object storage namespace).
4. `echo 'BACKUP_REMOTE=oci:cricket-backups' | sudo tee /opt/cricket-app/backup.env`
5. `sudo cricket-pg-backup` and check the bucket. Remote copies are kept 30 days
   (`REMOTE_KEEP_DAYS`).

Also turn on **boot volume backups** (Block Storage → Boot volumes → your
volume → Backup policies → Bronze) for a whole-disk copy; five are free.

## Checking it

```
cd /opt/cricket-app && docker compose ps          # postgres and api show (healthy)
docker logs -f --tail 100 cricket-api
docker logs -f --tail 100 global-caddy            # certificates, proxy errors
curl -s https://api.<domain>/health
curl -s https://api.<domain>/health/ready          # also checks Postgres
```

Database from your PC (nothing is opened to the internet):

```
ssh -i ~/.ssh/oracle.key -L 5432:127.0.0.1:5432 ubuntu@<public ip>
# then connect to localhost:5432, user and database from /opt/cricket-app/.env
```

## Rebuilding on a new server

1. Create the VM and security list (step 1), reuse the reserved IP if you have one.
2. Run `bootstrap.sh` (step 3).
3. Before `install.sh`, put the old `/opt/cricket-app/.env` back (from the old
   server or your password manager), so logins and the relay secret stay valid:
   `sudo mkdir -p /opt/cricket-app && sudo chown $USER /opt/cricket-app`, copy it in, `chmod 600`.
4. Run `install.sh` (step 3).
5. Copy the latest dump over and `sudo cricket-pg-restore <file>`.
