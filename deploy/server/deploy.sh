#!/usr/bin/env bash
# Ships the latest code to the server: pull, build the API, run migrations,
# restart the API (a few seconds of downtime), and update the relay if asked.
#   bash /opt/cricket-app/src/deploy/server/deploy.sh            # main
#   BRANCH=my-branch bash .../deploy.sh                           # another branch
#   WITH_RELAY=1 bash .../deploy.sh                               # relay too
# Takes a database backup first, so a bad migration can be undone with
# cricket-pg-restore.
set -euo pipefail
APP_DIR=${APP_DIR:-/opt/cricket-app}
BRANCH=${BRANCH:-main}
src="$APP_DIR/src"
cd "$APP_DIR"

if [ -z "${CRICKET_DEPLOY_PULLED:-}" ]; then
  git -C "$src" fetch --quiet origin "$BRANCH"
  git -C "$src" checkout --quiet "$BRANCH"
  before=$(git -C "$src" rev-parse --short HEAD)
  git -C "$src" merge --ff-only --quiet "origin/$BRANCH"
  after=$(git -C "$src" rev-parse --short HEAD)
  echo "== $BRANCH: $before -> $after"
  # Carry on with the copy of this script that was just pulled, so changes to
  # it apply to this deploy and not only the next one.
  exec env CRICKET_DEPLOY_PULLED=1 bash "$src/deploy/server/deploy.sh" "$@"
fi
[ -f "$src/backend/Dockerfile" ] || { echo "No backend/Dockerfile on $BRANCH: nothing to deploy yet" >&2; exit 1; }
cp "$src/deploy/server/app/docker-compose.yml" "$APP_DIR/"
# The API runs as the image's "node" user (uid 1000) and writes uploads here.
sudo mkdir -p "$APP_DIR/data/storage"
sudo chown 1000:1000 "$APP_DIR/data/storage"

echo "== Backup before migrating"
sudo /usr/local/bin/cricket-pg-backup

echo "== Build and migrate"
ram_mb=$(awk '/MemTotal/{print int($2/1024)}' /proc/meminfo)
if [ "$ram_mb" -lt 2000 ]; then
  echo "This server has ${ram_mb} MB of RAM: the build pages into swap and can take several minutes."
fi
docker compose build api
docker compose up -d postgres
docker compose run --rm migrate

echo "== Restart API"
docker compose up -d api
state=starting
for _ in $(seq 1 90); do
  state=$(docker inspect -f '{{.State.Health.Status}}' cricket-api 2>/dev/null || echo starting)
  case "$state" in healthy | unhealthy) break ;; esac
  sleep 2
done
echo "API is $state"
docker image prune -f >/dev/null

mail_driver=$(sed -n 's/^MAIL_DRIVER=//p' "$APP_DIR/.env" | tail -n 1)
if [ "${mail_driver:-log}" != smtp ]; then
  echo "Note: email is off (MAIL_DRIVER=${mail_driver:-log}), so sign-in codes only appear in docker logs cricket-api."
  echo "      Fill in SMTP_* and set MAIL_DRIVER=smtp in $APP_DIR/.env, then: docker compose up -d api"
fi

if [ "${WITH_RELAY:-0}" = 1 ]; then
  echo "== Relay"
  RELAY_DIR=${RELAY_DIR:-/opt/cricket-relay}
  if [ -f "$RELAY_DIR/.env" ]; then
    RELAY_DIR="$RELAY_DIR" bash "$src/relay/install.sh"
  else
    echo "The relay isn't installed on this server yet: see \"The camera relay\" in deploy/server/README.md" >&2
  fi
fi
[ "$state" = healthy ] || { echo "The API did not come up healthy: docker logs --tail 100 cricket-api" >&2; exit 1; }
