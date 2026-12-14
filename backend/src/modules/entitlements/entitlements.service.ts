import { Injectable } from '@nestjs/common';
import { and, eq } from 'drizzle-orm';
import { Errors } from '../../common/errors/app.exception.js';
import { InjectDb } from '../../database/database.module.js';
import type { Db, DbOrTx } from '../../database/database.types.js';
import { clubs, paymentRequests, plans } from '../../database/schema/index.js';

export type PlanId = 'free' | 'pro';
/** Yes/no features of a plan (columns of `plans`). */
export type PlanFeature =
  | 'exports'
  | 'fundGoals'
  | 'autoReminders'
  | 'liveStream'
  | 'playerStats'
  | 'brackets';
/** Numeric limits of a plan; null = unlimited. */
export type PlanLimit =
  | 'maxMembers'
  | 'maxMatchesMonth'
  | 'maxActiveTournaments'
  | 'maxTournamentTeams';

const DAY = 86_400_000;

/**
 * What a club's plan allows. Ports club_plan, club_is_pro, club_has and
 * club_limit (supabase/migrations: pro_plans, signup_invite_grace).
 */
@Injectable()
export class EntitlementsService {
  constructor(@InjectDb() private readonly db: Db) {}

  /**
   * 'pro' while the plan is paid (plus the Pro plan's grace days, or 14 days
   * with a payment waiting to be checked) or the trial runs; else 'free'.
   */
  async planOf(clubId: string, db: DbOrTx = this.db): Promise<PlanId> {
    const [c] = await db
      .select({
        plan: clubs.plan,
        planExpiresAt: clubs.planExpiresAt,
        trialEndsAt: clubs.trialEndsAt,
      })
      .from(clubs)
      .where(eq(clubs.id, clubId))
      .limit(1);
    if (!c) return 'free';
    const now = Date.now();
    if (c.trialEndsAt && c.trialEndsAt.getTime() > now) return 'pro';
    if (c.plan !== 'pro') return 'free';
    if (!c.planExpiresAt) return 'pro';
    const [pro] = await db
      .select({ graceDays: plans.graceDays })
      .from(plans)
      .where(eq(plans.id, 'pro'))
      .limit(1);
    if (c.planExpiresAt.getTime() + (pro?.graceDays ?? 0) * DAY > now)
      return 'pro';
    if (c.planExpiresAt.getTime() > now - 14 * DAY) {
      const [pending] = await db
        .select({ id: paymentRequests.id })
        .from(paymentRequests)
        .where(
          and(
            eq(paymentRequests.clubId, clubId),
            eq(paymentRequests.status, 'pending'),
          ),
        )
        .limit(1);
      if (pending) return 'pro';
    }
    return 'free';
  }

  async isPro(clubId: string, db: DbOrTx = this.db): Promise<boolean> {
    return (await this.planOf(clubId, db)) === 'pro';
  }

  async has(
    clubId: string,
    feature: PlanFeature,
    db: DbOrTx = this.db,
  ): Promise<boolean> {
    const plan = await this.planOf(clubId, db);
    const [row] = await db
      .select({ on: plans[feature] })
      .from(plans)
      .where(eq(plans.id, plan))
      .limit(1);
    return row?.on === true;
  }

  /** The plan's limit, or null for unlimited. */
  async limit(
    clubId: string,
    what: PlanLimit,
    db: DbOrTx = this.db,
  ): Promise<number | null> {
    const plan = await this.planOf(clubId, db);
    const [row] = await db
      .select({ n: plans[what] })
      .from(plans)
      .where(eq(plans.id, plan))
      .limit(1);
    return row?.n ?? null;
  }

  /** Throws 403 PLAN_REQUIRED with `message` unless the club's plan has the feature. */
  async assertFeature(
    clubId: string,
    feature: PlanFeature,
    message: string,
    db: DbOrTx = this.db,
  ): Promise<void> {
    if (!(await this.has(clubId, feature, db)))
      throw Errors.planRequired(message);
  }
}
