#!/usr/bin/env bash
# Nightly backup of the cricket database and its files (cricket-backup.timer
# runs it as root; by hand: sudo cricket-backup). Writes a compressed pg_dump
# and the files to /var/backups/cricket, checks the dump can be read, and keeps
# KEEP_DAYS days.
#   Restore: docker exec -i cricket-postgres pg_restore -U cricket -d cricket --clean --if-exists < FILE.dump
set -euo pipefail
APP_DIR=${APP_DIR:-/opt/cricket-app}
OUT=${BACKUP_DIR:-/var/backups/cricket}
KEEP_DAYS=${KEEP_DAYS:-14}
setting() { grep "^$1=" "$APP_DIR/.env" | tail -1 | cut -d= -f2-; }
db=$(setting POSTGRES_DB); db=${db:-cricket}
user=$(setting POSTGRES_USER); user=${user:-cricket}

mkdir -p "$OUT" && chmod 700 "$OUT"
stamp=$(date +%Y-%m-%d_%H%M)
file="$OUT/$db-$stamp.dump"
docker exec cricket-postgres pg_dump -U "$user" -d "$db" -Fc -Z 6 >"$file.part"
# A dump that pg_restore can't list is not a backup.
docker exec -i cricket-postgres pg_restore --list <"$file.part" >/dev/null
mv "$file.part" "$file"
docker exec cricket-postgres pg_dumpall -U "$user" --globals-only >"$OUT/globals-$stamp.sql"
# Uploaded files (logos, receipts, support files), from the API's volume.
docker exec cricket-api tar -C /data -czf - storage >"$OUT/storage-$stamp.tar.gz.part"
mv "$OUT/storage-$stamp.tar.gz.part" "$OUT/storage-$stamp.tar.gz"
find "$OUT" -type f -mtime +"$KEEP_DAYS" -delete
echo "backup: $file ($(du -h "$file" | cut -f1)), files $(du -h "$OUT/storage-$stamp.tar.gz" | cut -f1)"
