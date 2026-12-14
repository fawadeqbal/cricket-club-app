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

git -C "$src" fetch --quiet origin "$BRANCH"
git -C "$src" checkout --quiet "$BRANCH"
before=$(git -C "$src" rev-parse --short HEAD)
git -C "$src" merge --ff-only --quiet "origin/$BRANCH"
after=$(git -C "$src" rev-parse --short HEAD)
echo "== $BRANCH: $before -> $after"
cp "$src/deploy/server/app/docker-compose.yml" "$APP_DIR/"

echo "== Backup before migrating"
sudo /usr/local/bin/cricket-pg-backup

echo "== Build and migrate"
docker compose build api
docker compose up -d postgres
docker compose run --rm migrate

echo "== Restart API"
docker compose up -d api
for _ in $(seq 1 30); do
  state=$(docker inspect -f '{{.State.Health.Status}}' cricket-api 2>/dev/null || echo starting)
  [ "$state" = healthy ] && break
  sleep 2
done
echo "API is $state"
docker image prune -f >/dev/null

if [ "${WITH_RELAY:-0}" = 1 ]; then
  echo "== Relay"
  bash "$src/relay/install.sh"
fi
[ "$state" = healthy ] || { echo "The API did not come up healthy: docker logs --tail 100 cricket-api" >&2; exit 1; }
