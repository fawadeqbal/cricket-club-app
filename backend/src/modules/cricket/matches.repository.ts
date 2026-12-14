import { Injectable } from '@nestjs/common';
import { and, desc, eq, getTableColumns, inArray, ne, sql } from 'drizzle-orm';
import { InjectDb } from '../../database/database.module.js';
import type { Db, DbOrTx } from '../../database/database.types.js';
import {
  clubs,
  fixtures,
  matches,
  tournaments,
} from '../../database/schema/index.js';
import { afterKeyset, type Keyset } from './cricket.util.js';

export type MatchRow = typeof matches.$inferSelect;
export type NewMatchRow = typeof matches.$inferInsert;

/** Queries on `matches` (and the reads of tournaments/fixtures a match points at). */
@Injectable()
export class MatchesRepository {
  constructor(@InjectDb() private readonly db: Db) {}

  /** A club's matches, latest start first (the app's order). */
  listByClub(
    clubId: string,
    limit: number,
    after: Keyset | undefined,
    db: DbOrTx = this.db,
  ) {
    return db
      .select({
        ...getTableColumns(matches),
        cursorKey: sql<string>`${matches.startsAt}::text`,
      })
      .from(matches)
      .where(
        and(
          eq(matches.clubId, clubId),
          afterKeyset(matches.startsAt, matches.id, after, 'desc'),
        ),
      )
      .orderBy(desc(matches.startsAt), desc(matches.id))
      .limit(limit + 1);
  }

  async find(id: string, db: DbOrTx = this.db): Promise<MatchRow | undefined> {
    const [row] = await db
      .select()
      .from(matches)
      .where(eq(matches.id, id))
      .limit(1);
    return row;
  }

  async lock(id: string, db: DbOrTx): Promise<MatchRow | undefined> {
    const [row] = await db
      .select()
      .from(matches)
      .where(eq(matches.id, id))
      .limit(1)
      .for('update');
    return row;
  }

  async insert(values: NewMatchRow, db: DbOrTx): Promise<MatchRow> {
    const [row] = await db.insert(matches).values(values).returning();
    return row!;
  }

  /** Inserts unless a row with this id exists (made meanwhile by a retry of the same write). */
  async insertIfAbsent(
    values: NewMatchRow,
    db: DbOrTx,
  ): Promise<MatchRow | undefined> {
    const [row] = await db
      .insert(matches)
      .values(values)
      .onConflictDoNothing({ target: matches.id })
      .returning();
    return row;
  }

  /** Updates the row; `updated_at` is set on every save (legacy t_touch trigger). */
  async update(
    id: string,
    set: Partial<NewMatchRow>,
    db: DbOrTx,
  ): Promise<MatchRow> {
    const [row] = await db
      .update(matches)
      .set({ ...set, updatedAt: sql`now()` })
      .where(eq(matches.id, id))
      .returning();
    return row!;
  }

  delete(id: string, clubId: string, db: DbOrTx = this.db) {
    return db
      .delete(matches)
      .where(and(eq(matches.id, id), eq(matches.clubId, clubId)))
      .returning({
        id: matches.id,
        clubId: matches.clubId,
        tournamentId: matches.tournamentId,
      });
  }

  /**
   * Scored matches (kind 'match', scored by the club, live or completed) the
   * club has in the calendar month (UTC, as Supabase's date_trunc) of
   * `startsAt`, leaving out `exceptId`. Legacy enforce_match_limit.
   */
  async countScoredInMonth(
    clubId: string,
    exceptId: string,
    startsAt: Date,
    db: DbOrTx,
  ): Promise<number> {
    const [row] = await db
      .select({ n: sql<number>`count(*)::int` })
      .from(matches)
      .where(
        and(
          eq(matches.clubId, clubId),
          ne(matches.id, exceptId),
          eq(matches.kind, 'match'),
          eq(matches.scoredByUs, true),
          inArray(matches.status, ['live', 'completed']),
          sql`date_trunc('month', ${matches.startsAt} at time zone 'UTC') = date_trunc('month', ${startsAt.toISOString()}::timestamptz at time zone 'UTC')`,
        ),
      );
    return row?.n ?? 0;
  }

  /** Serialises "start a scored match" per club, so two scorers can't both take the last one. */
  async lockMatchLimit(clubId: string, db: DbOrTx): Promise<void> {
    await db.execute(
      sql`select pg_advisory_xact_lock(hashtext(${`match-limit:${clubId}`}))`,
    );
  }

  async tournamentInClub(id: string, clubId: string, db: DbOrTx = this.db) {
    const [row] = await db
      .select({ id: tournaments.id })
      .from(tournaments)
      .where(and(eq(tournaments.id, id), eq(tournaments.clubId, clubId)))
      .limit(1);
    return !!row;
  }

  async fixtureInClub(id: string, clubId: string, db: DbOrTx = this.db) {
    const [row] = await db
      .select({ id: fixtures.id })
      .from(fixtures)
      .innerJoin(tournaments, eq(tournaments.id, fixtures.tournamentId))
      .where(and(eq(fixtures.id, id), eq(tournaments.clubId, clubId)))
      .limit(1);
    return !!row;
  }

  /** Every club's matches, latest start first, with club and tournament names (admin panel). */
  adminList(
    clubId: string | undefined,
    limit: number,
    after: Keyset | undefined,
    db: DbOrTx = this.db,
  ) {
    return db
      .select({
        id: matches.id,
        clubId: matches.clubId,
        clubName: clubs.name,
        tournamentId: matches.tournamentId,
        tournamentName: tournaments.name,
        kind: matches.kind,
        teamA: matches.teamA,
        teamB: matches.teamB,
        format: matches.format,
        overs: matches.overs,
        ballType: matches.ballType,
        venue: matches.venue,
        startsAt: matches.startsAt,
        status: matches.status,
        result: matches.result,
        isPublic: matches.isPublic,
        shortId: matches.shortId,
        summary: sql<unknown>`${matches.publicCard} -> 'summary'`,
        createdAt: matches.createdAt,
        updatedAt: matches.updatedAt,
        cursorKey: sql<string>`${matches.startsAt}::text`,
      })
      .from(matches)
      .innerJoin(clubs, eq(clubs.id, matches.clubId))
      .leftJoin(tournaments, eq(tournaments.id, matches.tournamentId))
      .where(
        and(
          clubId ? eq(matches.clubId, clubId) : undefined,
          afterKeyset(matches.startsAt, matches.id, after, 'desc'),
        ),
      )
      .orderBy(desc(matches.startsAt), desc(matches.id))
      .limit(limit + 1);
  }
}
