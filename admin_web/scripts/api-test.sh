#!/usr/bin/env bash
# Runs the panel's NestJS API code (src/lib/data/api-backend.ts) against the real
# API in backend/, on a throwaway PostgreSQL: migrate, add four accounts (three
# admins and a club owner, password "panel-test-pass"), start the API, then the
# api test goes through every screen's reads and writes as each admin role.
# Needs PostgreSQL 16+ server binaries (as scripts/local-db.sh in backend/).
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
api_dir=$(cd "$here/../backend" && pwd)
PORT=${API_TEST_PORT:-3999}
DB=admin_panel_api_test
# Its own PostgreSQL (port 54331), so it can run beside db-test.sh's PostgREST on 54330.
export PGPORT=${API_TEST_PGPORT:-54331} PGDIR=${API_TEST_PGDIR:-/tmp/admin-panel-api-pg}
PG="postgres://postgres@localhost:$PGPORT"
log=$(mktemp)

bash "$api_dir/scripts/local-db.sh" >/dev/null
psql() { command psql -X -q -v ON_ERROR_STOP=1 "$@"; }
psql "$PG/postgres" -c "drop database if exists $DB with (force)" -c "create database $DB"

if [ ! -f "$api_dir/dist/main.js" ]; then
  (cd "$api_dir" && { [ -d node_modules ] || npm ci --no-audit --no-fund; } && npm run build)
fi

export NODE_ENV=test PORT DATABASE_URL="$PG/$DB" APP_PUBLIC_URL="http://localhost:$PORT" \
  CORS_ORIGINS=http://localhost:3001 JWT_ACCESS_SECRET="local-only-admin-panel-api-test-secret-0123456789abcdef" \
  RELAY_SECRET=local-only-relay-secret MAIL_DRIVER=memory STORAGE_DRIVER=local STORAGE_DIR="$(mktemp -d)" \
  JOBS_ENABLED=false IP_LOOKUP_ENABLED=false SWAGGER_ENABLED=false THROTTLE_LIMIT=100000 LOG_LEVEL=warn
node "$api_dir/dist/database/migrate.js"

# Three admins and a club owner, with a bcrypt password the API accepts (as imported from Supabase).
psql "$PG/$DB" <<'SQL'
create extension if not exists pgcrypto;
insert into auth.users (id, email, password_hash, email_confirmed_at) values
  ('00000000-0000-4000-8000-0000000000a1', 'owner@test.local',   crypt('panel-test-pass', gen_salt('bf', 4)), now()),
  ('00000000-0000-4000-8000-0000000000a2', 'billing@test.local', crypt('panel-test-pass', gen_salt('bf', 4)), now()),
  ('00000000-0000-4000-8000-0000000000a3', 'support@test.local', crypt('panel-test-pass', gen_salt('bf', 4)), now()),
  ('00000000-0000-4000-8000-0000000000b1', 'club@test.local',    crypt('panel-test-pass', gen_salt('bf', 4)), now());
insert into profiles (id, name) values
  ('00000000-0000-4000-8000-0000000000a1', 'Owner Person'),
  ('00000000-0000-4000-8000-0000000000a2', 'Billing Person'),
  ('00000000-0000-4000-8000-0000000000a3', 'Support Person'),
  ('00000000-0000-4000-8000-0000000000b1', 'Club Person');
insert into platform_admins (user_id, role) values
  ('00000000-0000-4000-8000-0000000000a1', 'owner'),
  ('00000000-0000-4000-8000-0000000000a2', 'billing'),
  ('00000000-0000-4000-8000-0000000000a3', 'support');
SQL

node "$api_dir/dist/main.js" >"$log" 2>&1 &
pid=$!
trap 'kill $pid 2>/dev/null || true; rm -f "$log"' EXIT
for _ in $(seq 60); do curl -sf -o /dev/null "http://localhost:$PORT/health" && break; sleep 0.5; done
curl -sf -o /dev/null "http://localhost:$PORT/health" || { cat "$log"; exit 1; }

cd "$here"
API_TEST_URL="http://localhost:$PORT" npx vitest run src/lib/data/__tests__/api-backend.api.test.ts || { tail -50 "$log"; exit 1; }
