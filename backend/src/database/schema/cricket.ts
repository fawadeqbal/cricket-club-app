// Tables of the cricket area. Introspected from the Supabase schema (final state of
// supabase/migrations), without its row-level security: access rules live in the API.
import type { PgTableExtraConfigValue } from 'drizzle-orm/pg-core';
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
  smallint,
  bigint,
  primaryKey,
} from 'drizzle-orm/pg-core';
import { sql } from 'drizzle-orm';
import { users } from './auth.js';
import { fixtures, tournaments } from './tournaments.js';
import { clubMembers, clubs } from './clubs.js';

export const teams = pgTable(
  'teams',
  {
    id: uuid().defaultRandom().primaryKey().notNull(),
    clubId: uuid('club_id').notNull(),
    name: text().notNull(),
    shortName: text('short_name').default('').notNull(),
    // You can use { mode: "bigint" } if numbers are exceeding js number limitations
    color: bigint({ mode: 'number' })
      .default(sql`'4279208012'`)
      .notNull(),
    isOwn: boolean('is_own').default(false).notNull(),
    createdAt: timestamp('created_at', { withTimezone: true, mode: 'date' })
      .defaultNow()
      .notNull(),
    updatedAt: timestamp('updated_at', { withTimezone: true, mode: 'date' })
      .defaultNow()
      .notNull()
      .$onUpdate(() => new Date()),
  },
  (table): PgTableExtraConfigValue[] => [
    index('teams_club_id_idx').using('btree', table.clubId.asc().nullsLast()),
    foreignKey({
      columns: [table.clubId],
      foreignColumns: [clubs.id],
      name: 'teams_club_id_fkey',
    }).onDelete('cascade'),
    check(
      'teams_name_check',
      sql`(length(name) >= 1) AND (length(name) <= 60)`,
    ),
  ],
);

export const players = pgTable(
  'players',
  {
    id: uuid().defaultRandom().primaryKey().notNull(),
    clubId: uuid('club_id').notNull(),
    teamId: uuid('team_id'),
    name: text().notNull(),
    role: text().default('').notNull(),
    memberId: uuid('member_id'),
    phone: text(),
    status: text().default('active').notNull(),
    mergedInto: uuid('merged_into'),
    mergedAt: timestamp('merged_at', { withTimezone: true, mode: 'date' }),
    addedInMatch: uuid('added_in_match'),
    createdAt: timestamp('created_at', { withTimezone: true, mode: 'date' })
      .defaultNow()
      .notNull(),
    updatedAt: timestamp('updated_at', { withTimezone: true, mode: 'date' })
      .defaultNow()
      .notNull()
      .$onUpdate(() => new Date()),
  },
  (table): PgTableExtraConfigValue[] => [
    index('players_club_id_idx').using('btree', table.clubId.asc().nullsLast()),
    index('players_team_id_idx').using('btree', table.teamId.asc().nullsLast()),
    foreignKey({
      columns: [table.clubId],
      foreignColumns: [clubs.id],
      name: 'players_club_id_fkey',
    }).onDelete('cascade'),
    foreignKey({
      columns: [table.memberId],
      foreignColumns: [clubMembers.id],
      name: 'players_member_id_fkey',
    }).onDelete('set null'),
    foreignKey({
      columns: [table.mergedInto],
      foreignColumns: [table.id],
      name: 'players_merged_into_fkey',
    }).onDelete('set null'),
    foreignKey({
      columns: [table.teamId],
      foreignColumns: [teams.id],
      name: 'players_team_id_fkey',
    }).onDelete('set null'),
    check(
      'players_name_check',
      sql`(length(name) >= 1) AND (length(name) <= 60)`,
    ),
    check(
      'players_role_check',
      sql`role = ANY (ARRAY[''::text, 'batter'::text, 'bowler'::text, 'allrounder'::text, 'keeper'::text])`,
    ),
    check(
      'players_status_check',
      sql`status = ANY (ARRAY['active'::text, 'inactive'::text, 'merged'::text])`,
    ),
  ],
);

export const matches = pgTable(
  'matches',
  {
    id: uuid().defaultRandom().primaryKey().notNull(),
    clubId: uuid('club_id').notNull(),
    tournamentId: uuid('tournament_id'),
    fixtureId: uuid('fixture_id'),
    kind: text().default('match').notNull(),
    teamA: text('team_a').notNull(),
    teamB: text('team_b').notNull(),
    format: text().default('T20').notNull(),
    overs: integer().default(20).notNull(),
    ballsPerOver: integer('balls_per_over').default(6).notNull(),
    ballType: text('ball_type').default('tape').notNull(),
    venue: text().default('').notNull(),
    startsAt: timestamp('starts_at', { withTimezone: true, mode: 'date' })
      .defaultNow()
      .notNull(),
    status: text().default('upcoming').notNull(),
    squadA: jsonb('squad_a').default([]).notNull(),
    squadB: jsonb('squad_b').default([]).notNull(),
    tossWinner: text('toss_winner'),
    tossDecision: text('toss_decision'),
    battingFirst: text('batting_first'),
    freeHit: boolean('free_hit').default(true).notNull(),
    lastManBats: boolean('last_man_bats').default(false).notNull(),
    result: text().default('').notNull(),
    isPublic: boolean('is_public').default(true).notNull(),
    scoredByUs: boolean('scored_by_us').default(true).notNull(),
    scorerId: uuid('scorer_id'),
    createdAt: timestamp('created_at', { withTimezone: true, mode: 'date' })
      .defaultNow()
      .notNull(),
    updatedAt: timestamp('updated_at', { withTimezone: true, mode: 'date' })
      .defaultNow()
      .notNull()
      .$onUpdate(() => new Date()),
    teamAId: uuid('team_a_id'),
    teamBId: uuid('team_b_id'),
    captainA: text('captain_a'),
    keeperA: text('keeper_a'),
    captainB: text('captain_b'),
    keeperB: text('keeper_b'),
    awards: jsonb().default({}).notNull(),
    xiSizeA: smallint('xi_size_a'),
    xiSizeB: smallint('xi_size_b'),
    publicCard: jsonb('public_card'),
    publicHide: text('public_hide')
      .array()
      .default(sql`'{}'`)
      .notNull(),
    shortId: text('short_id').generatedAlwaysAs(
      sql`"left"(replace((id)::text, '-'::text, ''::text), 8)`,
    ),
    manualScore: jsonb('manual_score'),
    details: jsonb().default({}).notNull(),
    fanNotes: jsonb('fan_notes'),
  },
  (table): PgTableExtraConfigValue[] => [
    index('matches_club_id_starts_at_idx').using(
      'btree',
      table.clubId.asc().nullsLast(),
      table.startsAt.desc().nullsFirst(),
    ),
    index('matches_short_id_idx').using(
      'btree',
      table.shortId.asc().nullsLast(),
    ),
    foreignKey({
      columns: [table.clubId],
      foreignColumns: [clubs.id],
      name: 'matches_club_id_fkey',
    }).onDelete('cascade'),
    foreignKey({
      columns: [table.fixtureId],
      foreignColumns: [fixtures.id],
      name: 'matches_fixture_id_fkey',
    }).onDelete('set null'),
    foreignKey({
      columns: [table.scorerId],
      foreignColumns: [users.id],
      name: 'matches_scorer_id_fkey',
    }),
    foreignKey({
      columns: [table.tournamentId],
      foreignColumns: [tournaments.id],
      name: 'matches_tournament_id_fkey',
    }).onDelete('set null'),
    check(
      'matches_kind_check',
      sql`kind = ANY (ARRAY['match'::text, 'practice'::text])`,
    ),
    check(
      'matches_status_check',
      sql`status = ANY (ARRAY['upcoming'::text, 'live'::text, 'completed'::text])`,
    ),
  ],
);

export const ballEvents = pgTable(
  'ball_events',
  {
    id: uuid().primaryKey().notNull(),
    matchId: uuid('match_id').notNull(),
    inningsNo: smallint('innings_no').notNull(),
    seq: integer().notNull(),
    payload: jsonb().notNull(),
    createdBy: uuid('created_by'),
    createdAt: timestamp('created_at', { withTimezone: true, mode: 'date' })
      .defaultNow()
      .notNull(),
  },
  (table): PgTableExtraConfigValue[] => [
    foreignKey({
      columns: [table.createdBy],
      foreignColumns: [users.id],
      name: 'ball_events_created_by_fkey',
    }),
    foreignKey({
      columns: [table.matchId],
      foreignColumns: [matches.id],
      name: 'ball_events_match_id_fkey',
    }).onDelete('cascade'),
    unique('ball_events_match_id_innings_no_seq_key').on(
      table.matchId,
      table.inningsNo,
      table.seq,
    ),
    check(
      'ball_events_innings_no_check',
      sql`(innings_no >= 0) AND (innings_no <= 19)`,
    ),
    check('ball_events_seq_check', sql`seq >= 0`),
  ],
);

export const availability = pgTable(
  'availability',
  {
    matchId: uuid('match_id').notNull(),
    memberId: uuid('member_id').notNull(),
    answer: text().notNull(),
    updatedAt: timestamp('updated_at', { withTimezone: true, mode: 'date' })
      .defaultNow()
      .notNull()
      .$onUpdate(() => new Date()),
  },
  (table): PgTableExtraConfigValue[] => [
    foreignKey({
      columns: [table.matchId],
      foreignColumns: [matches.id],
      name: 'availability_match_id_fkey',
    }).onDelete('cascade'),
    foreignKey({
      columns: [table.memberId],
      foreignColumns: [clubMembers.id],
      name: 'availability_member_id_fkey',
    }).onDelete('cascade'),
    primaryKey({
      columns: [table.matchId, table.memberId],
      name: 'availability_pkey',
    }),
    check(
      'availability_answer_check',
      sql`answer = ANY (ARRAY['yes'::text, 'no'::text, 'maybe'::text])`,
    ),
  ],
);
