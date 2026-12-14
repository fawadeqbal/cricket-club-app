#!/usr/bin/env bash
# Daily database backup (run by cricket-backup.timer, or by hand with sudo).
# Writes a compressed pg_dump to /var/backups/cricket, checks it can be
# read, keeps KEEP_DAYS days, and copies it off the server when
# /opt/cricket-app/backup.env sets BACKUP_REMOTE (an rclone remote, e.g.
# oci:cricket-backups for Oracle Object Storage; see README.md).
set -euo pipefail
APP_DIR=${APP_DIR:-/opt/cricket-app}
OUT=${BACKUP_DIR:-/var/backups/cricket}
KEEP_DAYS=${KEEP_DAYS:-14}
[ -f "$APP_DIR/backup.env" ] && . "$APP_DIR/backup.env"
db=$(grep '^POSTGRES_DB=' "$APP_DIR/.env" | cut -d= -f2-)
user=$(grep '^POSTGRES_USER=' "$APP_DIR/.env" | cut -d= -f2-)

mkdir -p "$OUT" && chmod 700 "$OUT"
stamp=$(date +%Y-%m-%d_%H%M)
file="$OUT/$db-$stamp.dump"
docker exec cricket-postgres pg_dump -U "$user" -d "$db" -Fc -Z 6 > "$file.part"
# A dump that pg_restore can't list is not a backup.
docker exec -i cricket-postgres pg_restore --list < "$file.part" > /dev/null
mv "$file.part" "$file"
docker exec cricket-postgres pg_dumpall -U "$user" --globals-only > "$OUT/globals-$stamp.sql"
# Uploaded files (pictures, logos), as one archive a day.
if [ -d "$APP_DIR/data/storage" ] && [ -n "$(ls -A "$APP_DIR/data/storage" 2>/dev/null)" ]; then
  tar -C "$APP_DIR/data" -czf "$OUT/storage-$stamp.tar.gz" storage
fi
find "$OUT" -type f -mtime +"$KEEP_DAYS" -delete
echo "backup: $file ($(du -h "$file" | cut -f1))"

if [ -n "${BACKUP_REMOTE:-}" ]; then
  rclone copy "$OUT" "$BACKUP_REMOTE" --include "*-$stamp.*" --config "${RCLONE_CONFIG:-/root/.config/rclone/rclone.conf}"
  # Off-server copies are kept longer.
  rclone delete "$BACKUP_REMOTE" --min-age "${REMOTE_KEEP_DAYS:-30}d" --config "${RCLONE_CONFIG:-/root/.config/rclone/rclone.conf}" || true
  echo "copied to $BACKUP_REMOTE"
fi
