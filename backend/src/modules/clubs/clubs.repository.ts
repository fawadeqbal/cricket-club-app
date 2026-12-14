import { Injectable } from '@nestjs/common';
import { and, asc, eq, sql } from 'drizzle-orm';
import type { DbOrTx } from '../../database/database.types.js';
import {
  appSettings,
  clubMembers,
  clubs,
  promoCodes,
} from '../../database/schema/index.js';
import type { ClubRow, MyClubView } from './clubs.views.js';

export type NewClub = typeof clubs.$inferInsert;
export type ClubChanges = Partial<
  Pick<
    NewClub,
    | 'name'
    | 'city'
    | 'logoUrl'
    | 'admissionFeePkr'
    | 'defaultFeePeriod'
    | 'monthlyFeePkr'
    | 'weeklyFeePkr'
  >
>;

@Injectable()
export class ClubsRepository {
  async findById(db: DbOrTx, id: string): Promise<ClubRow | undefined> {
    const [row] = await db
      .select()
      .from(clubs)
      .where(eq(clubs.id, id))
      .limit(1);
    return row;
  }

  async findByInviteCode(
    db: DbOrTx,
    code: string,
  ): Promise<ClubRow | undefined> {
    const [row] = await db
      .select()
      .from(clubs)
      .where(eq(clubs.inviteCode, code))
      .limit(1);
    return row;
  }

  async findByReferralCode(
    db: DbOrTx,
    code: string,
  ): Promise<ClubRow | undefined> {
    const [row] = await db
      .select()
      .from(clubs)
      .where(eq(clubs.referralCode, code))
      .limit(1);
    return row;
  }

  async insert(db: DbOrTx, values: NewClub): Promise<ClubRow> {
    const [row] = await db.insert(clubs).values(values).returning();
    return row!;
  }

  async update(
    db: DbOrTx,
    id: string,
    set: ClubChanges,
  ): Promise<ClubRow | undefined> {
    const [row] = await db
      .update(clubs)
      .set(set)
      .where(eq(clubs.id, id))
      .returning();
    return row;
  }

  /** Is the code used as a club's invite code or as a promo code (legacy new_referral_code)? */
  async referralCodeTaken(db: DbOrTx, code: string): Promise<boolean> {
    const [c] = await db
      .select({ id: clubs.id })
      .from(clubs)
      .where(eq(clubs.referralCode, code))
      .limit(1);
    if (c) return true;
    const [p] = await db
      .select({ id: promoCodes.id })
      .from(promoCodes)
      .where(eq(promoCodes.code, code))
      .limit(1);
    return !!p;
  }

  /** The invite (referral) switches from app_settings, if the row exists. */
  async referralSettings(
    db: DbOrTx,
  ): Promise<
    { referralsOn: boolean; referralDiscountPct: number } | undefined
  > {
    const [row] = await db
      .select({
        referralsOn: appSettings.referralsOn,
        referralDiscountPct: appSettings.referralDiscountPct,
      })
      .from(appSettings)
      .where(eq(appSettings.id, 1))
      .limit(1);
    return row;
  }

  /** The person's active memberships with their clubs (legacy myClubs()). */
  myClubs(db: DbOrTx, userId: string): Promise<MyClubView[]> {
    return db
      .select({
        clubId: clubs.id,
        name: clubs.name,
        city: clubs.city,
        logoUrl: clubs.logoUrl,
        status: clubs.status,
        plan: clubs.plan,
        memberId: clubMembers.id,
        role: clubMembers.role,
      })
      .from(clubMembers)
      .innerJoin(clubs, eq(clubs.id, clubMembers.clubId))
      .where(
        and(
          eq(clubMembers.profileId, userId),
          eq(clubMembers.status, 'active'),
        ),
      )
      .orderBy(asc(clubs.name), asc(clubs.id));
  }

  /**
   * Do two clubs share a manager (owner, admin or treasurer): the same
   * sign-in, or the same last ten digits of a phone number? Legacy
   * clubs_share_people, used against self-referrals.
   */
  async sharePeople(db: DbOrTx, a: string, b: string): Promise<boolean> {
    const r = await db.execute<{ shared: boolean }>(sql`
      select exists (
        select 1 from club_members x join club_members y
          on (x.profile_id is not null and x.profile_id = y.profile_id)
          or (length(regexp_replace(x.phone, '\\D', '', 'g')) >= 10
              and right(regexp_replace(x.phone, '\\D', '', 'g'), 10)
                = right(regexp_replace(y.phone, '\\D', '', 'g'), 10))
        where x.club_id = ${a} and y.club_id = ${b}
          and x.role in ('owner', 'admin', 'treasurer')
          and y.role in ('owner', 'admin', 'treasurer')) as shared`);
    return r.rows[0]?.shared === true;
  }
}
