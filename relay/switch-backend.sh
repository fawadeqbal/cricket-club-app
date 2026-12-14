#!/usr/bin/env bash
# Switches the relay's backend and restarts the worker, studio and accounts
# service. Run it on the relay server (it edits /opt/cricket-relay/.env):
#
#   bash switch-backend.sh api https://api.example.com   # the NestJS API
#   bash switch-backend.sh api                           # API, keeping API_URL from .env
#   bash switch-backend.sh supabase                      # back to Supabase
#   bash switch-backend.sh status                        # which one is in use
#
# The API must have the same RELAY_SECRET as this .env (it checks
# x-relay-secret). Before switching to api it checks that the API answers
# with that secret, so a typo can't take the relay off the air.
set -euo pipefail
DIR=${RELAY_DIR:-/opt/cricket-relay}
ENV="$DIR/.env"
WANT=${1:-}
URL=${2:-}

[ -f "$ENV" ] || { echo "No $ENV: install the relay first (install.sh)" >&2; exit 1; }
get() { grep -E "^$1=" "$ENV" | tail -1 | cut -d= -f2- || true; }
put() {
  local k=$1 v=$2
  if grep -qE "^$k=" "$ENV"; then sed -i "s|^$k=.*|$k=$v|" "$ENV"; else echo "$k=$v" >> "$ENV"; fi
}

case "$WANT" in
  status)
    echo "backend: $(get RELAY_BACKEND || true)"; echo "API_URL: $(get API_URL)"; exit 0 ;;
  api)
    URL=${URL:-$(get API_URL)}
    URL=${URL%/}
    [ -n "$URL" ] || { echo "Give the API's address: bash switch-backend.sh api https://api.example.com" >&2; exit 1; }
    SECRET=$(get RELAY_SECRET)
    [ -n "$SECRET" ] || { echo "No RELAY_SECRET in $ENV" >&2; exit 1; }
    code=$(curl -s -o /dev/null -w '%{http_code}' -m 10 -H "x-relay-secret: $SECRET" "$URL/v1/relay/studio/links" || true)
    case "$code" in
      200) ;;
      401) echo "The API at $URL refused the relay secret: set the API's RELAY_SECRET to the one in $ENV. Not switched." >&2; exit 1 ;;
      *) echo "The API at $URL didn't answer (HTTP ${code:-none}). Not switched." >&2; exit 1 ;;
    esac
    put API_URL "$URL"; put RELAY_BACKEND api ;;
  supabase)
    put RELAY_BACKEND supabase ;;
  *)
    echo "Usage: bash switch-backend.sh api [API_URL] | supabase | status" >&2; exit 1 ;;
esac

docker compose -f "$DIR/docker-compose.yml" up -d worker studio accounts
echo "Relay backend: $WANT. Check: docker logs --tail 5 cricket-relay-studio"
