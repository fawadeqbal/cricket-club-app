// Tables of the platform area. Introspected from the Supabase schema (final state of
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
  bigserial,
} from 'drizzle-orm/pg-core';
import { sql } from 'drizzle-orm';
import { users } from './auth.js';

export const platformAdmins = pgTable(
  'platform_admins',
  {
    userId: uuid('user_id').primaryKey().notNull(),
    role: text().default('support').notNull(),
    createdAt: timestamp('created_at', { withTimezone: true, mode: 'date' })
      .defaultNow()
      .notNull(),
  },
  (table) => [
    foreignKey({
      columns: [table.userId],
      foreignColumns: [users.id],
      name: 'platform_admins_user_id_fkey',
    }).onDelete('cascade'),
    check(
      'platform_admins_role_check',
      sql`role = ANY (ARRAY['owner'::text, 'billing'::text, 'support'::text])`,
    ),
  ],
);

export const announcements = pgTable(
  'announcements',
  {
    id: uuid().defaultRandom().primaryKey().notNull(),
    title: text().notNull(),
    body: text().notNull(),
    audience: text().default('all').notNull(),
    published: boolean().default(false).notNull(),
    createdAt: timestamp('created_at', { withTimezone: true, mode: 'date' })
      .defaultNow()
      .notNull(),
    kind: text().default('news').notNull(),
    action: text().default('').notNull(),
    url: text().default('').notNull(),
    promoCode: text('promo_code').default('').notNull(),
    ownersOnly: boolean('owners_only').default(false).notNull(),
    sentCount: integer('sent_count'),
    sentAt: timestamp('sent_at', { withTimezone: true, mode: 'date' }),
  },
  () => [
    check(
      'announcements_action_check',
      sql`(action = ANY (ARRAY[''::text, 'pro'::text, 'invite'::text, 'url'::text])) AND ((action <> 'url'::text) OR (url ~ '^https://[^\s]+$'::text))`,
    ),
    check(
      'announcements_audience_check',
      sql`audience = ANY (ARRAY['all'::text, 'free'::text, 'trial'::text, 'pro'::text])`,
    ),
    check(
      'announcements_kind_check',
      sql`kind = ANY (ARRAY['news'::text, 'offer'::text])`,
    ),
    check(
      'announcements_promo_code_check',
      sql`promo_code ~ '^[A-Za-z0-9_-]{0,24}$'::text`,
    ),
  ],
);

export const adminActions = pgTable(
  'admin_actions',
  {
    id: bigserial({ mode: 'bigint' }).primaryKey().notNull(),
    actor: uuid(),
    action: text().notNull(),
    targetType: text('target_type').default('').notNull(),
    targetId: text('target_id').default('').notNull(),
    targetName: text('target_name').default('').notNull(),
    summary: text().default('').notNull(),
    at: timestamp({ withTimezone: true, mode: 'date' }).defaultNow().notNull(),
  },
  (table) => [
    index('admin_actions_at').using('btree', table.at.desc().nullsFirst()),
    foreignKey({
      columns: [table.actor],
      foreignColumns: [users.id],
      name: 'admin_actions_actor_fkey',
    }).onDelete('set null'),
    check(
      'admin_actions_action_check',
      sql`(length(action) >= 3) AND (length(action) <= 60)`,
    ),
    check('admin_actions_summary_check', sql`length(summary) <= 500`),
  ],
);

export const appSettings = pgTable(
  'app_settings',
  {
    id: integer().default(1).primaryKey().notNull(),
    apkUrl: text('apk_url')
      .default(
        'https://github.com/fawadeqbal/cricket-club-app/releases/latest/download/cricket-club-manager.apk',
      )
      .notNull(),
    playUrl: text('play_url').default('').notNull(),
    appVersion: text('app_version').default('').notNull(),
    apkSize: text('apk_size').default('').notNull(),
    updatedAt: timestamp('updated_at', { withTimezone: true, mode: 'date' })
      .defaultNow()
      .notNull()
      .$onUpdate(() => new Date()),
    updatedBy: uuid('updated_by'),
    payMethods: jsonb('pay_methods').default([]).notNull(),
    payNote: text('pay_note').default('').notNull(),
    payWhatsapp: text('pay_whatsapp').default('').notNull(),
    referralsOn: boolean('referrals_on').default(true).notNull(),
    referralRewardDays: integer('referral_reward_days').default(30).notNull(),
    referralDiscountPct: integer('referral_discount_pct').default(10).notNull(),
    referralMaxPerYear: integer('referral_max_per_year').default(12).notNull(),
    /**
     * Live video on the club website (the studio's WebRTC copy). Off: no
     * club's page or app shows the player and the relay refuses public
     * viewers, which saves the upload per viewer. Facebook is untouched.
     */
    websiteVideoOn: boolean('website_video_on').default(true).notNull(),
    /**
     * The one switch between Supabase and this API, read by every client:
     * supabase (default), moving (Supabase is read-only while the final copy
     * runs), api (use api_url). Only the switch command changes it.
     */
    backend: text().default('supabase').notNull(),
    /** This API's address without /v1 ('' until the switch). */
    apiUrl: text('api_url').default('').notNull(),
  },
  () => [
    check('app_settings_apk_url_check', sql`apk_url ~ '^https://'::text`),
    check(
      'app_settings_backend_check',
      sql`backend = ANY (ARRAY['supabase'::text, 'moving'::text, 'api'::text])`,
    ),
    check(
      'app_settings_api_url_check',
      sql`(api_url = ''::text) OR (api_url ~ '^https?://[^/]+'::text)`,
    ),
    check('app_settings_id_check', sql`id = 1`),
    check(
      'app_settings_pay_methods_check',
      sql`jsonb_typeof(pay_methods) = 'array'::text`,
    ),
    check(
      'app_settings_play_url_check',
      sql`(play_url = ''::text) OR (play_url ~ '^https://'::text)`,
    ),
    check(
      'app_settings_referral_discount_pct_check',
      sql`(referral_discount_pct >= 0) AND (referral_discount_pct <= 90)`,
    ),
    check(
      'app_settings_referral_max_per_year_check',
      sql`(referral_max_per_year >= 0) AND (referral_max_per_year <= 100)`,
    ),
    check(
      'app_settings_referral_reward_days_check',
      sql`(referral_reward_days >= 0) AND (referral_reward_days <= 365)`,
    ),
  ],
);
