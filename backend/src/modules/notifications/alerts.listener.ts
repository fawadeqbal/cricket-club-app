import { Injectable } from '@nestjs/common';
import { OnEvent } from '@nestjs/event-emitter';
import type { DomainEventMap } from '../../infra/events/domain-events.js';
import { NotifyService } from '../../infra/notify/notify.service.js';
import type { ClubRole } from '../access/permissions.js';
import { AlertsRepository } from './alerts.repository.js';
import { day, rs, sqlTrim } from './format.js';

/** Who hears about money and the plan: the people who run the club. */
const MANAGERS: readonly ClubRole[] = ['owner', 'admin', 'treasurer'];

/**
 * Alerts made from what happens in a club: the legacy notify_private.on_*
 * triggers, now listeners on the domain events other areas emit after their
 * transaction commits. Each loads the current rows by id and keeps the
 * trigger's conditions, words (English and Urdu), audience and once-only key.
 * A failing listener is logged and never affects the change itself.
 */
@Injectable()
export class AlertsListener {
  constructor(
    private readonly repo: AlertsRepository,
    private readonly notify: NotifyService,
  ) {}

  /** Someone joins the club or claims their member row: owners and admins (legacy on_member). */
  @OnEvent('club.member.linked')
  async onMemberLinked(e: DomainEventMap['club.member.linked']): Promise<void> {
    if (!e.profileId || e.previousProfileId === e.profileId) return;
    const m = await this.repo.member(e.memberId);
    if (!m || m.status !== 'active') return;
    await this.notify.toClub(
      m.clubId,
      {
        kind: 'member_joined',
        title: `${m.name} joined ${m.clubName}`,
        body: 'Tap to see the members.',
        titleUr: `${m.name} نے ${m.clubName} جوائن کر لیا`,
        bodyUr: 'ممبرز دیکھنے کے لیے ٹیپ کریں۔',
        link: `member:${m.id}`,
        key: `join:${m.id}`,
      },
      { roles: ['owner', 'admin'], except: e.profileId },
    );
  }

  /**
   * Money in: owners, admins and treasurers (not whoever entered it), and the
   * member who paid when they have an account (legacy on_transaction).
   */
  @OnEvent('money.transaction.created')
  async onTransaction(
    e: DomainEventMap['money.transaction.created'],
  ): Promise<void> {
    const tx = await this.repo.transaction(e.transactionId);
    if (!tx || tx.direction !== 'in' || tx.status !== 'active' || !tx.recent)
      return;
    const who = tx.partyName || 'Someone';
    const amount = rs(tx.amountPkr);
    const link = `entry:${tx.id}`;
    const key = `tx:${tx.id}`;
    await this.notify.toClub(
      tx.clubId,
      {
        kind: 'payment',
        title: `${who} paid ${amount}`,
        body: tx.category,
        titleUr: `${who} نے ${amount} جمع کروائے`,
        bodyUr: tx.category,
        link,
        key,
      },
      { roles: MANAGERS, except: tx.createdBy },
    );
    if (tx.memberId && tx.payer && tx.payer !== tx.createdBy)
      await this.notify.send({
        userId: tx.payer,
        clubId: tx.clubId,
        kind: 'payment',
        title: `Your payment of ${amount} is recorded`,
        body: tx.category,
        titleUr: `آپ کی ${amount} کی ادائیگی درج ہو گئی`,
        bodyUr: tx.category,
        link,
        key,
      });
  }

  /** A match goes live, and its result: the whole club, not the scorer (legacy on_match). */
  @OnEvent('match.changed')
  async onMatch(e: DomainEventMap['match.changed']): Promise<void> {
    const m = await this.repo.match(e.matchId);
    if (!m || !m.recent) return;
    const vs = `${m.teamA} vs ${m.teamB}`;
    if (
      e.status === 'live' &&
      m.scoredByUs &&
      (e.created || e.previousStatus !== 'live')
    )
      await this.notify.toClub(
        m.clubId,
        {
          kind: 'match_live',
          title: `${vs} is live`,
          body: 'Follow it ball by ball.',
          titleUr: `${vs} لائیو ہے`,
          bodyUr: 'ہر گیند کا اسکور دیکھیں۔',
          link: `match:${m.id}`,
          key: `live:${m.id}`,
        },
        { except: m.scorerId },
      );
    if (
      e.status === 'completed' &&
      (e.result ?? '') !== '' &&
      (e.created ||
        e.previousStatus !== 'completed' ||
        (e.previousResult ?? '') === '')
    )
      await this.notify.toClub(
        m.clubId,
        {
          kind: 'match_result',
          title: e.result,
          body: `${vs} · tap for the scorecard`,
          titleUr: e.result,
          bodyUr: `${vs} · اسکور کارڈ کے لیے ٹیپ کریں`,
          link: `match:${m.id}`,
          key: `result:${m.id}`,
        },
        { except: m.scorerId },
      );
  }

  /** The plan changed or the trial got more days (legacy on_billing). */
  @OnEvent('billing.event.created')
  async onBilling(e: DomainEventMap['billing.event.created']): Promise<void> {
    if (e.kind !== 'plan_changed' && e.kind !== 'trial_extended') return;
    const c = await this.repo.club(e.clubId);
    if (!c) return;
    const key = `bill:${e.billingEventId}`;
    if (e.kind === 'plan_changed' && c.plan === 'pro') {
      const until = c.planExpiresAt ? day(c.planExpiresAt) : null;
      await this.notify.toClub(
        c.id,
        {
          kind: 'plan_changed',
          title: 'Your club is on Pro',
          body: until
            ? `Pro until ${until}. Live streaming, reports and stats are on.`
            : 'Live streaming, reports and stats are on.',
          titleUr: 'آپ کا کلب Pro پر ہے',
          bodyUr: until
            ? `Pro ${until} تک۔ لائیو اسٹریمنگ، رپورٹس اور اسٹیٹس چالو ہیں۔`
            : 'لائیو اسٹریمنگ، رپورٹس اور اسٹیٹس چالو ہیں۔',
          link: 'pro',
          key,
          data: { plan: 'pro' },
        },
        { roles: MANAGERS },
      );
    } else if (e.kind === 'plan_changed') {
      await this.notify.toClub(
        c.id,
        {
          kind: 'plan_changed',
          title: 'Your club is on the Free plan',
          body: 'Live streaming, reports and stats need Pro.',
          titleUr: 'آپ کا کلب Free پلان پر ہے',
          bodyUr: 'لائیو اسٹریمنگ، رپورٹس اور اسٹیٹس کے لیے Pro چاہیے۔',
          link: 'pro',
          key,
          data: { plan: 'free' },
        },
        { roles: MANAGERS },
      );
    } else if (c.trialActive && c.trialEndsAt) {
      const ends = day(c.trialEndsAt);
      await this.notify.toClub(
        c.id,
        {
          kind: 'trial_extended',
          title: 'More days of your Pro trial',
          body: `Your trial now ends on ${ends}.`,
          titleUr: 'آپ کے Pro ٹرائل میں مزید دن',
          bodyUr: `آپ کا ٹرائل اب ${ends} کو ختم ہوگا۔`,
          link: 'pro',
          key,
        },
        { roles: MANAGERS },
      );
    }
  }

  /** A Pro payment was approved or not (legacy on_payment_decided). */
  @OnEvent('billing.payment.decided')
  async onPaymentDecided(
    e: DomainEventMap['billing.payment.decided'],
  ): Promise<void> {
    if (e.previousStatus !== 'pending' || e.status === e.previousStatus) return;
    if (e.status !== 'approved' && e.status !== 'rejected') return;
    const p = await this.repo.paymentRequest(e.paymentRequestId);
    if (!p) return;
    const key = `payreq:${p.id}`;
    if (e.status === 'approved') {
      const amount = rs(p.amountPkr);
      const until = p.proUntil ? day(p.proUntil) : null;
      await this.notify.toClub(
        p.clubId,
        {
          kind: 'payment_approved',
          title: 'Payment approved, Pro is on',
          body: `Thank you! ${amount} received.${until ? ` Pro until ${until}.` : ''}`,
          titleUr: 'ادائیگی منظور، Pro چالو ہے',
          bodyUr: `شکریہ! ${amount} موصول ہو گئے۔${until ? ` Pro ${until} تک۔` : ''}`,
          link: 'pro',
          key,
        },
        { roles: MANAGERS },
      );
    } else {
      const why = sqlTrim(p.rejectReason);
      await this.notify.toClub(
        p.clubId,
        {
          kind: 'payment_rejected',
          title: 'Your payment could not be confirmed',
          body: `${why ? `${why} ` : ''}Check the details and send it again.`,
          titleUr: 'آپ کی ادائیگی کی تصدیق نہیں ہو سکی',
          bodyUr: `${why ? `${why} ` : ''}تفصیل دیکھ کر دوبارہ بھیجیں۔`,
          link: 'pro',
          key,
        },
        { roles: MANAGERS },
      );
    }
  }

  /** The club was paused or turned back on (legacy on_club_status). */
  @OnEvent('club.status.changed')
  async onClubStatus(e: DomainEventMap['club.status.changed']): Promise<void> {
    if (e.status === e.previousStatus) return;
    if (e.status !== 'suspended' && e.status !== 'active') return;
    const c = await this.repo.club(e.clubId);
    if (!c) return;
    if (e.status === 'suspended') {
      const why = sqlTrim(e.reason ?? c.suspendedReason);
      await this.notify.toClub(
        c.id,
        {
          kind: 'club_status',
          title: `${c.name} is paused`,
          body: `${why ? `${why} ` : ''}Contact support to turn it back on.`,
          titleUr: `${c.name} روک دیا گیا ہے`,
          bodyUr: `${why ? `${why} ` : ''}دوبارہ چالو کرنے کے لیے سپورٹ سے رابطہ کریں۔`,
          link: '',
          data: { status: 'suspended' },
        },
        { roles: MANAGERS },
      );
    } else {
      await this.notify.toClub(
        c.id,
        {
          kind: 'club_status',
          title: `${c.name} is active again`,
          body: 'Everything is back on.',
          titleUr: `${c.name} دوبارہ چالو ہے`,
          bodyUr: 'سب کچھ پھر سے چالو ہے۔',
          link: '',
          data: { status: 'active' },
        },
        { roles: MANAGERS },
      );
    }
  }

  /** A new club signed up with this club's invite code (legacy on_referred). */
  @OnEvent('club.referred')
  async onReferred(e: DomainEventMap['club.referred']): Promise<void> {
    if (!e.referredBy || e.previousReferredBy) return;
    const c = await this.repo.club(e.clubId);
    if (!c) return;
    await this.notify.toClub(
      e.referredBy,
      {
        kind: 'invite_used',
        title: `${c.name} used your invite code`,
        body: 'You get free days of Pro when they pay for Pro.',
        titleUr: `${c.name} نے آپ کا انوائٹ کوڈ استعمال کیا`,
        bodyUr: 'جب وہ Pro لیں گے تو آپ کو مفت Pro دن ملیں گے۔',
        link: 'invite',
        key: `referred:${c.id}`,
      },
      { roles: MANAGERS },
    );
  }

  /** An invite reward landed: the club that invited (legacy on_reward). */
  @OnEvent('billing.referral.rewarded')
  async onReward(
    e: DomainEventMap['billing.referral.rewarded'],
  ): Promise<void> {
    const r = await this.repo.reward(e.rewardId);
    if (!r) return;
    await this.notify.toClub(
      r.referrerClubId,
      {
        kind: 'pro_reward',
        title: `${r.days} free days of Pro added`,
        body: `${r.friend ?? 'A club'} joined Pro with your invite code.`,
        titleUr: `${r.days} دن کا مفت Pro شامل`,
        bodyUr: `${r.friend ?? 'ایک کلب'} نے آپ کے انوائٹ کوڈ سے Pro لیا۔`,
        link: 'invite',
        key: `reward:${r.referredClubId}`,
      },
      { roles: MANAGERS },
    );
  }
}
