import { defineConfig } from 'drizzle-kit';

// `npm run db:generate` writes a migration for schema changes in src/database/schema.
export default defineConfig({
  dialect: 'postgresql',
  schema: './src/database/schema/index.ts',
  out: './drizzle',
  schemaFilter: [
    'public',
    'auth',
    'fb_private',
    'notify_private',
    'relay_private',
    'integrations_private',
  ],
  dbCredentials: {
    url:
      process.env.DATABASE_URL ?? 'postgres://postgres@localhost:5432/cricket',
  },
  strict: true,
  verbose: true,
});
