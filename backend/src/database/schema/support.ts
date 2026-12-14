// Tables of the support area. Introspected from the Supabase schema (final state of
// supabase/migrations), without its row-level security: access rules live in the API.
import {
  pgTable,
  unique,
  uuid,
  text,
  jsonb,
  timestamp,
  foreignKey,
  check,
  integer,
  boolean,
  index,
  bigserial,
  bigint,
} from 'drizzle-orm/pg-core';
import { sql } from 'drizzle-orm';
import { users } from './auth.js';
import { clubs } from './clubs.js';

export const supportTickets = pgTable(
  'support_tickets',
  {
    id: uuid().defaultRandom().primaryKey().notNull(),
    // You can use { mode: "bigint" } if numbers are exceeding js number limitations
    number: bigint({ mode: 'number' }).generatedAlwaysAsIdentity(),
    userId: uuid('user_id'),
    clubId: uuid('club_id'),
    source: text().default('app').notNull(),
    name: text().default('').notNull(),
    email: text().default('').notNull(),
    phone: text().default('').notNull(),
    subject: text().notNull(),
    category: text().default('general').notNull(),
    status: text().default('open').notNull(),
    priority: text().default('normal').notNull(),
    webTokenHash: text('web_token_hash'),
    originHash: text('origin_hash'),
    fileKey: uuid('file_key').defaultRandom().notNull(),
    lastMessageAt: timestamp('last_message_at', {
      withTimezone: true,
      mode: 'date',
    })
      .defaultNow()
      .notNull(),
    lastFrom: text('last_from').default('user').notNull(),
    userUnread: integer('user_unread').default(0).notNull(),
    adminUnread: integer('admin_unread').default(0).notNull(),
    resolvedAt: timestamp('resolved_at', { withTimezone: true, mode: 'date' }),
    closedAt: timestamp('closed_at', { withTimezone: true, mode: 'date' }),
    createdAt: timestamp('created_at', { withTimezone: true, mode: 'date' })
      .defaultNow()
      .notNull(),
    updatedAt: timestamp('updated_at', { withTimezone: true, mode: 'date' })
      .defaultNow()
      .notNull()
      .$onUpdate(() => new Date()),
  },
  (table) => [
    index('support_tickets_email_idx').using(
      'btree',
      sql`lower(email)`,
      sql`created_at`,
    ),
    index('support_tickets_origin_idx').using(
      'btree',
      table.originHash.asc().nullsLast(),
      table.createdAt.asc().nullsLast(),
    ),
    index('support_tickets_status_idx').using(
      'btree',
      table.status.asc().nullsLast(),
      table.lastMessageAt.desc().nullsFirst(),
    ),
    index('support_tickets_user_idx').using(
      'btree',
      table.userId.asc().nullsLast(),
      table.lastMessageAt.desc().nullsFirst(),
    ),
    foreignKey({
      columns: [table.clubId],
      foreignColumns: [clubs.id],
      name: 'support_tickets_club_id_fkey',
    }).onDelete('set null'),
    foreignKey({
      columns: [table.userId],
      foreignColumns: [users.id],
      name: 'support_tickets_user_id_fkey',
    }).onDelete('set null'),
    unique('support_tickets_number_key').on(table.number),
    unique('support_tickets_web_token_hash_key').on(table.webTokenHash),
    unique('support_tickets_file_key_key').on(table.fileKey),
    check(
      'support_tickets_category_check',
      sql`category = ANY (ARRAY['general'::text, 'account'::text, 'billing'::text, 'scoring'::text, 'live'::text, 'bug'::text, 'other'::text])`,
    ),
    check(
      'support_tickets_last_from_check',
      sql`last_from = ANY (ARRAY['user'::text, 'admin'::text])`,
    ),
    check(
      'support_tickets_priority_check',
      sql`priority = ANY (ARRAY['low'::text, 'normal'::text, 'high'::text, 'urgent'::text])`,
    ),
    check(
      'support_tickets_source_check',
      sql`source = ANY (ARRAY['app'::text, 'website'::text])`,
    ),
    check(
      'support_tickets_status_check',
      sql`status = ANY (ARRAY['open'::text, 'in_progress'::text, 'waiting_on_user'::text, 'resolved'::text, 'closed'::text])`,
    ),
    check(
      'support_tickets_subject_check',
      sql`(length(subject) >= 1) AND (length(subject) <= 140)`,
    ),
  ],
);

export const supportMessages = pgTable(
  'support_messages',
  {
    id: uuid().defaultRandom().primaryKey().notNull(),
    ticketId: uuid('ticket_id').notNull(),
    authorId: uuid('author_id'),
    fromAdmin: boolean('from_admin').default(false).notNull(),
    kind: text().default('message').notNull(),
    body: text().default('').notNull(),
    files: jsonb().default([]).notNull(),
    createdAt: timestamp('created_at', { withTimezone: true, mode: 'date' })
      .defaultNow()
      .notNull(),
  },
  (table) => [
    index('support_messages_ticket_idx').using(
      'btree',
      table.ticketId.asc().nullsLast(),
      table.createdAt.asc().nullsLast(),
    ),
    foreignKey({
      columns: [table.authorId],
      foreignColumns: [users.id],
      name: 'support_messages_author_id_fkey',
    }).onDelete('set null'),
    foreignKey({
      columns: [table.ticketId],
      foreignColumns: [supportTickets.id],
      name: 'support_messages_ticket_id_fkey',
    }).onDelete('cascade'),
    check('support_messages_body_check', sql`length(body) <= 5000`),
    check(
      'support_messages_files_check',
      sql`jsonb_typeof(files) = 'array'::text`,
    ),
    check(
      'support_messages_kind_check',
      sql`kind = ANY (ARRAY['message'::text, 'event'::text])`,
    ),
  ],
);

export const siteVisits = pgTable(
  'site_visits',
  {
    id: text().primaryKey().notNull(),
    visitorId: text('visitor_id').notNull(),
    startedAt: timestamp('started_at', { withTimezone: true, mode: 'date' })
      .defaultNow()
      .notNull(),
    lastAt: timestamp('last_at', { withTimezone: true, mode: 'date' })
      .defaultNow()
      .notNull(),
    landingPath: text('landing_path').notNull(),
    referrerHost: text('referrer_host'),
    source: text().default('direct').notNull(),
    medium: text().default('direct').notNull(),
    campaign: text(),
    country: text(),
    region: text(),
    city: text(),
    device: text().default('computer').notNull(),
    os: text().default('Other').notNull(),
    browser: text().default('Other').notNull(),
    lang: text(),
    pages: integer().default(1).notNull(),
    clicks: integer().default(0).notNull(),
    downloads: integer().default(0).notNull(),
    lastButton: text('last_button'),
    seconds: integer().default(0).notNull(),
  },
  (table) => [
    index('site_visits_last').using('btree', table.lastAt.desc().nullsFirst()),
    index('site_visits_started').using(
      'btree',
      table.startedAt.desc().nullsFirst(),
    ),
    index('site_visits_visitor').using(
      'btree',
      table.visitorId.asc().nullsLast(),
      table.startedAt.desc().nullsFirst(),
    ),
    check(
      'site_visits_device_check',
      sql`device = ANY (ARRAY['phone'::text, 'tablet'::text, 'computer'::text])`,
    ),
    check('site_visits_id_check', sql`id ~ '^v_[a-z0-9]{8,40}$'::text`),
    check(
      'site_visits_visitor_id_check',
      sql`visitor_id ~ '^u_[a-z0-9]{8,40}$'::text`,
    ),
  ],
);

export const siteEvents = pgTable(
  'site_events',
  {
    id: bigserial({ mode: 'bigint' }).primaryKey().notNull(),
    visitId: text('visit_id').notNull(),
    at: timestamp({ withTimezone: true, mode: 'date' }).defaultNow().notNull(),
    kind: text().notNull(),
    path: text().notNull(),
    button: text(),
    target: text(),
  },
  (table) => [
    index('site_events_at').using('btree', table.at.desc().nullsFirst()),
    index('site_events_visit').using('btree', table.visitId.asc().nullsLast()),
    foreignKey({
      columns: [table.visitId],
      foreignColumns: [siteVisits.id],
      name: 'site_events_visit_id_fkey',
    }).onDelete('cascade'),
    check(
      'site_events_kind_check',
      sql`kind = ANY (ARRAY['view'::text, 'click'::text])`,
    ),
  ],
);
