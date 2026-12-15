// Tables of the tournaments area. Introspected from the Supabase schema (final state of
// supabase/migrations), without its row-level security: access rules live in the API.
import type { PgTableExtraConfigValue } from 'drizzle-orm/pg-core';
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
  date,
  index,
  smallint,
} from 'drizzle-orm/pg-core';
import { sql } from 'drizzle-orm';
import { matches } from './cricket.js';
import { clubs } from './clubs.js';

export const tournaments = pgTable(
  'tournaments',
  {
    id: uuid().defaultRandom().primaryKey().notNull(),
    clubId: uuid('club_id').notNull(),
    name: text().notNull(),
    format: text().default('groups_knockout').notNull(),
    overs: integer().default(20).notNull(),
    ballType: text('ball_type').default('tape').notNull(),
    startDate: date('start_date')
      .default(sql`CURRENT_DATE`)
      .notNull(),
    organiser: boolean().default(true).notNull(),
    organiserName: text('organiser_name').default('').notNull(),
    entryFeePkr: integer('entry_fee_pkr').default(0).notNull(),
    isPublic: boolean('is_public').default(false).notNull(),
    createdAt: timestamp('created_at', { withTimezone: true, mode: 'date' })
      .defaultNow()
      .notNull(),
    awards: jsonb().default({}).notNull(),
    awardsPublished: boolean('awards_published').default(false).notNull(),
    updatedAt: timestamp('updated_at', { withTimezone: true, mode: 'date' })
      .defaultNow()
      .notNull()
      .$onUpdate(() => new Date()),
    publicCard: jsonb('public_card'),
    shortId: text('short_id').generatedAlwaysAs(
      sql`"left"(replace((id)::text, '-'::text, ''::text), 8)`,
    ),
    groupCount: smallint('group_count').default(2).notNull(),
    qualify: smallint().default(2).notNull(),
    open: boolean().default(false).notNull(),
    /** Match days: `{ times: ['10:00', '14:00'], rest: [5] }` (null: not set). */
    schedule: jsonb(),
  },
  (table): PgTableExtraConfigValue[] => [
    index('tournaments_short_id_idx').using(
      'btree',
      table.shortId.asc().nullsLast(),
    ),
    foreignKey({
      columns: [table.clubId],
      foreignColumns: [clubs.id],
      name: 'tournaments_club_id_fkey',
    }).onDelete('cascade'),
    check(
      'tournaments_format_check2',
      sql`format = ANY (ARRAY['league'::text, 'double_league'::text, 'groups_knockout'::text, 'knockout'::text, 'double_knockout'::text, 'ipl'::text, 'super'::text, 'custom'::text])`,
    ),
  ],
);

export const tournamentTeams = pgTable(
  'tournament_teams',
  {
    id: uuid().defaultRandom().primaryKey().notNull(),
    tournamentId: uuid('tournament_id').notNull(),
    name: text().notNull(),
    groupName: text('group_name').default('A').notNull(),
    entryPaid: boolean('entry_paid').default(false).notNull(),
  },
  (table): PgTableExtraConfigValue[] => [
    foreignKey({
      columns: [table.tournamentId],
      foreignColumns: [tournaments.id],
      name: 'tournament_teams_tournament_id_fkey',
    }).onDelete('cascade'),
  ],
);

export const fixtures = pgTable(
  'fixtures',
  {
    id: uuid().defaultRandom().primaryKey().notNull(),
    tournamentId: uuid('tournament_id').notNull(),
    teamA: uuid('team_a'),
    teamB: uuid('team_b'),
    startsAt: timestamp('starts_at', {
      withTimezone: true,
      mode: 'date',
    }).notNull(),
    ground: text().default('').notNull(),
    stage: text().default('group').notNull(),
    groupName: text('group_name').default('').notNull(),
    status: text().default('scheduled').notNull(),
    aRuns: integer('a_runs').default(0).notNull(),
    aWkts: integer('a_wkts').default(0).notNull(),
    aBalls: integer('a_balls').default(0).notNull(),
    aAllOut: boolean('a_all_out').default(false).notNull(),
    bRuns: integer('b_runs').default(0).notNull(),
    bWkts: integer('b_wkts').default(0).notNull(),
    bBalls: integer('b_balls').default(0).notNull(),
    bAllOut: boolean('b_all_out').default(false).notNull(),
    winner: text(),
    matchId: uuid('match_id'),
    srcA: text('src_a').default('').notNull(),
    srcB: text('src_b').default('').notNull(),
    round: text().default('').notNull(),
    noDate: boolean('no_date').default(false).notNull(),
  },
  (table): PgTableExtraConfigValue[] => [
    foreignKey({
      columns: [table.matchId],
      foreignColumns: [matches.id],
      name: 'fixtures_match_fk',
    }).onDelete('set null'),
    foreignKey({
      columns: [table.teamA],
      foreignColumns: [tournamentTeams.id],
      name: 'fixtures_team_a_fkey',
    }).onDelete('cascade'),
    foreignKey({
      columns: [table.teamB],
      foreignColumns: [tournamentTeams.id],
      name: 'fixtures_team_b_fkey',
    }).onDelete('cascade'),
    foreignKey({
      columns: [table.tournamentId],
      foreignColumns: [tournaments.id],
      name: 'fixtures_tournament_id_fkey',
    }).onDelete('cascade'),
    check(
      'fixtures_stage_check3',
      sql`stage = ANY (ARRAY['group'::text, 'super'::text, 'r32'::text, 'r16'::text, 'quarter'::text, 'semi'::text, 'final'::text, 'ko'::text])`,
    ),
    check(
      'fixtures_status_check',
      sql`status = ANY (ARRAY['scheduled'::text, 'live'::text, 'done'::text])`,
    ),
  ],
);
