#!/usr/bin/env bash
# The one switch, run on this server: backend/scripts/switch-backend.sh with
# this install's compose file. The same commands and flags:
#   /opt/cricket-app/src/deploy/behind-nginx/switch.sh status
#   /opt/cricket-app/src/deploy/behind-nginx/switch.sh check https://api.cricket.fawadiqbal.dev
#   /opt/cricket-app/src/deploy/behind-nginx/switch.sh api https://api.cricket.fawadiqbal.dev
#   /opt/cricket-app/src/deploy/behind-nginx/switch.sh api https://api.cricket.fawadiqbal.dev --fresh
#   /opt/cricket-app/src/deploy/behind-nginx/switch.sh supabase
# --fresh copies nothing from Supabase (the API starts on its own, empty
# database) and needs no Supabase settings: only RELAY_URL in .env.
# The camera relay on this server switches with its own
# /opt/cricket-relay/switch-backend.sh; the API's .env needs the relay's
# RELAY_SECRET. A relay on another server: set RELAY_SSH=user@relay-host (this
# server needs an SSH key there), or add --skip-relay and switch it there.
set -euo pipefail
APP_DIR=${APP_DIR:-/opt/cricket-app}
export COMPOSE_FILE=$APP_DIR/docker-compose.yml
export API_SERVICE=cricket-api
export SUPABASE_CA=${SUPABASE_CA:-$APP_DIR/supabase-ca.crt}
exec "$APP_DIR/src/backend/scripts/switch-backend.sh" "$@"
