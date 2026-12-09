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
# The publishable key ships in every app and web page; it isn't a secret.
SUPABASE_KEY=${SUPABASE_KEY:-sb_publishable_3KkDPIyl2xNjgRjXmziLzg_2jvMMtvT}

random_hex() { od -An -N32 -tx1 /dev/urandom | tr -d ' \n'; }

sudo mkdir -p "$DIR"
sudo chown "$(id -u):$(id -g)" "$DIR"
mkdir -p "$DIR/worker" "$DIR/studio"
cp "$here/docker-compose.yml" "$DIR/"
cp "$here/worker/Dockerfile" "$here/worker/relay.py" "$DIR/worker/"
cp "$here/studio/Dockerfile" "$here/studio/package.json" "$here/studio/studio.js" "$DIR/studio/"
cp "$here/../web_public/pub/strip.js" "$DIR/studio/"
old_mtx=$(sha256sum "$DIR/mediamtx.yml" 2>/dev/null | cut -d' ' -f1 || true)
sed "s/__PUBLIC_IP__/$PUBLIC_IP/" "$here/mediamtx.yml" > "$DIR/mediamtx.yml"
new_mtx=$(sha256sum "$DIR/mediamtx.yml" | cut -d' ' -f1)
cd "$DIR"
if [ ! -f .env ]; then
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
docker compose pull mediamtx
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
