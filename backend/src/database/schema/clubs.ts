// Tables of the clubs area. Introspected from the Supabase schema (final state of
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
  date,
  index,
  bigserial,
} from 'drizzle-orm/pg-core';
import { sql } from 'drizzle-orm';
import { inviteCode } from '../../common/utils/random.js';
import { users } from './auth.js';

export const clubs = pgTable(
  'clubs',
  {
    id: uuid().defaultRandom().primaryKey().notNull(),
    name: text().notNull(),
    city: text().default('').notNull(),
    logoUrl: text('logo_url'),
    plan: text().default('free').notNull(),
    planExpiresAt: timestamp('plan_expires_at', {
      withTimezone: true,
      mode: 'date',
    }),
    trialEndsAt: timestamp('trial_ends_at', {
      withTimezone: true,
      mode: 'date',
    }),
    inviteCode: text('invite_code').$defaultFn(inviteCode).notNull(),
    createdBy: uuid('created_by'),
    createdAt: timestamp('created_at', { withTimezone: true, mode: 'date' })
      .defaultNow()
      .notNull(),
    status: text().default('active').notNull(),
    suspendedReason: text('suspended_reason'),
    notes: text().default('').notNull(),
    admissionFeePkr: integer('admission_fee_pkr').default(0).notNull(),
    defaultFeePeriod: text('default_fee_period').default('monthly').notNull(),
    monthlyFeePkr: integer('monthly_fee_pkr').default(1000).notNull(),
    weeklyFeePkr: integer('weekly_fee_pkr').default(0).notNull(),
    trialStartedAt: timestamp('trial_started_at', {
      withTimezone: true,
      mode: 'date',
    }),
    referralCode: text('referral_code'),
    referredBy: uuid('referred_by'),
  },
  (table) => [
    foreignKey({
      columns: [table.createdBy],
      foreignColumns: [users.id],
      name: 'clubs_created_by_fkey',
    }),
    foreignKey({
      columns: [table.referredBy],
      foreignColumns: [table.id],
      name: 'clubs_referred_by_fkey',
    }).onDelete('set null'),
    unique('clubs_invite_code_key').on(table.inviteCode),
    unique('clubs_referral_code_key').on(table.referralCode),
    check('clubs_admission_fee_pkr_check', sql`admission_fee_pkr >= 0`),
    check(
      'clubs_default_fee_period_check',
      sql`default_fee_period = ANY (ARRAY['monthly'::text, 'weekly'::text])`,
    ),
    check('clubs_monthly_fee_pkr_check', sql`monthly_fee_pkr >= 0`),
    check(
      'clubs_name_check',
      sql`(length(name) >= 2) AND (length(name) <= 80)`,
    ),
    check(
      'clubs_plan_check',
      sql`plan = ANY (ARRAY['free'::text, 'pro'::text])`,
    ),
    check(
      'clubs_status_check',
      sql`status = ANY (ARRAY['active'::text, 'suspended'::text])`,
    ),
    check('clubs_weekly_fee_pkr_check', sql`weekly_fee_pkr >= 0`),
  ],
);

export const clubMembers = pgTable(
  'club_members',
  {
    id: uuid().defaultRandom().primaryKey().notNull(),
    clubId: uuid('club_id').notNull(),
    profileId: uuid('profile_id'),
    name: text().notNull(),
    phone: text().default('').notNull(),
    role: text().default('member').notNull(),
    status: text().default('active').notNull(),
    monthlyFee: integer('monthly_fee').default(1000).notNull(),
    joinedOn: date('joined_on')
      .default(sql`CURRENT_DATE`)
      .notNull(),
    createdAt: timestamp('created_at', { withTimezone: true, mode: 'date' })
      .defaultNow()
      .notNull(),
    updatedAt: timestamp('updated_at', { withTimezone: true, mode: 'date' })
      .defaultNow()
      .notNull()
      .$onUpdate(() => new Date()),
    feePeriod: text('fee_period').default('monthly').notNull(),
    feePlans: jsonb('fee_plans').default([]).notNull(),
    admissionFee: integer('admission_fee').default(0).notNull(),
    admissionWaived: boolean('admission_waived').default(false).notNull(),
  },
  (table) => [
    index('club_members_profile_id_idx').using(
      'btree',
      table.profileId.asc().nullsLast(),
    ),
    foreignKey({
      columns: [table.clubId],
      foreignColumns: [clubs.id],
      name: 'club_members_club_id_fkey',
    }).onDelete('cascade'),
    foreignKey({
      columns: [table.profileId],
      foreignColumns: [users.id],
      name: 'club_members_profile_id_fkey',
    }).onDelete('set null'),
    unique('club_members_club_id_profile_id_key').on(
      table.clubId,
      table.profileId,
    ),
    check('club_members_admission_fee_check', sql`admission_fee >= 0`),
    check(
      'club_members_fee_period_check',
      sql`fee_period = ANY (ARRAY['monthly'::text, 'weekly'::text, 'none'::text])`,
    ),
    check(
      'club_members_fee_plans_check',
      sql`jsonb_typeof(fee_plans) = 'array'::text`,
    ),
    check('club_members_monthly_fee_check', sql`monthly_fee >= 0`),
    check(
      'club_members_role_check',
      sql`role = ANY (ARRAY['owner'::text, 'admin'::text, 'treasurer'::text, 'scorer'::text, 'member'::text, 'supporter'::text])`,
    ),
    check(
      'club_members_status_check',
      sql`status = ANY (ARRAY['active'::text, 'inactive'::text])`,
    ),
  ],
);

export const feePlans = pgTable(
  'fee_plans',
  {
    id: uuid().defaultRandom().primaryKey().notNull(),
    clubId: uuid('club_id').notNull(),
    type: text().notNull(),
    amountPkr: integer('amount_pkr').notNull(),
  },
  (table) => [
    foreignKey({
      columns: [table.clubId],
      foreignColumns: [clubs.id],
      name: 'fee_plans_club_id_fkey',
    }).onDelete('cascade'),
    check('fee_plans_amount_pkr_check', sql`amount_pkr >= 0`),
    check(
      'fee_plans_type_check',
      sql`type = ANY (ARRAY['monthly'::text, 'per_match'::text])`,
    ),
  ],
);

export const categories = pgTable(
  'categories',
  {
    id: uuid().defaultRandom().primaryKey().notNull(),
    clubId: uuid('club_id'),
    name: text().notNull(),
    direction: text().notNull(),
  },
  (table) => [
    foreignKey({
      columns: [table.clubId],
      foreignColumns: [clubs.id],
      name: 'categories_club_id_fkey',
    }).onDelete('cascade'),
    check(
      'categories_direction_check',
      sql`direction = ANY (ARRAY['in'::text, 'out'::text])`,
    ),
  ],
);

export const supporters = pgTable(
  'supporters',
  {
    id: uuid().defaultRandom().primaryKey().notNull(),
    clubId: uuid('club_id').notNull(),
    name: text().notNull(),
    phone: text(),
    type: text().default('donor').notNull(),
  },
  (table) => [
    foreignKey({
      columns: [table.clubId],
      foreignColumns: [clubs.id],
      name: 'supporters_club_id_fkey',
    }).onDelete('cascade'),
    check(
      'supporters_type_check',
      sql`type = ANY (ARRAY['donor'::text, 'sponsor'::text])`,
    ),
  ],
);

export const fundGoals = pgTable(
  'fund_goals',
  {
    id: uuid().defaultRandom().primaryKey().notNull(),
    clubId: uuid('club_id').notNull(),
    title: text().notNull(),
    targetPkr: integer('target_pkr').notNull(),
    deadline: date(),
    createdAt: timestamp('created_at', { withTimezone: true, mode: 'date' })
      .defaultNow()
      .notNull(),
  },
  (table) => [
    foreignKey({
      columns: [table.clubId],
      foreignColumns: [clubs.id],
      name: 'fund_goals_club_id_fkey',
    }).onDelete('cascade'),
    check('fund_goals_target_pkr_check', sql`target_pkr > 0`),
  ],
);

export const transactions = pgTable(
  'transactions',
  {
    id: uuid().defaultRandom().primaryKey().notNull(),
    clubId: uuid('club_id').notNull(),
    direction: text().notNull(),
    amountPkr: integer('amount_pkr').notNull(),
    date: date()
      .default(sql`CURRENT_DATE`)
      .notNull(),
    category: text().notNull(),
    memberId: uuid('member_id'),
    supporterId: uuid('supporter_id'),
    partyType: text('party_type').default('other').notNull(),
    partyName: text('party_name').default('').notNull(),
    fundGoalId: uuid('fund_goal_id'),
    method: text().default('Cash').notNull(),
    note: text().default('').notNull(),
    receiptPath: text('receipt_path'),
    status: text().default('active').notNull(),
    voidReason: text('void_reason'),
    createdBy: uuid('created_by'),
    createdAt: timestamp('created_at', { withTimezone: true, mode: 'date' })
      .defaultNow()
      .notNull(),
    updatedAt: timestamp('updated_at', { withTimezone: true, mode: 'date' })
      .defaultNow()
      .notNull()
      .$onUpdate(() => new Date()),
  },
  (table) => [
    index('transactions_club_id_date_idx').using(
      'btree',
      table.clubId.asc().nullsLast(),
      table.date.desc().nullsFirst(),
    ),
    foreignKey({
      columns: [table.clubId],
      foreignColumns: [clubs.id],
      name: 'transactions_club_id_fkey',
    }).onDelete('cascade'),
    foreignKey({
      columns: [table.createdBy],
      foreignColumns: [users.id],
      name: 'transactions_created_by_fkey',
    }),
    foreignKey({
      columns: [table.fundGoalId],
      foreignColumns: [fundGoals.id],
      name: 'transactions_fund_goal_id_fkey',
    }).onDelete('set null'),
    foreignKey({
      columns: [table.memberId],
      foreignColumns: [clubMembers.id],
      name: 'transactions_member_id_fkey',
    }).onDelete('set null'),
    foreignKey({
      columns: [table.supporterId],
      foreignColumns: [supporters.id],
      name: 'transactions_supporter_id_fkey',
    }).onDelete('set null'),
    check('transactions_amount_pkr_check', sql`amount_pkr > 0`),
    check(
      'transactions_direction_check',
      sql`direction = ANY (ARRAY['in'::text, 'out'::text])`,
    ),
    check(
      'transactions_party_type_check',
      sql`party_type = ANY (ARRAY['member'::text, 'donor'::text, 'sponsor'::text, 'vendor'::text, 'team'::text, 'other'::text])`,
    ),
    check(
      'transactions_status_check',
      sql`status = ANY (ARRAY['active'::text, 'void'::text])`,
    ),
  ],
);

export const dues = pgTable(
  'dues',
  {
    id: uuid().defaultRandom().primaryKey().notNull(),
    clubId: uuid('club_id').notNull(),
    memberId: uuid('member_id').notNull(),
    period: date().notNull(),
    amountPkr: integer('amount_pkr').notNull(),
    status: text().default('pending').notNull(),
  },
  (table) => [
    foreignKey({
      columns: [table.clubId],
      foreignColumns: [clubs.id],
      name: 'dues_club_id_fkey',
    }).onDelete('cascade'),
    foreignKey({
      columns: [table.memberId],
      foreignColumns: [clubMembers.id],
      name: 'dues_member_id_fkey',
    }).onDelete('cascade'),
    unique('dues_member_id_period_key').on(table.memberId, table.period),
    check('dues_amount_pkr_check', sql`amount_pkr >= 0`),
    check(
      'dues_status_check',
      sql`status = ANY (ARRAY['pending'::text, 'paid'::text, 'waived'::text])`,
    ),
  ],
);

export const auditLog = pgTable(
  'audit_log',
  {
    id: bigserial({ mode: 'bigint' }).primaryKey().notNull(),
    clubId: uuid('club_id'),
    tableName: text('table_name').notNull(),
    rowId: uuid('row_id'),
    action: text().notNull(),
    before: jsonb(),
    after: jsonb(),
    actor: uuid(),
    at: timestamp({ withTimezone: true, mode: 'date' }).defaultNow().notNull(),
  },
  () => [],
);
