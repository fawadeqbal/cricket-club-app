import { Injectable } from '@nestjs/common';
import { and, asc, eq, gte, inArray, ne, sql } from 'drizzle-orm';
import { InjectDb } from '../../database/database.module.js';
import type { Db, DbOrTx } from '../../database/database.types.js';
import { ballEvents } from '../../database/schema/index.js';

export interface NewBall {
  id: string;
  inningsNo: number;
  seq: number;
  payload: Record<string, unknown>;
}

/** Queries on `ball_events` (the append-only ball log; the scorecard is rebuilt from it in order). */
@Injectable()
export class BallsRepository {
  constructor(@InjectDb() private readonly db: Db) {}

  /** The balls of these matches, in scoring order. */
  listForMatches(matchIds: string[], db: DbOrTx = this.db) {
    if (!matchIds.length) return Promise.resolve([]);
    return db
      .select({
        id: ballEvents.id,
        matchId: ballEvents.matchId,
        inningsNo: ballEvents.inningsNo,
        seq: ballEvents.seq,
        payload: ballEvents.payload,
        createdBy: ballEvents.createdBy,
        createdAt: ballEvents.createdAt,
      })
      .from(ballEvents)
      .where(inArray(ballEvents.matchId, matchIds))
      .orderBy(
        asc(ballEvents.matchId),
        asc(ballEvents.inningsNo),
        asc(ballEvents.seq),
      );
  }

  /** Which of these ball ids already belong to another match. */
  async idsInOtherMatches(
    ids: string[],
    matchId: string,
    db: DbOrTx,
  ): Promise<string[]> {
    if (!ids.length) return [];
    const rows = await db
      .select({ id: ballEvents.id })
      .from(ballEvents)
      .where(and(inArray(ballEvents.id, ids), ne(ballEvents.matchId, matchId)));
    return rows.map((r) => r.id);
  }

  /**
   * Adds the balls, or replaces the ones already there (same id): a ball sent
   * twice stays one row, and an undone-then-rescored ball gets its new payload.
   * `created_by` is kept from the first upload.
   */
  async upsert(
    matchId: string,
    balls: NewBall[],
    createdBy: string,
    db: DbOrTx,
  ): Promise<number> {
    if (!balls.length) return 0;
    const rows = await db
      .insert(ballEvents)
      .values(
        balls.map((b) => ({
          id: b.id,
          matchId,
          inningsNo: b.inningsNo,
          seq: b.seq,
          payload: b.payload,
          createdBy,
        })),
      )
      .onConflictDoUpdate({
        target: ballEvents.id,
        set: {
          inningsNo: sql`excluded.innings_no`,
          seq: sql`excluded.seq`,
          payload: sql`excluded.payload`,
        },
      })
      .returning({ id: ballEvents.id });
    return rows.length;
  }

  /** Drops the end of one innings (seq >= fromSeq): an undo. */
  async deleteFromSeq(
    matchId: string,
    inningsNo: number,
    fromSeq: number,
    db: DbOrTx,
  ): Promise<number> {
    const rows = await db
      .delete(ballEvents)
      .where(
        and(
          eq(ballEvents.matchId, matchId),
          eq(ballEvents.inningsNo, inningsNo),
          gte(ballEvents.seq, fromSeq),
        ),
      )
      .returning({ id: ballEvents.id });
    return rows.length;
  }

  /** Drops whole innings from `fromInnings` on (0 = every ball). */
  async deleteFromInnings(
    matchId: string,
    fromInnings: number,
    db: DbOrTx,
  ): Promise<number> {
    const rows = await db
      .delete(ballEvents)
      .where(
        and(
          eq(ballEvents.matchId, matchId),
          gte(ballEvents.inningsNo, fromInnings),
        ),
      )
      .returning({ id: ballEvents.id });
    return rows.length;
  }
}
