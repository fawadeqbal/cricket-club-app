import { Injectable } from '@nestjs/common';
import { and, count, desc, eq, ne, sql } from 'drizzle-orm';
import { InjectDb } from '../../database/database.module.js';
import type { Db, DbOrTx } from '../../database/database.types.js';
import { cameraDevices } from '../../database/schema/index.js';
import { keyHash, keyOk } from './live.rules.js';

export type DeviceRow = typeof cameraDevices.$inferSelect;
export type NewDevice = typeof cameraDevices.$inferInsert;

/** Queries for camera_devices (the known cameras of a secure link). */
@Injectable()
export class DevicesRepository {
  constructor(@InjectDb() private readonly db: Db) {}

  /** The device row for a page's key, if it has one (legacy relay_private.camera_device). */
  async findByKey(
    linkId: string,
    key: string | null | undefined,
    db: DbOrTx = this.db,
  ): Promise<DeviceRow | null> {
    if (!keyOk(key)) return null;
    const [row] = await db
      .select()
      .from(cameraDevices)
      .where(
        and(
          eq(cameraDevices.linkId, linkId),
          eq(cameraDevices.keyHash, keyHash(key)),
        ),
      )
      .limit(1);
    return row ?? null;
  }

  async findInClub(
    id: string,
    clubId: string,
    db: DbOrTx,
  ): Promise<DeviceRow | null> {
    const [row] = await db
      .select()
      .from(cameraDevices)
      .where(and(eq(cameraDevices.id, id), eq(cameraDevices.clubId, clubId)))
      .limit(1)
      .for('update');
    return row ?? null;
  }

  async countWaiting(linkId: string, db: DbOrTx): Promise<number> {
    const [row] = await db
      .select({ n: count() })
      .from(cameraDevices)
      .where(
        and(
          eq(cameraDevices.linkId, linkId),
          eq(cameraDevices.status, 'waiting'),
        ),
      );
    return row?.n ?? 0;
  }

  /** Whether another device may already film this link. */
  async hasAllowed(
    linkId: string,
    db: DbOrTx,
    exceptId?: string,
  ): Promise<boolean> {
    const [row] = await db
      .select({ id: cameraDevices.id })
      .from(cameraDevices)
      .where(
        and(
          eq(cameraDevices.linkId, linkId),
          eq(cameraDevices.status, 'allowed'),
          exceptId ? ne(cameraDevices.id, exceptId) : undefined,
        ),
      )
      .limit(1);
    return !!row;
  }

  async insert(values: NewDevice, db: DbOrTx): Promise<DeviceRow> {
    const [row] = await db.insert(cameraDevices).values(values).returning();
    return row!;
  }

  async update(
    id: string,
    set: Partial<NewDevice>,
    db: DbOrTx,
  ): Promise<DeviceRow> {
    const [row] = await db
      .update(cameraDevices)
      .set(set)
      .where(eq(cameraDevices.id, id))
      .returning();
    return row!;
  }

  /** One allowed device per link: the others allowed before it are removed. */
  async removeOtherAllowed(
    linkId: string,
    keepHash: string,
    decidedName: string,
    db: DbOrTx,
  ): Promise<void> {
    await db
      .update(cameraDevices)
      .set({ status: 'removed', decidedAt: sql`now()`, decidedName })
      .where(
        and(
          eq(cameraDevices.linkId, linkId),
          eq(cameraDevices.status, 'allowed'),
          ne(cameraDevices.keyHash, keepHash),
        ),
      );
  }

  /**
   * This device is the link's camera now (pairing QR or This phone): added,
   * or allowed again if it was known.
   */
  async upsertAllowed(
    values: NewDevice,
    onConflict: Partial<NewDevice>,
    db: DbOrTx,
  ): Promise<DeviceRow> {
    const [row] = await db
      .insert(cameraDevices)
      .values(values)
      .onConflictDoUpdate({
        target: [cameraDevices.linkId, cameraDevices.keyHash],
        set: { ...onConflict, lastSeenAt: sql`now()` },
      })
      .returning();
    return row!;
  }

  /** A link's devices, newest first (the app shows 20). */
  listForLink(linkId: string, clubId: string): Promise<DeviceRow[]> {
    return this.db
      .select()
      .from(cameraDevices)
      .where(
        and(eq(cameraDevices.linkId, linkId), eq(cameraDevices.clubId, clubId)),
      )
      .orderBy(desc(cameraDevices.createdAt))
      .limit(20);
  }
}
