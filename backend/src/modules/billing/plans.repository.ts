import { Injectable } from '@nestjs/common';
import { asc, eq, sql } from 'drizzle-orm';
import type { DbOrTx } from '../../database/database.types.js';
import { clubs, plans } from '../../database/schema/index.js';

export type PlanRow = typeof plans.$inferSelect;
export type PlanChanges = Partial<
  Omit<typeof plans.$inferInsert, 'id' | 'updatedAt'>
>;

/** The plan catalogue (Free, Pro). */
@Injectable()
export class PlansRepository {
  async list(db: DbOrTx): Promise<PlanRow[]> {
    return db
      .select()
      .from(plans)
      .orderBy(asc(plans.priceMonthPkr), asc(plans.id));
  }

  async byId(db: DbOrTx, id: string): Promise<PlanRow | undefined> {
    const [row] = await db
      .select()
      .from(plans)
      .where(eq(plans.id, id))
      .limit(1);
    return row;
  }

  /** Clubs per plan column (as the admin panel counted them). */
  async clubCounts(db: DbOrTx): Promise<Map<string, number>> {
    const rows = await db
      .select({ plan: clubs.plan, n: sql<number>`count(*)::int` })
      .from(clubs)
      .groupBy(clubs.plan);
    return new Map(rows.map((r) => [r.plan, r.n]));
  }

  async update(
    db: DbOrTx,
    id: string,
    set: PlanChanges,
  ): Promise<PlanRow | undefined> {
    const [row] = await db
      .update(plans)
      .set(set)
      .where(eq(plans.id, id))
      .returning();
    return row;
  }
}
