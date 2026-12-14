#!/usr/bin/env bash
# Installs or updates the cricket API and its own PostgreSQL on a server that
# already runs other apps behind an nginx container (see README.md). Run it as
# a user that can use docker; the first install and the nightly backup need
# sudo once.
#
#   First install:  API_URL=https://api.cricket.fawadiqbal.dev BRANCH=main bash install.sh
#   Update:         bash /opt/cricket-app/src/deploy/behind-nginx/install.sh
#
# Running it again keeps .env and the data: it pulls the code, rebuilds the
# image, migrates the database and restarts the API. It never touches the
# other apps, their containers or the nginx config (nginx-site.sh does that).
set -euo pipefail

APP_DIR=${APP_DIR:-/opt/cricket-app}
REPO=${REPO:-https://github.com/fawadeqbal/cricket-club-app.git}
PROXY_NETWORK=${PROXY_NETWORK:-chat-nest-backend_default}
SITE_ORIGIN=${SITE_ORIGIN:-https://cricket.fawadiqbal.dev}
API_URL=${API_URL%/}

say() { printf '\n== %s\n' "$*"; }
die() { printf 'install: %s\n' "$*" >&2; exit 1; }

for c in docker git openssl; do command -v "$c" >/dev/null || die "$c is missing"; done
docker compose version >/dev/null 2>&1 || die "docker compose is missing"
docker network inspect "$PROXY_NETWORK" >/dev/null 2>&1 ||
  die "the nginx network $PROXY_NETWORK doesn't exist (set PROXY_NETWORK)"
# Containers with these names must be this app's: compose would replace them.
for name in cricket-api cricket-postgres; do
  if docker inspect "$name" >/dev/null 2>&1; then
    project=$(docker inspect -f '{{index .Config.Labels "com.docker.compose.project"}}' "$name")
    [ "$project" = cricket-app ] || die "a container named $name already exists and belongs to '${project:-no project}'"
  fi
done

# 1. The folder, owned by this user
if [ ! -d "$APP_DIR" ]; then
  say "Creating $APP_DIR"
  sudo mkdir -p "$APP_DIR"
  sudo chown "$(id -un):$(id -gn)" "$APP_DIR"
fi
cd "$APP_DIR"

# 2. The code: only what the server runs (the API, these scripts, the camera relay)
if [ -d src/.git ]; then
  BRANCH=${BRANCH:-$(git -C src rev-parse --abbrev-ref HEAD)}
  say "Updating the code ($BRANCH)"
  git -C src sparse-checkout set backend deploy relay web_public/pub
  git -C src fetch -q --depth 1 origin "$BRANCH"
  # The checkout is the server's copy only: local edits are dropped.
  git -C src checkout -q -f -B "$BRANCH" FETCH_HEAD
else
  BRANCH=${BRANCH:-main}
  say "Getting the code ($BRANCH)"
  git clone -q --depth 1 --filter=blob:none --sparse --branch "$BRANCH" "$REPO" src
  git -C src sparse-checkout set backend deploy relay web_public/pub
fi
echo "At $(git -C src log -1 --format='%h %s')"
cp src/deploy/behind-nginx/docker-compose.yml docker-compose.yml

# 3. Settings, with new random secrets on the first install only
if [ ! -f .env ]; then
  [ -n "$API_URL" ] || die "first install: give the API's address, e.g. API_URL=https://api.cricket.fawadiqbal.dev"
  say "Writing $APP_DIR/.env (new random secrets, readable only by $(id -un))"
  (
    umask 077
    cat >.env <<EOF
# The cricket API's settings (every option: src/backend/.env.example).
# Made by install.sh with random secrets. Never commit or share this file.
# After a change: cd $APP_DIR && docker compose up -d
PROXY_NETWORK=$PROXY_NETWORK

POSTGRES_DB=cricket
POSTGRES_USER=cricket
POSTGRES_PASSWORD=$(openssl rand -hex 24)

APP_PUBLIC_URL=$API_URL
CORS_ORIGINS=$SITE_ORIGIN
JWT_ACCESS_SECRET=$(openssl rand -base64 48 | tr -d '\n')
LOG_LEVEL=info
SWAGGER_ENABLED=false

# Sign-in codes: "log" only prints them in the API's log (docker logs cricket-api).
# To email them, set email on the admin panel's Integrations page (owner), or
# set MAIL_DRIVER=smtp here and fill in the SMTP lines.
MAIL_DRIVER=log
MAIL_FROM=Cricket Club Manager <no-reply@cricket.fawadiqbal.dev>
#SMTP_HOST=
#SMTP_PORT=587
#SMTP_SECURE=false
#SMTP_USER=
#SMTP_PASS=

# Scheduled jobs (reminders, sweeps) only run once the switch makes this API
# the live backend; until then Supabase's own jobs do that work.
JOBS_ENABLED=true

# Before the switch (README.md, "Moving off Supabase"), uncomment and fill in:
#RELAY_SECRET=              the camera relay's secret (the relay server's /opt/cricket-relay/.env)
#RELAY_URL=                 the relay's https address, for the switch's --fresh (like https://cam.example.com)
# Email, push and Facebook keys: easier on the admin panel's Integrations page;
# these .env lines are the alternative (the page wins).
#FB_APP_SECRET=             the Meta app's secret, for connecting Facebook pages
#FCM_SERVICE_ACCOUNT=       the Firebase service account JSON on one line, for phone notifications
#SUPABASE_URL=              https://<project-ref>.supabase.co
#SUPABASE_DB_URL=           Supabase's session pooler URL, ending ?sslmode=verify-full&sslrootcert=/run/supabase-ca.crt
#SUPABASE_SERVICE_ROLE_KEY= the secret key, to copy the files
#SUPABASE_JWT_SECRET=       only if the project still signs with the legacy JWT secret
#GH_TOKEN=                  fine-grained token for this repository: Variables and Actions read/write
EOF
  )
elif [ -n "$API_URL" ] && ! grep -qx "APP_PUBLIC_URL=$API_URL" .env; then
  echo "Note: .env has $(grep '^APP_PUBLIC_URL=' .env || echo 'no APP_PUBLIC_URL'), not $API_URL. Edit it if the address changed."
fi

# 4. The image. On a small server the build takes a few minutes and the other
# apps are slower meanwhile.
say "Building the API image"
started=$(date +%s)
docker compose build -q cricket-api
echo "Built in $(($(date +%s) - started)) s"

# 5. Database, migrations, API
say "Starting PostgreSQL"
docker compose up -d --wait --wait-timeout 120 cricket-postgres
say "Migrating the database"
docker compose run --rm -T --no-deps cricket-api node dist/database/migrate.js
say "Starting the API"
docker compose up -d --wait --wait-timeout 180 cricket-api
docker exec cricket-api node -e "fetch('http://127.0.0.1:3000/health/ready').then(async r => { console.log('health/ready:', r.status, await r.text()); process.exit(r.ok ? 0 : 1) })"

# 6. Nightly backup of the database and the files
if [ ! -f /etc/systemd/system/cricket-backup.timer ] || ! cmp -s src/deploy/behind-nginx/backup.sh /usr/local/bin/cricket-backup; then
  if sudo -n true 2>/dev/null; then
    say "Installing the nightly backup"
    sudo install -m 755 src/deploy/behind-nginx/backup.sh /usr/local/bin/cricket-backup
    sudo install -m 644 src/deploy/behind-nginx/cricket-backup.service src/deploy/behind-nginx/cricket-backup.timer /etc/systemd/system/
    sudo systemctl daemon-reload
    sudo systemctl enable -q --now cricket-backup.timer
  else
    echo "Skipped the nightly backup: it needs sudo once (see README.md)."
  fi
fi

# Only this app's old images; the other apps' images and the build cache stay.
docker image prune -f --filter label=org.cricket.app=cricket-api >/dev/null

say "Done"
docker compose ps --format 'table {{.Name}}\t{{.Status}}'
echo "Next, the first time only: the HTTPS certificate and the nginx site (README.md)."
