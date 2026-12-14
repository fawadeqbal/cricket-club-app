#!/usr/bin/env bash
# Writes the final state of the Supabase database (after every migration in
# supabase/migrations) as plain files, for porting it to this backend:
#
#   functions/<schema>/<name>.sql   every SQL function, final version only
#   policies.sql                    row-level security (who may read/write what)
#   triggers.sql                    triggers and the function each runs
#   views.sql, cron.sql, buckets.sql, tables.txt
#
# Usage: backend/scripts/export-legacy.sh [out-dir]   (default /tmp/legacy-ref)
# Needs Postgres 16 binaries; builds the database with supabase/tests/run_local.sh.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
out=${1:-/tmp/legacy-ref}
PGBIN=${PGBIN:-/usr/lib/postgresql/16/bin}
PORT=${PORT:-54329}
DIR=${DIR:-/tmp/cricket-pg}

if ! "$PGBIN/pg_isready" -q -h "$DIR" -p "$PORT"; then
  KEEP=1 SEED=1 "$root/supabase/tests/run_local.sh" >/dev/null
fi
q() { "$PGBIN/psql" -h "$DIR" -p "$PORT" -U postgres -d app -X -A -t -v ON_ERROR_STOP=1 "$@"; }

rm -rf "$out" && mkdir -p "$out/functions"
schemas="'public','fb_private','notify_private','relay_private','support_private'"

q -c "select n.nspname, p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname in ($schemas) group by 1, 2 order by 1, 2" |
while IFS='|' read -r s f; do
  mkdir -p "$out/functions/$s"
  q -c "select string_agg(pg_get_functiondef(p.oid) || ';', E'\n\n' order by p.oid)
        from pg_proc p join pg_namespace n on n.oid = p.pronamespace
        where n.nspname = '$s' and p.proname = '$f'" > "$out/functions/$s/$f.sql"
done

q -c "select format(E'-- %s.%s: %s (%s)\nusing: %s\ncheck: %s\n', schemaname, tablename, policyname, cmd,
             coalesce(qual, '-'), coalesce(with_check, '-'))
      from pg_policies order by schemaname, tablename, policyname" > "$out/policies.sql"

q -c "select format(E'-- %s on %s.%s\n%s;\n', t.tgname, n.nspname, c.relname, pg_get_triggerdef(t.oid))
      from pg_trigger t join pg_class c on c.oid = t.tgrelid join pg_namespace n on n.oid = c.relnamespace
      where not t.tgisinternal order by n.nspname, c.relname, t.tgname" > "$out/triggers.sql"

q -c "select format(E'create view %s.%s as\n%s\n', schemaname, viewname, definition)
      from pg_views where schemaname in ($schemas) order by schemaname, viewname" > "$out/views.sql"

q -c "select table_schema || '.' || table_name from information_schema.tables
      where table_schema in ($schemas, 'auth') and table_type = 'BASE TABLE' order by 1" > "$out/tables.txt"

grep -h -A6 "cron.schedule(" "$root"/supabase/migrations/*.sql > "$out/cron.sql" || true
grep -h -B2 -A8 "storage.buckets" "$root"/supabase/migrations/*.sql > "$out/buckets.sql" || true

echo "Wrote $(find "$out/functions" -name '*.sql' | wc -l) functions to $out"
