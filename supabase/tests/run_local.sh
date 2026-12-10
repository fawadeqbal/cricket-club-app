#!/usr/bin/env bash
# Builds a throwaway local Postgres with stand-ins for Supabase (roles, auth,
# storage), applies every migration in order, then runs the tests here.
#
#   supabase/tests/run_local.sh                # migrations + tests, then stops
#   KEEP=1 supabase/tests/run_local.sh         # leaves it running on port 54329
#   KEEP=1 SEED=1 supabase/tests/run_local.sh  # test data only, no tests (for admin_web e2e)
#
# Needs Postgres 16 binaries (PGBIN). Never touches the real project.
set -euo pipefail

PGBIN=${PGBIN:-/usr/lib/postgresql/16/bin}
PORT=${PORT:-54329}
DIR=${DIR:-/tmp/cricket-pg}
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)

as_pg() { if [ "$(id -u)" = 0 ]; then su postgres -c "$*"; else bash -c "$*"; fi; }
psql_app() { "$PGBIN/psql" -h "$DIR" -p "$PORT" -U postgres -d app -X -q -v ON_ERROR_STOP=1 "$@"; }

# pgsql-http is not installed locally: a stub with the same names, no network.
ext="$("$PGBIN/pg_config" --sharedir)/extension"
if [ ! -f "$ext/http.control" ]; then
  if [ -w "$ext" ]; then cp "$here/http_stub/"* "$ext/"; else sudo cp "$here/http_stub/"* "$ext/"; fi
fi

if [ -f "$DIR/data/postmaster.pid" ]; then as_pg "$PGBIN/pg_ctl -D $DIR/data -m fast stop" >/dev/null || true; fi
rm -rf "$DIR" && mkdir -p "$DIR"
[ "$(id -u)" = 0 ] && chown postgres "$DIR"
as_pg "$PGBIN/initdb -D $DIR/data -U postgres -A trust" >/dev/null
# jit=off, as on Supabase: with it on, queries that go through row-level
# security spend 100-400 ms compiling and the panel's db test times out.
as_pg "$PGBIN/pg_ctl -D $DIR/data -o '-p $PORT -k $DIR -c listen_addresses=localhost -c wal_level=logical -c jit=off' -l $DIR/pg.log start" >/dev/null
trap '[ -n "${KEEP:-}" ] || as_pg "$PGBIN/pg_ctl -D $DIR/data -m fast stop" >/dev/null' EXIT

"$PGBIN/psql" -h "$DIR" -p "$PORT" -U postgres -X -q -c 'create database app'
psql_app -f "$here/supabase_stub.sql"
for f in "$root"/supabase/migrations/*.sql; do
  PGOPTIONS='-c client_min_messages=warning' psql_app -1 -f "$f" || { echo "Migration failed: $(basename "$f")"; exit 1; }
done
echo "All $(ls "$root"/supabase/migrations/*.sql | wc -l) migrations applied."

if [ -n "${SEED:-}" ]; then
  psql_app -t -A -f "$here/seed.sql" >/dev/null && echo "Test data loaded."
  exit 0
fi

status=0
for t in "$here"/*_test.sql; do
  echo "== $(basename "$t")"
  psql_app -t -A -f "$t" 2>&1 | sed -E 's/^psql:[^:]+:[0-9]+: (NOTICE|INFO): +//' | grep -v '^$' || status=1
  [ "${PIPESTATUS[0]}" = 0 ] || status=1
done
exit $status
