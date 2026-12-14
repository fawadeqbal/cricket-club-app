import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { readdirSync, readFileSync } from 'node:fs';
import path from 'node:path';
import pg from 'pg';
import {
  runMigrations,
  MIGRATIONS_FOLDER,
} from '../../src/database/migrate.js';

export const TEMPLATE_DB = 'cricket_test_template';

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

function migrationsHash(): string {
  const h = createHash('sha256');
  for (const f of readdirSync(MIGRATIONS_FOLDER, { recursive: true })
    .map(String)
    .sort()) {
    if (f.endsWith('.sql') || f.endsWith('.json'))
      h.update(f).update(readFileSync(path.join(MIGRATIONS_FOLDER, f)));
  }
  return h.digest('hex').slice(0, 16);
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
  const hash = migrationsHash();
  const admin = new pg.Client({ connectionString: adminUrl() });
  await admin.connect();
  try {
    const { rows } = await admin.query<{ description: string | null }>(
      `select shobj_description(oid, 'pg_database') as description from pg_database where datname = $1`,
      [TEMPLATE_DB],
    );
    if (rows[0]?.description === hash) return;
    await admin.query(`drop database if exists ${TEMPLATE_DB} with (force)`);
    await admin.query(`create database ${TEMPLATE_DB}`);
    await runMigrations(databaseUrl(TEMPLATE_DB));
    await admin.query(`comment on database ${TEMPLATE_DB} is '${hash}'`);
  } finally {
    await admin.end();
  }
}
