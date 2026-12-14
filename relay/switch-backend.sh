#!/usr/bin/env bash
# Switches the relay's backend and restarts the worker, studio and accounts
# service. Run it on the relay server (it edits /opt/cricket-relay/.env):
#
#   bash switch-backend.sh api https://api.example.com   # the NestJS API
#   bash switch-backend.sh api                           # API, keeping API_URL from .env
#   bash switch-backend.sh supabase                      # back to Supabase
#   bash switch-backend.sh status                        # which one is in use
#   bash switch-backend.sh check https://api.example.com # only the pre-check, changes nothing
#
# Never prompts (it is run over SSH by backend/scripts/switch-backend.sh).
# Exits 0 on success, non-zero on failure; the last line on stdout is the
# result, e.g. "relay: api https://api.example.com" or "relay: supabase".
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

now() {
  local b; b=$(get RELAY_BACKEND); b=${b:-supabase}
  if [ "$b" = api ]; then echo "relay: api $(get API_URL)"; else echo "relay: $b"; fi
}

# The API answers /v1/relay/studio/links with this relay's secret, or exit 1.
precheck() {
  [ -n "$URL" ] || { echo "Give the API's address, e.g. https://api.example.com" >&2; exit 1; }
  local secret code; secret=$(get RELAY_SECRET)
  [ -n "$secret" ] || { echo "No RELAY_SECRET in $ENV" >&2; exit 1; }
  code=$(curl -s -o /dev/null -w '%{http_code}' -m 10 -H "x-relay-secret: $secret" "$URL/v1/relay/studio/links" || true)
  case "$code" in
    200) ;;
    401) echo "The API at $URL refused the relay secret: set the API's RELAY_SECRET to the one in $ENV." >&2; exit 1 ;;
    *) echo "The API at $URL didn't answer (HTTP ${code:-none})." >&2; exit 1 ;;
  esac
}

case "$WANT" in
  status)
    now; exit 0 ;;
  check)
    URL=${URL%/}; precheck; echo "relay: check ok $URL"; exit 0 ;;
  api)
    URL=${URL:-$(get API_URL)}
    URL=${URL%/}
    precheck
    put API_URL "$URL"; put RELAY_BACKEND api ;;
  supabase)
    put RELAY_BACKEND supabase ;;
  *)
    echo "Usage: bash switch-backend.sh api [API_URL] | supabase | status | check API_URL" >&2; exit 1 ;;
esac

# Restart output goes to stderr so the last stdout line is the result.
docker compose -f "$DIR/docker-compose.yml" up -d worker studio accounts </dev/null >&2
now
