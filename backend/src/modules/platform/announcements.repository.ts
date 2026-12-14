import { Injectable } from '@nestjs/common';
import { desc, eq } from 'drizzle-orm';
import type { DbOrTx } from '../../database/database.types.js';
import { announcements } from '../../database/schema/index.js';

export type AnnouncementRow = typeof announcements.$inferSelect;
export type NewAnnouncement = typeof announcements.$inferInsert;
export type AnnouncementChange = Partial<
  Omit<NewAnnouncement, 'id' | 'createdAt'>
>;

/** News and offers the panel sends to clubs (public.announcements). */
@Injectable()
export class AnnouncementsRepository {
  /** Newest first. */
  list(db: DbOrTx): Promise<AnnouncementRow[]> {
    return db
      .select()
      .from(announcements)
      .orderBy(desc(announcements.createdAt), desc(announcements.id));
  }

  /** One announcement, locked until the transaction ends. */
  async lock(db: DbOrTx, id: string): Promise<AnnouncementRow | undefined> {
    const [row] = await db
      .select()
      .from(announcements)
      .where(eq(announcements.id, id))
      .for('update');
    return row;
  }

  async insert(db: DbOrTx, values: NewAnnouncement): Promise<AnnouncementRow> {
    const [row] = await db.insert(announcements).values(values).returning();
    return row!;
  }

  async update(
    db: DbOrTx,
    id: string,
    set: AnnouncementChange,
  ): Promise<AnnouncementRow> {
    const [row] = await db
      .update(announcements)
      .set(set)
      .where(eq(announcements.id, id))
      .returning();
    return row!;
  }

  async delete(db: DbOrTx, id: string): Promise<boolean> {
    const rows = await db
      .delete(announcements)
      .where(eq(announcements.id, id))
      .returning({ id: announcements.id });
    return rows.length > 0;
  }
}
