import { Injectable } from '@nestjs/common';
import { and, asc, eq, inArray, sql } from 'drizzle-orm';
import { InjectDb } from '../../database/database.module.js';
import type { Db, DbOrTx } from '../../database/database.types.js';
import { availability, clubMembers } from '../../database/schema/index.js';

/** Queries on `availability` (who can play each match). */
@Injectable()
export class AvailabilityRepository {
  constructor(@InjectDb() private readonly db: Db) {}

  listForMatches(matchIds: string[], db: DbOrTx = this.db) {
    if (!matchIds.length) return Promise.resolve([]);
    return db
      .select({
        matchId: availability.matchId,
        memberId: availability.memberId,
        answer: availability.answer,
        updatedAt: availability.updatedAt,
      })
      .from(availability)
      .where(inArray(availability.matchId, matchIds))
      .orderBy(asc(availability.matchId), asc(availability.memberId));
  }

  /** The club's member rows among these ids, with the sign-in each is linked to. */
  membersOfClub(memberIds: string[], clubId: string, db: DbOrTx = this.db) {
    if (!memberIds.length) return Promise.resolve([]);
    return db
      .select({ id: clubMembers.id, profileId: clubMembers.profileId })
      .from(clubMembers)
      .where(
        and(
          inArray(clubMembers.id, memberIds),
          eq(clubMembers.clubId, clubId),
        ),
      );
  }

  async upsert(
    matchId: string,
    answers: { memberId: string; answer: string }[],
    db: DbOrTx,
  ): Promise<void> {
    if (!answers.length) return;
    await db
      .insert(availability)
      .values(answers.map((a) => ({ matchId, ...a })))
      .onConflictDoUpdate({
        target: [availability.matchId, availability.memberId],
        set: { answer: sql`excluded.answer`, updatedAt: sql`now()` },
      });
  }

  async delete(
    matchId: string,
    memberId: string,
    db: DbOrTx = this.db,
  ): Promise<number> {
    const rows = await db
      .delete(availability)
      .where(
        and(
          eq(availability.matchId, matchId),
          eq(availability.memberId, memberId),
        ),
      )
      .returning({ memberId: availability.memberId });
    return rows.length;
  }
}
