import { Injectable } from '@nestjs/common';
import { eq, sql } from 'drizzle-orm';
import { InjectDb } from '../../database/database.module.js';
import type { Db, DbOrTx } from '../../database/database.types.js';
import { clubLive } from '../../database/schema/index.js';

export type ClubLiveRow = typeof clubLive.$inferSelect;
export type ClubLiveChanges = Partial<
  Pick<
    typeof clubLive.$inferInsert,
    | 'destinationId'
    | 'extraDestinations'
    | 'websiteOnly'
    | 'websiteOn'
    | 'showStrip'
    | 'showPopups'
    | 'autoStart'
    | 'endAfterResult'
  >
>;

/** Queries for club_live (a club's live settings and its always-on camera). */
@Injectable()
export class ClubLiveRepository {
  constructor(@InjectDb() private readonly db: Db) {}

  async find(
    clubId: string,
    db: DbOrTx = this.db,
  ): Promise<ClubLiveRow | null> {
    const [row] = await db
      .select()
      .from(clubLive)
      .where(eq(clubLive.clubId, clubId))
      .limit(1);
    return row ?? null;
  }

  /** Adds the club's settings, or changes the given ones (PostgREST's upsert). */
  async upsert(
    clubId: string,
    set: ClubLiveChanges,
    db: DbOrTx,
  ): Promise<ClubLiveRow> {
    const q = db.insert(clubLive).values({ clubId, ...set });
    const [row] = Object.keys(set).length
      ? await q.onConflictDoUpdate({ target: clubLive.clubId, set }).returning()
      : await q.onConflictDoNothing().returning();
    return row ?? (await this.find(clubId, db))!;
  }

  /** The club camera page: its row by token, locked while it reports. */
  async findByCameraToken(
    token: string,
    db: DbOrTx,
  ): Promise<ClubLiveRow | null> {
    const [row] = await db
      .select()
      .from(clubLive)
      .where(eq(clubLive.cameraToken, token))
      .limit(1)
      .for('update');
    return row ?? null;
  }

  /** The club camera checked in, with what it says about itself. */
  async cameraSeen(
    clubId: string,
    camera: Record<string, unknown> | null,
    db: DbOrTx,
  ): Promise<void> {
    await db
      .update(clubLive)
      .set({
        ...(camera === null ? {} : { camera }),
        cameraSeenAt: sql`now()`,
      })
      .where(eq(clubLive.clubId, clubId));
  }
}
