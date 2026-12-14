import { Injectable } from '@nestjs/common';
import { and, asc, desc, eq, getTableColumns, sql } from 'drizzle-orm';
import { InjectDb } from '../../database/database.module.js';
import type { Db, DbOrTx } from '../../database/database.types.js';
import { clubs, players, teams } from '../../database/schema/index.js';
import { afterKeyset, type Keyset } from './cricket.util.js';

export type TeamRow = typeof teams.$inferSelect;
export type NewTeamRow = typeof teams.$inferInsert;

/** Queries on `teams`. */
@Injectable()
export class TeamsRepository {
  constructor(@InjectDb() private readonly db: Db) {}

  /** A club's teams in the order they were made (the app's order). */
  listByClub(
    clubId: string,
    limit: number,
    after: Keyset | undefined,
    db: DbOrTx = this.db,
  ) {
    return db
      .select({
        ...getTableColumns(teams),
        cursorKey: sql<string>`${teams.createdAt}::text`,
      })
      .from(teams)
      .where(
        and(
          eq(teams.clubId, clubId),
          afterKeyset(teams.createdAt, teams.id, after, 'asc'),
        ),
      )
      .orderBy(asc(teams.createdAt), asc(teams.id))
      .limit(limit + 1);
  }

  async find(id: string, db: DbOrTx = this.db): Promise<TeamRow | undefined> {
    const [row] = await db
      .select()
      .from(teams)
      .where(eq(teams.id, id))
      .limit(1);
    return row;
  }

  async lock(id: string, db: DbOrTx): Promise<TeamRow | undefined> {
    const [row] = await db
      .select()
      .from(teams)
      .where(eq(teams.id, id))
      .limit(1)
      .for('update');
    return row;
  }

  async insert(values: NewTeamRow, db: DbOrTx): Promise<TeamRow> {
    const [row] = await db.insert(teams).values(values).returning();
    return row!;
  }

  /** Inserts unless a row with this id exists (made meanwhile by a retry of the same write). */
  async insertIfAbsent(
    values: NewTeamRow,
    db: DbOrTx,
  ): Promise<TeamRow | undefined> {
    const [row] = await db
      .insert(teams)
      .values(values)
      .onConflictDoNothing({ target: teams.id })
      .returning();
    return row;
  }

  async update(
    id: string,
    set: Partial<NewTeamRow>,
    db: DbOrTx,
  ): Promise<TeamRow> {
    const [row] = await db
      .update(teams)
      .set({ ...set, updatedAt: sql`now()` })
      .where(eq(teams.id, id))
      .returning();
    return row!;
  }

  async delete(id: string, clubId: string, db: DbOrTx = this.db) {
    return db
      .delete(teams)
      .where(and(eq(teams.id, id), eq(teams.clubId, clubId)))
      .returning({ id: teams.id });
  }

  /** Is this team one of the club's? */
  async inClub(id: string, clubId: string, db: DbOrTx = this.db) {
    const [row] = await db
      .select({ id: teams.id })
      .from(teams)
      .where(and(eq(teams.id, id), eq(teams.clubId, clubId)))
      .limit(1);
    return !!row;
  }

  /** Every club's teams, newest first, with the club name and squad size (admin panel). */
  adminList(
    clubId: string | undefined,
    limit: number,
    after: Keyset | undefined,
    db: DbOrTx = this.db,
  ) {
    return db
      .select({
        ...getTableColumns(teams),
        clubName: clubs.name,
        players: sql<number>`(select count(*)::int from ${players} where ${players.teamId} = ${teams.id})`,
        cursorKey: sql<string>`${teams.createdAt}::text`,
      })
      .from(teams)
      .innerJoin(clubs, eq(clubs.id, teams.clubId))
      .where(
        and(
          clubId ? eq(teams.clubId, clubId) : undefined,
          afterKeyset(teams.createdAt, teams.id, after, 'desc'),
        ),
      )
      .orderBy(desc(teams.createdAt), desc(teams.id))
      .limit(limit + 1);
  }
}
