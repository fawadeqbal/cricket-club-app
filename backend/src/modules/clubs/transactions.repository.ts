import { Injectable } from '@nestjs/common';
import { and, desc, eq, getTableColumns, sql } from 'drizzle-orm';
import type { DbOrTx } from '../../database/database.types.js';
import { clubs, transactions } from '../../database/schema/index.js';
import type { AdminTransactionView, TransactionRow } from './clubs.views.js';
import { cursorAt, olderThan } from './paging.js';

export type NewTransaction = typeof transactions.$inferInsert;
export type TransactionChanges = Partial<
  Pick<
    NewTransaction,
    | 'direction'
    | 'amountPkr'
    | 'date'
    | 'category'
    | 'memberId'
    | 'supporterId'
    | 'partyType'
    | 'partyName'
    | 'fundGoalId'
    | 'method'
    | 'note'
    | 'receiptPath'
    | 'status'
    | 'voidReason'
  >
>;

/** The ledger columns that point at other rows of the club. */
export type LedgerLink = 'memberId' | 'supporterId' | 'fundGoalId';

const LINK_COLUMNS = {
  memberId: transactions.memberId,
  supporterId: transactions.supporterId,
  fundGoalId: transactions.fundGoalId,
} as const;

@Injectable()
export class TransactionsRepository {
  /** The club's ledger, newest date first (legacy order('date', desc)). */
  listByClub(
    db: DbOrTx,
    clubId: string,
    limit: number,
    after: { date: string; id: string } | undefined,
  ): Promise<TransactionRow[]> {
    return db
      .select()
      .from(transactions)
      .where(
        and(
          eq(transactions.clubId, clubId),
          after
            ? sql`(${transactions.date}, ${transactions.id}) < (${after.date}::date, ${after.id}::uuid)`
            : undefined,
        ),
      )
      .orderBy(desc(transactions.date), desc(transactions.id))
      .limit(limit + 1);
  }

  async findById(db: DbOrTx, id: string): Promise<TransactionRow | undefined> {
    const [row] = await db
      .select()
      .from(transactions)
      .where(eq(transactions.id, id))
      .limit(1);
    return row;
  }

  /** Inserts the entry; undefined when an entry with its id already exists. */
  async insert(
    db: DbOrTx,
    values: NewTransaction,
  ): Promise<TransactionRow | undefined> {
    const [row] = await db
      .insert(transactions)
      .values(values)
      .onConflictDoNothing({ target: transactions.id })
      .returning();
    return row;
  }

  async update(
    db: DbOrTx,
    id: string,
    set: TransactionChanges,
  ): Promise<TransactionRow | undefined> {
    const [row] = await db
      .update(transactions)
      .set({ ...set, updatedAt: new Date() })
      .where(eq(transactions.id, id))
      .returning();
    return row;
  }

  /**
   * Clears a link to a row that is being deleted (the foreign key's ON
   * DELETE SET NULL, which in Supabase also touched updated_at and wrote
   * an audit entry for each entry).
   */
  async clearLink(db: DbOrTx, link: LedgerLink, value: string): Promise<void> {
    await db
      .update(transactions)
      .set({ [link]: null, updatedAt: new Date() })
      .where(eq(LINK_COLUMNS[link], value));
  }

  /** Every club's ledger, newest first (the admin panel's Money page). */
  adminList(
    db: DbOrTx,
    limit: number,
    cursor: string | undefined,
  ): Promise<(AdminTransactionView & { cursorAt: string })[]> {
    return db
      .select({
        ...getTableColumns(transactions),
        clubName: clubs.name,
        cursorAt: cursorAt(transactions.createdAt),
      })
      .from(transactions)
      .innerJoin(clubs, eq(clubs.id, transactions.clubId))
      .where(olderThan(transactions.createdAt, transactions.id, cursor))
      .orderBy(desc(transactions.createdAt), desc(transactions.id))
      .limit(limit + 1);
  }
}
