import { Injectable } from '@nestjs/common';
import { and, desc, eq, inArray, lt, sql } from 'drizzle-orm';
import type { DbOrTx } from '../../database/database.types.js';
import {
  clubs,
  codeAttempts,
  paymentRequests,
  promoCodes,
  promoRedemptions,
} from '../../database/schema/index.js';

export type PromoRow = typeof promoCodes.$inferSelect;
export type NewPromo = typeof promoCodes.$inferInsert;

export interface PromoWithUses extends PromoRow {
  pending: number;
  used: number;
  discountGivenPkr: number;
}

/**
 * The outer promo row's id, table-qualified: in a single-table select Drizzle
 * writes columns unqualified, and a bare "id" inside the subqueries below
 * would mean the payment's id.
 */
const PROMO_ID = sql`${promoCodes}."id"`;
const PENDING = sql<number>`(select count(*) from ${paymentRequests} p where p.promo_id = ${PROMO_ID} and p.status = 'pending')::int`;
const USED = sql<number>`((select count(*) from ${paymentRequests} p where p.promo_id = ${PROMO_ID} and p.status = 'approved')
  + (select count(*) from ${promoRedemptions} r where r.promo_id = ${PROMO_ID}))::int`;
const GIVEN = sql<number>`coalesce((select sum(p.discount_pkr) from ${paymentRequests} p where p.promo_id = ${PROMO_ID} and p.status = 'approved'), 0)::int`;

/** Promo codes, free-days redemptions and wrong-code attempts. */
@Injectable()
export class CodesRepository {
  async promoByCode(
    db: DbOrTx,
    code: string,
    lock = false,
  ): Promise<PromoRow | undefined> {
    const q = db
      .select()
      .from(promoCodes)
      .where(eq(promoCodes.code, code))
      .limit(1);
    const [row] = await (lock ? q.for('update') : q);
    return row;
  }

  async promoById(db: DbOrTx, id: string): Promise<PromoWithUses | undefined> {
    const [row] = await db
      .select({ promo: promoCodes, pending: PENDING, used: USED, given: GIVEN })
      .from(promoCodes)
      .where(eq(promoCodes.id, id))
      .limit(1);
    return row
      ? {
          ...row.promo,
          pending: row.pending,
          used: row.used,
          discountGivenPkr: row.given,
        }
      : undefined;
  }

  /** Legacy promo_codes list + admin_promo_uses, newest first. */
  async listPromos(db: DbOrTx): Promise<PromoWithUses[]> {
    const rows = await db
      .select({ promo: promoCodes, pending: PENDING, used: USED, given: GIVEN })
      .from(promoCodes)
      .orderBy(desc(promoCodes.createdAt), desc(promoCodes.id));
    return rows.map((r) => ({
      ...r.promo,
      pending: r.pending,
      used: r.used,
      discountGivenPkr: r.given,
    }));
  }

  /** The club sent a payment with it (pending or approved), or used it for free days. */
  async promoUsedByClub(
    db: DbOrTx,
    promoId: string,
    clubId: string,
  ): Promise<boolean> {
    const [p] = await db
      .select({ id: paymentRequests.id })
      .from(paymentRequests)
      .where(
        and(
          eq(paymentRequests.clubId, clubId),
          eq(paymentRequests.promoId, promoId),
          inArray(paymentRequests.status, ['pending', 'approved']),
        ),
      )
      .limit(1);
    if (p) return true;
    const [r] = await db
      .select({ id: promoRedemptions.id })
      .from(promoRedemptions)
      .where(
        and(
          eq(promoRedemptions.clubId, clubId),
          eq(promoRedemptions.promoId, promoId),
        ),
      )
      .limit(1);
    return !!r;
  }

  /** Uses so far: payments sent with it (pending or approved) and free-days redemptions. */
  async promoUses(db: DbOrTx, promoId: string): Promise<number> {
    const r = await db.execute<{ n: number }>(sql`
      select ((select count(*) from payment_requests where promo_id = ${promoId} and status in ('pending', 'approved'))
            + (select count(*) from promo_redemptions where promo_id = ${promoId}))::int as n`);
    return Number(r.rows[0]?.n ?? 0);
  }

  async insertPromo(db: DbOrTx, values: NewPromo): Promise<{ id: string }> {
    const [row] = await db
      .insert(promoCodes)
      .values(values)
      .returning({ id: promoCodes.id });
    return row!;
  }

  async updatePromo(
    db: DbOrTx,
    id: string,
    set: Partial<NewPromo>,
  ): Promise<boolean> {
    const rows = await db
      .update(promoCodes)
      .set(set)
      .where(eq(promoCodes.id, id))
      .returning({ id: promoCodes.id });
    return rows.length > 0;
  }

  async deletePromo(db: DbOrTx, id: string): Promise<boolean> {
    const rows = await db
      .delete(promoCodes)
      .where(eq(promoCodes.id, id))
      .returning({ id: promoCodes.id });
    return rows.length > 0;
  }

  async insertRedemption(
    db: DbOrTx,
    values: typeof promoRedemptions.$inferInsert,
  ): Promise<void> {
    await db.insert(promoRedemptions).values(values);
  }

  // -------------------------------------------------------- wrong codes

  /** Wrong codes this person typed in the last hour (legacy code_guard). */
  async attemptsInLastHour(db: DbOrTx, userId: string): Promise<number> {
    const [row] = await db
      .select({ n: sql<number>`count(*)::int` })
      .from(codeAttempts)
      .where(
        and(
          eq(codeAttempts.userId, userId),
          sql`${codeAttempts.at} > now() - interval '1 hour'`,
        ),
      );
    return row?.n ?? 0;
  }

  async recordAttempt(
    db: DbOrTx,
    userId: string,
    clubId: string | null,
    code: string,
  ): Promise<void> {
    await db.insert(codeAttempts).values({ userId, clubId, code });
  }

  /** Wrong codes for the admin panel (legacy RLS "admins read code attempts"), newest first. */
  async listAttempts(db: DbOrTx, limit: number, beforeId?: bigint) {
    return db
      .select({
        id: codeAttempts.id,
        userId: codeAttempts.userId,
        clubId: codeAttempts.clubId,
        clubName: clubs.name,
        code: codeAttempts.code,
        at: codeAttempts.at,
      })
      .from(codeAttempts)
      .leftJoin(clubs, eq(clubs.id, codeAttempts.clubId))
      .where(beforeId !== undefined ? lt(codeAttempts.id, beforeId) : undefined)
      .orderBy(desc(codeAttempts.id))
      .limit(limit + 1);
  }
}
