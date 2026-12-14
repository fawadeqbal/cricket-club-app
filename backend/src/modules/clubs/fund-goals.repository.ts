import { Injectable } from '@nestjs/common';
import { and, asc, desc, eq, getTableColumns, sql } from 'drizzle-orm';
import type { DbOrTx } from '../../database/database.types.js';
import { clubs, fundGoals, transactions } from '../../database/schema/index.js';
import type {
  AdminFundGoalView,
  FundGoalRow,
  FundGoalView,
} from './clubs.views.js';
import { cursorAt, olderThan } from './paging.js';

export type NewFundGoal = typeof fundGoals.$inferInsert;
export type FundGoalChanges = Partial<
  Pick<NewFundGoal, 'title' | 'targetPkr' | 'deadline'>
>;

/** Money in towards the goal: active entries only (as the admin panel summed it). */
const raised = sql<number>`coalesce(sum(${transactions.amountPkr}) filter (
  where ${transactions.status} = 'active' and ${transactions.direction} = 'in'), 0)::int`;

@Injectable()
export class FundGoalsRepository {
  listByClub(db: DbOrTx, clubId: string): Promise<FundGoalView[]> {
    return db
      .select({ ...getTableColumns(fundGoals), raisedPkr: raised })
      .from(fundGoals)
      .leftJoin(transactions, eq(transactions.fundGoalId, fundGoals.id))
      .where(eq(fundGoals.clubId, clubId))
      .groupBy(fundGoals.id)
      .orderBy(asc(fundGoals.createdAt), asc(fundGoals.id));
  }

  async findById(db: DbOrTx, id: string): Promise<FundGoalRow | undefined> {
    const [row] = await db
      .select()
      .from(fundGoals)
      .where(eq(fundGoals.id, id))
      .limit(1);
    return row;
  }

  async findInClub(
    db: DbOrTx,
    clubId: string,
    id: string,
  ): Promise<FundGoalRow | undefined> {
    const [row] = await db
      .select()
      .from(fundGoals)
      .where(and(eq(fundGoals.id, id), eq(fundGoals.clubId, clubId)))
      .limit(1);
    return row;
  }

  async withRaised(db: DbOrTx, id: string): Promise<FundGoalView | undefined> {
    const [row] = await db
      .select({ ...getTableColumns(fundGoals), raisedPkr: raised })
      .from(fundGoals)
      .leftJoin(transactions, eq(transactions.fundGoalId, fundGoals.id))
      .where(eq(fundGoals.id, id))
      .groupBy(fundGoals.id)
      .limit(1);
    return row;
  }

  /** Inserts the goal; undefined when a goal with its id already exists. */
  async insert(
    db: DbOrTx,
    values: NewFundGoal,
  ): Promise<FundGoalRow | undefined> {
    const [row] = await db
      .insert(fundGoals)
      .values(values)
      .onConflictDoNothing({ target: fundGoals.id })
      .returning();
    return row;
  }

  async update(db: DbOrTx, id: string, set: FundGoalChanges): Promise<void> {
    if (!Object.keys(set).length) return;
    await db.update(fundGoals).set(set).where(eq(fundGoals.id, id));
  }

  async delete(db: DbOrTx, id: string): Promise<void> {
    await db.delete(fundGoals).where(eq(fundGoals.id, id));
  }

  /** Every club's goals, newest first (the admin panel's Fund goals page). */
  adminList(
    db: DbOrTx,
    limit: number,
    cursor: string | undefined,
  ): Promise<(AdminFundGoalView & { cursorAt: string })[]> {
    return db
      .select({
        ...getTableColumns(fundGoals),
        raisedPkr: raised,
        clubName: clubs.name,
        cursorAt: cursorAt(fundGoals.createdAt),
      })
      .from(fundGoals)
      .innerJoin(clubs, eq(clubs.id, fundGoals.clubId))
      .leftJoin(transactions, eq(transactions.fundGoalId, fundGoals.id))
      .where(olderThan(fundGoals.createdAt, fundGoals.id, cursor))
      .groupBy(fundGoals.id, clubs.name)
      .orderBy(desc(fundGoals.createdAt), desc(fundGoals.id))
      .limit(limit + 1);
  }
}
