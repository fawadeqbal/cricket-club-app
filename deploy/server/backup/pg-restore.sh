#!/usr/bin/env bash
# Restores the database from a backup made by cricket-pg-backup.
#   sudo cricket-pg-restore                          # lists backups
#   sudo cricket-pg-restore /var/backups/cricket/cricket-2026-12-14_0330.dump
# Stops the API, replaces the whole database with the backup, starts the API.
set -euo pipefail
APP_DIR=${APP_DIR:-/opt/cricket-app}
OUT=${BACKUP_DIR:-/var/backups/cricket}
db=$(grep '^POSTGRES_DB=' "$APP_DIR/.env" | cut -d= -f2-)
user=$(grep '^POSTGRES_USER=' "$APP_DIR/.env" | cut -d= -f2-)
file=${1:-}
if [ -z "$file" ]; then ls -lh "$OUT"/*.dump 2>/dev/null || echo "No backups in $OUT"; exit 0; fi
[ -f "$file" ] || { echo "No such file: $file" >&2; exit 1; }
docker exec -i cricket-postgres pg_restore --list < "$file" > /dev/null

echo "This replaces the whole '$db' database with $file."
read -r -p "Type the database name to go on: " answer
[ "$answer" = "$db" ] || { echo "Stopped, nothing changed."; exit 1; }

cd "$APP_DIR"
echo "Safety copy of the current database first"
/usr/local/bin/cricket-pg-backup
docker compose stop api
docker exec cricket-postgres psql -U "$user" -d postgres -v ON_ERROR_STOP=1 \
  -c "select pg_terminate_backend(pid) from pg_stat_activity where datname = '$db' and pid <> pg_backend_pid();" \
  -c "drop database if exists \"$db\";" -c "create database \"$db\" owner \"$user\";"
docker exec -i cricket-postgres pg_restore -U "$user" -d "$db" --no-owner --role="$user" --exit-on-error < "$file"
docker compose up -d api
echo "Restored $file"
