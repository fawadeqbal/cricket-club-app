import { Injectable } from '@nestjs/common';
import { Errors } from '../../common/errors/app.exception.js';
import type { Page } from '../../common/http/pagination.js';
import { InjectDb } from '../../database/database.module.js';
import type { Db, DbOrTx } from '../../database/database.types.js';
import { isUniqueViolation } from '../../database/pg-errors.js';
import { DomainEvents } from '../../infra/events/domain-events.service.js';
import type { AuthUser } from '../access/auth-user.js';
import { EntitlementsService } from '../entitlements/entitlements.service.js';
import { BillingEventsRepository } from './billing-events.repository.js';
import {
  AfterCommit,
  concatWs,
  nullIfEmpty,
  readTimeCursor,
  toPage,
} from './billing.util.js';
import {
  type AdminBillingEventView,
  adminBillingEventView,
  type AdminPaymentView,
  adminPaymentView,
  type ClubPlanView,
  clubPlanView,
  type PromoCodeView,
  promoCodeView,
} from './billing.views.js';
import { ClubBillingRepository } from './club-billing.repository.js';
import { CodesRepository, type NewPromo } from './codes.repository.js';
import type {
  CreatePromoDto,
  RecordBillingEventDto,
  SetPlanDto,
  UpdatePromoDto,
} from './dto/admin-billing.dto.js';
import { PaymentsRepository, type ReferralRow } from './payments.repository.js';

/**
 * The admin panel's billing: payments to check, plans and trials of clubs,
 * billing events, promo codes and referrals. Ports
 * admin_decide_payment, admin_set_plan, admin_extend_trial, admin_promo_uses,
 * admin_referrals and the admins' row rules on the billing tables.
 */
@Injectable()
export class AdminBillingService {
  constructor(
    @InjectDb() private readonly db: Db,
    private readonly clubs: ClubBillingRepository,
    private readonly codes: CodesRepository,
    private readonly payments: PaymentsRepository,
    private readonly billingEvents: BillingEventsRepository,
    private readonly entitlements: EntitlementsService,
    private readonly events: DomainEvents,
  ) {}

  // ------------------------------------------------------------ payments

  async listPayments(
    filter: { status?: string; clubId?: string },
    limit: number,
    cursor: string | undefined,
  ): Promise<Page<AdminPaymentView>> {
    const rows = await this.payments.listForAdmin(
      this.db,
      filter,
      limit,
      readTimeCursor(cursor),
    );
    return toPage(rows, limit, adminPaymentView);
  }

  async payment(id: string): Promise<AdminPaymentView> {
    const [row] = await this.payments.listForAdmin(this.db, { id }, 1);
    if (!row) throw Errors.notFound('Payment not found', 'PAYMENT_NOT_FOUND');
    return adminPaymentView(row);
  }

  /**
   * Legacy admin_decide_payment (approve): Pro from now, or from the end of a
   * running paid period, for a month or a year. A payment made with an invite
   * code marks the club as invited and gives the inviting club its reward
   * days, once per invited club and at most referral_max_per_year a year.
   */
  async approvePayment(
    admin: AuthUser,
    paymentId: string,
  ): Promise<AdminPaymentView> {
    const after = new AfterCommit(this.events);
    await this.db.transaction(async (tx) => {
      const r = await this.pendingPayment(tx, paymentId);
      const c = await this.clubs.club(tx, r.clubId, true);
      if (!c) throw Errors.notFound('Club not found', 'CLUB_NOT_FOUND');
      const until = await this.clubs.addPaidPeriod(tx, r.clubId, r.period);
      await this.payments.approve(tx, r.id, until, admin.id);
      after.emit('billing.payment.decided', {
        paymentRequestId: r.id,
        clubId: r.clubId,
        status: 'approved',
        previousStatus: r.status,
      });
      await this.recordEvent(tx, after, admin, {
        clubId: r.clubId,
        kind: 'payment',
        amountPkr: r.amountPkr,
        note: concatWs(
          ' · ',
          `Pro ${r.period === 'year' ? 'yearly' : 'monthly'}`,
          nullIfEmpty(r.method),
          r.payerName,
          r.code ? `code ${r.code}` : null,
        ),
      });

      const ref = r.referrerClubId;
      if (
        !ref ||
        ref === r.clubId ||
        (await this.clubs.sharePeople(tx, ref, r.clubId)) ||
        (await this.payments.rewardExistsFor(tx, r.clubId))
      )
        return;
      const s = await this.clubs.settings(tx);
      if (!s || (await this.payments.rewardsInYear(tx, ref)) >= s.maxPerYear)
        return;
      if (await this.clubs.setReferredByIfNull(tx, r.clubId, ref))
        after.emit('club.referred', {
          clubId: r.clubId,
          referredBy: ref,
          previousReferredBy: null,
        });
      const rc = await this.clubs.club(tx, ref, true);
      if (!rc || s.rewardDays <= 0) return;
      const rewardUntil = await this.clubs.addFreeDays(tx, rc.id, s.rewardDays);
      const reward = await this.payments.insertReward(tx, {
        referrerClubId: rc.id,
        referredClubId: r.clubId,
        paymentId: r.id,
        days: s.rewardDays,
        proUntil: rewardUntil,
      });
      after.emit('billing.referral.rewarded', {
        rewardId: reward.id,
        clubId: rc.id,
      });
      await this.recordEvent(tx, after, admin, {
        clubId: rc.id,
        kind: 'referral_reward',
        note: `${s.rewardDays} days free · invited ${c.name}`,
      });
    });
    after.flush();
    return this.payment(paymentId);
  }

  /** Legacy admin_decide_payment (reject), with a reason shown to the club. */
  async rejectPayment(
    admin: AuthUser,
    paymentId: string,
    reason: string | undefined,
  ): Promise<AdminPaymentView> {
    const after = new AfterCommit(this.events);
    await this.db.transaction(async (tx) => {
      const r = await this.pendingPayment(tx, paymentId);
      await this.payments.reject(tx, r.id, reason ?? '', admin.id);
      after.emit('billing.payment.decided', {
        paymentRequestId: r.id,
        clubId: r.clubId,
        status: 'rejected',
        previousStatus: r.status,
      });
      await this.recordEvent(tx, after, admin, {
        clubId: r.clubId,
        kind: 'payment_rejected',
        note: concatWs(' · ', r.payerName, nullIfEmpty(reason)),
      });
    });
    after.flush();
    return this.payment(paymentId);
  }

  private async pendingPayment(tx: DbOrTx, id: string) {
    const r = await this.payments.byId(tx, id, true);
    if (!r) throw Errors.notFound('Payment not found', 'PAYMENT_NOT_FOUND');
    if (r.status !== 'pending')
      throw Errors.conflict(
        `This payment was already ${r.status}.`,
        'PAYMENT_ALREADY_DECIDED',
      );
    return r;
  }

  // ------------------------------------------------------ club plan, trial

  /** Legacy admin_set_plan: Free (ends a running trial too) or Pro until a date (or no end). */
  async setPlan(
    admin: AuthUser,
    clubId: string,
    dto: SetPlanDto,
  ): Promise<ClubPlanView> {
    if (dto.plan !== 'free' && dto.plan !== 'pro')
      throw Errors.badRequest('Unknown plan', 'UNKNOWN_PLAN');
    const plan = dto.plan;
    const after = new AfterCommit(this.events);
    await this.db.transaction(async (tx) => {
      const expires = dto.expiresAt ? new Date(dto.expiresAt) : null;
      if (!(await this.clubs.setPlan(tx, clubId, plan, expires)))
        throw Errors.notFound('Club not found', 'CLUB_NOT_FOUND');
      await this.recordEvent(tx, after, admin, {
        clubId,
        kind: 'plan_changed',
        note: `${plan} ${dto.note ?? ''}`,
      });
    });
    after.flush();
    return this.planOf(clubId);
  }

  /** Legacy admin_extend_trial: days added after a running trial (or from now). */
  async extendTrial(
    admin: AuthUser,
    clubId: string,
    days: number,
  ): Promise<ClubPlanView> {
    const after = new AfterCommit(this.events);
    await this.db.transaction(async (tx) => {
      if (!(await this.clubs.extendTrial(tx, clubId, days)))
        throw Errors.notFound('Club not found', 'CLUB_NOT_FOUND');
      await this.recordEvent(tx, after, admin, {
        clubId,
        kind: 'trial_extended',
        note: `${days} days`,
      });
    });
    after.flush();
    return this.planOf(clubId);
  }

  private async planOf(clubId: string): Promise<ClubPlanView> {
    const c = await this.clubs.club(this.db, clubId);
    if (!c) throw Errors.notFound('Club not found', 'CLUB_NOT_FOUND');
    return clubPlanView(c, await this.entitlements.planOf(clubId));
  }

  // ------------------------------------------------------ billing events

  async listBillingEvents(
    filter: { clubId?: string; kind?: string },
    limit: number,
    cursor: string | undefined,
  ): Promise<Page<AdminBillingEventView>> {
    const rows = await this.billingEvents.listForAdmin(
      this.db,
      filter,
      limit,
      readTimeCursor(cursor),
    );
    return toPage(rows, limit, adminBillingEventView);
  }

  /** A billing event written by an admin (legacy row rule "billing writes billing"). */
  async recordBillingEvent(
    admin: AuthUser,
    dto: RecordBillingEventDto,
  ): Promise<AdminBillingEventView> {
    const clubId = dto.clubId.toLowerCase();
    const after = new AfterCommit(this.events);
    const row = await this.db.transaction(async (tx) => {
      const c = await this.clubs.club(tx, clubId);
      if (!c) throw Errors.notFound('Club not found', 'CLUB_NOT_FOUND');
      const e = await this.recordEvent(tx, after, admin, {
        clubId,
        kind: dto.kind ?? 'payment',
        amountPkr: dto.amountPkr ?? 0,
        note: dto.note ?? '',
      });
      return { ...e, clubName: c.name };
    });
    after.flush();
    return adminBillingEventView(row);
  }

  // ---------------------------------------------------------- promo codes

  async listPromos(): Promise<PromoCodeView[]> {
    return (await this.codes.listPromos(this.db)).map(promoCodeView);
  }

  async createPromo(
    admin: AuthUser,
    dto: CreatePromoDto,
  ): Promise<PromoCodeView> {
    const values: NewPromo = {
      code: dto.code,
      kind: dto.kind,
      value: dto.value,
      appliesTo: dto.appliesTo ?? 'both',
      firstPaymentOnly: dto.firstPaymentOnly ?? false,
      maxUses: dto.maxUses ?? null,
      expiresAt: dto.expiresAt ? new Date(dto.expiresAt) : null,
      active: dto.active ?? true,
      note: dto.note ?? '',
      createdBy: admin.id,
    };
    this.checkPromoValue(values.kind, values.value);
    const { id } = await this.savePromo(() =>
      this.codes.insertPromo(this.db, values),
    );
    return this.promo(id);
  }

  async updatePromo(id: string, dto: UpdatePromoDto): Promise<PromoCodeView> {
    const current = await this.codes.promoById(this.db, id);
    if (!current)
      throw Errors.notFound('Promo code not found', 'PROMO_NOT_FOUND');
    const set: Partial<NewPromo> = {
      ...(dto.code !== undefined ? { code: dto.code } : {}),
      ...(dto.kind !== undefined ? { kind: dto.kind } : {}),
      ...(dto.value !== undefined ? { value: dto.value } : {}),
      ...(dto.appliesTo !== undefined ? { appliesTo: dto.appliesTo } : {}),
      ...(dto.firstPaymentOnly !== undefined
        ? { firstPaymentOnly: dto.firstPaymentOnly }
        : {}),
      ...(dto.maxUses !== undefined ? { maxUses: dto.maxUses } : {}),
      ...(dto.expiresAt !== undefined
        ? { expiresAt: dto.expiresAt ? new Date(dto.expiresAt) : null }
        : {}),
      ...(dto.active !== undefined ? { active: dto.active } : {}),
      ...(dto.note !== undefined ? { note: dto.note } : {}),
    };
    this.checkPromoValue(set.kind ?? current.kind, set.value ?? current.value);
    if (Object.keys(set).length)
      await this.savePromo(() => this.codes.updatePromo(this.db, id, set));
    return this.promo(id);
  }

  async deletePromo(id: string): Promise<void> {
    if (!(await this.codes.deletePromo(this.db, id)))
      throw Errors.notFound('Promo code not found', 'PROMO_NOT_FOUND');
  }

  private async promo(id: string): Promise<PromoCodeView> {
    const p = await this.codes.promoById(this.db, id);
    if (!p) throw Errors.notFound('Promo code not found', 'PROMO_NOT_FOUND');
    return promoCodeView(p);
  }

  /** The table's checks, in words: percent 1-90, free days up to 366. */
  private checkPromoValue(kind: string, value: number): void {
    if (kind === 'percent' && (value < 1 || value > 90))
      throw Errors.badRequest(
        'A percent code takes 1 to 90% off.',
        'PROMO_VALUE_INVALID',
      );
    if (kind === 'days' && value > 366)
      throw Errors.badRequest(
        'A free-days code gives 366 days at most.',
        'PROMO_VALUE_INVALID',
      );
  }

  private async savePromo<T>(write: () => Promise<T>): Promise<T> {
    try {
      return await write();
    } catch (err) {
      if (isUniqueViolation(err, 'promo_codes_code_key'))
        throw Errors.conflict(
          'There is already a promo code with this code.',
          'PROMO_CODE_TAKEN',
        );
      throw err;
    }
  }

  async codeAttempts(limit: number, cursor: string | undefined) {
    const rows = await this.codes.listAttempts(
      this.db,
      limit,
      cursor ? BigInt(cursor) : undefined,
    );
    const more = rows.length > limit;
    const items = (more ? rows.slice(0, limit) : rows).map((r) => ({
      ...r,
      id: r.id.toString(),
      clubName: r.clubName ?? '',
    }));
    return {
      items,
      nextCursor: more ? items[items.length - 1]!.id : null,
    };
  }

  // ------------------------------------------------------------ referrals

  async referrals(): Promise<ReferralRow[]> {
    return this.payments.adminReferrals(this.db);
  }

  /** Writes a billing event (and its admin log row) and queues billing.event.created. */
  private async recordEvent(
    tx: DbOrTx,
    after: AfterCommit,
    admin: AuthUser,
    e: { clubId: string; kind: string; amountPkr?: number; note: string },
  ) {
    const row = await this.billingEvents.record(
      tx,
      { ...e, actor: admin.id },
      admin.platformRole !== null,
    );
    after.emit('billing.event.created', {
      billingEventId: row.id,
      clubId: row.clubId,
      kind: row.kind,
      amountPkr: row.amountPkr,
      note: row.note,
      actor: row.actor,
    });
    return row;
  }
}
