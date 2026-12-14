#!/usr/bin/env bash
# The one switch: moves the app, the admin panel, the websites and the camera
# relay from Supabase to this API, or back. Run it on the API server, from
# anywhere (it finds backend/ itself).
#
#   scripts/switch-backend.sh check https://api.example.com   every check, changes nothing
#   scripts/switch-backend.sh api https://api.example.com     everything to the API
#   scripts/switch-backend.sh api https://api.example.com --fresh   the same, copying nothing
#   scripts/switch-backend.sh supabase                        everything back to Supabase
#   scripts/switch-backend.sh status                          where everything points
#
# Moving to the API: checks everything first (API, database, CORS, Supabase,
# GitHub, relay); copies the files; makes Supabase read-only and pauses its
# cron jobs; runs the final data copy; tells phones to move (app_settings on
# both sides); points the admin panel and websites at the API (GitHub
# variables BACKEND and API_URL, then the Website workflow); switches the
# relay. Running it again after a half-done switch finishes it.
#
# --fresh starts the API on its own data instead (nothing copied from
# Supabase, for when Supabase holds nothing worth keeping): it needs no
# Supabase settings, only RELAY_URL (the relay's https address) in the API's
# .env. Supabase is only told (read-only, phones move) if SUPABASE_DB_URL is
# set.
#
# Flags: --yes (don't ask), --force (switch while matches are live),
# --fresh, --skip-github, --skip-files, --skip-relay.
#
# Settings, in the API's .env: SUPABASE_DB_URL, SUPABASE_URL,
# SUPABASE_SERVICE_ROLE_KEY, GH_TOKEN (see the README, "Moving off Supabase").
# The database part runs in the API's container (docker compose run api);
# SWITCH_RUN=local runs it from this checkout instead (node dist/...), and any
# other SWITCH_RUN is used as the command before `node`. On a server whose
# compose file is elsewhere, set COMPOSE_FILE, API_SERVICE (the API's service,
# default api) and SUPABASE_CA (default backend/supabase-ca.crt), as
# deploy/behind-nginx/switch.sh does.
# The relay part runs the relay's own switch, /opt/cricket-relay/switch-backend.sh
# on this machine, or on RELAY_SSH=user@relay-host (RELAY_SWITCH changes the path).
set -euo pipefail
cd "$(dirname "$0")/.."

cmd=${1:-status}
[ $# -gt 0 ] && shift
url=""
case "$cmd" in
  api | nestjs) cmd=api; url=${1:-}; [ $# -gt 0 ] && shift ;;
  check) url=${1:-}; [ $# -gt 0 ] && shift ;;
  supabase | status) ;;
  *) echo "Use: $0 check <API URL> | api <API URL> | supabase | status [--yes --force --fresh --skip-github --skip-files --skip-relay]" >&2; exit 2 ;;
esac

yes="" skip_relay="" fresh="" pass=()
for a in "$@"; do
  case "$a" in
    --yes) yes=1 ;;
    --skip-relay) skip_relay=1 ;;
    --fresh) fresh=1; pass+=("$a") ;;
    --force | --skip-github | --skip-files) pass+=("$a") ;;
    *) echo "Unknown option: $a" >&2; exit 2 ;;
  esac
done
url=${url%/}

case "${SWITCH_RUN:-docker}" in
  docker)
    run=(docker compose run --rm -T)
    # Supabase's CA certificate, for SUPABASE_DB_URL=...&sslrootcert=/run/supabase-ca.crt
    ca=${SUPABASE_CA:-$PWD/supabase-ca.crt}
    [ -f "$ca" ] && run+=(-v "$ca:/run/supabase-ca.crt:ro")
    run+=("${API_SERVICE:-api}")
    ;;
  local) run=() ;;
  *) read -r -a run <<<"$SWITCH_RUN" ;;
esac
db() { ${run[@]+"${run[@]}"} node dist/database/switch-backend.js "$@" ${pass[@]+"${pass[@]}"}; }

relay_path=${RELAY_SWITCH:-/opt/cricket-relay/switch-backend.sh}
relay_here() { [ -z "${RELAY_SSH:-}" ] && [ -f "$relay_path" ]; }
relay() {
  if [ -n "${RELAY_SSH:-}" ]; then
    ssh -o BatchMode=yes "$RELAY_SSH" bash "$relay_path" "$@" </dev/null
  elif [ -f "$relay_path" ]; then
    if [ -w "$(dirname "$relay_path")" ]; then bash "$relay_path" "$@" </dev/null
    else sudo -n bash "$relay_path" "$@" </dev/null; fi
  else
    echo "The relay's switch isn't on this machine ($relay_path). Set RELAY_SSH=user@relay-host, or add --skip-relay." >&2
    return 1
  fi
}

# After a restart the API takes a few seconds to answer again (the proxy says
# 502 meanwhile): wait for it before the relay checks it.
wait_ready() {
  local i
  for i in $(seq 1 "${READY_TRIES:-60}"); do
    curl -fsS -o /dev/null -m 5 "$1/health/ready" 2>/dev/null && return 0
    sleep "${READY_PAUSE:-2}"
  done
  echo "The API at $1 didn't come back after its restart: look at docker compose logs ${API_SERVICE:-api}, then run this command again." >&2
  return 1
}

confirm() {
  [ -n "$yes" ] && return 0
  if [ ! -t 0 ]; then echo "$1 Add --yes to go ahead without a terminal." >&2; exit 1; fi
  read -r -p "$1 Type yes to go ahead: " answer
  [ "$answer" = yes ] || { echo "Nothing was changed."; exit 1; }
}

case "$cmd" in
  status)
    db status
    if [ -z "$skip_relay" ] && { [ -n "${RELAY_SSH:-}" ] || relay_here; }; then relay status || true; fi
    ;;

  check)
    [ -n "$url" ] || { echo "Give the API address: $0 check https://api.example.com" >&2; exit 2; }
    ok=0
    db check api "$url" || ok=1
    if [ -z "$skip_relay" ]; then relay check "$url" || ok=1; fi
    [ $ok = 0 ] && echo "Everything is ready to switch to $url."
    exit $ok
    ;;

  api)
    [ -n "$url" ] || { echo "Give the API address: $0 api https://api.example.com" >&2; exit 2; }
    echo "Checking everything first..."
    db check api "$url" || exit 1
    if [ -z "$skip_relay" ]; then relay check "$url" || exit 1; fi
    if [ -n "$fresh" ]; then
      confirm "This moves the app, the admin panel, the websites and the relay to $url, starting on that server's own data: nothing is copied from Supabase."
    else
      confirm "This moves the app, the admin panel, the websites and the relay to $url, and makes Supabase read-only."
    fi
    db api "$url"
    # The data under the API was replaced (or its relay address set): start it
    # again so nothing it keeps in memory (web push keys) is from before.
    if [ "${SWITCH_RUN:-docker}" = docker ]; then
      docker compose restart "${API_SERVICE:-api}" >/dev/null && echo "The API restarted."
      wait_ready "$url" || exit 1
    else
      echo "Restart the API now, so it starts on what the switch changed."
    fi
    if [ -z "$skip_relay" ]; then
      relay api "$url" || { echo "The relay didn't switch: run this command again to finish (the data is not copied twice)." >&2; exit 1; }
    fi
    echo "Done: everything uses $url. To go back: $0 supabase"
    ;;

  supabase)
    echo "Checking everything first..."
    db check supabase --yes || exit 1
    confirm "This moves everything back to Supabase. What was written on the new server since the switch stays there and is not copied back."
    db supabase --yes
    if [ -z "$skip_relay" ]; then
      relay supabase || { echo "The relay didn't switch back: run this command again." >&2; exit 1; }
    fi
    echo "Done: everything uses Supabase again."
    ;;
esac
