#!/usr/bin/env bash
# Saves what copying from Supabase needs into /opt/cricket-app/.env, asking for
# the secret parts without showing them, and checks each one works:
#   ssh -t pingcrood-server 'bash /opt/cricket-app/src/deploy/behind-nginx/set-supabase.sh'
#
#  * SUPABASE_DB_URL: Supabase's Postgres (dashboard: Connect > Session pooler),
#    checked end to end with Supabase's CA certificate (saved beside .env).
#  * SUPABASE_SERVICE_ROLE_KEY: the project's secret key, to copy the files.
#  * SUPABASE_URL (and SUPABASE_JWT_SECRET while the project still signs with
#    the legacy secret): lets phones keep their sign-in when they move to the API.
# Nothing in Supabase changes: the database is only read.
set -euo pipefail
APP_DIR=${APP_DIR:-/opt/cricket-app}
ENV_FILE=$APP_DIR/.env
CA=$APP_DIR/supabase-ca.crt
CA_URL=https://supabase-downloads.s3-ap-southeast-1.amazonaws.com/prod/ssl/prod-ca-2021.crt
CA_SHA256=80:70:25:AD:50:D4:ED:21:9D:2C:9C:7D:29:9C:00:4F:82:4E:B0:0C:F7:F6:5A:FE:F6:07:D0:7B:72:E6:CA:FA
SUPABASE_URL=${SUPABASE_URL:-https://anyrtgkbfhvmkgavyamw.supabase.co}

die() { printf '\n%s\n' "$*" >&2; exit 1; }
[ -t 0 ] || die "Run it in a terminal: ssh -t pingcrood-server 'bash $0'"
[ -f "$ENV_FILE" ] || die "No $ENV_FILE: install the API first (install.sh)."

current() { grep "^$1=" "$ENV_FILE" | tail -1 | cut -d= -f2- || true; }
# Replaces or adds one line of .env, printing nothing.
set_key() {
  local tmp
  tmp=$(mktemp "$ENV_FILE.XXXXXX")
  grep -v "^$1=" "$ENV_FILE" >"$tmp" || true
  printf '%s=%s\n' "$1" "$2" >>"$tmp"
  chmod 600 "$tmp"
  mv "$tmp" "$ENV_FILE"
}

# Supabase's CA certificate, checked against its known fingerprint.
if [ ! -s "$CA" ]; then
  curl -fsSL "$CA_URL" -o "$CA.part"
  [ "$(openssl x509 -in "$CA.part" -noout -fingerprint -sha256 | cut -d= -f2)" = "$CA_SHA256" ] ||
    { rm -f "$CA.part"; die "The downloaded CA certificate isn't Supabase's; nothing saved."; }
  mv "$CA.part" "$CA"
  chmod 644 "$CA"
fi

echo "1. The database. In the Supabase dashboard open your project, press Connect at the top,"
echo "   choose \"Session pooler\" and copy the URI. It looks like"
echo "   postgresql://postgres.<project>:[YOUR-PASSWORD]@aws-0-<region>.pooler.supabase.com:5432/postgres"
read -rs -p "   Paste it here (hidden): " db
echo
db=${db%%\?*}
case "$db" in postgres://* | postgresql://*) ;; *) die "That isn't a postgresql:// address. Nothing saved." ;; esac
if [[ "$db" == *"[YOUR-PASSWORD]"* ]]; then
  read -rs -p "   Your database password (hidden): " pw
  echo
  [ -n "$pw" ] || die "No password given. Nothing saved."
  # The password goes into the address URL-encoded, so any character works.
  enc=$(printf '%s' "$pw" | docker run --rm -i node:22-bookworm-slim node -e \
    'let s="";process.stdin.on("data",d=>s+=d).on("end",()=>process.stdout.write(encodeURIComponent(s)))')
  db=${db/\[YOUR-PASSWORD\]/"$enc"}
fi
url="$db?sslmode=verify-full&sslrootcert=/run/supabase-ca.crt"
echo "   Checking it..."
docker run --rm -v "$CA:/run/supabase-ca.crt:ro" postgres:17 psql "$url" -Atc \
  "select '   OK: connected to Supabase (' || count(*) || ' accounts)' from auth.users" ||
  die "Couldn't connect with that address and password. Nothing saved."
set_key SUPABASE_DB_URL "$url"
set_key SUPABASE_URL "$SUPABASE_URL"

echo
if [ -n "$(current SUPABASE_SERVICE_ROLE_KEY)" ]; then
  echo "2. The secret key is already saved."
else
  echo "2. The secret key, to copy the files. In the dashboard: Project Settings > API Keys >"
  echo "   Secret keys, reveal and copy it (it starts with sb_secret_)."
  read -rs -p "   Paste it here (hidden): " key
  echo
  case "$key" in sb_secret_* | eyJ*) ;; *) die "That doesn't look like a secret key (sb_secret_...). The database part is saved." ;; esac
  code=$(curl -s -o /dev/null -w '%{http_code}' "$SUPABASE_URL/storage/v1/bucket" -H "apikey: $key" -H "authorization: Bearer $key")
  [ "$code" = 200 ] || die "Supabase didn't accept that key for the files (HTTP $code). The database part is saved."
  echo "   OK: Supabase accepts it for the files."
  set_key SUPABASE_SERVICE_ROLE_KEY "$key"
fi

echo
# Phones keep their sign-in through the API checking Supabase's sign-in tokens:
# with Supabase's public signing keys when it publishes them, else the legacy secret.
if curl -fsS "$SUPABASE_URL/auth/v1/.well-known/jwks.json" 2>/dev/null | grep -q '"kty"'; then
  echo "3. Phones' sign-ins: Supabase publishes its signing keys, so nothing more is needed."
elif [ -n "$(current SUPABASE_JWT_SECRET)" ]; then
  echo "3. The legacy JWT secret is already saved."
else
  echo "3. Phones' sign-ins: your project signs them with the legacy JWT secret. In the dashboard:"
  echo "   Project Settings > JWT Keys > Legacy JWT Secret, reveal and copy it."
  read -rs -p "   Paste it here (hidden): " jwt
  echo
  [ "${#jwt}" -ge 32 ] || die "That's too short for the JWT secret. The other parts are saved."
  set_key SUPABASE_JWT_SECRET "$jwt"
  echo "   Saved."
fi

echo
echo "Saved in $ENV_FILE. Restarting the API so it picks them up..."
cd "$APP_DIR" && docker compose up -d --wait --wait-timeout 180 cricket-api >/dev/null
echo "Done. Nothing in Supabase was changed."
