/**
 * Copies the Supabase project's data into this API's database, once, when
 * moving off Supabase:
 *
 * - every table of `public`, `fb_private`, `notify_private` and
 *   `relay_private` (the schema has the same tables and columns);
 * - the sign-in accounts from Supabase's `auth.users`: ids, emails and bcrypt
 *   password hashes are kept, so nobody loses their account or password;
 * - the files of the `logos`, `payment-receipts` and `support-files` buckets
 *   (through the Storage API, into this API's storage).
 *
 * Supabase is read in one read-only snapshot, and this database is written in
 * one transaction: either everything lands or nothing does. Row counts are
 * compared table by table before the commit. Sign-in sessions are not copied:
 * everyone signs in once on the new backend. Logo links that point at Supabase
 * Storage are rewritten to `APP_PUBLIC_URL/v1/files/logos/...`.
 *
 * Usage (after `migrate`, see the README):
 *   SUPABASE_DB_URL=... SUPABASE_URL=... SUPABASE_SERVICE_ROLE_KEY=... \
 *   node dist/database/copy-from-supabase.js [--dry-run] [--replace] [--skip-files]
 */
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import pg from 'pg';
import { AppConfig } from '../config/app-config.js';
import { envSchema } from '../config/env.js';
import { BUCKETS, type Bucket } from '../infra/storage/buckets.js';
import { StorageService } from '../infra/storage/storage.service.js';

/** Schemas copied table by table (auth.users is copied on its own). */
export const COPIED_SCHEMAS = [
  'public',
  'fb_private',
  'notify_private',
  'relay_private',
];
/** This API's own sign-in state; Supabase's sessions can't be used here. */
const NOT_COPIED = new Set([
  'auth.sessions',
  'auth.refresh_tokens',
  'auth.one_time_codes',
]);
const BATCH = 1000;
const LINK_TYPES = /^(text|character varying.*|jsonb|json|text\[\])$/;

/** auth.users of Supabase -> this API's auth.users (only these columns differ). */
const AUTH_USERS: Record<string, { from: string | null; expr: string }> = {
  email: { from: 'email', expr: 'lower(email)' },
  phone: { from: 'phone', expr: "nullif(phone, '')" },
  password_hash: {
    from: 'encrypted_password',
    expr: "nullif(encrypted_password, '')",
  },
  raw_user_meta_data: {
    from: 'raw_user_meta_data',
    expr: "coalesce(raw_user_meta_data, '{}')::jsonb",
  },
  raw_app_meta_data: {
    from: 'raw_app_meta_data',
    expr: "coalesce(raw_app_meta_data, '{}')::jsonb",
  },
  created_at: { from: 'created_at', expr: 'coalesce(created_at, now())' },
  updated_at: {
    from: 'updated_at',
    expr: 'coalesce(updated_at, created_at, now())',
  },
};

export interface CopyOptions {
  /** Supabase's Postgres (read only). */
  sourceUrl: string;
  /** This API's database, migrated. */
  targetUrl: string;
  /** Copy and check everything, then roll back. */
  dryRun?: boolean;
  /** Wipe a target that already holds data (clubs or accounts) first. */
  replace?: boolean;
  /** With both set, logo links are rewritten from Supabase Storage to this API. */
  supabaseUrl?: string;
  appPublicUrl?: string;
  log?: (line: string) => void;
}

export interface TableCount {
  table: string;
  source: number;
  copied: number;
}

export interface CopyReport {
  tables: TableCount[];
  /** Tables of this schema that Supabase doesn't have (left as migrated). */
  missingInSource: string[];
  /** Supabase tables this schema doesn't have (not copied). */
  notInTarget: string[];
  /** Accounts that came with a password. */
  passwords: number;
  /** Values whose logo links were rewritten. */
  rewrittenLinks: number;
  committed: boolean;
}

interface ForeignKey {
  parent: string;
  cols: string[];
}

export interface Table {
  key: string;
  sql: string;
  columns: {
    name: string;
    type: string;
    generated: boolean;
    nullable: boolean;
  }[];
  pk: string[];
  fks: ForeignKey[];
}

const ident = (s: string): string => `"${s.replace(/"/g, '""')}"`;
const qualified = (key: string): string =>
  key
    .split('.')
    .map((p) => ident(p))
    .join('.');

async function tablesOf(db: pg.ClientBase): Promise<string[]> {
  const r = await db.query<{ key: string }>(
    `select n.nspname || '.' || c.relname as key
       from pg_class c join pg_namespace n on n.oid = c.relnamespace
      where c.relkind in ('r', 'p')
        and (n.nspname = any($1) or (n.nspname = 'auth' and c.relname = 'users'))
      order by 1`,
    [COPIED_SCHEMAS],
  );
  return r.rows.map((x) => x.key);
}

async function columnsOf(
  db: pg.ClientBase,
  key: string,
): Promise<Table['columns']> {
  const r = await db.query<Table['columns'][number]>(
    `select a.attname as name, format_type(a.atttypid, a.atttypmod) as type,
            a.attgenerated <> '' as generated, not a.attnotnull as nullable
       from pg_attribute a
      where a.attrelid = to_regclass($1) and a.attnum > 0 and not a.attisdropped
      order by a.attnum`,
    [qualified(key)],
  );
  return r.rows;
}

async function describe(db: pg.ClientBase, key: string): Promise<Table> {
  const columns = await columnsOf(db, key);
  const pk = await db.query<{ name: string }>(
    `select a.attname as name
       from pg_index i join pg_attribute a on a.attrelid = i.indrelid and a.attnum = any(i.indkey)
      where i.indrelid = to_regclass($1) and i.indisprimary
      order by array_position(i.indkey::int2[], a.attnum)`,
    [qualified(key)],
  );
  const fks = await db.query<{ parent: string; cols: string[] }>(
    `select pn.nspname || '.' || p.relname as parent,
            array(select a.attname::text from pg_attribute a
                   where a.attrelid = k.conrelid and a.attnum = any(k.conkey)) as cols
       from pg_constraint k
       join pg_class p on p.oid = k.confrelid
       join pg_namespace pn on pn.oid = p.relnamespace
      where k.contype = 'f' and k.conrelid = to_regclass($1)`,
    [qualified(key)],
  );
  return {
    key,
    sql: qualified(key),
    columns,
    pk: pk.rows.map((x) => x.name),
    fks: fks.rows,
  };
}

/**
 * Parents before children (foreign keys). A column that points at its own
 * table (a club that referred another), or that closes a loop between tables
 * (a match and its fixture point at each other), is written as null first and
 * filled in once every row is in. Only columns that may be null are put off
 * that way; a loop with none of them can't be copied and is reported.
 */
export function loadPlan(tables: Table[]): {
  order: Table[];
  later: Map<string, string[]>;
} {
  const byKey = new Map(tables.map((t) => [t.key, t]));
  const done = new Set<string>();
  const putOff = new Set<ForeignKey>();
  const later = new Map<string, Set<string>>();
  const order: Table[] = [];
  const nullable = (t: Table, cols: string[]) =>
    cols.every((c) => t.columns.find((x) => x.name === c)?.nullable);
  const putOffFk = (t: Table, f: ForeignKey) => {
    putOff.add(f);
    const cols = later.get(t.key) ?? new Set<string>();
    for (const c of f.cols) cols.add(c);
    later.set(t.key, cols);
  };
  for (const t of tables)
    for (const f of t.fks)
      if (f.parent === t.key && nullable(t, f.cols)) putOffFk(t, f);
  /** The other tables still to load that this one points at. */
  const waitsOn = (t: Table) =>
    t.fks.filter(
      (f) =>
        f.parent !== t.key &&
        !putOff.has(f) &&
        byKey.has(f.parent) &&
        !done.has(f.parent),
    );

  while (order.length < tables.length) {
    const rest = tables.filter((t) => !done.has(t.key));
    const ready = rest.filter((t) => !waitsOn(t).length);
    if (ready.length) {
      for (const t of ready) {
        done.add(t.key);
        order.push(t);
      }
      continue;
    }
    // Every table left waits on another one left, so following those
    // references comes back to a table already seen: that's a loop.
    const path: Table[] = [];
    let at = rest[0]!;
    while (!path.includes(at)) {
      path.push(at);
      at = byKey.get(waitsOn(at)[0]!.parent)!;
    }
    const loop = path.slice(path.indexOf(at));
    const cut = loop.findIndex((child, i) => {
      const parent = loop[(i + 1) % loop.length]!;
      return waitsOn(child)
        .filter((f) => f.parent === parent.key)
        .every((f) => nullable(child, f.cols));
    });
    if (cut < 0)
      throw new Error(
        `Foreign keys form a loop with no column that may be null: ${loop
          .map((t) => t.key)
          .join(' -> ')}`,
      );
    const child = loop[cut]!;
    const parent = loop[(cut + 1) % loop.length]!;
    for (const f of waitsOn(child).filter((x) => x.parent === parent.key))
      putOffFk(child, f);
  }
  return {
    order,
    later: new Map([...later].map(([k, cols]) => [k, [...cols]])),
  };
}

/** Streams `select` rows as JSON arrays of up to BATCH rows (a cursor in the snapshot). */
async function* batches(
  source: pg.ClientBase,
  select: string,
): AsyncGenerator<string> {
  const cursor = `copy_${Math.random().toString(36).slice(2)}`;
  await source.query(
    `declare ${cursor} no scroll cursor for select row_to_json(t)::text as j from (${select}) t`,
  );
  try {
    for (;;) {
      const r = await source.query<{ j: string }>(
        `fetch ${BATCH} from ${cursor}`,
      );
      if (!r.rows.length) return;
      yield `[${r.rows.map((x) => x.j).join(',')}]`;
    }
  } finally {
    await source.query(`close ${cursor}`);
  }
}

async function count(db: pg.ClientBase, sqlName: string): Promise<number> {
  const r = await db.query<{ n: number }>(
    `select count(*)::int as n from ${sqlName}`,
  );
  return r.rows[0]!.n;
}

/** Copies every table and the accounts; see the file's comment. */
export async function copyDatabase(opts: CopyOptions): Promise<CopyReport> {
  const log = opts.log ?? ((line: string) => console.log(line));
  const source = new pg.Client({
    connectionString: opts.sourceUrl,
    application_name: 'cricket-copy-source',
  });
  const target = new pg.Client({
    connectionString: opts.targetUrl,
    application_name: 'cricket-copy-target',
  });
  await source.connect();
  await target.connect();
  try {
    await source.query(
      'begin isolation level repeatable read read only deferrable',
    );
    const migrated = await target.query<{ ok: boolean }>(
      `select to_regclass('drizzle.__drizzle_migrations') is not null as ok`,
    );
    if (!migrated.rows[0]!.ok)
      throw new Error(
        'The target has no migrations: run `node dist/database/migrate.js` first.',
      );
    const holds =
      (await count(target, 'public.clubs')) +
      (await count(target, 'auth.users'));
    if (holds > 0 && !opts.replace)
      throw new Error(
        'The target already holds clubs or accounts. Use --replace to wipe it and copy again.',
      );

    const targetKeys = (await tablesOf(target)).filter(
      (k) => !NOT_COPIED.has(k),
    );
    const sourceKeys = new Set(await tablesOf(source));
    const missingInSource = targetKeys.filter((k) => !sourceKeys.has(k));
    const notInTarget = [...sourceKeys].filter(
      (k) => !targetKeys.includes(k) && !NOT_COPIED.has(k),
    );
    for (const k of missingInSource)
      log(`! ${k}: not in Supabase, left as migrated`);
    for (const k of notInTarget) log(`! ${k}: only in Supabase, not copied`);

    const described: Table[] = [];
    for (const k of targetKeys.filter((x) => sourceKeys.has(x)))
      described.push(await describe(target, k));
    const { order: tables, later: deferred } = loadPlan(described);

    await target.query('begin');
    await target.query(
      `truncate table ${tables.map((t) => t.sql).join(', ')} cascade`,
    );

    const fills: { t: Table; picks: { name: string; expr: string }[] }[] = [];
    for (const t of tables) {
      const have = new Set((await columnsOf(source, t.key)).map((c) => c.name));
      const picks: { name: string; expr: string }[] = [];
      for (const c of t.columns) {
        if (c.generated) continue;
        const special = t.key === 'auth.users' ? AUTH_USERS[c.name] : undefined;
        if (special) {
          if (special.from && have.has(special.from))
            picks.push({ name: c.name, expr: special.expr });
        } else if (have.has(c.name))
          picks.push({ name: c.name, expr: ident(c.name) });
      }
      const deferredCols = deferred.get(t.key) ?? [];
      const later = picks.filter((p) => deferredCols.includes(p.name));
      const now = picks.filter((p) => !deferredCols.includes(p.name));
      const cols = now.map((p) => ident(p.name)).join(', ');
      const select = `select ${now
        .map((p) => `${p.expr} as ${ident(p.name)}`)
        .join(', ')} from ${t.sql}`;
      for await (const json of batches(source, select)) {
        await target.query(
          `insert into ${t.sql} (${cols}) overriding system value
           select ${cols} from json_populate_recordset(null::${t.sql}, $1::json)`,
          [json],
        );
      }
      if (later.length) fills.push({ t, picks: later });
    }

    // The deferred foreign keys, now that every row they point at is in.
    for (const { t, picks: later } of fills) {
      if (!t.pk.length)
        throw new Error(`${t.key} needs a primary key to be copied`);
      const keyCols = t.pk.map((c) => ident(c));
      const sets = later
        .map((p) => `${ident(p.name)} = s.${ident(p.name)}`)
        .join(', ');
      const match = keyCols.map((c) => `t.${c} = s.${c}`).join(' and ');
      const selectLater = `select ${keyCols.join(', ')}, ${later
        .map((p) => `${p.expr} as ${ident(p.name)}`)
        .join(', ')} from ${t.sql} where ${later
        .map((p) => `${ident(p.name)} is not null`)
        .join(' or ')}`;
      for await (const json of batches(source, selectLater)) {
        await target.query(
          `update ${t.sql} t set ${sets}
             from json_populate_recordset(null::${t.sql}, $1::json) s where ${match}`,
          [json],
        );
      }
    }

    const counts: TableCount[] = [];
    for (const t of tables)
      counts.push({
        table: t.key,
        source: await count(source, t.sql),
        copied: await count(target, t.sql),
      });

    // Sequences and identities continue after the copied rows.
    for (const t of tables) {
      for (const c of t.columns) {
        const seq = await target.query<{ seq: string | null }>(
          'select pg_get_serial_sequence($1, $2) as seq',
          [t.sql, c.name],
        );
        const name = seq.rows[0]?.seq;
        if (!name) continue;
        await target.query(
          `select setval($1, coalesce(max(${ident(c.name)}), 1), max(${ident(c.name)}) is not null) from ${t.sql}`,
          [name],
        );
      }
    }

    let rewrittenLinks = 0;
    if (opts.supabaseUrl && opts.appPublicUrl) {
      const from = `${opts.supabaseUrl.replace(/\/+$/, '')}/storage/v1/object/public/logos/`;
      const to = `${opts.appPublicUrl.replace(/\/+$/, '')}/v1/files/logos/`;
      for (const t of tables)
        for (const c of t.columns) {
          if (c.generated || !LINK_TYPES.test(c.type)) continue;
          const col = ident(c.name);
          const r = await target.query(
            `update ${t.sql} set ${col} = replace(${col}::text, $1, $2)::${c.type}
              where strpos(${col}::text, $1) > 0`,
            [from, to],
          );
          rewrittenLinks += r.rowCount ?? 0;
        }
    }

    const passwords = (
      await target.query<{ n: number }>(
        'select count(*)::int as n from auth.users where password_hash is not null',
      )
    ).rows[0]!.n;
    const wrong = counts.filter((c) => c.source !== c.copied);
    if (wrong.length) {
      await target.query('rollback');
      throw new Error(
        `Row counts differ, nothing was kept: ${wrong
          .map((c) => `${c.table} ${c.copied}/${c.source}`)
          .join(', ')}`,
      );
    }
    if (opts.dryRun) await target.query('rollback');
    else await target.query('commit');
    return {
      tables: counts,
      missingInSource,
      notInTarget,
      passwords,
      rewrittenLinks,
      committed: !opts.dryRun,
    };
  } catch (err) {
    await target.query('rollback').catch(() => undefined);
    throw err;
  } finally {
    await source.query('rollback').catch(() => undefined);
    await source.end();
    await target.end();
  }
}

export interface FileCopyOptions {
  /** Supabase's Postgres, to list storage.objects. */
  sourceUrl: string;
  /** https://<ref>.supabase.co */
  supabaseUrl: string;
  serviceRoleKey: string;
  storage: StorageService;
  /** List and count only. */
  dryRun?: boolean;
  log?: (line: string) => void;
  fetchImpl?: typeof fetch;
}

export interface FileCopyReport {
  listed: number;
  copied: number;
  /** Already in this API's storage (a second run skips them). */
  present: number;
  failed: { bucket: string; name: string; error: string }[];
}

/** Copies the buckets' files through the Storage API; a second run only copies what's missing. */
export async function copyFiles(
  opts: FileCopyOptions,
): Promise<FileCopyReport> {
  const log = opts.log ?? ((line: string) => console.log(line));
  const fetchFn = opts.fetchImpl ?? fetch;
  const db = new pg.Client({
    connectionString: opts.sourceUrl,
    application_name: 'cricket-copy-files',
  });
  await db.connect();
  let objects: { bucket: Bucket; name: string; type: string | null }[];
  try {
    const r = await db.query<{
      bucket: Bucket;
      name: string;
      type: string | null;
    }>(
      `select bucket_id as bucket, name, metadata ->> 'mimetype' as type
         from storage.objects
        where bucket_id = any($1) and name is not null
          and name not like '%.emptyFolderPlaceholder'
        order by 1, 2`,
      [Object.keys(BUCKETS)],
    );
    objects = r.rows;
  } finally {
    await db.end();
  }
  const report: FileCopyReport = {
    listed: objects.length,
    copied: 0,
    present: 0,
    failed: [],
  };
  if (opts.dryRun) return report;
  const base = opts.supabaseUrl.replace(/\/+$/, '');
  for (const o of objects) {
    try {
      if (await opts.storage.get(o.bucket, o.name)) {
        report.present++;
        continue;
      }
      const url = `${base}/storage/v1/object/authenticated/${o.bucket}/${o.name
        .split('/')
        .map((p) => encodeURIComponent(p))
        .join('/')}`;
      const res = await fetchFn(url, {
        headers: {
          authorization: `Bearer ${opts.serviceRoleKey}`,
          apikey: opts.serviceRoleKey,
        },
        signal: AbortSignal.timeout(60_000),
      });
      if (!res.ok) throw new Error(`Supabase answered ${res.status}`);
      const body = Buffer.from(await res.arrayBuffer());
      const type =
        o.type ||
        res.headers.get('content-type')?.split(';')[0] ||
        'application/octet-stream';
      await opts.storage.put(o.bucket, o.name, body, type);
      report.copied++;
    } catch (err) {
      const error = err instanceof Error ? err.message : String(err);
      report.failed.push({ bucket: o.bucket, name: o.name, error });
      log(`! ${o.bucket}/${o.name}: ${error}`);
    }
  }
  return report;
}

/** This API's storage, from the same settings the API reads. */
export function storageFromEnv(env: NodeJS.ProcessEnv): StorageService {
  const cfg = envSchema
    .pick({
      APP_PUBLIC_URL: true,
      STORAGE_DRIVER: true,
      STORAGE_DIR: true,
      S3_ENDPOINT: true,
      S3_REGION: true,
      S3_BUCKET: true,
      S3_ACCESS_KEY: true,
      S3_SECRET_KEY: true,
      S3_FORCE_PATH_STYLE: true,
    })
    .parse(env);
  const config = new AppConfig({
    get: (key: keyof typeof cfg) => cfg[key],
  } as never);
  return new StorageService(config);
}

async function main(): Promise<number> {
  const args = new Set(process.argv.slice(2));
  const env = process.env;
  if (!env.DATABASE_URL || !env.SUPABASE_DB_URL) {
    console.error(
      'Set DATABASE_URL (this API) and SUPABASE_DB_URL (Supabase, read only).',
    );
    return 1;
  }
  const dryRun = args.has('--dry-run');
  const report = await copyDatabase({
    sourceUrl: env.SUPABASE_DB_URL,
    targetUrl: env.DATABASE_URL,
    dryRun,
    replace: args.has('--replace'),
    supabaseUrl: env.SUPABASE_URL,
    appPublicUrl: env.APP_PUBLIC_URL,
  });
  const width = Math.max(...report.tables.map((t) => t.table.length));
  for (const t of report.tables)
    console.log(`${t.table.padEnd(width)}  ${t.copied}`);
  const rows = report.tables.reduce((n, t) => n + t.copied, 0);
  console.log(
    `${report.tables.length} tables, ${rows} rows; ${report.passwords} accounts with a password; ` +
      `${report.rewrittenLinks} logo links pointed at this API. ` +
      (report.committed
        ? 'Saved.'
        : 'Dry run: nothing was kept (row counts matched).'),
  );

  if (args.has('--skip-files')) return 0;
  if (!env.SUPABASE_URL || !env.SUPABASE_SERVICE_ROLE_KEY) {
    console.log(
      'Files not copied: set SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY to copy them.',
    );
    return 0;
  }
  const files = await copyFiles({
    sourceUrl: env.SUPABASE_DB_URL,
    supabaseUrl: env.SUPABASE_URL,
    serviceRoleKey: env.SUPABASE_SERVICE_ROLE_KEY,
    storage: storageFromEnv(env),
    dryRun,
  });
  console.log(
    dryRun
      ? `${files.listed} files to copy.`
      : `Files: ${files.copied} copied, ${files.present} already there, ${files.failed.length} failed (of ${files.listed}).`,
  );
  return files.failed.length ? 1 : 0;
}

const isMain =
  process.argv[1] &&
  path.resolve(process.argv[1]) === fileURLToPath(import.meta.url);
if (isMain) {
  main()
    .then((code) => process.exit(code))
    .catch((err: unknown) => {
      console.error(
        'Copy failed, nothing was kept:',
        err instanceof Error ? err.message : err,
      );
      process.exit(1);
    });
}
