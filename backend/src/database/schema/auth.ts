// Tables of the auth area. Introspected from the Supabase schema (final state of
// supabase/migrations), without its row-level security: access rules live in the API.
import {
  pgTable,
  unique,
  uniqueIndex,
  uuid,
  varchar,
  text,
  jsonb,
  timestamp,
  foreignKey,
  inet,
  check,
  integer,
  boolean,
  index,
  bigint,
} from 'drizzle-orm/pg-core';
import { sql } from 'drizzle-orm';
import { auth } from './schemas.js';

/**
 * Sign-in accounts. Keeps the ids (and bcrypt password hashes) of Supabase's
 * auth.users, so existing rows import as they are and every foreign key that
 * pointed at auth.users still does.
 */
export const users = auth.table(
  'users',
  {
    id: uuid().defaultRandom().primaryKey().notNull(),
    /** Always stored lower-case. */
    email: varchar({ length: 255 }),
    phone: text(),
    /** argon2id (new) or bcrypt (imported from Supabase); null = code sign-in only. */
    passwordHash: text('password_hash'),
    emailConfirmedAt: timestamp('email_confirmed_at', {
      withTimezone: true,
      mode: 'date',
    }),
    rawUserMetaData: jsonb('raw_user_meta_data')
      .$type<Record<string, unknown>>()
      .default({})
      .notNull(),
    rawAppMetaData: jsonb('raw_app_meta_data')
      .$type<Record<string, unknown>>()
      .default({})
      .notNull(),
    /** Set by platform admins to block sign-in until this time. */
    bannedUntil: timestamp('banned_until', {
      withTimezone: true,
      mode: 'date',
    }),
    createdAt: timestamp('created_at', { withTimezone: true, mode: 'date' })
      .defaultNow()
      .notNull(),
    updatedAt: timestamp('updated_at', { withTimezone: true, mode: 'date' })
      .defaultNow()
      .notNull()
      .$onUpdate(() => new Date()),
    lastSignInAt: timestamp('last_sign_in_at', {
      withTimezone: true,
      mode: 'date',
    }),
  },
  (table) => [
    uniqueIndex('users_email_key').on(table.email),
    unique('users_phone_key').on(table.phone),
  ],
);

/**
 * One row per signed-in device. Deleting the row signs the device out: its
 * access token stops working at the next request and its refresh tokens go
 * with it. account_sessions keeps the device details and the history.
 */
export const authSessions = auth.table(
  'sessions',
  {
    id: uuid().defaultRandom().primaryKey().notNull(),
    userId: uuid('user_id').notNull(),
    createdAt: timestamp('created_at', { withTimezone: true, mode: 'date' })
      .defaultNow()
      .notNull(),
    updatedAt: timestamp('updated_at', { withTimezone: true, mode: 'date' })
      .defaultNow()
      .notNull()
      .$onUpdate(() => new Date()),
    /** Last time a refresh token was spent. */
    refreshedAt: timestamp('refreshed_at', {
      withTimezone: true,
      mode: 'date',
    }),
    /** The session ends at this time even if it keeps refreshing. */
    notAfter: timestamp('not_after', { withTimezone: true, mode: 'date' }),
    userAgent: text('user_agent'),
    ip: inet(),
  },
  (table) => [
    index('sessions_user_idx').on(table.userId),
    foreignKey({
      columns: [table.userId],
      foreignColumns: [users.id],
      name: 'sessions_user_id_fkey',
    }).onDelete('cascade'),
  ],
);

/** Rotating refresh tokens, stored as SHA-256. Each one can be spent once. */
export const refreshTokens = auth.table(
  'refresh_tokens',
  {
    id: bigint({ mode: 'number' }).primaryKey().generatedAlwaysAsIdentity(),
    sessionId: uuid('session_id').notNull(),
    tokenHash: text('token_hash').notNull(),
    createdAt: timestamp('created_at', { withTimezone: true, mode: 'date' })
      .defaultNow()
      .notNull(),
    /** When it was exchanged for a new one; a second use after the grace period ends the session. */
    usedAt: timestamp('used_at', { withTimezone: true, mode: 'date' }),
  },
  (table) => [
    uniqueIndex('refresh_tokens_hash_key').on(table.tokenHash),
    index('refresh_tokens_session_idx').on(table.sessionId),
    foreignKey({
      columns: [table.sessionId],
      foreignColumns: [authSessions.id],
      name: 'refresh_tokens_session_id_fkey',
    }).onDelete('cascade'),
  ],
);

/** Emailed six-digit sign-in codes, stored as HMAC-SHA-256. */
export const oneTimeCodes = auth.table(
  'one_time_codes',
  {
    id: uuid().defaultRandom().primaryKey().notNull(),
    email: varchar({ length: 255 }).notNull(),
    codeHash: text('code_hash').notNull(),
    attempts: integer().default(0).notNull(),
    expiresAt: timestamp('expires_at', {
      withTimezone: true,
      mode: 'date',
    }).notNull(),
    consumedAt: timestamp('consumed_at', { withTimezone: true, mode: 'date' }),
    ip: inet(),
    createdAt: timestamp('created_at', { withTimezone: true, mode: 'date' })
      .defaultNow()
      .notNull(),
  },
  (table) => [
    index('one_time_codes_email_idx').on(table.email, table.createdAt.desc()),
  ],
);

export const profiles = pgTable(
  'profiles',
  {
    id: uuid().primaryKey().notNull(),
    name: text().default('').notNull(),
    phone: text(),
    language: text().default('en').notNull(),
    createdAt: timestamp('created_at', { withTimezone: true, mode: 'date' })
      .defaultNow()
      .notNull(),
  },
  (table) => [
    foreignKey({
      columns: [table.id],
      foreignColumns: [users.id],
      name: 'profiles_id_fkey',
    }).onDelete('cascade'),
    check(
      'profiles_language_check',
      sql`language = ANY (ARRAY['en'::text, 'ur'::text])`,
    ),
  ],
);

export const accountSessions = pgTable(
  'account_sessions',
  {
    sessionId: uuid('session_id').primaryKey().notNull(),
    userId: uuid('user_id').notNull(),
    deviceKey: text('device_key').default('').notNull(),
    deviceName: text('device_name').default('').notNull(),
    platform: text().default('').notNull(),
    os: text().default('').notNull(),
    appVersion: text('app_version').default('').notNull(),
    method: text().default('email').notNull(),
    ip: inet(),
    isNewDevice: boolean('is_new_device').default(false).notNull(),
    reviewedAt: timestamp('reviewed_at', { withTimezone: true, mode: 'date' }),
    createdAt: timestamp('created_at', { withTimezone: true, mode: 'date' })
      .defaultNow()
      .notNull(),
    lastSeenAt: timestamp('last_seen_at', { withTimezone: true, mode: 'date' })
      .defaultNow()
      .notNull(),
    endedAt: timestamp('ended_at', { withTimezone: true, mode: 'date' }),
    endedBy: text('ended_by'),
  },
  (table) => [
    index('account_sessions_user_idx').using(
      'btree',
      table.userId.asc().nullsLast(),
      table.lastSeenAt.desc().nullsFirst(),
    ),
    foreignKey({
      columns: [table.userId],
      foreignColumns: [users.id],
      name: 'account_sessions_user_id_fkey',
    }).onDelete('cascade'),
  ],
);

export const accountEvents = pgTable(
  'account_events',
  {
    // You can use { mode: "bigint" } if numbers are exceeding js number limitations
    id: bigint({ mode: 'number' }).primaryKey().generatedAlwaysAsIdentity(),
    userId: uuid('user_id').notNull(),
    kind: text().notNull(),
    sessionId: uuid('session_id'),
    deviceKey: text('device_key').default('').notNull(),
    deviceName: text('device_name').default('').notNull(),
    platform: text().default('').notNull(),
    method: text(),
    ip: inet(),
    isNewDevice: boolean('is_new_device').default(false).notNull(),
    times: integer().default(1).notNull(),
    byDevice: text('by_device'),
    createdAt: timestamp('created_at', { withTimezone: true, mode: 'date' })
      .defaultNow()
      .notNull(),
  },
  (table) => [
    index('account_events_user_idx').using(
      'btree',
      table.userId.asc().nullsLast(),
      table.createdAt.desc().nullsFirst(),
    ),
    foreignKey({
      columns: [table.userId],
      foreignColumns: [users.id],
      name: 'account_events_user_id_fkey',
    }).onDelete('cascade'),
    check(
      'account_events_kind_check',
      sql`kind = ANY (ARRAY['signed_in'::text, 'signed_out'::text, 'signed_out_remote'::text, 'not_me'::text, 'code_sent'::text, 'wrong_code'::text])`,
    ),
  ],
);

export const ipPlaces = pgTable('ip_places', {
  ip: inet().primaryKey().notNull(),
  city: text().default('').notNull(),
  region: text().default('').notNull(),
  country: text().default('').notNull(),
  countryCode: text('country_code').default('').notNull(),
  network: text().default('').notNull(),
  lookedUpAt: timestamp('looked_up_at', { withTimezone: true, mode: 'date' })
    .defaultNow()
    .notNull(),
});
