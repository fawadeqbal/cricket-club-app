// Tables of the facebook area. Introspected from the Supabase schema (final state of
// supabase/migrations), without its row-level security: access rules live in the API.
import {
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
  uniqueIndex,
  primaryKey,
} from 'drizzle-orm/pg-core';
import { sql } from 'drizzle-orm';
import { fbPrivate } from './schemas.js';
import { clubs } from './clubs.js';
import { liveCameras } from './live.js';

export const fbOauthStates = fbPrivate.table(
  'oauth_states',
  {
    state: text().primaryKey().notNull(),
    clubId: uuid('club_id').notNull(),
    userId: uuid('user_id'),
    createdAt: timestamp('created_at', { withTimezone: true, mode: 'date' })
      .defaultNow()
      .notNull(),
    kind: text().default('page').notNull(),
  },
  (table) => [
    foreignKey({
      columns: [table.clubId],
      foreignColumns: [clubs.id],
      name: 'oauth_states_club_id_fkey',
    }).onDelete('cascade'),
  ],
);

export const fbFanReads = fbPrivate.table(
  'fan_reads',
  {
    cameraId: uuid('camera_id').primaryKey().notNull(),
    at: timestamp({ withTimezone: true, mode: 'date' }).defaultNow().notNull(),
  },
  (table) => [
    foreignKey({
      columns: [table.cameraId],
      foreignColumns: [liveCameras.id],
      name: 'fan_reads_camera_id_fkey',
    }).onDelete('cascade'),
  ],
);

export const fbConfig = fbPrivate.table(
  'config',
  {
    id: integer().default(1).primaryKey().notNull(),
    graph: text().default('https://graph.facebook.com/v26.0').notNull(),
    usage: jsonb(),
    usageAt: timestamp('usage_at', { withTimezone: true, mode: 'date' }),
    busyUntil: timestamp('busy_until', { withTimezone: true, mode: 'date' }),
  },
  () => [check('config_id_check', sql`id = 1`)],
);

export const fbChoices = fbPrivate.table(
  'choices',
  {
    id: text().primaryKey().notNull(),
    clubId: uuid('club_id').notNull(),
    userId: uuid('user_id'),
    accountId: text('account_id').notNull(),
    accountName: text('account_name').default('').notNull(),
    items: jsonb().default([]).notNull(),
    createdAt: timestamp('created_at', { withTimezone: true, mode: 'date' })
      .defaultNow()
      .notNull(),
    state: text(),
  },
  (table) => [
    index('choices_state_idx').using('btree', table.state.asc().nullsLast()),
    foreignKey({
      columns: [table.clubId],
      foreignColumns: [clubs.id],
      name: 'choices_club_id_fkey',
    }).onDelete('cascade'),
  ],
);

export const fbLives = fbPrivate.table(
  'lives',
  {
    cameraId: uuid('camera_id').primaryKey().notNull(),
    pageId: text('page_id'),
    liveId: text('live_id'),
    streamUrl: text('stream_url'),
    createdAt: timestamp('created_at', { withTimezone: true, mode: 'date' })
      .defaultNow()
      .notNull(),
    endedAt: timestamp('ended_at', { withTimezone: true, mode: 'date' }),
    error: text(),
    errorAt: timestamp('error_at', { withTimezone: true, mode: 'date' }),
    permalink: text(),
    commentId: text('comment_id'),
    checkedAt: timestamp('checked_at', { withTimezone: true, mode: 'date' }),
    busyCount: integer('busy_count').default(0).notNull(),
  },
  (table) => [
    foreignKey({
      columns: [table.cameraId],
      foreignColumns: [liveCameras.id],
      name: 'lives_camera_id_fkey',
    }).onDelete('cascade'),
  ],
);

export const fbPhoneLives = fbPrivate.table(
  'phone_lives',
  {
    liveId: text('live_id').primaryKey().notNull(),
    clubId: uuid('club_id').notNull(),
    destinationId: uuid('destination_id'),
    pageId: text('page_id').notNull(),
    matchId: uuid('match_id'),
    userId: uuid('user_id'),
    streamUrl: text('stream_url'),
    createdAt: timestamp('created_at', { withTimezone: true, mode: 'date' })
      .defaultNow()
      .notNull(),
    seenAt: timestamp('seen_at', { withTimezone: true, mode: 'date' }),
    endedAt: timestamp('ended_at', { withTimezone: true, mode: 'date' }),
    note: text(),
    overlay: jsonb(),
    mode: text().default('auto').notNull(),
    standInAt: timestamp('stand_in_at', { withTimezone: true, mode: 'date' }),
    standInState: text('stand_in_state'),
    away: boolean().default(false).notNull(),
    handsOver: boolean('hands_over').default(false).notNull(),
  },
  (table) => [
    index('phone_lives_open')
      .using(
        'btree',
        table.clubId.asc().nullsLast(),
        table.matchId.asc().nullsLast(),
      )
      .where(sql`(ended_at IS NULL)`),
    foreignKey({
      columns: [table.clubId],
      foreignColumns: [clubs.id],
      name: 'phone_lives_club_id_fkey',
    }).onDelete('cascade'),
    check(
      'phone_lives_mode_check',
      sql`mode = ANY (ARRAY['auto'::text, 'score'::text])`,
    ),
  ],
);

export const fbJobs = fbPrivate.table(
  'jobs',
  {
    id: bigserial({ mode: 'bigint' }).primaryKey().notNull(),
    key: text(),
    clubId: uuid('club_id').notNull(),
    pageId: text('page_id').notNull(),
    method: text().notNull(),
    path: text().notNull(),
    params: jsonb().default({}).notNull(),
    after: text(),
    ctx: jsonb().default({}).notNull(),
    state: text().default('queued').notNull(),
    attempts: integer().default(0).notNull(),
    createdAt: timestamp('created_at', { withTimezone: true, mode: 'date' })
      .defaultNow()
      .notNull(),
    claimedAt: timestamp('claimed_at', { withTimezone: true, mode: 'date' }),
    doneAt: timestamp('done_at', { withTimezone: true, mode: 'date' }),
    status: integer(),
    body: jsonb(),
    note: text(),
  },
  (table) => [
    index('jobs_done_at')
      .using('btree', table.doneAt.asc().nullsLast())
      .where(sql`(state = 'done'::text)`),
    uniqueIndex('jobs_key_open')
      .using('btree', table.key.asc().nullsLast())
      .where(sql`((state <> 'done'::text) AND (key IS NOT NULL))`),
    index('jobs_open')
      .using('btree', table.id.asc().nullsLast())
      .where(sql`(state <> 'done'::text)`),
    check('jobs_after_check', sql`after ~ '^[a-z_]+$'::text`),
    check(
      'jobs_method_check',
      sql`method = ANY (ARRAY['GET'::text, 'POST'::text])`,
    ),
    check(
      'jobs_state_check',
      sql`state = ANY (ARRAY['queued'::text, 'running'::text, 'done'::text])`,
    ),
  ],
);

export const fbPages = fbPrivate.table(
  'pages',
  {
    clubId: uuid('club_id').notNull(),
    pageId: text('page_id').notNull(),
    token: text().notNull(),
    connectedBy: text('connected_by'),
    connectedAt: timestamp('connected_at', { withTimezone: true, mode: 'date' })
      .defaultNow()
      .notNull(),
    kind: text().default('page').notNull(),
    expiresAt: timestamp('expires_at', { withTimezone: true, mode: 'date' }),
  },
  (table) => [
    foreignKey({
      columns: [table.clubId],
      foreignColumns: [clubs.id],
      name: 'pages_club_id_fkey',
    }).onDelete('cascade'),
    primaryKey({ columns: [table.clubId, table.pageId], name: 'pages_pkey' }),
  ],
);

export const fbLiveComments = fbPrivate.table(
  'live_comments',
  {
    cameraId: uuid('camera_id').notNull(),
    id: text().notNull(),
    name: text().default('').notNull(),
    fromId: text('from_id'),
    message: text().default('').notNull(),
    at: timestamp({ withTimezone: true, mode: 'date' }),
    liked: boolean().default(false).notNull(),
    hidden: boolean().default(false).notNull(),
    mine: boolean().default(false).notNull(),
    parent: text(),
    likeCount: integer('like_count').default(0).notNull(),
    pageId: text('page_id'),
  },
  (table) => [
    index('live_comments_at').using(
      'btree',
      table.cameraId.asc().nullsLast(),
      table.at.desc().nullsFirst(),
    ),
    foreignKey({
      columns: [table.cameraId],
      foreignColumns: [liveCameras.id],
      name: 'live_comments_camera_id_fkey',
    }).onDelete('cascade'),
    primaryKey({
      columns: [table.cameraId, table.id],
      name: 'live_comments_pkey',
    }),
  ],
);

export const fbExtraLives = fbPrivate.table(
  'extra_lives',
  {
    cameraId: uuid('camera_id').notNull(),
    destinationId: uuid('destination_id'),
    pageId: text('page_id').notNull(),
    liveId: text('live_id'),
    streamUrl: text('stream_url'),
    permalink: text(),
    commentId: text('comment_id'),
    createdAt: timestamp('created_at', { withTimezone: true, mode: 'date' }),
    checkedAt: timestamp('checked_at', { withTimezone: true, mode: 'date' }),
    endedAt: timestamp('ended_at', { withTimezone: true, mode: 'date' }),
    error: text(),
    errorAt: timestamp('error_at', { withTimezone: true, mode: 'date' }),
    errorKind: text('error_kind'),
    busyCount: integer('busy_count').default(0).notNull(),
  },
  (table) => [
    foreignKey({
      columns: [table.cameraId],
      foreignColumns: [liveCameras.id],
      name: 'extra_lives_camera_id_fkey',
    }).onDelete('cascade'),
    primaryKey({
      columns: [table.cameraId, table.pageId],
      name: 'extra_lives_pkey',
    }),
  ],
);
