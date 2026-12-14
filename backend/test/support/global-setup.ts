import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { readdirSync, readFileSync } from 'node:fs';
import path from 'node:path';
import pg from 'pg';
import {
  runMigrations,
  MIGRATIONS_FOLDER,
} from '../../src/database/migrate.js';

/**
 * The migrated template every test file copies. Its name carries a hash of the
 * migrations, so worktrees with different migrations never share (or drop)
 * each other's template.
 */
export function templateDb(): string {
  return `cricket_tpl_${migrationsHash()}`;
}

export function adminUrl(): string {
  return (
    process.env.TEST_DATABASE_URL ??
    'postgres://postgres@localhost:54330/postgres'
  );
}

export function databaseUrl(name: string): string {
  const u = new URL(adminUrl());
  u.pathname = `/${name}`;
  return u.toString();
}

async function canConnect(): Promise<boolean> {
  const c = new pg.Client({ connectionString: adminUrl() });
  try {
    await c.connect();
    await c.end();
    return true;
  } catch {
    return false;
  }
}

let cachedHash: string | undefined;
function migrationsHash(): string {
  if (cachedHash) return cachedHash;
  const h = createHash('sha256');
  for (const f of readdirSync(MIGRATIONS_FOLDER, { recursive: true })
    .map(String)
    .sort()) {
    if (f.endsWith('.sql') || f.endsWith('.json'))
      h.update(f).update(readFileSync(path.join(MIGRATIONS_FOLDER, f)));
  }
  cachedHash = h.digest('hex').slice(0, 16);
  return cachedHash;
}

/**
 * Once per test run: makes sure a PostgreSQL is up (starting the local one if
 * needed) and builds a template database with every migration. Each test file
 * then copies the template into its own database (fast, isolated).
 */
export default async function setup(): Promise<void> {
  if (!(await canConnect())) {
    execFileSync(
      'bash',
      [path.resolve(import.meta.dirname, '../../scripts/local-db.sh')],
      { stdio: 'inherit' },
    );
  }
  const name = templateDb();
  const admin = new pg.Client({ connectionString: adminUrl() });
  await admin.connect();
  try {
    // Parallel runs (other worktrees) wait here instead of racing.
    await admin.query(`select pg_advisory_lock(hashtext($1))`, [name]);
    const { rows } = await admin.query<{ description: string | null }>(
      `select shobj_description(oid, 'pg_database') as description from pg_database where datname = $1`,
      [name],
    );
    if (rows[0]?.description === 'ready') return;
    await admin.query(`drop database if exists ${name} with (force)`);
    await admin.query(`create database ${name}`);
    await runMigrations(databaseUrl(name));
    await admin.query(`comment on database ${name} is 'ready'`);
  } finally {
    await admin.end();
  }
}
