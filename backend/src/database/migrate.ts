import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { drizzle } from 'drizzle-orm/node-postgres';
import { migrate } from 'drizzle-orm/node-postgres/migrator';
import pg from 'pg';

export const MIGRATIONS_FOLDER = path.resolve(
  import.meta.dirname,
  '../../drizzle',
);

/**
 * Applies every migration in drizzle/ that the database doesn't have yet.
 * Safe to run on each deploy and from several containers at once: an advisory
 * lock lets one run while the others wait.
 */
export async function runMigrations(
  databaseUrl: string,
  folder = MIGRATIONS_FOLDER,
): Promise<void> {
  const client = new pg.Client({
    connectionString: databaseUrl,
    application_name: 'cricket-migrate',
  });
  await client.connect();
  try {
    await client.query('select pg_advisory_lock(727274)');
    await migrate(drizzle(client), { migrationsFolder: folder });
    await client.query('select pg_advisory_unlock(727274)');
  } finally {
    await client.end();
  }
}

const isMain =
  process.argv[1] &&
  path.resolve(process.argv[1]) === fileURLToPath(import.meta.url);
if (isMain) {
  const url = process.env.DATABASE_URL;
  if (!url) {
    console.error('DATABASE_URL is not set');
    process.exit(1);
  }
  runMigrations(url)
    .then(() => console.log('Migrations applied'))
    .catch((err: unknown) => {
      console.error('Migration failed:', err);
      process.exit(1);
    });
}
