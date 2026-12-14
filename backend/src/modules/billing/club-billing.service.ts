import { Injectable } from '@nestjs/common';
import { AppException, Errors } from '../../common/errors/app.exception.js';
import { type Page } from '../../common/http/pagination.js';
import { InjectDb } from '../../database/database.module.js';
import type { Db, DbOrTx } from '../../database/database.types.js';
import { DomainEvents } from '../../infra/events/domain-events.service.js';
import { AccessService } from '../access/access.service.js';
import type { AuthUser, ClubAccess } from '../access/auth-user.js';
import {
  ClubPermission,
  clubRoleCan,
  PlatformPermission,
} from '../access/permissions.js';
import { EntitlementsService } from '../entitlements/entitlements.service.js';
import { BillingEventsRepository } from './billing-events.repository.js';
import {
  AfterCommit,
  concatWs,
  digitsOf,
  leftChars,
  normalizeCode,
  nullIfEmpty,
  pgTrim,
  readTimeCursor,
  toPage,
} from './billing.util.js';
import {
  type ClubBillingEventView,
  type ClubPaymentView,
  type ClubPlanView,
  type ClubReferralsView,
  clubPaymentView,
  clubPlanView,
  type QuoteView,
  quoteView,
  type SignupCodeView,
} from './billing.views.js';
import { ClubBillingRepository } from './club-billing.repository.js';
import { CodesRepository } from './codes.repository.js';
import type { SubmitPaymentDto } from './dto/billing.dto.js';
import { PaymentsRepository } from './payments.repository.js';
import { PlansRepository } from './plans.repository.js';
import { type Period, QuoteService } from './quote.service.js';

const DAY = 86_400_000;

/** A code was typed (legacy `coalesce(trim(p_code), '') <> ''`). */
const typed = (code: string | null | undefined) => pgTrim(code) !== '';

/**
 * What a club does about its plan: quotes, Pro payments, the free trial,
 * free-days codes, invite codes and its billing history. Ports quote_pro,
 * submit_payment, start_trial, redeem_promo_days, set_club_referrer,
 * club_referrals, club_billing_history and check_signup_code.
 */
@Injectable()
export class ClubBillingService {
  constructor(
    @InjectDb() private readonly db: Db,
    private readonly quotes: QuoteService,
    private readonly clubs: ClubBillingRepository,
    private readonly codes: CodesRepository,
    private readonly payments: PaymentsRepository,
    private readonly billingEvents: BillingEventsRepository,
    private readonly plans: PlansRepository,
    private readonly access: AccessService,
    private readonly entitlements: EntitlementsService,
    private readonly events: DomainEvents,
  ) {}

  /**
   * Legacy quote_pro. A code that can't be used is counted as a wrong code
   * (10 an hour), then refused with the reason.
   */
  async quote(
    user: AuthUser,
    clubId: string,
    period: Period,
    code: string | undefined,
  ): Promise<QuoteView> {
    const who = { clubId, userId: user.id };
    try {
      if (typed(code)) await this.quotes.assertCodeTries(this.db, user.id);
      return quoteView(await this.quotes.bestQuote(this.db, who, period, code));
    } catch (err) {
      if (typed(code) && err instanceof AppException)
        await this.codes.recordAttempt(
          this.db,
          user.id,
          clubId,
          leftChars(pgTrim(code).toUpperCase(), 30),
        );
      throw err;
    }
  }

  /**
   * The club's payments, newest first. Like the legacy row rule, only the
   * owner, admins and the treasurer of an active club (and platform admins)
   * see them; other members get an empty list.
   */
  async listPayments(
    user: AuthUser,
    club: ClubAccess,
    limit: number,
    cursor: string | undefined,
  ): Promise<Page<ClubPaymentView>> {
    const clubId = club.clubId.toLowerCase();
    const sees =
      club.viaPlatform ||
      this.access.platformCan(user, PlatformPermission.View) ||
      (!!club.role &&
        clubRoleCan(club.role, ClubPermission.PaymentsManage) &&
        club.clubStatus === 'active');
    if (!sees) return { items: [], nextCursor: null };
    const rows = await this.payments.listForClub(
      this.db,
      clubId,
      limit,
      readTimeCursor(cursor),
    );
    return toPage(
      rows.map((r) => ({ ...r.row, cursorAt: r.cursorAt })),
      limit,
      clubPaymentView,
    );
  }

  /**
   * Legacy submit_payment: the club sends what it paid (receipt photo, payer).
   * The amount comes from the quote, never from the app. Review notes help the
   * admin spot abuse.
   */
  async submitPayment(
    user: AuthUser,
    clubId: string,
    dto: SubmitPaymentDto,
  ): Promise<ClubPaymentView> {
    const payerName = pgTrim(dto.payerName);
    if (Array.from(payerName).length < 2)
      throw Errors.badRequest(
        'Enter the name of the person who paid.',
        'PAYER_NAME_REQUIRED',
      );
    if (Array.from(payerName).length > 80)
      throw Errors.badRequest(
        'The name of the person who paid is too long (80 characters at most).',
        'PAYER_NAME_TOO_LONG',
      );
    const receiptPath = dto.receiptPath ?? '';
    if (!receiptPath || receiptPath.split('/')[0] !== clubId)
      throw Errors.badRequest(
        'Add a photo of the receipt.',
        'RECEIPT_REQUIRED',
      );

    const after = new AfterCommit(this.events);
    const payment = await this.db.transaction(async (tx) => {
      const me = await this.clubs.club(tx, clubId, true);
      if (!me) throw Errors.notFound('Club not found', 'CLUB_NOT_FOUND');
      if (await this.payments.hasStatus(tx, clubId, 'pending'))
        throw Errors.conflict(
          "Your last payment is still being checked. You'll get Pro as soon as it is approved.",
          'PAYMENT_PENDING',
        );
      if (typed(dto.code)) await this.quotes.assertCodeTries(tx, user.id);
      const q = await this.quotes.bestQuote(
        tx,
        { clubId, userId: user.id },
        dto.period,
        dto.code,
      );
      if (q.promoKind === 'days')
        throw Errors.rule(
          'This code gives free days: use it without paying.',
          'PROMO_IS_FREE_DAYS',
        );
      const promoId = q.kind === 'promo' ? q.promoId : null;
      let referrerId = q.kind === 'referral' ? q.referrerClubId : null;
      // An invited club paying the first time with a promo code: the club that
      // invited it is still rewarded when this payment is approved.
      if (!referrerId && me.referredBy) {
        const s = await this.clubs.settings(tx);
        if (
          s?.referralsOn &&
          !(await this.payments.hasStatus(tx, clubId, 'approved'))
        )
          referrerId = me.referredBy;
      }

      const last10 = digitsOf(dto.payerNumber).slice(-10);
      const notes: string[] = [];
      if (last10.length === 10) {
        const other = await this.payments.samePayerElsewhere(
          tx,
          clubId,
          last10,
        );
        if (other) notes.push(`Same payer number paid for ${other}`);
      }
      if (referrerId) {
        if (
          last10.length === 10 &&
          (await this.payments.memberWithPhone(tx, referrerId, last10))
        )
          notes.push('Payer number is a member of the club that invited them');
        if (me.createdAt.getTime() > Date.now() - DAY)
          notes.push('Club made less than a day ago, with an invite code');
      }

      const method = leftChars(dto.method ?? '', 40);
      const row = await this.payments.insert(tx, {
        clubId,
        period: dto.period,
        amountPkr: q.amount,
        listPricePkr: q.list,
        discountPkr: q.discount,
        code: q.code,
        promoId,
        referrerClubId: referrerId,
        reviewNotes: notes,
        method,
        payerName,
        payerNumber: leftChars(pgTrim(dto.payerNumber), 20),
        receiptPath,
        createdBy: user.id,
      });
      await this.recordEvent(tx, after, user, {
        clubId,
        kind: 'payment_sent',
        amountPkr: q.amount,
        note: concatWs(
          ' · ',
          `Pro ${dto.period === 'year' ? 'yearly' : 'monthly'}`,
          nullIfEmpty(method),
          payerName,
          q.code ? `code ${q.code}` : null,
        ),
      });
      return row;
    });
    after.flush();
    return clubPaymentView(payment);
  }

  /** Legacy start_trial: the club's one free trial, as long as the Pro plan says. */
  async startTrial(user: AuthUser, clubId: string): Promise<ClubPlanView> {
    const after = new AfterCommit(this.events);
    await this.db.transaction(async (tx) => {
      const c = await this.clubs.club(tx, clubId, true);
      if (!c) throw Errors.notFound('Club not found', 'CLUB_NOT_FOUND');
      if (c.trialStartedAt)
        throw Errors.conflict(
          'This club has already used its free trial.',
          'TRIAL_ALREADY_USED',
        );
      if (
        c.plan === 'pro' &&
        (!c.planExpiresAt || c.planExpiresAt.getTime() > Date.now())
      )
        throw Errors.conflict('This club already has Pro.', 'ALREADY_PRO');
      const days = (await this.plans.byId(tx, 'pro'))?.trialDays ?? 7;
      await this.clubs.startTrial(tx, clubId, days);
      await this.recordEvent(tx, after, user, {
        clubId,
        kind: 'trial_started',
        note: `${days} days`,
      });
    });
    after.flush();
    return this.planOf(clubId);
  }

  /** Legacy redeem_promo_days: a free-days code turns Pro on straight away. */
  async redeemPromoDays(
    user: AuthUser,
    clubId: string,
    code: string,
  ): Promise<ClubPlanView> {
    await this.quotes.assertCodeTries(this.db, user.id);
    const discount = () =>
      Errors.rule(
        'This code is a discount: choose a plan and pay with it.',
        'PROMO_IS_DISCOUNT',
      );
    const after = new AfterCommit(this.events);
    await this.db.transaction(async (tx) => {
      const v = normalizeCode(code);
      // Locked first, so two clubs can't take a code's last use at once.
      const promo = v ? await this.codes.promoByCode(tx, v, true) : undefined;
      if (promo && promo.kind !== 'days') throw discount();
      const q = await this.quotes.proQuote(
        tx,
        { clubId, userId: user.id },
        'month',
        code,
      );
      if (q.promoKind !== 'days' || !q.promoId) throw discount();
      await this.clubs.club(tx, clubId, true);
      const until = await this.clubs.addFreeDays(tx, clubId, q.days);
      await this.codes.insertRedemption(tx, {
        promoId: q.promoId,
        clubId,
        days: q.days,
        proUntil: until,
        createdBy: user.id,
      });
      await this.recordEvent(tx, after, user, {
        clubId,
        kind: 'promo_days',
        note: concatWs(' · ', `${q.days} days free`, `code ${q.code}`),
      });
    });
    after.flush();
    return this.planOf(clubId);
  }

  /**
   * Legacy set_club_referrer: saves the club that invited this one (right
   * after it is made, or later until its first payment). Gives nothing by
   * itself: the discount comes at the first payment, the reward when the
   * admin approves it. A code that can't be used counts as a wrong code.
   */
  async setReferrer(
    user: AuthUser,
    clubId: string,
    code: string,
  ): Promise<SignupCodeView> {
    await this.quotes.assertCodeTries(this.db, user.id);
    const after = new AfterCommit(this.events);
    let result: SignupCodeView;
    try {
      if (!typed(code))
        throw Errors.badRequest('Type the code.', 'CODE_REQUIRED');
      result = await this.db.transaction(async (tx) => {
        const q = await this.quotes.proQuote(
          tx,
          { clubId, userId: user.id },
          'year',
          code,
        );
        const ref =
          q.kind === 'referral' && q.referrerClubId
            ? await this.clubs.club(tx, q.referrerClubId)
            : undefined;
        if (!ref)
          throw Errors.rule(
            'This is a promo code. Use it when you buy Pro.',
            'NOT_AN_INVITE_CODE',
          );
        if (await this.clubs.setReferredByIfNull(tx, clubId, ref.id))
          after.emit('club.referred', {
            clubId,
            referredBy: ref.id,
            previousReferredBy: null,
          });
        const s = await this.clubs.settings(tx);
        return {
          kind: 'referral' as const,
          code: ref.referralCode ?? '',
          club: ref.name,
          city: ref.city ?? '',
          discountPct: s?.discountPct ?? 0,
        };
      });
    } catch (err) {
      if (err instanceof AppException)
        await this.codes.recordAttempt(
          this.db,
          user.id,
          clubId,
          leftChars(pgTrim(code).toUpperCase(), 30),
        );
      throw err;
    }
    after.flush();
    return result;
  }

  /**
   * Legacy check_signup_code: what a code typed while making a club is (an
   * invite from another club, a promo code for checkout, a club join code).
   * Wrong codes count towards the same 10-an-hour limit.
   */
  async checkSignupCode(user: AuthUser, code: string): Promise<SignupCodeView> {
    const v = normalizeCode(code);
    if (!v) throw Errors.badRequest('Type the code.', 'CODE_REQUIRED');
    await this.quotes.assertCodeTries(this.db, user.id);
    try {
      const ref = await this.clubs.byReferralCode(this.db, v);
      if (ref) {
        const s = await this.clubs.settings(this.db);
        if (!(s?.referralsOn ?? true))
          throw Errors.rule(
            'Invite codes are switched off right now.',
            'REFERRALS_OFF',
          );
        if (await this.clubs.isManager(this.db, user.id, ref.id))
          throw Errors.rule(
            'Invite codes only work between different clubs, not clubs run by the same people.',
            'REFERRAL_SAME_PEOPLE',
          );
        return {
          kind: 'referral',
          code: ref.referralCode ?? v,
          club: ref.name,
          city: ref.city ?? '',
          discountPct: s?.discountPct ?? 0,
        };
      }
      const promo = await this.codes.promoByCode(this.db, v);
      if (promo) return { kind: 'promo', code: promo.code };
      const join = await this.clubs.byInviteCode(this.db, v);
      if (join) return { kind: 'join', code: join.inviteCode, club: join.name };
      throw Errors.notFound(
        "That code doesn't exist. Check the spelling.",
        'CODE_NOT_FOUND',
      );
    } catch (err) {
      if (err instanceof AppException)
        await this.codes.recordAttempt(
          this.db,
          user.id,
          null,
          leftChars(v, 30),
        );
      throw err;
    }
  }

  /**
   * Legacy club_referrals: the club's invite code, the reward, who invited it
   * and the clubs it brought. Every member but supporters, in an active club.
   */
  async referrals(club: ClubAccess): Promise<ClubReferralsView> {
    if (club.clubStatus !== 'active')
      throw Errors.forbidden('Not allowed', 'CLUB_SUSPENDED');
    if (!club.role || club.role === 'supporter')
      throw Errors.forbidden('Not allowed', 'ROLE_NOT_ALLOWED');
    const clubId = club.clubId.toLowerCase();
    const s = await this.clubs.settings(this.db);
    const me = await this.clubs.club(this.db, clubId);
    if (!me) throw Errors.notFound('Club not found', 'CLUB_NOT_FOUND');
    const inv = me.referredBy
      ? await this.clubs.club(this.db, me.referredBy)
      : undefined;
    const paid = await this.payments.hasStatus(this.db, clubId, 'approved');
    const on = s?.referralsOn ?? true;
    const [rewards, invited, daysEarned] = await Promise.all([
      this.payments.rewardsInYear(this.db, clubId),
      this.payments.invited(this.db, clubId),
      this.payments.daysEarned(this.db, clubId),
    ]);
    return {
      code: me.referralCode,
      on,
      rewardDays: s?.rewardDays ?? 30,
      discountPct: s?.discountPct ?? 10,
      invitedBy: inv?.name ?? '',
      inviteDiscount: !!inv && !paid && on,
      canAddInvite: !inv && !paid && on,
      rewardsLeft: Math.max(0, (s?.maxPerYear ?? 12) - rewards),
      invited,
      daysEarned,
    };
  }

  /** Legacy club_billing_history: plan events that aren't payments, newest first. */
  async history(clubId: string): Promise<ClubBillingEventView[]> {
    return this.billingEvents.clubHistory(this.db, clubId);
  }

  /**
   * Store subscriptions of the club (legacy row rules: the owner of an active
   * club, or platform admins).
   */
  async subscriptions(user: AuthUser, club: ClubAccess) {
    if (
      club.clubStatus !== 'active' &&
      !club.viaPlatform &&
      !this.access.platformCan(user, PlatformPermission.View)
    )
      return [];
    return this.clubs.subscriptions(this.db, club.clubId.toLowerCase());
  }

  /** The club's plan fields now. */
  async planOf(clubId: string): Promise<ClubPlanView> {
    const c = await this.clubs.club(this.db, clubId);
    if (!c) throw Errors.notFound('Club not found', 'CLUB_NOT_FOUND');
    return clubPlanView(c, await this.entitlements.planOf(clubId));
  }

  /** Writes a billing event (and its admin log row) and queues billing.event.created. */
  private async recordEvent(
    tx: DbOrTx,
    after: AfterCommit,
    user: AuthUser,
    e: { clubId: string; kind: string; amountPkr?: number; note: string },
  ): Promise<void> {
    const row = await this.billingEvents.record(
      tx,
      { ...e, actor: user.id },
      user.platformRole !== null,
    );
    after.emit('billing.event.created', {
      billingEventId: row.id,
      clubId: row.clubId,
      kind: row.kind,
      amountPkr: row.amountPkr,
      note: row.note,
      actor: row.actor,
    });
  }
}
