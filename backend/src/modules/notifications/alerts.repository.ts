import { Injectable } from '@nestjs/common';
import { and, eq, isNotNull, or, sql } from 'drizzle-orm';
import { InjectDb } from '../../database/database.module.js';
import type { Db } from '../../database/database.types.js';
import {
  announcements,
  clubMembers,
  clubs,
  matches,
  notifySent,
  paymentRequests,
  plans,
  referralRewards,
  transactions,
} from '../../database/schema/index.js';

export type AnnouncementRow = typeof announcements.$inferSelect;
export type Audience = 'all' | 'free' | 'trial' | 'pro';

/**
 * The club is on Pro right now (legacy club_plan(c.id) = 'pro'): paid, in the
 * Pro plan's grace days, within 14 days with a payment waiting, or on a trial.
 * Inline SQL so an announcement's audience is one query over every club.
 */
const clubIsPro = sql`(
  (${clubs.plan} = 'pro' and (
     ${clubs.planExpiresAt} is null
     or ${clubs.planExpiresAt} + make_interval(days => coalesce(
          (select ${plans.graceDays} from ${plans} where ${plans.id} = 'pro'), 0)) > now()
     or (${clubs.planExpiresAt} > now() - interval '14 days'
         and exists (select 1 from ${paymentRequests}
                      where ${paymentRequests.clubId} = ${clubs.id}
                        and ${paymentRequests.status} = 'pending'))))
  or ${clubs.trialEndsAt} > now())`;

/**
 * Reads of other areas' rows that alerts are made from (members, clubs,
 * ledger, matches, payments, rewards, announcements), and the one write the
 * legacy trigger did there: announcements.sent_count / sent_at.
 */
@Injectable()
export class AlertsRepository {
  constructor(@InjectDb() private readonly db: Db) {}

  async member(memberId: string) {
    const [r] = await this.db
      .select({
        id: clubMembers.id,
        clubId: clubMembers.clubId,
        name: clubMembers.name,
        status: clubMembers.status,
        profileId: clubMembers.profileId,
        clubName: clubs.name,
      })
      .from(clubMembers)
      .innerJoin(clubs, eq(clubs.id, clubMembers.clubId))
      .where(eq(clubMembers.id, memberId))
      .limit(1);
    return r;
  }

  async club(clubId: string) {
    const [r] = await this.db
      .select({
        id: clubs.id,
        name: clubs.name,
        plan: clubs.plan,
        planExpiresAt: clubs.planExpiresAt,
        trialEndsAt: clubs.trialEndsAt,
        trialActive: sql<boolean>`coalesce(${clubs.trialEndsAt} > now(), false)`,
        suspendedReason: clubs.suspendedReason,
      })
      .from(clubs)
      .where(eq(clubs.id, clubId))
      .limit(1);
    return r;
  }

  /** A ledger entry; `recent` = dated within the last 7 days (UTC, as Supabase ran). */
  async transaction(id: string) {
    const [r] = await this.db
      .select({
        id: transactions.id,
        clubId: transactions.clubId,
        direction: transactions.direction,
        status: transactions.status,
        amountPkr: transactions.amountPkr,
        category: transactions.category,
        memberId: transactions.memberId,
        partyName: transactions.partyName,
        createdBy: transactions.createdBy,
        recent: sql<boolean>`${transactions.date} >= (now() at time zone 'UTC')::date - 7`,
        payer: clubMembers.profileId,
      })
      .from(transactions)
      .leftJoin(clubMembers, eq(clubMembers.id, transactions.memberId))
      .where(eq(transactions.id, id))
      .limit(1);
    return r;
  }

  /** A match; `recent` = it starts no more than 2 days ago. */
  async match(id: string) {
    const [r] = await this.db
      .select({
        id: matches.id,
        clubId: matches.clubId,
        teamA: matches.teamA,
        teamB: matches.teamB,
        scoredByUs: matches.scoredByUs,
        scorerId: matches.scorerId,
        recent: sql<boolean>`${matches.startsAt} >= now() - interval '2 days'`,
      })
      .from(matches)
      .where(eq(matches.id, id))
      .limit(1);
    return r;
  }

  async paymentRequest(id: string) {
    const [r] = await this.db
      .select({
        id: paymentRequests.id,
        clubId: paymentRequests.clubId,
        amountPkr: paymentRequests.amountPkr,
        proUntil: paymentRequests.proUntil,
        rejectReason: paymentRequests.rejectReason,
      })
      .from(paymentRequests)
      .where(eq(paymentRequests.id, id))
      .limit(1);
    return r;
  }

  async reward(id: string) {
    const [r] = await this.db
      .select({
        referrerClubId: referralRewards.referrerClubId,
        referredClubId: referralRewards.referredClubId,
        days: referralRewards.days,
        friend: clubs.name,
      })
      .from(referralRewards)
      .leftJoin(clubs, eq(clubs.id, referralRewards.referredClubId))
      .where(eq(referralRewards.id, id))
      .limit(1);
    return r;
  }

  // ------------------------------------------------------ announcements

  async announcement(id: string): Promise<AnnouncementRow | undefined> {
    const [r] = await this.db
      .select()
      .from(announcements)
      .where(eq(announcements.id, id))
      .limit(1);
    return r;
  }

  /**
   * Who an announcement is for (legacy notify_private.ann_people): active
   * members with a sign-in of active clubs, all or only owners, admins and
   * treasurers, in all clubs or only Free, trial or paying Pro ones.
   */
  private people(audience: Audience, ownersOnly: boolean) {
    return sql`${clubMembers.profileId} is not null
      and ${clubMembers.status} = 'active' and ${clubs.status} = 'active'
      and (not ${ownersOnly}::boolean or ${clubMembers.role} in ('owner', 'admin', 'treasurer'))
      and case ${audience}::text
            when 'all' then true
            when 'free' then not coalesce(${clubIsPro}, false)
            when 'trial' then ${clubs.trialEndsAt} > now()
              and not (${clubs.plan} = 'pro' and coalesce(${clubs.planExpiresAt} > now(), true))
            when 'pro' then ${clubs.plan} = 'pro' and coalesce(${clubs.planExpiresAt} > now(), true)
            else false
          end`;
  }

  async announcementPeople(
    audience: Audience,
    ownersOnly: boolean,
  ): Promise<string[]> {
    const rows = await this.db
      .selectDistinct({ userId: clubMembers.profileId })
      .from(clubMembers)
      .innerJoin(clubs, eq(clubs.id, clubMembers.clubId))
      .where(this.people(audience, ownersOnly));
    return rows.map((r) => r.userId!);
  }

  async announcementReach(
    audience: Audience,
    ownersOnly: boolean,
  ): Promise<number> {
    const [r] = await this.db
      .select({ n: sql<number>`count(distinct ${clubMembers.profileId})::int` })
      .from(clubMembers)
      .innerJoin(clubs, eq(clubs.id, clubMembers.clubId))
      .where(this.people(audience, ownersOnly));
    return r?.n ?? 0;
  }

  /** The panel's "reached N people" (written by the legacy trigger too). */
  async noteAnnouncementSent(id: string, n: number): Promise<void> {
    await this.db
      .update(announcements)
      .set({
        sentCount: sql`coalesce(${announcements.sentCount}, 0) + ${n}::int`,
        sentAt: sql`now()`,
      })
      .where(eq(announcements.id, id));
  }

  // -------------------------------------------------------------- sweep

  /** Upcoming dated matches starting in 30 minutes to 25 hours. */
  dueMatches(now: Date) {
    const t = now.toISOString();
    return this.db
      .select({
        id: matches.id,
        clubId: matches.clubId,
        teamA: matches.teamA,
        teamB: matches.teamB,
        venue: matches.venue,
        startsAt: matches.startsAt,
        epoch: sql<string>`extract(epoch from ${matches.startsAt})::bigint::text`,
      })
      .from(matches)
      .where(
        and(
          eq(matches.status, 'upcoming'),
          sql`coalesce(${matches.details} ->> 'no_date', '') <> '1'`,
          sql`${matches.startsAt} between ${t}::timestamptz + interval '30 minutes'
                                      and ${t}::timestamptz + interval '25 hours'`,
        ),
      );
  }

  /**
   * Clubs with a Pro end date or a trial, with the days left in Pakistan and
   * the dates the once-only keys use (UTC dates, as the Supabase sessions ran).
   */
  billingClubs(now: Date) {
    const t = now.toISOString();
    const pkToday = sql`(${t}::timestamptz at time zone 'Asia/Karachi')::date`;
    return this.db
      .select({
        id: clubs.id,
        plan: clubs.plan,
        planExpiresAt: clubs.planExpiresAt,
        trialStartedAt: clubs.trialStartedAt,
        trialEndsAt: clubs.trialEndsAt,
        proLeft: sql<
          number | null
        >`((${clubs.planExpiresAt} at time zone 'Asia/Karachi')::date - ${pkToday})`,
        trialLeft: sql<
          number | null
        >`((${clubs.trialEndsAt} at time zone 'Asia/Karachi')::date - ${pkToday})`,
        proDate: sql<
          string | null
        >`to_char(${clubs.planExpiresAt} at time zone 'UTC', 'YYYY-MM-DD')`,
        trialDate: sql<
          string | null
        >`to_char(${clubs.trialEndsAt} at time zone 'UTC', 'YYYY-MM-DD')`,
      })
      .from(clubs)
      .where(
        or(
          and(eq(clubs.plan, 'pro'), isNotNull(clubs.planExpiresAt)),
          and(isNotNull(clubs.trialStartedAt), isNotNull(clubs.trialEndsAt)),
        ),
      );
  }

  /**
   * Once-only keys are kept 120 days. Aged by the database clock, which
   * stamped them (NotifyService), not by the sweep's `now`.
   */
  async forgetSentKeys(): Promise<void> {
    await this.db
      .delete(notifySent)
      .where(sql`${notifySent.at} < now() - interval '120 days'`);
  }
}
