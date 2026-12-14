#!/usr/bin/env bash
# Installs or updates the cricket stack on a server prepared by bootstrap.sh:
#   * /opt/global-proxy  Caddy, HTTPS for every domain on this server
#   * /opt/cricket-app   PostgreSQL + the NestJS API (built from backend/)
#   * /opt/cricket-relay the camera relay (only with WITH_RELAY=1)
#   * daily database backups (systemd timer)
# Run it as the login user (it uses sudo where it must), from a checkout of
# the repo:
#   API_DOMAIN=api.example.com ACME_EMAIL=you@example.com bash deploy/server/install.sh
# Later runs keep the existing .env files (and so every secret).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)

APP_DIR=${APP_DIR:-/opt/cricket-app}
PROXY_DIR=${PROXY_DIR:-/opt/global-proxy}
RELAY_DIR=${RELAY_DIR:-/opt/cricket-relay}
REPO_URL=${REPO_URL:-https://github.com/fawadeqbal/cricket-club-app.git}
BRANCH=${BRANCH:-main}
WITH_RELAY=${WITH_RELAY:-0}
PUBLIC_IP=${PUBLIC_IP:-$(curl -fsS https://ifconfig.me || curl -fsS https://api.ipify.org)}
dashed_ip=${PUBLIC_IP//./-}
# Without your own domain, sslip.io gives a free name that points at the IP.
API_DOMAIN=${API_DOMAIN:-api.$dashed_ip.sslip.io}
CAM_DOMAIN=${CAM_DOMAIN:-cam.$dashed_ip.sslip.io}
ACME_EMAIL=${ACME_EMAIL:-}

say() { printf '\n== %s\n' "$*"; }
random_hex() { od -An -N32 -tx1 /dev/urandom | tr -d ' \n'; }
command -v docker >/dev/null || { echo "Docker is missing: run sudo bash $here/bootstrap.sh first" >&2; exit 1; }
docker info >/dev/null 2>&1 || { echo "This user can't use docker yet: log out and back in after bootstrap.sh" >&2; exit 1; }
docker network inspect global-proxy >/dev/null 2>&1 || docker network create global-proxy >/dev/null

# --- source -------------------------------------------------------------
say "Source in $APP_DIR/src ($BRANCH)"
sudo mkdir -p "$APP_DIR" "$PROXY_DIR"
sudo chown "$(id -u):$(id -g)" "$APP_DIR" "$PROXY_DIR"
if [ ! -d "$APP_DIR/src/.git" ]; then
  git clone --branch "$BRANCH" "$REPO_URL" "$APP_DIR/src"
else
  git -C "$APP_DIR/src" fetch --quiet origin "$BRANCH"
  git -C "$APP_DIR/src" checkout --quiet "$BRANCH"
  git -C "$APP_DIR/src" merge --ff-only --quiet "origin/$BRANCH"
fi
src="$APP_DIR/src"
echo "at $(git -C "$src" log -1 --format='%h %s')"

# --- app .env -----------------------------------------------------------
cp "$src/deploy/server/app/docker-compose.yml" "$APP_DIR/"
mkdir -p "$APP_DIR/data/storage" "$APP_DIR/data/postgres"
# The API runs as the image's "node" user (uid 1000) and writes uploads here.
sudo chown 1000:1000 "$APP_DIR/data/storage"
cd "$APP_DIR"
if [ ! -f .env ]; then
  say "Making $APP_DIR/.env with new secrets"
  ram_mb=$(awk '/MemTotal/{print int($2/1024)}' /proc/meminfo)
  (
    umask 077
    cat > .env <<ENV
# Made by install.sh on $(date -I). Secrets: keep this file private.
POSTGRES_DB=cricket
POSTGRES_USER=cricket
POSTGRES_PASSWORD=$(random_hex)
PG_SHARED_BUFFERS=$((ram_mb / 8))MB
PG_EFFECTIVE_CACHE_SIZE=$((ram_mb * 3 / 8))MB
PG_WORK_MEM=16MB
PG_MAINTENANCE_WORK_MEM=$((ram_mb / 16))MB

LOG_LEVEL=info
JWT_ACCESS_SECRET=$(random_hex)
RELAY_SECRET=$(random_hex)
APP_PUBLIC_URL=https://$API_DOMAIN
CORS_ORIGINS=https://$API_DOMAIN
STORAGE_DRIVER=local
# "log" writes sign-in codes to the API log (docker logs cricket-api) instead
# of sending them. Fill in SMTP_* and set MAIL_DRIVER=smtp to send real email.
MAIL_DRIVER=log
SMTP_HOST=
SMTP_PORT=587
SMTP_SECURE=false
SMTP_USER=
SMTP_PASS=
MAIL_FROM=

TZ=Asia/Karachi
ENV
  )
else
  say "Keeping $APP_DIR/.env"
fi

# --- proxy --------------------------------------------------------------
say "Caddy for https://$API_DOMAIN"
cp "$src/deploy/server/proxy/docker-compose.yml" "$PROXY_DIR/"
caddyfile=$(mktemp)
if [ -n "$ACME_EMAIL" ]; then
  sed -e "s|__API_DOMAIN__|$API_DOMAIN|" -e "s|__ACME_EMAIL__|$ACME_EMAIL|" "$src/deploy/server/proxy/Caddyfile.template" > "$caddyfile"
else
  sed -e "s|__API_DOMAIN__|$API_DOMAIN|" -e '/__ACME_EMAIL__/d' "$src/deploy/server/proxy/Caddyfile.template" > "$caddyfile"
fi
if [ "$WITH_RELAY" = 1 ]; then
  sed "s|__CAM_DOMAIN__|$CAM_DOMAIN|" "$src/deploy/server/proxy/Caddyfile.relay.template" >> "$caddyfile"
fi
# Hand-added sites live in Caddyfile.local and are kept.
if [ -f "$PROXY_DIR/Caddyfile.local" ]; then cat "$PROXY_DIR/Caddyfile.local" >> "$caddyfile"; fi
docker run --rm -v "$caddyfile:/etc/caddy/Caddyfile:ro" caddy:2 caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile >/dev/null
if ! cmp -s "$caddyfile" "$PROXY_DIR/Caddyfile" 2>/dev/null; then
  # Write in place (keeps the bind-mounted file's inode) and reload.
  if [ -f "$PROXY_DIR/Caddyfile" ]; then cat "$caddyfile" > "$PROXY_DIR/Caddyfile"; else cp "$caddyfile" "$PROXY_DIR/Caddyfile"; fi
  changed=1
fi
rm -f "$caddyfile"
(cd "$PROXY_DIR" && docker compose up -d)
if [ "${changed:-0}" = 1 ]; then
  docker exec global-caddy caddy reload --config /etc/caddy/Caddyfile --adapter caddyfile || true
fi

# --- database + API -----------------------------------------------------
say "PostgreSQL"
docker compose up -d postgres
if [ -f "$src/backend/Dockerfile" ]; then
  say "NestJS API: build, migrate, start"
  docker compose build api
  docker compose run --rm migrate
  docker compose up -d api
else
  echo "No backend/Dockerfile in $BRANCH yet: Postgres is up, the API starts on the next run after backend/ is merged."
fi

# --- relay --------------------------------------------------------------
if [ "$WITH_RELAY" = 1 ]; then
  say "Camera relay"
  # The relay that still talks to Supabase must not run here as well as on
  # the current relay server: both would pick up the same live matches.
  if grep -q 'SUPABASE_URL' "$src/relay/worker/relay.py" && [ -z "${SUPABASE_KEY:-}" ] && [ ! -f "$RELAY_DIR/.env" ]; then
    echo "This relay version still talks to Supabase. Skipping it until the relay is moved to the NestJS API" >&2
    echo "(or run with SUPABASE_KEY=sb_secret_... if you really mean to move the live relay here)." >&2
  else
    if [ ! -f "$RELAY_DIR/.env" ] && ! grep -q 'SUPABASE_URL' "$src/relay/worker/relay.py"; then
      sudo mkdir -p "$RELAY_DIR" && sudo chown "$(id -u):$(id -g)" "$RELAY_DIR"
      relay_secret=$(grep '^RELAY_SECRET=' "$APP_DIR/.env" | cut -d= -f2-)
      ( umask 077; printf 'RELAY_SECRET=%s\nAPI_URL=https://%s\nVIDEO_MODE=x264\nX264_PRESET=superfast\nVIDEO_KBPS=2500\n' \
          "$relay_secret" "$API_DOMAIN" > "$RELAY_DIR/.env" )
    fi
    RELAY_DIR="$RELAY_DIR" PUBLIC_IP="$PUBLIC_IP" bash "$src/relay/install.sh"
  fi
fi

# --- backups ------------------------------------------------------------
say "Daily database backups"
sudo install -m 0755 "$src/deploy/server/backup/pg-backup.sh" /usr/local/bin/cricket-pg-backup
sudo install -m 0755 "$src/deploy/server/backup/pg-restore.sh" /usr/local/bin/cricket-pg-restore
sudo install -m 0644 "$src/deploy/server/systemd/cricket-backup.service" /etc/systemd/system/
sudo install -m 0644 "$src/deploy/server/systemd/cricket-backup.timer" /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now cricket-backup.timer >/dev/null
systemctl list-timers cricket-backup.timer --no-pager | sed -n '1,2p'

say "Status"
docker compose ps
(cd "$PROXY_DIR" && docker compose ps)
echo
echo "API:      https://$API_DOMAIN  (health: https://$API_DOMAIN/health)"
if [ "$WITH_RELAY" = 1 ]; then echo "Relay:    https://$CAM_DOMAIN  rtmp://$CAM_DOMAIN/live/<drone key>"; fi
echo "Database: ssh -L 5432:127.0.0.1:5432 <user>@$PUBLIC_IP, then connect to localhost:5432"
echo "Public IP: $PUBLIC_IP"
