import { Injectable } from '@nestjs/common';
import { and, eq, inArray, isNull, sql } from 'drizzle-orm';
import type { DbOrTx } from '../../database/database.types.js';
import {
  appSettings,
  clubMembers,
  clubs,
  subscriptions,
} from '../../database/schema/index.js';
import { daysInterval, periodInterval, plusUtc } from './billing.util.js';

/** The billing fields of a club. */
export interface ClubBillingRow {
  id: string;
  name: string;
  city: string;
  status: string;
  plan: string;
  planExpiresAt: Date | null;
  trialEndsAt: Date | null;
  trialStartedAt: Date | null;
  referralCode: string | null;
  referredBy: string | null;
  createdAt: Date;
}

/** The invite settings of app_settings (row 1), as the legacy functions read them. */
export interface ReferralSettings {
  referralsOn: boolean;
  rewardDays: number;
  discountPct: number;
  maxPerYear: number;
}

const BILLING_COLUMNS = {
  id: clubs.id,
  name: clubs.name,
  city: clubs.city,
  status: clubs.status,
  plan: clubs.plan,
  planExpiresAt: clubs.planExpiresAt,
  trialEndsAt: clubs.trialEndsAt,
  trialStartedAt: clubs.trialStartedAt,
  referralCode: clubs.referralCode,
  referredBy: clubs.referredBy,
  createdAt: clubs.createdAt,
};

/** Where paid Pro adds on: the end of a running paid period, else now. */
const PAID_BASE = sql`case when ${clubs.plan} = 'pro' and ${clubs.planExpiresAt} > now() then ${clubs.planExpiresAt} else now() end`;
/** Where free Pro days add on: a running paid period, else after a running trial, else now. */
const FREE_DAYS_BASE = sql`case when ${clubs.plan} = 'pro' and ${clubs.planExpiresAt} > now() then ${clubs.planExpiresAt} else greatest(now(), coalesce(${clubs.trialEndsAt}, now())) end`;

/**
 * Reads and writes of the clubs' billing columns (plan, plan_expires_at,
 * trial_*, referred_by): the legacy billing functions wrote them the same way.
 */
@Injectable()
export class ClubBillingRepository {
  async club(
    db: DbOrTx,
    clubId: string,
    lock = false,
  ): Promise<ClubBillingRow | undefined> {
    const q = db
      .select(BILLING_COLUMNS)
      .from(clubs)
      .where(eq(clubs.id, clubId))
      .limit(1);
    const [row] = await (lock ? q.for('update') : q);
    return row;
  }

  async byReferralCode(
    db: DbOrTx,
    code: string,
  ): Promise<ClubBillingRow | undefined> {
    const [row] = await db
      .select(BILLING_COLUMNS)
      .from(clubs)
      .where(eq(clubs.referralCode, code))
      .limit(1);
    return row;
  }

  async byInviteCode(
    db: DbOrTx,
    code: string,
  ): Promise<{ id: string; name: string; inviteCode: string } | undefined> {
    const [row] = await db
      .select({ id: clubs.id, name: clubs.name, inviteCode: clubs.inviteCode })
      .from(clubs)
      .where(eq(clubs.inviteCode, code))
      .limit(1);
    return row;
  }

  async settings(db: DbOrTx): Promise<ReferralSettings | null> {
    const [row] = await db
      .select({
        referralsOn: appSettings.referralsOn,
        rewardDays: appSettings.referralRewardDays,
        discountPct: appSettings.referralDiscountPct,
        maxPerYear: appSettings.referralMaxPerYear,
      })
      .from(appSettings)
      .where(eq(appSettings.id, 1))
      .limit(1);
    return row ?? null;
  }

  /**
   * Legacy has_club_role(club, ['owner', 'admin', 'treasurer']) for this
   * person: an active member with one of those roles, in an active club.
   */
  async isManager(
    db: DbOrTx,
    userId: string,
    clubId: string,
  ): Promise<boolean> {
    const [row] = await db
      .select({ id: clubMembers.id })
      .from(clubMembers)
      .innerJoin(clubs, eq(clubs.id, clubMembers.clubId))
      .where(
        and(
          eq(clubMembers.clubId, clubId),
          eq(clubMembers.profileId, userId),
          eq(clubMembers.status, 'active'),
          inArray(clubMembers.role, ['owner', 'admin', 'treasurer']),
          eq(clubs.status, 'active'),
        ),
      )
      .limit(1);
    return !!row;
  }

  /**
   * Legacy clubs_share_people(a, b): the two clubs share an owner, admin or
   * treasurer (the same sign-in, or the same last 10 phone digits).
   */
  async sharePeople(db: DbOrTx, a: string, b: string): Promise<boolean> {
    const r = await db.execute<{ shared: boolean }>(sql`
      select exists (
        select 1 from club_members x join club_members y
          on (x.profile_id is not null and x.profile_id = y.profile_id)
          or (length(regexp_replace(x.phone, '\\D', '', 'g')) >= 10
              and right(regexp_replace(x.phone, '\\D', '', 'g'), 10) = right(regexp_replace(y.phone, '\\D', '', 'g'), 10))
         where x.club_id = ${a} and y.club_id = ${b}
           and x.role in ('owner', 'admin', 'treasurer') and y.role in ('owner', 'admin', 'treasurer')
      ) as shared`);
    return r.rows[0]?.shared === true;
  }

  /** Marks who invited the club, unless one is already set. True when it changed. */
  async setReferredByIfNull(
    db: DbOrTx,
    clubId: string,
    referrerId: string,
  ): Promise<boolean> {
    const rows = await db
      .update(clubs)
      .set({ referredBy: referrerId })
      .where(and(eq(clubs.id, clubId), isNull(clubs.referredBy)))
      .returning({ id: clubs.id });
    return rows.length > 0;
  }

  /** An approved payment: Pro for the period, added after a running paid period. Returns the new end. */
  async addPaidPeriod(
    db: DbOrTx,
    clubId: string,
    period: string,
  ): Promise<Date> {
    const [row] = await db
      .update(clubs)
      .set({
        plan: 'pro',
        planExpiresAt: plusUtc(PAID_BASE, periodInterval(period)),
      })
      .where(eq(clubs.id, clubId))
      .returning({ until: clubs.planExpiresAt });
    return row!.until!;
  }

  /** Free Pro days (a free-days code, a referral reward). Returns the new end. */
  async addFreeDays(db: DbOrTx, clubId: string, days: number): Promise<Date> {
    const [row] = await db
      .update(clubs)
      .set({
        plan: 'pro',
        planExpiresAt: plusUtc(FREE_DAYS_BASE, daysInterval(days)),
      })
      .where(eq(clubs.id, clubId))
      .returning({ until: clubs.planExpiresAt });
    return row!.until!;
  }

  async startTrial(db: DbOrTx, clubId: string, days: number): Promise<Date> {
    const [row] = await db
      .update(clubs)
      .set({
        trialStartedAt: sql`now()`,
        trialEndsAt: plusUtc(sql`now()`, daysInterval(days)),
      })
      .where(eq(clubs.id, clubId))
      .returning({ until: clubs.trialEndsAt });
    return row!.until!;
  }

  /** Legacy admin_extend_trial: days added after a running trial; counts as the club's trial. */
  async extendTrial(
    db: DbOrTx,
    clubId: string,
    days: number,
  ): Promise<boolean> {
    const rows = await db
      .update(clubs)
      .set({
        trialEndsAt: plusUtc(
          sql`greatest(coalesce(${clubs.trialEndsAt}, now()), now())`,
          daysInterval(days),
        ),
        trialStartedAt: sql`coalesce(${clubs.trialStartedAt}, now())`,
      })
      .where(eq(clubs.id, clubId))
      .returning({ id: clubs.id });
    return rows.length > 0;
  }

  /** Legacy admin_set_plan: moving to Free also ends a running trial. */
  async setPlan(
    db: DbOrTx,
    clubId: string,
    plan: 'free' | 'pro',
    expiresAt: Date | null,
  ): Promise<boolean> {
    const rows = await db
      .update(clubs)
      .set({
        plan,
        planExpiresAt: plan === 'pro' ? expiresAt : null,
        ...(plan === 'free'
          ? {
              trialEndsAt: sql`case when ${clubs.trialEndsAt} > now() then now() else ${clubs.trialEndsAt} end`,
            }
          : {}),
      })
      .where(eq(clubs.id, clubId))
      .returning({ id: clubs.id });
    return rows.length > 0;
  }

  async subscriptions(db: DbOrTx, clubId: string) {
    return db
      .select({
        id: subscriptions.id,
        clubId: subscriptions.clubId,
        store: subscriptions.store,
        productId: subscriptions.productId,
        status: subscriptions.status,
        expiresAt: subscriptions.expiresAt,
      })
      .from(subscriptions)
      .where(eq(subscriptions.clubId, clubId))
      .orderBy(sql`${subscriptions.expiresAt} desc nulls first`);
  }
}
