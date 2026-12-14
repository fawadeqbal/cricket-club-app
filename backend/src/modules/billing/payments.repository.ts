import { Injectable } from '@nestjs/common';
import { and, desc, eq, sql, type SQL } from 'drizzle-orm';
import { alias } from 'drizzle-orm/pg-core';
import type { DbOrTx } from '../../database/database.types.js';
import {
  clubs,
  paymentRequests,
  referralRewards,
} from '../../database/schema/index.js';
import type { TimeCursor } from './billing.util.js';

export type PaymentRow = typeof paymentRequests.$inferSelect;
export type NewPayment = typeof paymentRequests.$inferInsert;

export interface AdminPaymentRow extends PaymentRow {
  clubName: string;
  referrerName: string | null;
  cursorAt: string;
}

export interface ClubInvite {
  name: string;
  at: Date;
  paid: boolean;
  days: number;
}

export interface ReferralRow {
  id: string;
  referrerId: string;
  referrerName: string;
  referredId: string;
  referredName: string;
  status: string;
  discountPkr: number;
  rewardDays: number | null;
  at: Date;
}

const referrer = alias(clubs, 'referrer');

const after = (cursor: TimeCursor | undefined): SQL | undefined =>
  cursor
    ? sql`(${paymentRequests.createdAt}, ${paymentRequests.id}) < (${cursor.at}::timestamptz, ${cursor.id}::uuid)`
    : undefined;

/** Pro payment requests and referral rewards. */
@Injectable()
export class PaymentsRepository {
  async hasStatus(
    db: DbOrTx,
    clubId: string,
    status: 'pending' | 'approved',
  ): Promise<boolean> {
    const [row] = await db
      .select({ id: paymentRequests.id })
      .from(paymentRequests)
      .where(
        and(
          eq(paymentRequests.clubId, clubId),
          eq(paymentRequests.status, status),
        ),
      )
      .limit(1);
    return !!row;
  }

  async insert(db: DbOrTx, values: NewPayment): Promise<PaymentRow> {
    const [row] = await db.insert(paymentRequests).values(values).returning();
    return row!;
  }

  async byId(
    db: DbOrTx,
    id: string,
    lock = false,
  ): Promise<PaymentRow | undefined> {
    const q = db
      .select()
      .from(paymentRequests)
      .where(eq(paymentRequests.id, id))
      .limit(1);
    const [row] = await (lock ? q.for('update') : q);
    return row;
  }

  async approve(
    db: DbOrTx,
    id: string,
    proUntil: Date,
    decidedBy: string,
  ): Promise<void> {
    await db
      .update(paymentRequests)
      .set({
        status: 'approved',
        proUntil,
        decidedBy,
        decidedAt: sql`now()`,
      })
      .where(eq(paymentRequests.id, id));
  }

  async reject(
    db: DbOrTx,
    id: string,
    reason: string,
    decidedBy: string,
  ): Promise<void> {
    await db
      .update(paymentRequests)
      .set({
        status: 'rejected',
        rejectReason: reason,
        decidedBy,
        decidedAt: sql`now()`,
      })
      .where(eq(paymentRequests.id, id));
  }

  /** The club's payments, newest first (legacy: payment_requests read by the club). */
  async listForClub(
    db: DbOrTx,
    clubId: string,
    limit: number,
    cursor?: TimeCursor,
  ) {
    return db
      .select({
        row: paymentRequests,
        cursorAt: sql<string>`${paymentRequests.createdAt}::text`,
      })
      .from(paymentRequests)
      .where(and(eq(paymentRequests.clubId, clubId), after(cursor)))
      .orderBy(desc(paymentRequests.createdAt), desc(paymentRequests.id))
      .limit(limit + 1);
  }

  /** Every club's payments for the admin panel, with the club and inviting club names. */
  async listForAdmin(
    db: DbOrTx,
    filter: { status?: string; clubId?: string; id?: string },
    limit: number,
    cursor?: TimeCursor,
  ): Promise<AdminPaymentRow[]> {
    const rows = await db
      .select({
        row: paymentRequests,
        clubName: clubs.name,
        referrerName: referrer.name,
        cursorAt: sql<string>`${paymentRequests.createdAt}::text`,
      })
      .from(paymentRequests)
      .innerJoin(clubs, eq(clubs.id, paymentRequests.clubId))
      .leftJoin(referrer, eq(referrer.id, paymentRequests.referrerClubId))
      .where(
        and(
          filter.status ? eq(paymentRequests.status, filter.status) : undefined,
          filter.clubId ? eq(paymentRequests.clubId, filter.clubId) : undefined,
          filter.id ? eq(paymentRequests.id, filter.id) : undefined,
          after(cursor),
        ),
      )
      .orderBy(desc(paymentRequests.createdAt), desc(paymentRequests.id))
      .limit(limit + 1);
    return rows.map((r) => ({
      ...r.row,
      clubName: r.clubName,
      referrerName: r.referrerName,
      cursorAt: r.cursorAt,
    }));
  }

  /** Names of other clubs whose payments came from the same number (last 10 digits). */
  async samePayerElsewhere(
    db: DbOrTx,
    clubId: string,
    last10: string,
  ): Promise<string | null> {
    const r = await db.execute<{ names: string | null }>(sql`
      select string_agg(distinct c.name, ', ') as names
        from payment_requests p join clubs c on c.id = p.club_id
       where p.club_id <> ${clubId}
         and right(regexp_replace(p.payer_number, '\\D', '', 'g'), 10) = ${last10}`);
    return r.rows[0]?.names ?? null;
  }

  /** Whether a member of the club has this number (last 10 digits). */
  async memberWithPhone(
    db: DbOrTx,
    clubId: string,
    last10: string,
  ): Promise<boolean> {
    const r = await db.execute<{ found: boolean }>(sql`
      select exists (select 1 from club_members m where m.club_id = ${clubId}
                      and right(regexp_replace(m.phone, '\\D', '', 'g'), 10) = ${last10}) as found`);
    return r.rows[0]?.found === true;
  }

  // ------------------------------------------------------------ referrals

  async rewardExistsFor(db: DbOrTx, referredClubId: string): Promise<boolean> {
    const [row] = await db
      .select({ id: referralRewards.id })
      .from(referralRewards)
      .where(eq(referralRewards.referredClubId, referredClubId))
      .limit(1);
    return !!row;
  }

  /** Rewards the club earned in the last year. */
  async rewardsInYear(db: DbOrTx, referrerClubId: string): Promise<number> {
    const [row] = await db
      .select({ n: sql<number>`count(*)::int` })
      .from(referralRewards)
      .where(
        and(
          eq(referralRewards.referrerClubId, referrerClubId),
          sql`${referralRewards.createdAt} > now() - interval '1 year'`,
        ),
      );
    return row?.n ?? 0;
  }

  async daysEarned(db: DbOrTx, referrerClubId: string): Promise<number> {
    const [row] = await db
      .select({
        n: sql<number>`coalesce(sum(${referralRewards.days}), 0)::int`,
      })
      .from(referralRewards)
      .where(eq(referralRewards.referrerClubId, referrerClubId));
    return row?.n ?? 0;
  }

  async insertReward(
    db: DbOrTx,
    values: typeof referralRewards.$inferInsert,
  ): Promise<{ id: string }> {
    const [row] = await db
      .insert(referralRewards)
      .values(values)
      .returning({ id: referralRewards.id });
    return row!;
  }

  /**
   * Clubs that came with this club's invite code (legacy club_referrals
   * 'invited'): those that paid with it, those rewarded, and those that saved
   * it but haven't paid yet. Newest first.
   */
  async invited(db: DbOrTx, clubId: string): Promise<ClubInvite[]> {
    const r = await db.execute<{
      name: string;
      at: string | Date;
      paid: boolean;
      days: number;
    }>(sql`
      select x.name, x.at, x.paid, x.days from (
        select c.name, coalesce(rr.created_at, p.created_at) as at, rr.days is not null as paid, coalesce(rr.days, 0) as days
          from (select distinct on (club_id) club_id, created_at from payment_requests
                 where referrer_club_id = ${clubId} order by club_id, created_at) p
          join clubs c on c.id = p.club_id
          left join referral_rewards rr on rr.referred_club_id = c.id and rr.referrer_club_id = ${clubId}
        union
        select c.name, rr.created_at, true, rr.days from referral_rewards rr join clubs c on c.id = rr.referred_club_id
         where rr.referrer_club_id = ${clubId}
           and not exists (select 1 from payment_requests p where p.club_id = c.id and p.referrer_club_id = ${clubId})
        union
        select c.name, c.created_at, false, 0 from clubs c
         where c.referred_by = ${clubId}
           and not exists (select 1 from payment_requests p where p.club_id = c.id and p.referrer_club_id = ${clubId})
           and not exists (select 1 from referral_rewards rr where rr.referred_club_id = c.id)
      ) x order by x.at desc`);
    return r.rows.map((x) => ({
      name: x.name,
      at: new Date(x.at),
      paid: x.paid,
      days: Number(x.days),
    }));
  }

  /** Legacy admin_referrals: one row per invited club (its rewarded or latest payment), newest first. */
  async adminReferrals(db: DbOrTx): Promise<ReferralRow[]> {
    const r = await db.execute<{
      id: string;
      referrer_id: string;
      referrer_name: string;
      referred_id: string;
      referred_name: string;
      status: string;
      discount_pkr: number;
      reward_days: number | null;
      at: string | Date;
    }>(sql`
      select * from (
        select distinct on (p.club_id) p.id, p.referrer_club_id as referrer_id, rc.name as referrer_name,
               p.club_id as referred_id, c.name as referred_name,
               case when rr.id is not null then 'rewarded' else p.status end as status,
               p.discount_pkr, rr.days as reward_days, coalesce(rr.created_at, p.created_at) as at
          from payment_requests p
          join clubs c on c.id = p.club_id
          join clubs rc on rc.id = p.referrer_club_id
          left join referral_rewards rr on rr.referred_club_id = p.club_id
         where p.referrer_club_id is not null
         order by p.club_id, (rr.id is not null) desc, p.created_at desc
      ) x order by x.at desc, x.id`);
    return r.rows.map((x) => ({
      id: x.id,
      referrerId: x.referrer_id,
      referrerName: x.referrer_name,
      referredId: x.referred_id,
      referredName: x.referred_name,
      status: x.status,
      discountPkr: Number(x.discount_pkr),
      rewardDays: x.reward_days == null ? null : Number(x.reward_days),
      at: new Date(x.at),
    }));
  }
}
