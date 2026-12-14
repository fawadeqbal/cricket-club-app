import { Injectable } from '@nestjs/common';
import {
  and,
  asc,
  desc,
  eq,
  getTableColumns,
  inArray,
  ne,
  sql,
} from 'drizzle-orm';
import { InjectDb } from '../../database/database.module.js';
import type { Db, DbOrTx } from '../../database/database.types.js';
import {
  clubMembers,
  clubs,
  players,
  teams,
} from '../../database/schema/index.js';
import { afterKeyset, type Keyset } from './cricket.util.js';

export type PlayerRow = typeof players.$inferSelect;
export type NewPlayerRow = typeof players.$inferInsert;

/** Queries on `players`. */
@Injectable()
export class PlayersRepository {
  constructor(@InjectDb() private readonly db: Db) {}

  /** A club's players in the order they were made (the app's order). */
  listByClub(
    clubId: string,
    limit: number,
    after: Keyset | undefined,
    db: DbOrTx = this.db,
  ) {
    return db
      .select({
        ...getTableColumns(players),
        cursorKey: sql<string>`${players.createdAt}::text`,
      })
      .from(players)
      .where(
        and(
          eq(players.clubId, clubId),
          afterKeyset(players.createdAt, players.id, after, 'asc'),
        ),
      )
      .orderBy(asc(players.createdAt), asc(players.id))
      .limit(limit + 1);
  }

  async find(
    id: string,
    db: DbOrTx = this.db,
  ): Promise<PlayerRow | undefined> {
    const [row] = await db
      .select()
      .from(players)
      .where(eq(players.id, id))
      .limit(1);
    return row;
  }

  /** The rows with these ids, locked for the rest of the transaction. */
  lockMany(ids: string[], db: DbOrTx): Promise<PlayerRow[]> {
    if (!ids.length) return Promise.resolve([]);
    return db
      .select()
      .from(players)
      .where(inArray(players.id, ids))
      .orderBy(asc(players.id))
      .for('update');
  }

  async insert(values: NewPlayerRow, db: DbOrTx): Promise<PlayerRow> {
    const [row] = await db.insert(players).values(values).returning();
    return row!;
  }

  /** Inserts unless a row with this id exists (made meanwhile by a retry of the same write). */
  async insertIfAbsent(
    values: NewPlayerRow,
    db: DbOrTx,
  ): Promise<PlayerRow | undefined> {
    const [row] = await db
      .insert(players)
      .values(values)
      .onConflictDoNothing({ target: players.id })
      .returning();
    return row;
  }

  async update(
    id: string,
    set: Partial<NewPlayerRow>,
    db: DbOrTx,
  ): Promise<PlayerRow> {
    const [row] = await db
      .update(players)
      .set({ ...set, updatedAt: sql`now()` })
      .where(eq(players.id, id))
      .returning();
    return row!;
  }

  delete(id: string, clubId: string, db: DbOrTx = this.db) {
    return db
      .delete(players)
      .where(and(eq(players.id, id), eq(players.clubId, clubId)))
      .returning({ id: players.id });
  }

  /** Which of these ids are the club's teams. */
  async teamsInClub(ids: string[], clubId: string, db: DbOrTx = this.db) {
    if (!ids.length) return new Set<string>();
    const rows = await db
      .select({ id: teams.id })
      .from(teams)
      .where(and(inArray(teams.id, ids), eq(teams.clubId, clubId)));
    return new Set(rows.map((r) => r.id));
  }

  /** Which of these ids are the club's members. */
  async membersInClub(ids: string[], clubId: string, db: DbOrTx = this.db) {
    if (!ids.length) return new Set<string>();
    const rows = await db
      .select({ id: clubMembers.id })
      .from(clubMembers)
      .where(and(inArray(clubMembers.id, ids), eq(clubMembers.clubId, clubId)));
    return new Set(rows.map((r) => r.id));
  }

  /** Which of these ids are the club's players. */
  async playersInClub(ids: string[], clubId: string, db: DbOrTx = this.db) {
    if (!ids.length) return new Set<string>();
    const rows = await db
      .select({ id: players.id })
      .from(players)
      .where(and(inArray(players.id, ids), eq(players.clubId, clubId)));
    return new Set(rows.map((r) => r.id));
  }

  /** Every club's players, newest first, with club and team names (admin panel). */
  adminList(
    opts: { clubId?: string; includeMerged?: boolean },
    limit: number,
    after: Keyset | undefined,
    db: DbOrTx = this.db,
  ) {
    return db
      .select({
        ...getTableColumns(players),
        clubName: clubs.name,
        teamName: teams.name,
        cursorKey: sql<string>`${players.createdAt}::text`,
      })
      .from(players)
      .innerJoin(clubs, eq(clubs.id, players.clubId))
      .leftJoin(teams, eq(teams.id, players.teamId))
      .where(
        and(
          opts.clubId ? eq(players.clubId, opts.clubId) : undefined,
          opts.includeMerged ? undefined : ne(players.status, 'merged'),
          afterKeyset(players.createdAt, players.id, after, 'desc'),
        ),
      )
      .orderBy(desc(players.createdAt), desc(players.id))
      .limit(limit + 1);
  }
}
