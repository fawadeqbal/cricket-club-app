// Tables of the billing area. Introspected from the Supabase schema (final state of
// supabase/migrations), without its row-level security: access rules live in the API.
import {
  pgTable,
  unique,
  uuid,
  text,
  timestamp,
  foreignKey,
  check,
  integer,
  boolean,
  index,
  bigserial,
} from 'drizzle-orm/pg-core';
import { sql } from 'drizzle-orm';
import { clubs } from './clubs.js';

export const plans = pgTable(
  'plans',
  {
    id: text().primaryKey().notNull(),
    name: text().notNull(),
    priceMonthPkr: integer('price_month_pkr').default(0).notNull(),
    priceYearPkr: integer('price_year_pkr').default(0).notNull(),
    maxMembers: integer('max_members'),
    maxMatchesMonth: integer('max_matches_month'),
    maxActiveTournaments: integer('max_active_tournaments'),
    maxTournamentTeams: integer('max_tournament_teams'),
    exports: boolean().default(false).notNull(),
    fundGoals: boolean('fund_goals').default(false).notNull(),
    autoReminders: boolean('auto_reminders').default(false).notNull(),
    updatedAt: timestamp('updated_at', { withTimezone: true, mode: 'date' })
      .defaultNow()
      .notNull()
      .$onUpdate(() => new Date()),
    trialDays: integer('trial_days').default(7).notNull(),
    liveStream: boolean('live_stream').default(false).notNull(),
    playerStats: boolean('player_stats').default(false).notNull(),
    brackets: boolean().default(false).notNull(),
    graceDays: integer('grace_days').default(3).notNull(),
  },
  () => [
    check(
      'plans_grace_days_check',
      sql`(grace_days >= 0) AND (grace_days <= 14)`,
    ),
    check(
      'plans_trial_days_check',
      sql`(trial_days >= 0) AND (trial_days <= 90)`,
    ),
  ],
);

export const subscriptions = pgTable(
  'subscriptions',
  {
    id: uuid().defaultRandom().primaryKey().notNull(),
    clubId: uuid('club_id').notNull(),
    store: text().notNull(),
    productId: text('product_id').notNull(),
    purchaseToken: text('purchase_token'),
    status: text().notNull(),
    expiresAt: timestamp('expires_at', { withTimezone: true, mode: 'date' }),
  },
  (table) => [
    foreignKey({
      columns: [table.clubId],
      foreignColumns: [clubs.id],
      name: 'subscriptions_club_id_fkey',
    }).onDelete('cascade'),
    check(
      'subscriptions_store_check',
      sql`store = ANY (ARRAY['google_play'::text, 'app_store'::text, 'web'::text])`,
    ),
  ],
);

export const billingEvents = pgTable(
  'billing_events',
  {
    id: uuid().defaultRandom().primaryKey().notNull(),
    clubId: uuid('club_id').notNull(),
    kind: text().notNull(),
    amountPkr: integer('amount_pkr').default(0).notNull(),
    note: text().default('').notNull(),
    actor: uuid(),
    at: timestamp({ withTimezone: true, mode: 'date' }).defaultNow().notNull(),
  },
  (table) => [
    foreignKey({
      columns: [table.clubId],
      foreignColumns: [clubs.id],
      name: 'billing_events_club_id_fkey',
    }).onDelete('cascade'),
    check(
      'billing_events_kind_check',
      sql`kind = ANY (ARRAY['payment'::text, 'refund'::text, 'manual_grant'::text, 'trial_extended'::text, 'plan_changed'::text, 'trial_started'::text, 'payment_rejected'::text, 'payment_sent'::text, 'promo_days'::text, 'referral_reward'::text])`,
    ),
  ],
);

export const paymentRequests = pgTable(
  'payment_requests',
  {
    id: uuid().defaultRandom().primaryKey().notNull(),
    clubId: uuid('club_id').notNull(),
    period: text().notNull(),
    amountPkr: integer('amount_pkr').notNull(),
    method: text().default('').notNull(),
    payerName: text('payer_name').notNull(),
    payerNumber: text('payer_number').default('').notNull(),
    receiptPath: text('receipt_path').notNull(),
    status: text().default('pending').notNull(),
    rejectReason: text('reject_reason').default('').notNull(),
    proUntil: timestamp('pro_until', { withTimezone: true, mode: 'date' }),
    createdBy: uuid('created_by'),
    createdAt: timestamp('created_at', { withTimezone: true, mode: 'date' })
      .defaultNow()
      .notNull(),
    decidedBy: uuid('decided_by'),
    decidedAt: timestamp('decided_at', { withTimezone: true, mode: 'date' }),
    listPricePkr: integer('list_price_pkr'),
    discountPkr: integer('discount_pkr').default(0).notNull(),
    code: text().default('').notNull(),
    promoId: uuid('promo_id'),
    referrerClubId: uuid('referrer_club_id'),
    reviewNotes: text('review_notes')
      .array()
      .default(sql`'{}'`)
      .notNull(),
  },
  (table) => [
    index('payment_requests_club_idx').using(
      'btree',
      table.clubId.asc().nullsLast(),
      table.createdAt.desc().nullsFirst(),
    ),
    index('payment_requests_pending_idx')
      .using('btree', table.status.asc().nullsLast())
      .where(sql`(status = 'pending'::text)`),
    foreignKey({
      columns: [table.clubId],
      foreignColumns: [clubs.id],
      name: 'payment_requests_club_id_fkey',
    }).onDelete('cascade'),
    foreignKey({
      columns: [table.promoId],
      foreignColumns: [promoCodes.id],
      name: 'payment_requests_promo_id_fkey',
    }).onDelete('set null'),
    foreignKey({
      columns: [table.referrerClubId],
      foreignColumns: [clubs.id],
      name: 'payment_requests_referrer_club_id_fkey',
    }).onDelete('set null'),
    check('payment_requests_amount_pkr_check', sql`amount_pkr >= 0`),
    check('payment_requests_discount_pkr_check', sql`discount_pkr >= 0`),
    check(
      'payment_requests_payer_name_check',
      sql`(length(TRIM(BOTH FROM payer_name)) >= 2) AND (length(TRIM(BOTH FROM payer_name)) <= 80)`,
    ),
    check(
      'payment_requests_period_check',
      sql`period = ANY (ARRAY['month'::text, 'year'::text])`,
    ),
    check(
      'payment_requests_status_check',
      sql`status = ANY (ARRAY['pending'::text, 'approved'::text, 'rejected'::text])`,
    ),
  ],
);

export const codeAttempts = pgTable(
  'code_attempts',
  {
    id: bigserial({ mode: 'bigint' }).primaryKey().notNull(),
    userId: uuid('user_id').notNull(),
    clubId: uuid('club_id'),
    code: text().default('').notNull(),
    at: timestamp({ withTimezone: true, mode: 'date' }).defaultNow().notNull(),
  },
  (table) => [
    index('code_attempts_user_at').using(
      'btree',
      table.userId.asc().nullsLast(),
      table.at.desc().nullsFirst(),
    ),
  ],
);

export const promoCodes = pgTable(
  'promo_codes',
  {
    id: uuid().defaultRandom().primaryKey().notNull(),
    code: text().notNull(),
    kind: text().notNull(),
    value: integer().notNull(),
    appliesTo: text('applies_to').default('both').notNull(),
    firstPaymentOnly: boolean('first_payment_only').default(false).notNull(),
    maxUses: integer('max_uses'),
    expiresAt: timestamp('expires_at', { withTimezone: true, mode: 'date' }),
    active: boolean().default(true).notNull(),
    note: text().default('').notNull(),
    createdBy: uuid('created_by'),
    createdAt: timestamp('created_at', { withTimezone: true, mode: 'date' })
      .defaultNow()
      .notNull(),
  },
  (table) => [
    unique('promo_codes_code_key').on(table.code),
    check(
      'promo_codes_applies_to_check',
      sql`applies_to = ANY (ARRAY['month'::text, 'year'::text, 'both'::text])`,
    ),
    check(
      'promo_codes_check',
      sql`(kind <> 'percent'::text) OR ((value >= 1) AND (value <= 90))`,
    ),
    check('promo_codes_check1', sql`(kind <> 'days'::text) OR (value <= 366)`),
    check('promo_codes_code_check', sql`code ~ '^[A-Z0-9]{3,20}$'::text`),
    check(
      'promo_codes_kind_check',
      sql`kind = ANY (ARRAY['percent'::text, 'amount'::text, 'days'::text])`,
    ),
    check(
      'promo_codes_max_uses_check',
      sql`(max_uses IS NULL) OR (max_uses > 0)`,
    ),
    check('promo_codes_note_check', sql`length(note) <= 200`),
    check('promo_codes_value_check', sql`value > 0`),
  ],
);

export const promoRedemptions = pgTable(
  'promo_redemptions',
  {
    id: uuid().defaultRandom().primaryKey().notNull(),
    promoId: uuid('promo_id').notNull(),
    clubId: uuid('club_id').notNull(),
    days: integer().notNull(),
    proUntil: timestamp('pro_until', {
      withTimezone: true,
      mode: 'date',
    }).notNull(),
    createdBy: uuid('created_by'),
    createdAt: timestamp('created_at', { withTimezone: true, mode: 'date' })
      .defaultNow()
      .notNull(),
  },
  (table) => [
    foreignKey({
      columns: [table.clubId],
      foreignColumns: [clubs.id],
      name: 'promo_redemptions_club_id_fkey',
    }).onDelete('cascade'),
    foreignKey({
      columns: [table.promoId],
      foreignColumns: [promoCodes.id],
      name: 'promo_redemptions_promo_id_fkey',
    }).onDelete('cascade'),
    unique('promo_redemptions_promo_id_club_id_key').on(
      table.promoId,
      table.clubId,
    ),
  ],
);

export const referralRewards = pgTable(
  'referral_rewards',
  {
    id: uuid().defaultRandom().primaryKey().notNull(),
    referrerClubId: uuid('referrer_club_id').notNull(),
    referredClubId: uuid('referred_club_id').notNull(),
    paymentId: uuid('payment_id'),
    days: integer().notNull(),
    proUntil: timestamp('pro_until', {
      withTimezone: true,
      mode: 'date',
    }).notNull(),
    createdAt: timestamp('created_at', { withTimezone: true, mode: 'date' })
      .defaultNow()
      .notNull(),
  },
  (table) => [
    foreignKey({
      columns: [table.paymentId],
      foreignColumns: [paymentRequests.id],
      name: 'referral_rewards_payment_id_fkey',
    }).onDelete('set null'),
    foreignKey({
      columns: [table.referredClubId],
      foreignColumns: [clubs.id],
      name: 'referral_rewards_referred_club_id_fkey',
    }).onDelete('cascade'),
    foreignKey({
      columns: [table.referrerClubId],
      foreignColumns: [clubs.id],
      name: 'referral_rewards_referrer_club_id_fkey',
    }).onDelete('cascade'),
    unique('referral_rewards_referred_club_id_key').on(table.referredClubId),
  ],
);
