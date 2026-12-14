import { Injectable } from '@nestjs/common';
import { and, asc, eq } from 'drizzle-orm';
import { InjectDb } from '../../database/database.module.js';
import type { Db, DbOrTx } from '../../database/database.types.js';
import { liveDestinations } from '../../database/schema/index.js';

export type DestinationRow = typeof liveDestinations.$inferSelect;
export type NewDestination = typeof liveDestinations.$inferInsert;
export type DestinationChanges = Partial<
  Pick<NewDestination, 'name' | 'kind' | 'streamKey' | 'fbPageId' | 'audience'>
>;

/** Queries for live_destinations (saved Facebook pages, profiles and groups with their stream keys). */
@Injectable()
export class DestinationsRepository {
  constructor(@InjectDb() private readonly db: Db) {}

  listForClub(clubId: string): Promise<DestinationRow[]> {
    return this.db
      .select()
      .from(liveDestinations)
      .where(eq(liveDestinations.clubId, clubId))
      .orderBy(asc(liveDestinations.createdAt), asc(liveDestinations.id));
  }

  /** Any club's destination with this id (an upsert's id may already be taken). */
  async findById(
    id: string,
    db: DbOrTx = this.db,
    lock = false,
  ): Promise<DestinationRow | null> {
    const q = db
      .select()
      .from(liveDestinations)
      .where(eq(liveDestinations.id, id))
      .limit(1);
    const [row] = lock ? await q.for('update') : await q;
    return row ?? null;
  }

  async findInClub(
    id: string,
    clubId: string,
    db: DbOrTx = this.db,
  ): Promise<DestinationRow | null> {
    const [row] = await db
      .select()
      .from(liveDestinations)
      .where(
        and(eq(liveDestinations.id, id), eq(liveDestinations.clubId, clubId)),
      )
      .limit(1);
    return row ?? null;
  }

  /** Name and kind, as the camera page and the club camera show them. */
  async nameAndKind(
    id: string | null,
    db: DbOrTx = this.db,
  ): Promise<{ name: string; kind: string } | null> {
    if (!id) return null;
    const [row] = await db
      .select({ name: liveDestinations.name, kind: liveDestinations.kind })
      .from(liveDestinations)
      .where(eq(liveDestinations.id, id))
      .limit(1);
    return row ?? null;
  }

  /**
   * Adds the destination with the app's id, or changes the given fields when
   * the id is the club's own (PostgREST's upsert). Null when the id belongs to
   * another club.
   */
  async upsertInClub(
    id: string,
    clubId: string,
    createdBy: string,
    set: DestinationChanges & { streamKey: string },
    db: DbOrTx,
  ): Promise<DestinationRow | null> {
    const [row] = await db
      .insert(liveDestinations)
      .values({ id, clubId, createdBy, ...set })
      .onConflictDoUpdate({
        target: liveDestinations.id,
        set,
        setWhere: eq(liveDestinations.clubId, clubId),
      })
      .returning();
    return row ?? null;
  }

  async update(
    id: string,
    clubId: string,
    set: DestinationChanges,
    db: DbOrTx = this.db,
  ): Promise<DestinationRow | null> {
    const [row] = await db
      .update(liveDestinations)
      .set(set)
      .where(
        and(eq(liveDestinations.id, id), eq(liveDestinations.clubId, clubId)),
      )
      .returning();
    return row ?? null;
  }

  async delete(id: string, clubId: string): Promise<DestinationRow | null> {
    const [row] = await this.db
      .delete(liveDestinations)
      .where(
        and(eq(liveDestinations.id, id), eq(liveDestinations.clubId, clubId)),
      )
      .returning();
    return row ?? null;
  }
}
