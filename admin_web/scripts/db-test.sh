#!/usr/bin/env bash
# Runs the panel's Supabase code against a local copy of the database:
# supabase/tests/run_local.sh builds it (every migration + seed.sql), PostgREST
# serves it like Supabase does, then the db test goes through every screen's
# reads and writes as each admin role. Needs Postgres 16 and network access
# once, to fetch PostgREST.
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
root=$(cd "$here/.." && pwd)
PGRST_VERSION=12.2.3
PGRST_BIN=${PGRST_BIN:-/tmp/postgrest-$PGRST_VERSION/postgrest}
SECRET=local-only-jwt-secret-for-admin-panel-tests-0123456789

if [ ! -x "$PGRST_BIN" ]; then
  mkdir -p "$(dirname "$PGRST_BIN")"
  curl -fsSL "https://github.com/PostgREST/postgrest/releases/download/v$PGRST_VERSION/postgrest-v$PGRST_VERSION-linux-static-x64.tar.xz" | tar -xJ -C "$(dirname "$PGRST_BIN")"
fi

KEEP=1 SEED=1 "$root/supabase/tests/run_local.sh"
conf=$(mktemp)
cat > "$conf" <<CONF
db-uri = "postgres://authenticator:authenticator@localhost:54329/app"
db-schemas = "public"
db-anon-role = "anon"
jwt-secret = "$SECRET"
jwt-aud = "authenticated"
server-host = "127.0.0.1"
server-port = 54330
log-level = "error"
CONF
"$PGRST_BIN" "$conf" &
pgrst=$!
cleanup() {
  kill "$pgrst" 2>/dev/null || true
  if [ "$(id -u)" = 0 ]; then su postgres -c "/usr/lib/postgresql/16/bin/pg_ctl -D /tmp/cricket-pg/data -m fast stop" >/dev/null || true
  else /usr/lib/postgresql/16/bin/pg_ctl -D /tmp/cricket-pg/data -m fast stop >/dev/null || true; fi
}
trap cleanup EXIT
for _ in $(seq 1 50); do curl -fs http://127.0.0.1:54330/ >/dev/null 2>&1 && break; sleep 0.2; done

cd "$here"
DB_TEST_PGRST=http://127.0.0.1:54330 DB_TEST_JWT_SECRET=$SECRET npx vitest run src/lib/data/__tests__/supabase-backend.db.test.ts "$@"
