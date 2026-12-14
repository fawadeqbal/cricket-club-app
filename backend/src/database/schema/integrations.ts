import { sql } from 'drizzle-orm';
import { check, foreignKey, text, timestamp, uuid } from 'drizzle-orm/pg-core';
import { users } from './auth.js';
import { integrationsPrivate } from './schemas.js';

/**
 * Keys of outside services that the platform owner sets in the admin panel
 * (email, push notifications, the Facebook app) instead of the server's .env.
 * Each value is sealed (modules/integrations/secret-box.ts) and never sent
 * back. New with the API: Supabase kept these in its dashboard and in its
 * Edge Functions' secrets.
 */
export const integrationSettings = integrationsPrivate.table(
  'settings',
  {
    key: text().primaryKey().notNull(),
    value: text().notNull(),
    updatedAt: timestamp('updated_at', { withTimezone: true, mode: 'date' })
      .defaultNow()
      .notNull()
      .$onUpdate(() => new Date()),
    updatedBy: uuid('updated_by'),
  },
  (table) => [
    foreignKey({
      columns: [table.updatedBy],
      foreignColumns: [users.id],
      name: 'settings_updated_by_fkey',
    }).onDelete('set null'),
    check(
      'settings_key_check',
      sql`key = ANY (ARRAY['email'::text, 'push'::text, 'facebook'::text])`,
    ),
  ],
);
