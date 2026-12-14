// Tables of the notifications area. Introspected from the Supabase schema (final state of
// supabase/migrations), without its row-level security: access rules live in the API.
import {
  pgTable,
  uuid,
  text,
  jsonb,
  timestamp,
  foreignKey,
  check,
  integer,
  boolean,
  index,
  smallint,
  primaryKey,
} from 'drizzle-orm/pg-core';
import { sql } from 'drizzle-orm';
import { notifyPrivate } from './schemas.js';
import { users } from './auth.js';
import { matches } from './cricket.js';
import { clubs } from './clubs.js';

export const notifications = pgTable(
  'notifications',
  {
    id: uuid().defaultRandom().primaryKey().notNull(),
    userId: uuid('user_id').notNull(),
    clubId: uuid('club_id'),
    kind: text().notNull(),
    title: text().notNull(),
    body: text().default('').notNull(),
    link: text().default('').notNull(),
    data: jsonb().default({}).notNull(),
    readAt: timestamp('read_at', { withTimezone: true, mode: 'date' }),
    pushedAt: timestamp('pushed_at', { withTimezone: true, mode: 'date' }),
    createdAt: timestamp('created_at', { withTimezone: true, mode: 'date' })
      .defaultNow()
      .notNull(),
  },
  (table) => [
    index('notifications_unread_idx')
      .using('btree', table.userId.asc().nullsLast())
      .where(sql`(read_at IS NULL)`),
    index('notifications_user_idx').using(
      'btree',
      table.userId.asc().nullsLast(),
      table.createdAt.desc().nullsFirst(),
    ),
    foreignKey({
      columns: [table.clubId],
      foreignColumns: [clubs.id],
      name: 'notifications_club_id_fkey',
    }).onDelete('cascade'),
    foreignKey({
      columns: [table.userId],
      foreignColumns: [users.id],
      name: 'notifications_user_id_fkey',
    }).onDelete('cascade'),
  ],
);

export const pushTokens = pgTable(
  'push_tokens',
  {
    token: text().primaryKey().notNull(),
    userId: uuid('user_id').notNull(),
    platform: text().default('android').notNull(),
    device: text().default('').notNull(),
    updatedAt: timestamp('updated_at', { withTimezone: true, mode: 'date' })
      .defaultNow()
      .notNull()
      .$onUpdate(() => new Date()),
  },
  (table) => [
    index('push_tokens_user_idx').using(
      'btree',
      table.userId.asc().nullsLast(),
    ),
    foreignKey({
      columns: [table.userId],
      foreignColumns: [users.id],
      name: 'push_tokens_user_id_fkey',
    }).onDelete('cascade'),
  ],
);

export const notificationPrefs = pgTable(
  'notification_prefs',
  {
    userId: uuid('user_id').primaryKey().notNull(),
    muted: text()
      .array()
      .default(sql`'{}'`)
      .notNull(),
    quiet: boolean().default(true).notNull(),
    quietFrom: smallint('quiet_from').default(23).notNull(),
    quietTo: smallint('quiet_to').default(7).notNull(),
    updatedAt: timestamp('updated_at', { withTimezone: true, mode: 'date' })
      .defaultNow()
      .notNull()
      .$onUpdate(() => new Date()),
  },
  (table) => [
    foreignKey({
      columns: [table.userId],
      foreignColumns: [users.id],
      name: 'notification_prefs_user_id_fkey',
    }).onDelete('cascade'),
    check(
      'notification_prefs_quiet_from_check',
      sql`(quiet_from >= 0) AND (quiet_from <= 23)`,
    ),
    check(
      'notification_prefs_quiet_to_check',
      sql`(quiet_to >= 0) AND (quiet_to <= 23)`,
    ),
  ],
);

export const notifySent = notifyPrivate.table('sent', {
  key: text().primaryKey().notNull(),
  at: timestamp({ withTimezone: true, mode: 'date' }).defaultNow().notNull(),
});

export const notifyLiveSent = notifyPrivate.table(
  'live_sent',
  {
    matchId: uuid('match_id').primaryKey().notNull(),
    at: timestamp({ withTimezone: true, mode: 'date' }).defaultNow().notNull(),
    pending: boolean().default(false).notNull(),
    card: jsonb(),
  },
  (table) => [
    index('live_sent_pending_idx')
      .using('btree', table.at.asc().nullsLast())
      .where(sql`pending`),
    foreignKey({
      columns: [table.matchId],
      foreignColumns: [matches.id],
      name: 'live_sent_match_id_fkey',
    }).onDelete('cascade'),
  ],
);

export const notifyConfig = notifyPrivate.table(
  'config',
  {
    id: integer().default(1).primaryKey().notNull(),
    pushUrl: text('push_url').default('').notNull(),
    pushSecret: text('push_secret').default('').notNull(),
    vapidPublic: text('vapid_public').default('').notNull(),
    vapidPrivate: text('vapid_private').default('').notNull(),
  },
  () => [check('config_id_check', sql`id = 1`)],
);

export const notifyMatchFollows = notifyPrivate.table(
  'match_follows',
  {
    matchId: uuid('match_id').notNull(),
    token: text().notNull(),
    platform: text().notNull(),
    userId: uuid('user_id'),
    createdAt: timestamp('created_at', { withTimezone: true, mode: 'date' })
      .defaultNow()
      .notNull(),
  },
  (table) => [
    index('match_follows_token_idx').using(
      'btree',
      table.token.asc().nullsLast(),
    ),
    foreignKey({
      columns: [table.matchId],
      foreignColumns: [matches.id],
      name: 'match_follows_match_id_fkey',
    }).onDelete('cascade'),
    foreignKey({
      columns: [table.userId],
      foreignColumns: [users.id],
      name: 'match_follows_user_id_fkey',
    }).onDelete('set null'),
    primaryKey({
      columns: [table.matchId, table.token],
      name: 'match_follows_pkey',
    }),
    check(
      'match_follows_platform_check',
      sql`platform = ANY (ARRAY['android'::text, 'web'::text])`,
    ),
  ],
);
