#!/usr/bin/env bash
# Installs or updates the cricket camera relay in /opt/cricket-relay.
#   bash install.sh
# Run it on the server from this folder. It keeps an existing .env (and so the
# relay secret). It doesn't touch Caddy or the firewall: see README.md.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
DIR=${RELAY_DIR:-/opt/cricket-relay}
PUBLIC_IP=${PUBLIC_IP:-$(curl -fsS https://ifconfig.me)}
SUPABASE_URL=${SUPABASE_URL:-https://anyrtgkbfhvmkgavyamw.supabase.co}
# The relay calls service-role-only functions (relay_check, relay_target,
# studio_*), so it needs the project's secret key (sb_secret_...), not the
# publishable key. Only asked for when .env is made: SUPABASE_KEY=... bash install.sh
SUPABASE_KEY=${SUPABASE_KEY:-}

random_hex() { od -An -N32 -tx1 /dev/urandom | tr -d ' \n'; }

sudo mkdir -p "$DIR"
sudo chown "$(id -u):$(id -g)" "$DIR"
mkdir -p "$DIR/worker" "$DIR/studio" "$DIR/accounts"
cp "$here/docker-compose.yml" "$here/switch-backend.sh" "$DIR/"
cp "$here/worker/Dockerfile" "$here/worker/relay.py" "$DIR/worker/"
cp "$here/studio/Dockerfile" "$here/studio/package.json" "$here/studio/studio.js" "$DIR/studio/"
cp "$here/../web_public/pub/strip.js" "$DIR/studio/"
cp "$here/accounts/Dockerfile" "$here/accounts/accounts.js" "$DIR/accounts/"
old_mtx=$(sha256sum "$DIR/mediamtx.yml" 2>/dev/null | cut -d' ' -f1 || true)
sed "s/__PUBLIC_IP__/$PUBLIC_IP/" "$here/mediamtx.yml" > "$DIR/mediamtx.yml"
new_mtx=$(sha256sum "$DIR/mediamtx.yml" | cut -d' ' -f1)
cd "$DIR"
if [ ! -f .env ]; then
  case "$SUPABASE_KEY" in
    sb_secret_*) ;;
    "") echo "Set SUPABASE_KEY to the project's secret key (sb_secret_...): SUPABASE_KEY=... bash install.sh" >&2; exit 1 ;;
    *) echo "SUPABASE_KEY must be the project's secret key (sb_secret_...), not the publishable key" >&2; exit 1 ;;
  esac
  (
    umask 077
    {
      echo "RELAY_SECRET=$(random_hex)"
      echo "SUPABASE_URL=$SUPABASE_URL"
      echo "SUPABASE_KEY=$SUPABASE_KEY"
      echo "VIDEO_MODE=x264"
      echo "X264_PRESET=superfast"
      echo "VIDEO_KBPS=2500"
    } > .env
  )
  echo "Made a new relay secret in $DIR/.env"
fi
if grep -q '^SUPABASE_KEY=sb_publishable_' .env; then
  echo "WARNING: $DIR/.env has the publishable key; the relay needs the secret key (sb_secret_...)." >&2
fi
# MediaMTX's version comes from MEDIAMTX_VERSION in .env (latest if unset).
# A new image is only pulled when asked: PULL_MEDIAMTX=1 bash install.sh
if ! grep -q '^MEDIAMTX_VERSION=' .env; then
  echo "Note: MEDIAMTX_VERSION isn't set in $DIR/.env, so MediaMTX runs :latest. Pin the version you tested." >&2
fi
if [ "${PULL_MEDIAMTX:-0}" = 1 ]; then
  docker compose pull mediamtx
fi
# RELAY_START=0 only builds: for a new server that takes over from a running
# relay, start it (docker compose up -d) once the old one is stopped, so two
# studios never stream the same match.
if [ "${RELAY_START:-1}" = 0 ]; then
  docker compose build
  docker compose pull -q mediamtx
  echo "Built, not started. Start it with: cd $DIR && docker compose up -d"
  exit 0
fi
docker compose up -d --build
# The settings file is mounted, so MediaMTX only reads a new one on restart
# (cameras on air reconnect by themselves within seconds).
if [ -n "$old_mtx" ] && [ "$old_mtx" != "$new_mtx" ]; then
  echo "MediaMTX settings changed, restarting it"
  docker compose restart mediamtx
fi
docker compose ps
echo "public ip: $PUBLIC_IP"
echo "relay secret sha256: $(grep '^RELAY_SECRET=' .env | cut -d= -f2- | tr -d '\n' | sha256sum | cut -d' ' -f1)"
