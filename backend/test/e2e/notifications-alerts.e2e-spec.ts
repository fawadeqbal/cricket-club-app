import { randomUUID } from 'node:crypto';
import { and, asc, eq, like } from 'drizzle-orm';
import {
  clubMembers,
  clubs,
  matches,
  notifications,
  notifySent,
  paymentRequests,
  profiles,
  referralRewards,
  transactions,
} from '../../src/database/schema/index.js';
import type { DomainEventMap } from '../../src/infra/events/domain-events.js';
import { DomainEvents } from '../../src/infra/events/domain-events.service.js';
import { FcmClient } from '../../src/modules/notifications/fcm.client.js';
import { day, pkTime } from '../../src/modules/notifications/format.js';
import { NotificationsJobs } from '../../src/modules/notifications/notifications.jobs.js';
import { SweepService } from '../../src/modules/notifications/sweep.service.js';
import {
  addMember,
  createClub,
  createUser,
  makeLive,
  type TestUser,
} from '../support/factories.js';
import { createTestApp, type TestApp } from '../support/test-app.js';

const MINUTE = 60_000;
const HOUR = 60 * MINUTE;
const DAY = 24 * HOUR;

/**
 * Alerts made from what happens in a club (legacy notify_private.on_* triggers
 * and notify_private.sweep), ported from supabase/tests/notifications_test.sql
 * and admin_alerts_test.sql. Other areas emit the domain events after their
 * writes; here the rows are arranged directly and the events emitted by hand.
 */
describe('notifications: alerts from club events, and the sweep', () => {
  let t: TestApp;

  beforeAll(async () => {
    // No Firebase: alerts are written, nothing is pushed.
    t = await createTestApp({
      configure: (b) =>
        b
          .overrideProvider(FcmClient)
          .useValue({ configured: false, send: vi.fn() }),
    });
  });
  afterAll(() => t.close());

  async function emit<K extends keyof DomainEventMap>(
    name: K,
    payload: DomainEventMap[K],
  ) {
    t.get(DomainEvents).emit(name, payload);
    await t.settle();
  }

  async function inbox(user: TestUser, kind?: string) {
    return t.db
      .select()
      .from(notifications)
      .where(
        and(
          eq(notifications.userId, user.id),
          kind ? eq(notifications.kind, kind) : undefined,
        ),
      )
      .orderBy(asc(notifications.createdAt), asc(notifications.title));
  }

  async function urdu(user: TestUser) {
    await t.db
      .update(profiles)
      .set({ language: 'ur' })
      .where(eq(profiles.id, user.id));
  }

  /**
   * The Lahore Lions: Kamran owns it, Bilal is an admin, Usman the treasurer
   * (reads Urdu), Ali a plain member with an account (reads Urdu).
   */
  async function lions(name = 'Lahore Lions') {
    const owner = await createUser(t, { name: 'Kamran' });
    const club = await createClub(t, owner, { name });
    const admin = await createUser(t, { name: 'Bilal' });
    await addMember(t, club.id, 'admin', admin, 'Bilal Ahmed');
    const treasurer = await createUser(t, { name: 'Usman' });
    await urdu(treasurer);
    await addMember(t, club.id, 'treasurer', treasurer, 'Usman Tariq');
    const ali = await createUser(t, { name: 'Ali' });
    await urdu(ali);
    const aliMember = await addMember(t, club.id, 'member', ali, 'Ali Khan');
    return { club, owner, admin, treasurer, ali, aliMember };
  }

  describe('members', () => {
    it('someone joins: owners and admins hear it once, not the one who joined', async () => {
      const { club, owner, admin, treasurer } = await lions();
      const sana = await createUser(t, { name: 'Sana' });
      const m = await addMember(t, club.id, 'member', sana, 'Sana Malik');
      const e = {
        clubId: club.id,
        memberId: m.id,
        profileId: sana.id,
        previousProfileId: null,
        role: 'member',
      };
      await emit('club.member.linked', e);
      await emit('club.member.linked', e);

      const toOwner = await inbox(owner);
      expect(toOwner).toHaveLength(1);
      expect(toOwner[0]).toMatchObject({
        kind: 'member_joined',
        title: 'Sana Malik joined Lahore Lions',
        body: 'Tap to see the members.',
        link: `member:${m.id}`,
        clubId: club.id,
      });
      expect(await inbox(admin, 'member_joined')).toHaveLength(1);
      expect(await inbox(treasurer, 'member_joined')).toHaveLength(0);
      expect(await inbox(sana)).toHaveLength(0);
    });

    it('nothing when the sign-in did not change, or the member is not active', async () => {
      const { club, owner } = await lions();
      const sana = await createUser(t);
      const m = await addMember(t, club.id, 'member', sana, 'Sana');
      await emit('club.member.linked', {
        clubId: club.id,
        memberId: m.id,
        profileId: sana.id,
        previousProfileId: sana.id,
        role: 'member',
      });
      const gone = await createUser(t);
      const left = await addMember(t, club.id, 'member', gone, 'Left Already');
      await t.db
        .update(clubMembers)
        .set({ status: 'inactive' })
        .where(eq(clubMembers.id, left.id));
      await emit('club.member.linked', {
        clubId: club.id,
        memberId: left.id,
        profileId: gone.id,
        previousProfileId: null,
        role: 'member',
      });
      expect(await inbox(owner)).toHaveLength(0);
    });
  });

  describe('money', () => {
    async function moneyIn(
      clubId: string,
      over: Partial<typeof transactions.$inferInsert> = {},
    ) {
      const [tx] = await t.db
        .insert(transactions)
        .values({
          clubId,
          direction: 'in',
          amountPkr: 1000,
          category: 'Monthly fee',
          partyType: 'member',
          partyName: 'Ali Khan',
          ...over,
        })
        .returning();
      await emit('money.transaction.created', {
        clubId,
        transactionId: tx!.id,
        direction: tx!.direction as 'in' | 'out',
        amountPkr: tx!.amountPkr,
        category: tx!.category,
        memberId: tx!.memberId,
        createdBy: tx!.createdBy,
      });
      return tx!;
    }

    it('money in: managers hear it, not whoever entered it; the member who paid hears it in Urdu', async () => {
      const { club, owner, admin, treasurer, ali, aliMember } = await lions();
      const plain = await createUser(t);
      await addMember(t, club.id, 'member', plain, 'Plain');
      const tx = await moneyIn(club.id, {
        memberId: aliMember.id,
        createdBy: owner.id,
      });

      expect(await inbox(owner, 'payment')).toHaveLength(0);
      expect(await inbox(plain)).toHaveLength(0);
      const [toAdmin] = await inbox(admin, 'payment');
      expect(toAdmin).toMatchObject({
        title: 'Ali Khan paid Rs 1,000',
        body: 'Monthly fee',
        link: `entry:${tx.id}`,
        clubId: club.id,
      });
      const [toTreasurer] = await inbox(treasurer, 'payment');
      expect(toTreasurer!.title).toBe('Ali Khan نے Rs 1,000 جمع کروائے');
      const toAli = await inbox(ali, 'payment');
      expect(toAli).toHaveLength(1);
      expect(toAli[0]!.title).toBe('آپ کی Rs 1,000 کی ادائیگی درج ہو گئی');
      expect(toAli[0]!.title).toContain('Rs 1,000');
      expect(toAli[0]!.title).toContain('ادائیگی');

      // The same entry again (a retried event) tells nobody twice.
      await emit('money.transaction.created', {
        clubId: club.id,
        transactionId: tx.id,
        direction: 'in',
        amountPkr: 1000,
        category: 'Monthly fee',
        memberId: aliMember.id,
        createdBy: owner.id,
      });
      expect(await inbox(admin, 'payment')).toHaveLength(1);
      expect(await inbox(ali, 'payment')).toHaveLength(1);
    });

    it('a member who entered their own payment is told once, as a manager would not be', async () => {
      const { club, owner, treasurer, aliMember, ali } = await lions();
      await moneyIn(club.id, {
        memberId: aliMember.id,
        createdBy: ali.id,
        partyName: '',
        amountPkr: 1234567,
      });
      expect(await inbox(ali)).toHaveLength(0);
      const [toOwner] = await inbox(owner, 'payment');
      expect(toOwner!.title).toBe('Someone paid Rs 1,234,567');
      expect(await inbox(treasurer, 'payment')).toHaveLength(1);
    });

    it('money out, a voided entry, or one dated over a week ago tells nobody', async () => {
      const { club, admin, aliMember } = await lions();
      await moneyIn(club.id, { direction: 'out', category: 'Balls' });
      await moneyIn(club.id, { memberId: aliMember.id, status: 'void' });
      const old = new Date(Date.now() - 8 * DAY).toISOString().slice(0, 10);
      await moneyIn(club.id, { memberId: aliMember.id, date: old });
      expect(await inbox(admin)).toHaveLength(0);
    });
  });

  describe('matches', () => {
    async function match(
      clubId: string,
      over: Partial<typeof matches.$inferInsert> = {},
    ) {
      const [m] = await t.db
        .insert(matches)
        .values({
          clubId,
          teamA: 'Lions',
          teamB: 'Tigers',
          status: 'upcoming',
          ...over,
        })
        .returning();
      return m!;
    }
    const changed = (
      m: { id: string; clubId: string },
      e: Partial<DomainEventMap['match.changed']>,
    ): DomainEventMap['match.changed'] => ({
      matchId: m.id,
      clubId: m.clubId,
      created: false,
      status: 'live',
      previousStatus: 'upcoming',
      result: '',
      previousResult: '',
      ...e,
    });

    it('a match goes live, then finishes: the club hears once each, not the scorer', async () => {
      const { club, owner, treasurer, ali } = await lions();
      const m = await match(club.id, {
        scorerId: ali.id,
        startsAt: new Date(),
      });
      await t.db
        .update(matches)
        .set({ status: 'live' })
        .where(eq(matches.id, m.id));
      await emit('match.changed', changed(m, {}));
      await emit('match.changed', changed(m, { previousStatus: 'live' }));
      const live = await inbox(owner, 'match_live');
      expect(live).toHaveLength(1);
      expect(live[0]).toMatchObject({
        title: 'Lions vs Tigers is live',
        body: 'Follow it ball by ball.',
        link: `match:${m.id}`,
      });
      expect(await inbox(ali, 'match_live')).toHaveLength(0);
      expect((await inbox(treasurer, 'match_live'))[0]!.title).toBe(
        'Lions vs Tigers لائیو ہے',
      );

      await t.db
        .update(matches)
        .set({ status: 'completed', result: 'Lions won by 23 runs' })
        .where(eq(matches.id, m.id));
      await emit(
        'match.changed',
        changed(m, {
          status: 'completed',
          previousStatus: 'live',
          result: 'Lions won by 23 runs',
        }),
      );
      // A small edit to the result afterwards is not a new result.
      await emit(
        'match.changed',
        changed(m, {
          status: 'completed',
          previousStatus: 'completed',
          result: 'Lions won by 23 runs ',
          previousResult: 'Lions won by 23 runs',
        }),
      );
      const result = await inbox(owner, 'match_result');
      expect(result).toHaveLength(1);
      expect(result[0]).toMatchObject({
        title: 'Lions won by 23 runs',
        body: 'Lions vs Tigers · tap for the scorecard',
        link: `match:${m.id}`,
        clubId: club.id,
      });
      expect((await inbox(treasurer, 'match_result'))[0]!.body).toBe(
        'Lions vs Tigers · اسکور کارڈ کے لیے ٹیپ کریں',
      );
      expect(await inbox(ali, 'match_result')).toHaveLength(0);
    });

    it('a result filled in later on a completed match goes out', async () => {
      const { club, owner } = await lions();
      const m = await match(club.id, { status: 'completed' });
      await emit(
        'match.changed',
        changed(m, { status: 'completed', previousStatus: 'completed' }),
      );
      expect(await inbox(owner)).toHaveLength(0);
      await emit(
        'match.changed',
        changed(m, {
          status: 'completed',
          previousStatus: 'completed',
          result: 'Tigers won by 4 wickets',
          previousResult: '',
        }),
      );
      expect((await inbox(owner, 'match_result'))[0]!.title).toBe(
        'Tigers won by 4 wickets',
      );
    });

    it('no live alert for a match scored elsewhere, and nothing for a match over two days old', async () => {
      const { club, owner } = await lions();
      const elsewhere = await match(club.id, {
        scoredByUs: false,
        status: 'live',
      });
      await emit(
        'match.changed',
        changed(elsewhere, { created: true, previousStatus: null }),
      );
      const old = await match(club.id, {
        startsAt: new Date(Date.now() - 3 * DAY),
        status: 'completed',
      });
      await emit(
        'match.changed',
        changed(old, {
          status: 'completed',
          previousStatus: 'live',
          result: 'Lions won',
        }),
      );
      expect(await inbox(owner)).toHaveLength(0);
    });
  });

  describe('billing', () => {
    it('the plan changes: managers hear it (Urdu for Urdu speakers), not plain members or outsiders', async () => {
      const { club, owner, treasurer, ali } = await lions();
      const outsider = await createUser(t, { platformRole: 'billing' });
      await emit('billing.event.created', {
        billingEventId: randomUUID(),
        clubId: club.id,
        kind: 'plan_changed',
        amountPkr: 0,
        note: 'Stopped paying',
        actor: outsider.id,
      });
      const [free] = await inbox(owner, 'plan_changed');
      expect(free).toMatchObject({
        title: 'Your club is on the Free plan',
        body: 'Live streaming, reports and stats need Pro.',
        link: 'pro',
        clubId: club.id,
        data: { plan: 'free' },
      });
      expect((await inbox(treasurer, 'plan_changed'))[0]!.title).toBe(
        'آپ کا کلب Free پلان پر ہے',
      );
      expect(await inbox(ali)).toHaveLength(0);
      expect(await inbox(outsider)).toHaveLength(0);

      const until = new Date('2027-01-08T07:00:00Z'); // 8 Jan 2027, 12:00 in Pakistan
      await t.db
        .update(clubs)
        .set({ plan: 'pro', planExpiresAt: until })
        .where(eq(clubs.id, club.id));
      await emit('billing.event.created', {
        billingEventId: randomUUID(),
        clubId: club.id,
        kind: 'plan_changed',
        amountPkr: 0,
        note: '',
        actor: outsider.id,
      });
      const [pro] = await t.db
        .select()
        .from(notifications)
        .where(
          and(
            eq(notifications.userId, owner.id),
            eq(notifications.title, 'Your club is on Pro'),
          ),
        );
      expect(pro!.body).toBe(
        'Pro until 8 Jan 2027. Live streaming, reports and stats are on.',
      );
      expect(pro!.data).toEqual({ plan: 'pro' });
    });

    it('more trial days are announced with the new end date; other billing events say nothing', async () => {
      const owner = await createUser(t);
      const ends = new Date(Date.now() + 17 * DAY);
      const club = await createClub(t, owner, {
        name: 'Faisalabad Falcons',
        trialEndsAt: ends,
      });
      const e = {
        clubId: club.id,
        amountPkr: 0,
        note: '',
        actor: null,
      };
      await emit('billing.event.created', {
        ...e,
        billingEventId: randomUUID(),
        kind: 'trial_extended',
      });
      await emit('billing.event.created', {
        ...e,
        billingEventId: randomUUID(),
        kind: 'payment',
      });
      await emit('billing.event.created', {
        ...e,
        billingEventId: randomUUID(),
        kind: 'manual_grant',
      });
      const got = await inbox(owner);
      expect(got).toHaveLength(1);
      expect(got[0]).toMatchObject({
        kind: 'trial_extended',
        title: 'More days of your Pro trial',
        body: `Your trial now ends on ${day(ends)}.`,
        link: 'pro',
      });
    });

    it('a payment approved, or rejected with the reason, opens Pro; each said once', async () => {
      const { club, owner, treasurer } = await lions();
      const proUntil = new Date(Date.now() + 30 * DAY);
      const [ok] = await t.db
        .insert(paymentRequests)
        .values({
          clubId: club.id,
          period: 'month',
          amountPkr: 999,
          method: 'JazzCash',
          payerName: 'Kamran',
          receiptPath: `${club.id}/receipt.jpg`,
          status: 'approved',
          proUntil,
        })
        .returning();
      const decided = {
        paymentRequestId: ok!.id,
        clubId: club.id,
        status: 'approved',
        previousStatus: 'pending',
      };
      await emit('billing.payment.decided', decided);
      await emit('billing.payment.decided', decided);
      const approved = await inbox(owner, 'payment_approved');
      expect(approved).toHaveLength(1);
      expect(`${approved[0]!.title} | ${approved[0]!.body}`).toBe(
        `Payment approved, Pro is on | Thank you! Rs 999 received. Pro until ${day(proUntil)}.`,
      );
      expect(approved[0]!.link).toBe('pro');
      expect((await inbox(treasurer, 'payment_approved'))[0]!.title).toBe(
        'ادائیگی منظور، Pro چالو ہے',
      );

      const [no] = await t.db
        .insert(paymentRequests)
        .values({
          clubId: club.id,
          period: 'month',
          amountPkr: 999,
          method: 'JazzCash',
          payerName: 'Kamran',
          receiptPath: `${club.id}/receipt2.jpg`,
          status: 'rejected',
          rejectReason: 'The receipt is not clear.',
        })
        .returning();
      await emit('billing.payment.decided', {
        paymentRequestId: no!.id,
        clubId: club.id,
        status: 'rejected',
        previousStatus: 'pending',
      });
      const [rejected] = await inbox(owner, 'payment_rejected');
      expect(rejected).toMatchObject({
        title: 'Your payment could not be confirmed',
        body: 'The receipt is not clear. Check the details and send it again.',
        link: 'pro',
      });

      // Only a decision on a waiting payment is news.
      await emit('billing.payment.decided', {
        paymentRequestId: no!.id,
        clubId: club.id,
        status: 'approved',
        previousStatus: 'rejected',
      });
      expect(await inbox(owner, 'payment_approved')).toHaveLength(1);
    });

    it('pausing and turning back on are told once each', async () => {
      const owner = await createUser(t);
      const club = await createClub(t, owner, { name: 'Karachi Kings' });
      const plain = await createUser(t);
      await addMember(t, club.id, 'member', plain);
      await t.db
        .update(clubs)
        .set({ status: 'suspended', suspendedReason: 'Unpaid dues.' })
        .where(eq(clubs.id, club.id));
      await emit('club.status.changed', {
        clubId: club.id,
        status: 'suspended',
        previousStatus: 'active',
        reason: 'Unpaid dues.',
      });
      await emit('club.status.changed', {
        clubId: club.id,
        status: 'suspended',
        previousStatus: 'suspended',
        reason: 'Unpaid dues.',
      });
      await t.db
        .update(clubs)
        .set({ status: 'active', suspendedReason: null })
        .where(eq(clubs.id, club.id));
      await emit('club.status.changed', {
        clubId: club.id,
        status: 'active',
        previousStatus: 'suspended',
        reason: null,
      });
      const got = await inbox(owner, 'club_status');
      expect(got.map((n) => `${n.title} | ${n.body}`)).toEqual([
        'Karachi Kings is paused | Unpaid dues. Contact support to turn it back on.',
        'Karachi Kings is active again | Everything is back on.',
      ]);
      expect(got.map((n) => n.data)).toEqual([
        { status: 'suspended' },
        { status: 'active' },
      ]);
      expect(await inbox(plain)).toHaveLength(0);
    });

    it('an invite code used, and the reward for it, reach the club that invited', async () => {
      const { club: lionsClub, owner, treasurer, ali } = await lions();
      const newOwner = await createUser(t);
      const sultans = await createClub(t, newOwner, { name: 'Multan Sultans' });
      await t.db
        .update(clubs)
        .set({ referredBy: lionsClub.id })
        .where(eq(clubs.id, sultans.id));
      const referred = {
        clubId: sultans.id,
        referredBy: lionsClub.id,
        previousReferredBy: null,
      };
      await emit('club.referred', referred);
      await emit('club.referred', referred);
      await emit('club.referred', {
        ...referred,
        previousReferredBy: lionsClub.id,
      });
      const used = await inbox(owner, 'invite_used');
      expect(used).toHaveLength(1);
      expect(used[0]).toMatchObject({
        title: 'Multan Sultans used your invite code',
        body: 'You get free days of Pro when they pay for Pro.',
        link: 'invite',
        clubId: lionsClub.id,
      });
      expect(await inbox(treasurer, 'invite_used')).toHaveLength(1);
      expect(await inbox(ali)).toHaveLength(0);
      expect(await inbox(newOwner)).toHaveLength(0);

      const [reward] = await t.db
        .insert(referralRewards)
        .values({
          referrerClubId: lionsClub.id,
          referredClubId: sultans.id,
          days: 30,
          proUntil: new Date(Date.now() + 60 * DAY),
        })
        .returning();
      await emit('billing.referral.rewarded', {
        rewardId: reward!.id,
        clubId: lionsClub.id,
      });
      await emit('billing.referral.rewarded', {
        rewardId: reward!.id,
        clubId: lionsClub.id,
      });
      const got = await inbox(owner, 'pro_reward');
      expect(got).toHaveLength(1);
      expect(got[0]).toMatchObject({
        title: '30 free days of Pro added',
        body: 'Multan Sultans joined Pro with your invite code.',
        link: 'invite',
      });
      expect((await inbox(treasurer, 'pro_reward'))[0]!.title).toBe(
        '30 دن کا مفت Pro شامل',
      );
    });
  });

  // The sweep runs at fixed moments years ahead, so the rows other tests made
  // (dated around today) never fall in its windows.
  describe('sweep (every 5 minutes)', () => {
    const sweep = (now: Date) => t.get(SweepService).sweep(now);

    it('reminds a day before and an hour before, once each however often it runs', async () => {
      const { club, owner, ali } = await lions();
      const now = new Date('2030-03-10T06:00:00Z'); // 11:00 in Pakistan
      const add = (over: Partial<typeof matches.$inferInsert>) =>
        t.db
          .insert(matches)
          .values({ clubId: club.id, teamA: 'Lions', teamB: 'Eagles', ...over })
          .returning()
          .then((r) => r[0]!);
      const soon = await add({
        startsAt: new Date(now.getTime() + 58 * MINUTE),
        venue: 'Model Town',
      });
      const tomorrow = await add({
        teamB: 'Hawks',
        startsAt: new Date(now.getTime() + 24 * HOUR),
      });
      await add({
        teamB: 'Later',
        startsAt: new Date(now.getTime() + 26 * HOUR),
      });
      await add({
        teamB: 'Between',
        startsAt: new Date(now.getTime() + 3 * HOUR),
      });
      await add({
        teamB: 'Undated',
        startsAt: new Date(now.getTime() + 58 * MINUTE),
        details: { no_date: '1' },
      });
      await add({
        teamB: 'Started',
        status: 'live',
        startsAt: new Date(now.getTime() + 58 * MINUTE),
      });

      await sweep(now);
      await sweep(new Date(now.getTime() + 5 * MINUTE));
      await t.settle();

      const reminders = await inbox(owner, 'match_reminder');
      expect(reminders.map((n) => n.title).sort()).toEqual([
        'Lions vs Eagles starts in 1 hour',
        `Lions vs Hawks tomorrow at ${pkTime(tomorrow.startsAt)}`,
      ]);
      const hour = reminders.find((n) => n.title.endsWith('starts in 1 hour'))!;
      expect(hour).toMatchObject({
        body: '‎11:58 AM‎ at Model Town',
        link: `match:${soon.id}`,
        data: {},
      });
      expect(reminders.find((n) => n.title.includes('tomorrow'))!.body).toBe(
        'Are you playing? Tap to say yes or no.',
      );
      const toAli = await inbox(ali, 'match_reminder');
      expect(toAli.map((n) => n.title).sort()).toEqual([
        'Lions vs Eagles ایک گھنٹے میں شروع',
        `Lions vs Hawks کل ${pkTime(tomorrow.startsAt)} بجے`,
      ]);
      expect(toAli.find((n) => n.title.includes('ایک گھنٹے'))!.body).toBe(
        '‎11:58 AM‎ · Model Town',
      );

      // A match moved to a new time is reminded again.
      await t.db
        .update(matches)
        .set({ startsAt: new Date(now.getTime() + 62 * MINUTE) })
        .where(eq(matches.id, soon.id));
      await sweep(new Date(now.getTime() + 2 * MINUTE));
      expect(await inbox(owner, 'match_reminder')).toHaveLength(3);
    });

    it('in the daytime in Pakistan: Pro ending in 7 days and tomorrow, Pro ended, trial ending in 2 days, to managers only', async () => {
      const make = async (
        name: string,
        set: Partial<typeof clubs.$inferInsert>,
      ) => {
        const owner = await createUser(t);
        const club = await createClub(t, owner, { name });
        await t.db.update(clubs).set(set).where(eq(clubs.id, club.id));
        const plain = await createUser(t);
        await addMember(t, club.id, 'member', plain);
        return { owner, plain, club };
      };
      const day7 = await make('Seven', {
        plan: 'pro',
        planExpiresAt: new Date('2031-05-17T10:00:00Z'),
      });
      const day1 = await make('One', {
        plan: 'pro',
        planExpiresAt: new Date('2031-05-11T05:00:00Z'),
      });
      const ended = await make('Ended', {
        plan: 'pro',
        planExpiresAt: new Date('2031-05-09T12:00:00Z'),
      });
      const trial = await make('Trial', {
        trialStartedAt: new Date('2031-05-01T08:00:00Z'),
        trialEndsAt: new Date('2031-05-12T08:00:00Z'),
      });
      const proOnTrial = await make('Pro on trial', {
        plan: 'pro',
        planExpiresAt: null,
        trialStartedAt: new Date('2031-05-01T08:00:00Z'),
        trialEndsAt: new Date('2031-05-12T08:00:00Z'),
      });

      // 23:00 in Pakistan: nothing about billing at night.
      await sweep(new Date('2031-05-10T18:00:00Z'));
      for (const c of [day7, day1, ended, trial])
        expect(await inbox(c.owner)).toHaveLength(0);

      const noon = new Date('2031-05-10T07:00:00Z'); // 12:00 in Pakistan
      await sweep(noon);
      await sweep(new Date(noon.getTime() + 5 * MINUTE));
      await t.settle();
      expect(
        (await inbox(day7.owner)).map((n) => [n.kind, n.title, n.link]),
      ).toEqual([['pro_ending', 'Pro ends in 7 days', 'pro']]);
      expect(
        (await inbox(day1.owner)).map((n) => [n.kind, n.title, n.body]),
      ).toEqual([
        [
          'pro_ending',
          'Pro ends tomorrow',
          'Renew now and keep every day you have left.',
        ],
      ]);
      expect(
        (await inbox(ended.owner)).map((n) => [n.kind, n.title, n.body]),
      ).toEqual([
        [
          'pro_expired',
          'Pro has ended',
          'Your data is safe. Renew to turn Pro features back on.',
        ],
      ]);
      expect(
        (await inbox(trial.owner)).map((n) => [n.kind, n.title, n.body]),
      ).toEqual([
        [
          'trial_ending',
          'Your Pro trial ends in 2 days',
          'Keep live streaming, reports and stats.',
        ],
      ]);
      expect(await inbox(proOnTrial.owner)).toHaveLength(0);
      for (const c of [day7, day1, ended, trial])
        expect(await inbox(c.plain)).toHaveLength(0);

      const keys = await t.db
        .select()
        .from(notifySent)
        .where(like(notifySent.key, `proend7:${day7.club.id}:%`));
      expect(keys.map((k) => k.key)).toEqual([
        `proend7:${day7.club.id}:2031-05-17:${day7.owner.id}`,
      ]);
    });

    it('the job runs the sweep now, and once-only keys are kept 120 days', async () => {
      const { club, owner } = await lions();
      const [m] = await t.db
        .insert(matches)
        .values({
          clubId: club.id,
          teamA: 'Lions',
          teamB: 'Now',
          startsAt: new Date(Date.now() + 45 * MINUTE),
        })
        .returning();
      await makeLive(t);
      await expect(t.get(NotificationsJobs).sweep()).resolves.toBe(true);
      await t.settle();
      expect((await inbox(owner, 'match_reminder')).map((n) => n.link)).toEqual(
        [`match:${m!.id}`],
      );

      await t.db.insert(notifySent).values([
        { key: 'old-key', at: new Date(Date.now() - 121 * DAY) },
        { key: 'kept-key', at: new Date(Date.now() - 119 * DAY) },
      ]);
      await t.get(NotificationsJobs).sweep();
      const left = (await t.db.select().from(notifySent)).map((k) => k.key);
      expect(left).toContain('kept-key');
      expect(left).not.toContain('old-key');
    });
  });
});
