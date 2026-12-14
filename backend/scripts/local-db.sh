#!/usr/bin/env bash
# Starts a throwaway local PostgreSQL for development and tests (no Docker).
#
#   bash scripts/local-db.sh          # start (no-op if running) on port 54330
#   STOP=1 bash scripts/local-db.sh   # stop
#
# Then: DATABASE_URL=postgres://postgres@localhost:54330/cricket
# Needs PostgreSQL 16+ server binaries (PGBIN), as on GitHub's ubuntu-24.04.
set -euo pipefail
PGBIN=${PGBIN:-$(ls -d /usr/lib/postgresql/*/bin 2>/dev/null | sort -V | tail -1)}
PORT=${PGPORT:-54330}
DIR=${PGDIR:-/tmp/cricket-api-pg}

as_pg() { if [ "$(id -u)" = 0 ]; then su postgres -c "$*"; else bash -c "$*"; fi; }

if [ -n "${STOP:-}" ]; then
  [ -f "$DIR/data/postmaster.pid" ] && as_pg "$PGBIN/pg_ctl -D $DIR/data -m fast stop" >/dev/null
  exit 0
fi
if "$PGBIN/pg_isready" -q -h localhost -p "$PORT"; then exit 0; fi

if [ ! -f "$DIR/data/PG_VERSION" ]; then
  rm -rf "$DIR" && mkdir -p "$DIR"
  [ "$(id -u)" = 0 ] && chown postgres "$DIR"
  as_pg "$PGBIN/initdb -D $DIR/data -U postgres -A trust" >/dev/null
fi
as_pg "$PGBIN/pg_ctl -D $DIR/data -o '-p $PORT -k $DIR -c listen_addresses=localhost -c fsync=off -c synchronous_commit=off -c full_page_writes=off -c max_connections=1000' -l $DIR/pg.log start" >/dev/null
for _ in $(seq 50); do "$PGBIN/pg_isready" -q -h localhost -p "$PORT" && break; sleep 0.2; done
"$PGBIN/psql" -h localhost -p "$PORT" -U postgres -X -q -tc "select 1 from pg_database where datname = 'cricket'" | grep -q 1 ||
  "$PGBIN/psql" -h localhost -p "$PORT" -U postgres -X -q -c 'create database cricket'
echo "PostgreSQL on localhost:$PORT (database cricket)"
