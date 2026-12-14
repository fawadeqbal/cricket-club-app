import { Injectable } from '@nestjs/common';
import { Errors } from '../../common/errors/app.exception.js';
import type { DbOrTx } from '../../database/database.types.js';
import { normalizeCode, percentOf } from './billing.util.js';
import { ClubBillingRepository } from './club-billing.repository.js';
import { CodesRepository } from './codes.repository.js';
import { PaymentsRepository } from './payments.repository.js';
import { PlansRepository } from './plans.repository.js';

export type Period = 'month' | 'year';

/** The price of Pro for a club, period and code (legacy pro_quote's jsonb). */
export interface Quote {
  period: Period;
  list: number;
  discount: number;
  amount: number;
  /** The promo or invite code that applies ('' when none). */
  code: string;
  kind: 'none' | 'promo' | 'referral';
  promoKind: 'percent' | 'amount' | 'days' | null;
  days: number;
  label: string;
  /** Why another code than the typed one was kept (best_quote), or ''. */
  note: string;
  promoId: string | null;
  referrerClubId: string | null;
}

/** Who asks for the quote: the club, and the person (for "clubs run by the same people"). */
export interface QuoteFor {
  clubId: string;
  userId: string;
}

const rule = Errors.rule;

/**
 * Pricing rules for Pro: legacy pro_quote, best_quote and code_guard
 * (supabase/migrations: promo_referrals, signup_invite_grace). Prices,
 * discounts and rewards are worked out here, never taken from the app.
 */
@Injectable()
export class QuoteService {
  constructor(
    private readonly clubs: ClubBillingRepository,
    private readonly codes: CodesRepository,
    private readonly payments: PaymentsRepository,
    private readonly plans: PlansRepository,
  ) {}

  /** Legacy code_guard: after 10 wrong codes in an hour, codes are refused for an hour. */
  async assertCodeTries(db: DbOrTx, userId: string): Promise<void> {
    if ((await this.codes.attemptsInLastHour(db, userId)) >= 10)
      throw Errors.tooMany(
        'Too many wrong codes. Try again in an hour.',
        'TOO_MANY_CODE_TRIES',
      );
  }

  /**
   * Legacy best_quote: the quote for the typed code, except that an invited
   * club on its first payment keeps its invite discount when that is bigger
   * than the typed promo discount.
   */
  async bestQuote(
    db: DbOrTx,
    who: QuoteFor,
    period: Period,
    code: string | null | undefined,
  ): Promise<Quote> {
    const q = await this.proQuote(db, who, period, code);
    if (q.kind === 'promo' && q.promoKind !== 'days') {
      const r = await this.proQuote(db, who, period, '');
      if (r.kind === 'referral' && r.discount > q.discount)
        return { ...r, note: 'Your invite discount is bigger, so we kept it.' };
    }
    return q;
  }

  /** Legacy pro_quote. Errors carry the message the app shows as it is. */
  async proQuote(
    db: DbOrTx,
    who: QuoteFor,
    period: Period,
    rawCode: string | null | undefined,
  ): Promise<Quote> {
    if (period !== 'month' && period !== 'year')
      throw Errors.badRequest('Pick monthly or yearly.', 'PERIOD_INVALID');
    const code = normalizeCode(rawCode);
    const me = await this.clubs.club(db, who.clubId);
    if (!me) throw Errors.notFound('Club not found', 'CLUB_NOT_FOUND');
    const pro = await this.plans.byId(db, 'pro');
    const list =
      (period === 'year' ? pro?.priceYearPkr : pro?.priceMonthPkr) ?? 0;
    const s = await this.clubs.settings(db);
    const referralsOn = s?.referralsOn ?? true;
    const pct = s?.discountPct ?? 0;
    const paidBefore = await this.payments.hasStatus(
      db,
      who.clubId,
      'approved',
    );
    const base = {
      period,
      list,
      promoKind: null,
      days: 0,
      note: '',
      promoId: null,
      referrerClubId: null,
    } satisfies Partial<Quote>;

    // No code typed: a club that was invited still gets its first-payment discount.
    if (code === '') {
      if (me.referredBy && !paidBefore && referralsOn && pct > 0) {
        const ref = await this.clubs.club(db, me.referredBy);
        const off = percentOf(list, pct);
        return {
          ...base,
          discount: off,
          amount: list - off,
          code: ref?.referralCode ?? '',
          kind: 'referral',
          label: `${pct}% off · invited by ${ref?.name ?? ''}`,
          referrerClubId: me.referredBy,
        };
      }
      return {
        ...base,
        discount: 0,
        amount: list,
        code: '',
        kind: 'none',
        label: '',
      };
    }

    const p = await this.codes.promoByCode(db, code);
    if (p) {
      if (!p.active) throw rule('This code is not active.', 'PROMO_INACTIVE');
      if (p.expiresAt && p.expiresAt.getTime() < Date.now())
        throw rule('This code has expired.', 'PROMO_EXPIRED');
      if (p.kind !== 'days' && p.appliesTo !== 'both' && p.appliesTo !== period)
        throw rule(
          `This code only works on the ${p.appliesTo === 'year' ? 'yearly' : 'monthly'} plan.`,
          'PROMO_WRONG_PERIOD',
        );
      if (p.firstPaymentOnly && paidBefore)
        throw rule(
          "This code is only for a club's first payment.",
          'PROMO_FIRST_PAYMENT_ONLY',
        );
      if (await this.codes.promoUsedByClub(db, p.id, who.clubId))
        throw rule(
          'Your club has already used this code.',
          'PROMO_ALREADY_USED',
        );
      if (
        p.maxUses != null &&
        (await this.codes.promoUses(db, p.id)) >= p.maxUses
      )
        throw rule('This code has been used up.', 'PROMO_USED_UP');
      if (p.kind === 'days')
        return {
          ...base,
          discount: list,
          amount: 0,
          code: p.code,
          kind: 'promo',
          promoKind: 'days',
          days: p.value,
          label: `${p.value} days of Pro free`,
          promoId: p.id,
        };
      const off =
        p.kind === 'percent'
          ? percentOf(list, p.value)
          : Math.min(p.value, list);
      if (list - off < 1)
        throw rule(
          "This code can't be used on this plan.",
          'PROMO_NOT_APPLICABLE',
        );
      return {
        ...base,
        discount: off,
        amount: list - off,
        code: p.code,
        kind: 'promo',
        promoKind: p.kind as 'percent' | 'amount',
        label: p.kind === 'percent' ? `${p.value}% off` : `PKR ${p.value} off`,
        promoId: p.id,
      };
    }

    const ref = await this.clubs.byReferralCode(db, code);
    if (ref) {
      if (ref.id === who.clubId)
        throw rule(
          "You can't use your own club's invite code.",
          'REFERRAL_OWN_CODE',
        );
      if (ref.referredBy === who.clubId)
        throw rule(
          "You can't use the code of a club you invited.",
          'REFERRAL_INVITED_CLUB',
        );
      if (
        (await this.clubs.sharePeople(db, ref.id, who.clubId)) ||
        (await this.clubs.isManager(db, who.userId, ref.id))
      )
        throw rule(
          'Invite codes only work between different clubs, not clubs run by the same people.',
          'REFERRAL_SAME_PEOPLE',
        );
      if (!referralsOn)
        throw rule('Invite codes are switched off right now.', 'REFERRALS_OFF');
      if (paidBefore)
        throw rule(
          "Invite codes are only for a club's first payment.",
          'REFERRAL_FIRST_PAYMENT_ONLY',
        );
      if (me.referredBy && me.referredBy !== ref.id)
        throw rule(
          'Your club was already invited by another club.',
          'REFERRAL_ALREADY_INVITED',
        );
      const off = percentOf(list, pct);
      return {
        ...base,
        discount: off,
        amount: list - off,
        code: ref.referralCode ?? '',
        kind: 'referral',
        label: `${pct}% off · invited by ${ref.name}`,
        referrerClubId: ref.id,
      };
    }

    throw Errors.notFound(
      "That code doesn't exist. Check the spelling.",
      'CODE_NOT_FOUND',
    );
  }
}
