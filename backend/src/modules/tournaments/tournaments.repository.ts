import { Injectable } from '@nestjs/common';
import {
  and,
  asc,
  count,
  desc,
  eq,
  inArray,
  notInArray,
  or,
  type SQL,
  sql,
} from 'drizzle-orm';
import { InjectDb } from '../../database/database.module.js';
import type { Db, DbOrTx } from '../../database/database.types.js';
import {
  clubs,
  fixtures,
  matches,
  tournaments,
  tournamentTeams,
} from '../../database/schema/index.js';
import type {
  AdminTournamentView,
  FixtureRow,
  PointsRow,
  PublicTournamentMatch,
  TournamentRow,
  TournamentTeamRow,
} from './tournament.views.js';

/** Columns a person may set on a tournament (everything but the id, club, times and short id). */
export interface TournamentValues {
  name?: string;
  format?: string;
  overs?: number;
  ballType?: string;
  startDate?: string;
  organiser?: boolean;
  organiserName?: string;
  entryFeePkr?: number;
  isPublic?: boolean;
  groupCount?: number;
  qualify?: number;
  open?: boolean;
  awards?: unknown;
  awardsPublished?: boolean;
  publicCard?: unknown;
  schedule?: unknown;
}

export interface TeamValues {
  name?: string;
  groupName?: string;
  entryPaid?: boolean;
}

export interface FixtureValues {
  teamA?: string | null;
  teamB?: string | null;
  startsAt?: Date;
  ground?: string;
  stage?: string;
  groupName?: string;
  status?: string;
  aRuns?: number;
  aWkts?: number;
  aBalls?: number;
  aAllOut?: boolean;
  bRuns?: number;
  bWkts?: number;
  bBalls?: number;
  bAllOut?: boolean;
  winner?: string | null;
  matchId?: string | null;
  srcA?: string;
  srcB?: string;
  round?: string;
  noDate?: boolean;
}

export interface TournamentCountsRow {
  teamCount: number;
  matchesPlayed: number;
  matchesTotal: number;
}

export interface PublicTournamentRow {
  id: string;
  clubId: string;
  shortId: string | null;
  isPublic: boolean;
  updatedAt: Date;
  publicCard: unknown;
  clubName: string | null;
}

/** Rows come back in the order they were last saved, as PostgREST gave them to the app. */
const savedOrder = (table: typeof tournamentTeams | typeof fixtures) =>
  sql`${table}.ctid`;

/** Rows per insert: a statement takes at most 65,535 parameters (a fixture row has 24). */
const CHUNK = 1000;
const chunks = <T>(rows: T[]): T[][] => {
  const out: T[][] = [];
  for (let i = 0; i < rows.length; i += CHUNK)
    out.push(rows.slice(i, i + CHUNK));
  return out;
};

const hasKeys = (o: object) => Object.values(o).some((v) => v !== undefined);

/**
 * Queries for tournaments, tournament_teams and fixtures. Also the two writes
 * the legacy database made to `matches` when a tournament or fixture went:
 * the foreign keys set matches.tournament_id / fixture_id to null and the
 * t_touch trigger on matches moved their updated_at.
 */
@Injectable()
export class TournamentsRepository {
  constructor(@InjectDb() private readonly db: Db) {}

  // ------------------------------------------------------------ tournaments

  async findById(
    id: string,
    db: DbOrTx = this.db,
    lock = false,
  ): Promise<TournamentRow | undefined> {
    const q = db
      .select()
      .from(tournaments)
      .where(eq(tournaments.id, id))
      .limit(1);
    const [row] = lock ? await q.for('update') : await q;
    return row;
  }

  /** Who may see it: legacy tournament_club() and is_public. */
  async visibilityOf(
    id: string,
    db: DbOrTx = this.db,
  ): Promise<{ clubId: string; isPublic: boolean } | undefined> {
    const [row] = await db
      .select({ clubId: tournaments.clubId, isPublic: tournaments.isPublic })
      .from(tournaments)
      .where(eq(tournaments.id, id))
      .limit(1);
    return row;
  }

  listByClub(clubId: string, db: DbOrTx = this.db): Promise<TournamentRow[]> {
    return db
      .select()
      .from(tournaments)
      .where(eq(tournaments.clubId, clubId))
      .orderBy(
        desc(tournaments.startDate),
        desc(tournaments.createdAt),
        asc(tournaments.id),
      );
  }

  async clubName(clubId: string, db: DbOrTx = this.db): Promise<string | null> {
    const [row] = await db
      .select({ name: clubs.name })
      .from(clubs)
      .where(eq(clubs.id, clubId))
      .limit(1);
    return row?.name ?? null;
  }

  async insert(
    values: TournamentValues & { id?: string; clubId: string; name: string },
    db: DbOrTx = this.db,
  ): Promise<TournamentRow> {
    const [row] = await db.insert(tournaments).values(values).returning();
    return row!;
  }

  /** Changes the given columns of the club's tournament (updated_at moves, as the legacy t_touch trigger did). */
  async update(
    id: string,
    clubId: string,
    values: TournamentValues,
    db: DbOrTx = this.db,
  ): Promise<TournamentRow | undefined> {
    const [row] = await db
      .update(tournaments)
      .set(values)
      .where(and(eq(tournaments.id, id), eq(tournaments.clubId, clubId)))
      .returning();
    return row;
  }

  async delete(id: string, db: DbOrTx = this.db): Promise<boolean> {
    const rows = await db
      .delete(tournaments)
      .where(eq(tournaments.id, id))
      .returning({ id: tournaments.id });
    return rows.length > 0;
  }

  /** Teams, played and total matches of each tournament (the admin panel's columns). */
  async countsOf(
    ids: string[],
    db: DbOrTx = this.db,
  ): Promise<Map<string, TournamentCountsRow>> {
    const out = new Map<string, TournamentCountsRow>(
      ids.map((id) => [
        id,
        { teamCount: 0, matchesPlayed: 0, matchesTotal: 0 },
      ]),
    );
    if (!ids.length) return out;
    const [teams, ms] = await Promise.all([
      db
        .select({ id: tournamentTeams.tournamentId, n: count() })
        .from(tournamentTeams)
        .where(inArray(tournamentTeams.tournamentId, ids))
        .groupBy(tournamentTeams.tournamentId),
      db
        .select({
          id: matches.tournamentId,
          total: count(),
          played: sql<number>`(count(*) filter (where ${matches.status} = 'completed'))::int`,
        })
        .from(matches)
        .where(inArray(matches.tournamentId, ids))
        .groupBy(matches.tournamentId),
    ]);
    for (const r of teams) out.get(r.id)!.teamCount = r.n;
    for (const r of ms) {
      const c = out.get(r.id!);
      if (!c) continue;
      c.matchesTotal = r.total;
      c.matchesPlayed = r.played;
    }
    return out;
  }

  /** Every club's tournaments, newest start date first (admin panel). */
  async adminPage(
    limit: number,
    after?: { d: string; id: string },
    db: DbOrTx = this.db,
  ): Promise<AdminTournamentView[]> {
    const t = tournaments;
    return db
      .select({
        id: t.id,
        clubId: t.clubId,
        clubName: sql<string>`coalesce(${clubs.name}, '')`,
        name: t.name,
        format: t.format,
        overs: t.overs,
        ballType: t.ballType,
        startDate: t.startDate,
        organiser: t.organiser,
        organiserName: t.organiserName,
        entryFeePkr: t.entryFeePkr,
        isPublic: t.isPublic,
        shortId: t.shortId,
        createdAt: t.createdAt,
        updatedAt: t.updatedAt,
        teamCount: sql<number>`(select count(*)::int from ${tournamentTeams} where ${tournamentTeams.tournamentId} = ${t.id})`,
        matchesPlayed: sql<number>`(select count(*)::int from ${matches} where ${matches.tournamentId} = ${t.id} and ${matches.status} = 'completed')`,
        matchesTotal: sql<number>`(select count(*)::int from ${matches} where ${matches.tournamentId} = ${t.id})`,
      })
      .from(t)
      .leftJoin(clubs, eq(clubs.id, t.clubId))
      .where(
        after
          ? sql`(${t.startDate}, ${t.id}) < (${after.d}::date, ${after.id}::uuid)`
          : undefined,
      )
      .orderBy(desc(t.startDate), desc(t.id))
      .limit(limit);
  }

  // ------------------------------------------------------------------ teams

  async findTeam(
    id: string,
    db: DbOrTx = this.db,
  ): Promise<TournamentTeamRow | undefined> {
    const [row] = await db
      .select()
      .from(tournamentTeams)
      .where(eq(tournamentTeams.id, id))
      .limit(1);
    return row;
  }

  teamsOf(
    tournamentIds: string[],
    db: DbOrTx = this.db,
  ): Promise<TournamentTeamRow[]> {
    if (!tournamentIds.length) return Promise.resolve([]);
    return db
      .select()
      .from(tournamentTeams)
      .where(inArray(tournamentTeams.tournamentId, tournamentIds))
      .orderBy(savedOrder(tournamentTeams));
  }

  async teamIdsOf(
    tournamentId: string,
    db: DbOrTx = this.db,
  ): Promise<Set<string>> {
    const rows = await db
      .select({ id: tournamentTeams.id })
      .from(tournamentTeams)
      .where(eq(tournamentTeams.tournamentId, tournamentId));
    return new Set(rows.map((r) => r.id));
  }

  async insertTeam(
    values: TeamValues & { id?: string; tournamentId: string; name: string },
    db: DbOrTx = this.db,
  ): Promise<TournamentTeamRow> {
    const [row] = await db.insert(tournamentTeams).values(values).returning();
    return row!;
  }

  async updateTeam(
    id: string,
    values: TeamValues,
    db: DbOrTx = this.db,
  ): Promise<TournamentTeamRow | undefined> {
    if (!hasKeys(values)) return this.findTeam(id, db);
    const [row] = await db
      .update(tournamentTeams)
      .set(values)
      .where(eq(tournamentTeams.id, id))
      .returning();
    return row;
  }

  async deleteTeams(ids: string[], db: DbOrTx = this.db): Promise<number> {
    if (!ids.length) return 0;
    const rows = await db
      .delete(tournamentTeams)
      .where(inArray(tournamentTeams.id, ids))
      .returning({ id: tournamentTeams.id });
    return rows.length;
  }

  /**
   * Writes whole team rows: new ones are added, this tournament's are
   * replaced. Rows whose id belongs to another tournament are left alone and
   * not counted, so the caller can tell.
   */
  async upsertTeams(
    tournamentId: string,
    rows: (TeamValues & { id: string; name: string })[],
    db: DbOrTx = this.db,
  ): Promise<number> {
    let written = 0;
    for (const part of chunks(rows)) {
      const out = await db
        .insert(tournamentTeams)
        .values(part.map((r) => ({ ...r, tournamentId })))
        .onConflictDoUpdate({
          target: tournamentTeams.id,
          set: {
            name: sql`excluded.name`,
            groupName: sql`excluded.group_name`,
            entryPaid: sql`excluded.entry_paid`,
          },
          setWhere: sql`${tournamentTeams.tournamentId} = excluded.tournament_id`,
        })
        .returning({ id: tournamentTeams.id });
      written += out.length;
    }
    return written;
  }

  // --------------------------------------------------------------- fixtures

  async findFixture(
    id: string,
    db: DbOrTx = this.db,
  ): Promise<FixtureRow | undefined> {
    const [row] = await db
      .select()
      .from(fixtures)
      .where(eq(fixtures.id, id))
      .limit(1);
    return row;
  }

  fixturesOf(
    tournamentIds: string[],
    db: DbOrTx = this.db,
  ): Promise<FixtureRow[]> {
    if (!tournamentIds.length) return Promise.resolve([]);
    return db
      .select()
      .from(fixtures)
      .where(inArray(fixtures.tournamentId, tournamentIds))
      .orderBy(savedOrder(fixtures));
  }

  async insertFixture(
    values: FixtureValues & {
      id?: string;
      tournamentId: string;
      startsAt: Date;
    },
    db: DbOrTx = this.db,
  ): Promise<FixtureRow> {
    const [row] = await db.insert(fixtures).values(values).returning();
    return row!;
  }

  async updateFixture(
    id: string,
    values: FixtureValues,
    db: DbOrTx = this.db,
  ): Promise<FixtureRow | undefined> {
    if (!hasKeys(values)) return this.findFixture(id, db);
    const [row] = await db
      .update(fixtures)
      .set(values)
      .where(eq(fixtures.id, id))
      .returning();
    return row;
  }

  /** Ids of this tournament's fixtures that are not in `keep`, or that play one of `teams`. */
  async fixtureIdsGoing(
    tournamentId: string,
    opts: { notIn?: string[]; teams?: string[] },
    db: DbOrTx = this.db,
  ): Promise<string[]> {
    const conds: SQL[] = [];
    if (opts.notIn)
      conds.push(
        opts.notIn.length ? notInArray(fixtures.id, opts.notIn) : sql`true`,
      );
    if (opts.teams?.length)
      conds.push(
        or(
          inArray(fixtures.teamA, opts.teams),
          inArray(fixtures.teamB, opts.teams),
        )!,
      );
    if (!conds.length) return [];
    const rows = await db
      .select({ id: fixtures.id })
      .from(fixtures)
      .where(and(eq(fixtures.tournamentId, tournamentId), or(...conds)));
    return rows.map((r) => r.id);
  }

  async deleteFixtures(ids: string[], db: DbOrTx = this.db): Promise<number> {
    if (!ids.length) return 0;
    const rows = await db
      .delete(fixtures)
      .where(inArray(fixtures.id, ids))
      .returning({ id: fixtures.id });
    return rows.length;
  }

  /**
   * Writes whole fixture rows: new ones are added, this tournament's are
   * replaced. Rows whose id belongs to another tournament are left alone and
   * not counted.
   */
  async upsertFixtures(
    tournamentId: string,
    rows: (FixtureValues & { id: string; startsAt: Date })[],
    db: DbOrTx = this.db,
  ): Promise<number> {
    const ex = (col: string) => sql.raw(`excluded.${col}`);
    let written = 0;
    for (const part of chunks(rows)) {
      const out = await db
        .insert(fixtures)
        .values(part.map((r) => ({ ...r, tournamentId })))
        .onConflictDoUpdate({
          target: fixtures.id,
          set: {
            teamA: ex('team_a'),
            teamB: ex('team_b'),
            startsAt: ex('starts_at'),
            ground: ex('ground'),
            stage: ex('stage'),
            groupName: ex('group_name'),
            status: ex('status'),
            aRuns: ex('a_runs'),
            aWkts: ex('a_wkts'),
            aBalls: ex('a_balls'),
            aAllOut: ex('a_all_out'),
            bRuns: ex('b_runs'),
            bWkts: ex('b_wkts'),
            bBalls: ex('b_balls'),
            bAllOut: ex('b_all_out'),
            winner: ex('winner'),
            matchId: ex('match_id'),
            srcA: ex('src_a'),
            srcB: ex('src_b'),
            round: ex('round'),
            noDate: ex('no_date'),
          },
          setWhere: sql`${fixtures.tournamentId} = excluded.tournament_id`,
        })
        .returning({ id: fixtures.id });
      written += out.length;
    }
    return written;
  }

  // ---------------------------------------------------------------- matches

  /** Which of these match ids are matches of the club. */
  async matchIdsInClub(
    clubId: string,
    ids: string[],
    db: DbOrTx = this.db,
  ): Promise<Set<string>> {
    if (!ids.length) return new Set();
    const rows = await db
      .select({ id: matches.id })
      .from(matches)
      .where(and(eq(matches.clubId, clubId), inArray(matches.id, ids)));
    return new Set(rows.map((r) => r.id));
  }

  /** Legacy FK `matches.fixture_id on delete set null` (+ t_touch on matches). */
  async unlinkFixtureMatches(
    fixtureIds: string[],
    db: DbOrTx = this.db,
  ): Promise<void> {
    if (!fixtureIds.length) return;
    await db
      .update(matches)
      .set({ fixtureId: null })
      .where(inArray(matches.fixtureId, fixtureIds));
  }

  /** Legacy FKs `matches.tournament_id` / `fixture_id on delete set null` (+ t_touch on matches). */
  async unlinkTournamentMatches(
    tournamentId: string,
    db: DbOrTx = this.db,
  ): Promise<void> {
    await db
      .update(matches)
      .set({ fixtureId: null })
      .where(
        inArray(
          matches.fixtureId,
          db
            .select({ id: fixtures.id })
            .from(fixtures)
            .where(eq(fixtures.tournamentId, tournamentId)),
        ),
      );
    await db
      .update(matches)
      .set({ tournamentId: null })
      .where(eq(matches.tournamentId, tournamentId));
  }

  // ---------------------------------------------------------- points table

  /**
   * The legacy `points_table` view, for one tournament: every team, with the
   * done group-stage fixtures it played. 2 points for a win, 1 for a tie or
   * no result ('tie' and 'nr' both count as no result); a done fixture with
   * no winner counts as played only.
   */
  pointsTable(
    tournamentId: string,
    db: DbOrTx = this.db,
  ): Promise<PointsRow[]> {
    const t = tournamentTeams;
    const f = fixtures;
    const won = sql`count(${f.id}) filter (where ${f.winner} = ${t.id}::text)`;
    const noResult = sql`count(${f.id}) filter (where ${f.winner} = any (array['tie', 'nr']))`;
    const points = sql<number>`(2 * ${won} + ${noResult})::int`;
    return db
      .select({
        tournamentId: t.tournamentId,
        teamId: t.id,
        name: t.name,
        groupName: t.groupName,
        played: sql<number>`count(${f.id})::int`,
        won: sql<number>`(${won})::int`,
        lost: sql<number>`(count(${f.id}) filter (where ${f.winner} <> all (array['tie', 'nr']) and ${f.winner} <> ${t.id}::text))::int`,
        noResult: sql<number>`(${noResult})::int`,
        points,
      })
      .from(t)
      .leftJoin(
        f,
        and(
          eq(f.status, 'done'),
          eq(f.stage, 'group'),
          or(eq(f.teamA, t.id), eq(f.teamB, t.id)),
        ),
      )
      .where(eq(t.tournamentId, tournamentId))
      .groupBy(t.tournamentId, t.id, t.name, t.groupName)
      .orderBy(asc(t.groupName), desc(points), asc(t.name), asc(t.id));
  }

  // ------------------------------------------------------------ public page

  /** Legacy public_tournament: by short code (8 hex digits, dashes ignored) or full id. */
  async findByCode(
    code: string,
    db: DbOrTx = this.db,
  ): Promise<PublicTournamentRow | undefined> {
    const t = tournaments;
    const [row] = await db
      .select({
        id: t.id,
        clubId: t.clubId,
        shortId: t.shortId,
        isPublic: t.isPublic,
        updatedAt: t.updatedAt,
        publicCard: t.publicCard,
        clubName: clubs.name,
      })
      .from(t)
      .leftJoin(clubs, eq(clubs.id, t.clubId))
      .where(
        and(
          sql`${t.shortId} = lower(left(replace(${code}::text, '-', ''), 8))`,
          sql`(length(${code}::text) < 36 or ${t.id}::text = lower(${code}::text))`,
        ),
      )
      .orderBy(asc(t.createdAt))
      .limit(1);
    return row;
  }

  /** The tournament's public matches, by start time, with their card's summary. */
  publicMatches(
    tournamentId: string,
    db: DbOrTx = this.db,
  ): Promise<PublicTournamentMatch[]> {
    return db
      .select({
        code: matches.shortId,
        status: matches.status,
        updatedAt: matches.updatedAt,
        summary: sql<unknown>`${matches.publicCard} -> 'summary'`,
      })
      .from(matches)
      .where(
        and(eq(matches.tournamentId, tournamentId), eq(matches.isPublic, true)),
      )
      .orderBy(asc(matches.startsAt), asc(matches.id));
  }
}
