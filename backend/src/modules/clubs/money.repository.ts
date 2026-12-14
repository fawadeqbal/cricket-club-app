import { Injectable } from '@nestjs/common';
import { and, asc, desc, eq, isNull, or, sql } from 'drizzle-orm';
import type { DbOrTx } from '../../database/database.types.js';
import {
  categories,
  dues,
  feePlans,
  supporters,
} from '../../database/schema/index.js';
import type {
  CategoryRow,
  DueRow,
  FeePlanRow,
  SupporterRow,
} from './clubs.views.js';

export type NewSupporter = typeof supporters.$inferInsert;
export type SupporterChanges = Partial<
  Pick<NewSupporter, 'name' | 'phone' | 'type'>
>;
export type NewFeePlan = typeof feePlans.$inferInsert;
export type FeePlanChanges = Partial<Pick<NewFeePlan, 'type' | 'amountPkr'>>;
export type NewDue = typeof dues.$inferInsert;
export type DueChanges = Partial<
  Pick<NewDue, 'memberId' | 'period' | 'amountPkr' | 'status'>
>;

/** Supporters, ledger categories, fee plans and dues of a club. */
@Injectable()
export class MoneyRepository {
  // ------------------------------------------------------------ supporters

  listSupporters(db: DbOrTx, clubId: string): Promise<SupporterRow[]> {
    return db
      .select()
      .from(supporters)
      .where(eq(supporters.clubId, clubId))
      .orderBy(asc(supporters.name), asc(supporters.id));
  }

  async findSupporter(
    db: DbOrTx,
    id: string,
  ): Promise<SupporterRow | undefined> {
    const [row] = await db
      .select()
      .from(supporters)
      .where(eq(supporters.id, id))
      .limit(1);
    return row;
  }

  async supporterInClub(
    db: DbOrTx,
    clubId: string,
    id: string,
  ): Promise<boolean> {
    const [row] = await db
      .select({ id: supporters.id })
      .from(supporters)
      .where(and(eq(supporters.id, id), eq(supporters.clubId, clubId)))
      .limit(1);
    return !!row;
  }

  async insertSupporter(
    db: DbOrTx,
    values: NewSupporter,
  ): Promise<SupporterRow | undefined> {
    const [row] = await db
      .insert(supporters)
      .values(values)
      .onConflictDoNothing({ target: supporters.id })
      .returning();
    return row;
  }

  async updateSupporter(
    db: DbOrTx,
    id: string,
    set: SupporterChanges,
  ): Promise<SupporterRow | undefined> {
    if (!Object.keys(set).length) return this.findSupporter(db, id);
    const [row] = await db
      .update(supporters)
      .set(set)
      .where(eq(supporters.id, id))
      .returning();
    return row;
  }

  async deleteSupporter(db: DbOrTx, id: string): Promise<void> {
    await db.delete(supporters).where(eq(supporters.id, id));
  }

  // ------------------------------------------------------------ categories

  /** The default categories (no club) and the club's own. */
  listCategories(
    db: DbOrTx,
    clubId: string,
    direction?: 'in' | 'out',
  ): Promise<CategoryRow[]> {
    return db
      .select()
      .from(categories)
      .where(
        and(
          or(isNull(categories.clubId), eq(categories.clubId, clubId)),
          direction ? eq(categories.direction, direction) : undefined,
        ),
      )
      .orderBy(
        asc(categories.direction),
        sql`${categories.clubId} is not null`,
        asc(categories.name),
        asc(categories.id),
      );
  }

  async insertCategory(
    db: DbOrTx,
    values: typeof categories.$inferInsert,
  ): Promise<CategoryRow> {
    const [row] = await db.insert(categories).values(values).returning();
    return row!;
  }

  // ------------------------------------------------------------- fee plans

  listFeePlans(db: DbOrTx, clubId: string): Promise<FeePlanRow[]> {
    return db
      .select()
      .from(feePlans)
      .where(eq(feePlans.clubId, clubId))
      .orderBy(asc(feePlans.type), asc(feePlans.id));
  }

  async findFeePlan(db: DbOrTx, id: string): Promise<FeePlanRow | undefined> {
    const [row] = await db
      .select()
      .from(feePlans)
      .where(eq(feePlans.id, id))
      .limit(1);
    return row;
  }

  async insertFeePlan(db: DbOrTx, values: NewFeePlan): Promise<FeePlanRow> {
    const [row] = await db.insert(feePlans).values(values).returning();
    return row!;
  }

  async updateFeePlan(
    db: DbOrTx,
    id: string,
    set: FeePlanChanges,
  ): Promise<FeePlanRow | undefined> {
    if (!Object.keys(set).length) return this.findFeePlan(db, id);
    const [row] = await db
      .update(feePlans)
      .set(set)
      .where(eq(feePlans.id, id))
      .returning();
    return row;
  }

  async deleteFeePlan(db: DbOrTx, id: string): Promise<void> {
    await db.delete(feePlans).where(eq(feePlans.id, id));
  }

  // ------------------------------------------------------------------ dues

  /** The club's dues, newest period first, optionally for one member or status. */
  listDues(
    db: DbOrTx,
    clubId: string,
    opts: {
      limit: number;
      after?: { date: string; id: string };
      memberId?: string;
      status?: string;
    },
  ): Promise<DueRow[]> {
    return db
      .select()
      .from(dues)
      .where(
        and(
          eq(dues.clubId, clubId),
          opts.memberId ? eq(dues.memberId, opts.memberId) : undefined,
          opts.status ? eq(dues.status, opts.status) : undefined,
          opts.after
            ? sql`(${dues.period}, ${dues.id}) < (${opts.after.date}::date, ${opts.after.id}::uuid)`
            : undefined,
        ),
      )
      .orderBy(desc(dues.period), desc(dues.id))
      .limit(opts.limit + 1);
  }

  async findDue(db: DbOrTx, id: string): Promise<DueRow | undefined> {
    const [row] = await db.select().from(dues).where(eq(dues.id, id)).limit(1);
    return row;
  }

  async insertDue(db: DbOrTx, values: NewDue): Promise<DueRow> {
    const [row] = await db.insert(dues).values(values).returning();
    return row!;
  }

  async updateDue(
    db: DbOrTx,
    id: string,
    set: DueChanges,
  ): Promise<DueRow | undefined> {
    if (!Object.keys(set).length) return this.findDue(db, id);
    const [row] = await db
      .update(dues)
      .set(set)
      .where(eq(dues.id, id))
      .returning();
    return row;
  }

  async deleteDue(db: DbOrTx, id: string): Promise<void> {
    await db.delete(dues).where(eq(dues.id, id));
  }
}
