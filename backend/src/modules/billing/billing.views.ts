import type { BillingEventRow } from './billing-events.repository.js';
import type { ClubBillingRow } from './club-billing.repository.js';
import type { PromoWithUses } from './codes.repository.js';
import type { AdminPaymentRow, PaymentRow } from './payments.repository.js';
import type { PlanRow } from './plans.repository.js';
import type { Quote } from './quote.service.js';

/** A plan of the catalogue (legacy plans row). */
export interface PlanView {
  id: string;
  name: string;
  priceMonthPkr: number;
  priceYearPkr: number;
  trialDays: number;
  /** Days Pro keeps working after it ends. */
  graceDays: number;
  /** null = unlimited. */
  maxMembers: number | null;
  maxMatchesMonth: number | null;
  maxActiveTournaments: number | null;
  maxTournamentTeams: number | null;
  exports: boolean;
  fundGoals: boolean;
  autoReminders: boolean;
  liveStream: boolean;
  playerStats: boolean;
  brackets: boolean;
  updatedAt: Date;
}

export const planView = (p: PlanRow): PlanView => ({
  id: p.id,
  name: p.name,
  priceMonthPkr: p.priceMonthPkr,
  priceYearPkr: p.priceYearPkr,
  trialDays: p.trialDays,
  graceDays: p.graceDays,
  maxMembers: p.maxMembers,
  maxMatchesMonth: p.maxMatchesMonth,
  maxActiveTournaments: p.maxActiveTournaments,
  maxTournamentTeams: p.maxTournamentTeams,
  exports: p.exports,
  fundGoals: p.fundGoals,
  autoReminders: p.autoReminders,
  liveStream: p.liveStream,
  playerStats: p.playerStats,
  brackets: p.brackets,
  updatedAt: p.updatedAt,
});

/** A plan in the admin panel, with how many clubs have it. */
export interface AdminPlanView extends PlanView {
  clubs: number;
}

/** What Pro costs (legacy quote_pro). */
export interface QuoteView {
  period: 'month' | 'year';
  listPkr: number;
  discountPkr: number;
  amountPkr: number;
  /** The promo or invite code that applies, or ''. */
  code: string;
  kind: 'none' | 'promo' | 'referral';
  /** percent, amount or days for a promo code; '' otherwise. */
  promoKind: string;
  /** Free days of a free-days code. */
  days: number;
  label: string;
  /** Why the invite discount was kept instead of the typed code, or ''. */
  note: string;
}

export const quoteView = (q: Quote): QuoteView => ({
  period: q.period,
  listPkr: q.list,
  discountPkr: q.discount,
  amountPkr: q.amount,
  code: q.code,
  kind: q.kind,
  promoKind: q.promoKind ?? '',
  days: q.days,
  label: q.label,
  note: q.note,
});

/** A Pro payment as the club sees it. */
export interface ClubPaymentView {
  id: string;
  period: string;
  status: string;
  amountPkr: number;
  /** The plan price before the code. */
  listPricePkr: number;
  discountPkr: number;
  code: string;
  method: string;
  payerName: string;
  payerNumber: string;
  rejectReason: string;
  receiptPath: string;
  createdAt: Date;
  decidedAt: Date | null;
  proUntil: Date | null;
}

export const clubPaymentView = (p: PaymentRow): ClubPaymentView => ({
  id: p.id,
  period: p.period,
  status: p.status,
  amountPkr: p.amountPkr,
  listPricePkr: p.listPricePkr ?? p.amountPkr,
  discountPkr: p.discountPkr,
  code: p.code,
  method: p.method,
  payerName: p.payerName,
  payerNumber: p.payerNumber,
  rejectReason: p.rejectReason,
  receiptPath: p.receiptPath,
  createdAt: p.createdAt,
  decidedAt: p.decidedAt,
  proUntil: p.proUntil,
});

/** A Pro payment in the admin panel (Payments to check). */
export interface AdminPaymentView extends ClubPaymentView {
  clubId: string;
  clubName: string;
  createdBy: string | null;
  decidedBy: string | null;
  promoId: string | null;
  referrerClubId: string | null;
  /** The club whose invite code was used, or ''. */
  referrerName: string;
  /** Things to look at before approving (same payer number as another club, ...). */
  reviewNotes: string[];
}

export const adminPaymentView = (p: AdminPaymentRow): AdminPaymentView => ({
  ...clubPaymentView(p),
  clubId: p.clubId,
  clubName: p.clubName,
  createdBy: p.createdBy,
  decidedBy: p.decidedBy,
  promoId: p.promoId,
  referrerClubId: p.referrerClubId,
  referrerName: p.referrerName ?? '',
  reviewNotes: p.reviewNotes,
});

/** One line of the club's plan history (legacy club_billing_history). */
export interface ClubBillingEventView {
  kind: string;
  amountPkr: number;
  note: string;
  at: Date;
}

/** A billing event in the admin panel. */
export interface AdminBillingEventView extends ClubBillingEventView {
  id: string;
  clubId: string;
  clubName: string;
  actor: string | null;
}

export const adminBillingEventView = (
  e: Pick<
    BillingEventRow,
    'id' | 'clubId' | 'kind' | 'amountPkr' | 'note' | 'actor' | 'at'
  > & { clubName: string },
): AdminBillingEventView => ({
  id: e.id,
  clubId: e.clubId,
  clubName: e.clubName,
  kind: e.kind,
  amountPkr: e.amountPkr,
  note: e.note,
  actor: e.actor,
  at: e.at,
});

/** A club's plan fields after a billing change (trial, free days, admin plan). */
export interface ClubPlanView {
  clubId: string;
  /** The stored plan ('free' or 'pro'). */
  plan: string;
  planExpiresAt: Date | null;
  trialStartedAt: Date | null;
  trialEndsAt: Date | null;
  /** What the club gets now, with trial and grace days (legacy club_plan). */
  currentPlan: 'free' | 'pro';
}

export const clubPlanView = (
  c: ClubBillingRow,
  currentPlan: 'free' | 'pro',
): ClubPlanView => ({
  clubId: c.id,
  plan: c.plan,
  planExpiresAt: c.planExpiresAt,
  trialStartedAt: c.trialStartedAt,
  trialEndsAt: c.trialEndsAt,
  currentPlan,
});

/** What a code typed in the app is (legacy check_signup_code / set_club_referrer). */
export type SignupCodeView =
  | {
      kind: 'referral';
      code: string;
      club: string;
      city: string;
      discountPct: number;
    }
  | { kind: 'promo'; code: string }
  | { kind: 'join'; code: string; club: string };

/** The club's invite code screen (legacy club_referrals). */
export interface ClubReferralsView {
  code: string | null;
  on: boolean;
  rewardDays: number;
  discountPct: number;
  /** The club that invited this one, or ''. */
  invitedBy: string;
  /** The invite discount is waiting for this club's first payment. */
  inviteDiscount: boolean;
  /** No invite saved and no payment yet: an invite code can still be added. */
  canAddInvite: boolean;
  /** Rewards this club can still earn this year. */
  rewardsLeft: number;
  invited: { name: string; at: Date; paid: boolean; days: number }[];
  daysEarned: number;
}

/** A promo code in the admin panel, with its uses (legacy admin_promo_uses). */
export interface PromoCodeView {
  id: string;
  code: string;
  kind: string;
  value: number;
  appliesTo: string;
  firstPaymentOnly: boolean;
  maxUses: number | null;
  expiresAt: Date | null;
  active: boolean;
  note: string;
  createdBy: string | null;
  createdAt: Date;
  /** Approved payments and free-days uses. */
  used: number;
  /** Payments with it waiting to be checked. */
  pending: number;
  /** PKR taken off approved payments. */
  discountGivenPkr: number;
}

export const promoCodeView = (p: PromoWithUses): PromoCodeView => ({
  id: p.id,
  code: p.code,
  kind: p.kind,
  value: p.value,
  appliesTo: p.appliesTo,
  firstPaymentOnly: p.firstPaymentOnly,
  maxUses: p.maxUses,
  expiresAt: p.expiresAt,
  active: p.active,
  note: p.note,
  createdBy: p.createdBy,
  createdAt: p.createdAt,
  used: p.used,
  pending: p.pending,
  discountGivenPkr: p.discountGivenPkr,
});
