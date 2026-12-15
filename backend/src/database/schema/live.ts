// Tables of the live area. Introspected from the Supabase schema (final state of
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
  uniqueIndex,
} from 'drizzle-orm/pg-core';
import { sql } from 'drizzle-orm';
import {
  cameraToken,
  clubCameraToken,
  droneKey,
} from '../../common/utils/random.js';
import { relayPrivate } from './schemas.js';
import { clubs } from './clubs.js';

export const liveDestinations = pgTable(
  'live_destinations',
  {
    id: uuid().primaryKey().notNull(),
    clubId: uuid('club_id').notNull(),
    name: text().default('').notNull(),
    kind: text().default('page').notNull(),
    streamKey: text('stream_key').notNull(),
    createdBy: uuid('created_by'),
    createdAt: timestamp('created_at', { withTimezone: true, mode: 'date' })
      .defaultNow()
      .notNull(),
    updatedAt: timestamp('updated_at', { withTimezone: true, mode: 'date' })
      .defaultNow()
      .notNull()
      .$onUpdate(() => new Date()),
    fbPageId: text('fb_page_id'),
    audience: text().default('public').notNull(),
    fbAccountId: text('fb_account_id'),
    fbAccountName: text('fb_account_name'),
    followers: integer(),
    liveCheck: jsonb('live_check'),
    cap: text(),
  },
  (table) => [
    index('live_destinations_club').using(
      'btree',
      table.clubId.asc().nullsLast(),
      table.createdAt.asc().nullsLast(),
    ),
    uniqueIndex('live_destinations_fb_page')
      .using(
        'btree',
        table.clubId.asc().nullsLast(),
        table.fbPageId.asc().nullsLast(),
      )
      .where(sql`(fb_page_id IS NOT NULL)`),
    foreignKey({
      columns: [table.clubId],
      foreignColumns: [clubs.id],
      name: 'live_destinations_club_id_fkey',
    }).onDelete('cascade'),
    check(
      'live_destinations_audience_check',
      sql`audience = ANY (ARRAY['public'::text, 'friends'::text, 'only_me'::text])`,
    ),
    check(
      'live_destinations_kind_check',
      sql`kind = ANY (ARRAY['page'::text, 'profile'::text, 'group'::text])`,
    ),
    check('live_destinations_name_check', sql`length(name) <= 80`),
    check(
      'live_destinations_stream_key_check',
      sql`(length(stream_key) <= 500) AND ((fb_page_id IS NOT NULL) OR (length(stream_key) >= 1))`,
    ),
  ],
);

export const clubLive = pgTable(
  'club_live',
  {
    clubId: uuid('club_id').primaryKey().notNull(),
    destinationId: uuid('destination_id'),
    autoStart: boolean('auto_start').default(true).notNull(),
    showStrip: boolean('show_strip').default(true).notNull(),
    showPopups: boolean('show_popups').default(true).notNull(),
    endAfterResult: boolean('end_after_result').default(true).notNull(),
    cameraToken: text('camera_token').$defaultFn(clubCameraToken).notNull(),
    camera: jsonb().default({}).notNull(),
    cameraSeenAt: timestamp('camera_seen_at', {
      withTimezone: true,
      mode: 'date',
    }),
    updatedAt: timestamp('updated_at', { withTimezone: true, mode: 'date' })
      .defaultNow()
      .notNull()
      .$onUpdate(() => new Date()),
    extraDestinations: uuid('extra_destinations')
      .array()
      .default(sql`'{}'`)
      .notNull(),
    websiteOnly: boolean('website_only').default(false).notNull(),
    /** The club's default: new lives show on the club website too. */
    websiteOn: boolean('website_on').default(true).notNull(),
  },
  (table) => [
    foreignKey({
      columns: [table.clubId],
      foreignColumns: [clubs.id],
      name: 'club_live_club_id_fkey',
    }).onDelete('cascade'),
    foreignKey({
      columns: [table.destinationId],
      foreignColumns: [liveDestinations.id],
      name: 'club_live_destination_id_fkey',
    }).onDelete('set null'),
    unique('club_live_camera_token_key').on(table.cameraToken),
    check('club_live_extra_max', sql`cardinality(extra_destinations) <= 2`),
  ],
);

export const liveCameras = pgTable(
  'live_cameras',
  {
    id: uuid().defaultRandom().primaryKey().notNull(),
    clubId: uuid('club_id').notNull(),
    matchId: text('match_id').notNull(),
    destinationId: uuid('destination_id'),
    token: text().$defaultFn(cameraToken).notNull(),
    title: text().default('').notNull(),
    subtitle: text().default('').notNull(),
    overlay: jsonb(),
    overlaySeq: integer('overlay_seq').default(0).notNull(),
    showStrip: boolean('show_strip').default(true).notNull(),
    showPopups: boolean('show_popups').default(true).notNull(),
    state: text().default('waiting').notNull(),
    camera: jsonb().default({}).notNull(),
    cameraSeenAt: timestamp('camera_seen_at', {
      withTimezone: true,
      mode: 'date',
    }),
    relay: jsonb().default({}).notNull(),
    liveSince: timestamp('live_since', { withTimezone: true, mode: 'date' }),
    stopRequested: boolean('stop_requested').default(false).notNull(),
    createdBy: uuid('created_by'),
    createdAt: timestamp('created_at', { withTimezone: true, mode: 'date' })
      .defaultNow()
      .notNull(),
    updatedAt: timestamp('updated_at', { withTimezone: true, mode: 'date' })
      .defaultNow()
      .notNull()
      .$onUpdate(() => new Date()),
    endedAt: timestamp('ended_at', { withTimezone: true, mode: 'date' }),
    auto: boolean().default(false).notNull(),
    endAt: timestamp('end_at', { withTimezone: true, mode: 'date' }),
    fans: jsonb(),
    background: text().default('auto').notNull(),
    onAirAt: timestamp('on_air_at', { withTimezone: true, mode: 'date' }),
    studio: jsonb().default({}).notNull(),
    director: text(),
    directorUser: uuid('director_user'),
    directorName: text('director_name'),
    directorSeenAt: timestamp('director_seen_at', {
      withTimezone: true,
      mode: 'date',
    }),
    directorLog: jsonb('director_log').default([]).notNull(),
    note: text().default('').notNull(),
    secure: boolean().default(false).notNull(),
    approval: boolean().default(true).notNull(),
    joinUntil: timestamp('join_until', { withTimezone: true, mode: 'date' }),
    pairCode: text('pair_code'),
    pairUntil: timestamp('pair_until', { withTimezone: true, mode: 'date' }),
    extraDestinations: uuid('extra_destinations')
      .array()
      .default(sql`'{}'`)
      .notNull(),
    post: jsonb(),
    lives: jsonb(),
    retryAt: timestamp('retry_at', { withTimezone: true, mode: 'date' }),
    droneKey: text('drone_key').$defaultFn(droneKey).notNull(),
    droneShow: text('drone_show').default('off').notNull(),
    droneUntil: timestamp('drone_until', { withTimezone: true, mode: 'date' }),
    droneCutAt: timestamp('drone_cut_at', { withTimezone: true, mode: 'date' }),
    /** The club website shows the live video (the scorer can switch it off
     *  during a live; Facebook carries on). */
    websiteOn: boolean('website_on').default(true).notNull(),
  },
  (table) => [
    uniqueIndex('live_cameras_drone_key').using(
      'btree',
      table.droneKey.asc().nullsLast(),
    ),
    index('live_cameras_match').using(
      'btree',
      table.clubId.asc().nullsLast(),
      table.matchId.asc().nullsLast(),
      table.createdAt.desc().nullsFirst(),
    ),
    // The stale-link sweep only looks at links still open (end_stale_streams).
    index('live_cameras_open')
      .using('btree', table.createdAt.asc().nullsLast())
      .where(sql`(state <> 'ended'::text)`),
    foreignKey({
      columns: [table.clubId],
      foreignColumns: [clubs.id],
      name: 'live_cameras_club_id_fkey',
    }).onDelete('cascade'),
    foreignKey({
      columns: [table.destinationId],
      foreignColumns: [liveDestinations.id],
      name: 'live_cameras_destination_id_fkey',
    }).onDelete('set null'),
    unique('live_cameras_token_key').on(table.token),
    check(
      'live_cameras_background_check',
      sql`background = ANY (ARRAY['auto'::text, 'camera'::text, 'score'::text])`,
    ),
    check(
      'live_cameras_drone_show_check',
      sql`drone_show = ANY (ARRAY['off'::text, 'full'::text, 'corner'::text])`,
    ),
    check('live_cameras_extra_max', sql`cardinality(extra_destinations) <= 2`),
    check('live_cameras_match_id_check', sql`length(match_id) <= 64`),
    check('live_cameras_note_check', sql`char_length(note) <= 80`),
    check(
      'live_cameras_state_check',
      sql`state = ANY (ARRAY['waiting'::text, 'live'::text, 'reconnecting'::text, 'ended'::text])`,
    ),
    check('live_cameras_subtitle_check', sql`length(subtitle) <= 160`),
    check('live_cameras_title_check', sql`length(title) <= 120`),
  ],
);

export const cameraDevices = pgTable(
  'camera_devices',
  {
    id: uuid().defaultRandom().primaryKey().notNull(),
    linkId: uuid('link_id').notNull(),
    clubId: uuid('club_id').notNull(),
    keyHash: text('key_hash').notNull(),
    name: text().default('').notNull(),
    code: text().notNull(),
    via: text().notNull(),
    status: text().default('waiting').notNull(),
    createdAt: timestamp('created_at', { withTimezone: true, mode: 'date' })
      .defaultNow()
      .notNull(),
    decidedAt: timestamp('decided_at', { withTimezone: true, mode: 'date' }),
    decidedBy: uuid('decided_by'),
    decidedName: text('decided_name'),
    lastSeenAt: timestamp('last_seen_at', { withTimezone: true, mode: 'date' })
      .defaultNow()
      .notNull(),
  },
  (table) => [
    index('camera_devices_link').using(
      'btree',
      table.linkId.asc().nullsLast(),
      table.status.asc().nullsLast(),
    ),
    foreignKey({
      columns: [table.clubId],
      foreignColumns: [clubs.id],
      name: 'camera_devices_club_id_fkey',
    }).onDelete('cascade'),
    foreignKey({
      columns: [table.linkId],
      foreignColumns: [liveCameras.id],
      name: 'camera_devices_link_id_fkey',
    }).onDelete('cascade'),
    unique('camera_devices_link_id_key_hash_key').on(
      table.linkId,
      table.keyHash,
    ),
    check(
      'camera_devices_status_check',
      sql`status = ANY (ARRAY['waiting'::text, 'allowed'::text, 'denied'::text, 'removed'::text])`,
    ),
    check(
      'camera_devices_via_check',
      sql`via = ANY (ARRAY['link'::text, 'qr'::text, 'phone'::text])`,
    ),
  ],
);

export const relayConfig = relayPrivate.table(
  'config',
  {
    id: integer().default(1).primaryKey().notNull(),
    url: text().default('').notNull(),
    secretHash: text('secret_hash').default('').notNull(),
    updatedAt: timestamp('updated_at', { withTimezone: true, mode: 'date' })
      .defaultNow()
      .notNull()
      .$onUpdate(() => new Date()),
    studio: boolean().default(false).notNull(),
    studioSeenAt: timestamp('studio_seen_at', {
      withTimezone: true,
      mode: 'date',
    }),
    studioAlertedAt: timestamp('studio_alerted_at', {
      withTimezone: true,
      mode: 'date',
    }),
    accountsSeenAt: timestamp('accounts_seen_at', {
      withTimezone: true,
      mode: 'date',
    }),
  },
  () => [check('config_id_check', sql`id = 1`)],
);
