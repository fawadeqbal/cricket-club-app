import { EventEmitter2 } from '@nestjs/event-emitter';
import { and, eq, sql } from 'drizzle-orm';
import {
  adminActions,
  appSettings,
  billingEvents,
  clubs,
  codeAttempts,
  paymentRequests,
  plans,
  promoCodes,
  subscriptions,
} from '../../src/database/schema/index.js';
import {
  addMember,
  createClub,
  createUser,
  type TestUser,
} from '../support/factories.js';
import { createTestApp, type TestApp } from '../support/test-app.js';

type Seen = { name: string; payload: Record<string, unknown> }[];

/** Records the billing area's domain events. */
function listen(t: TestApp): Seen {
  const seen: Seen = [];
  for (const name of [
    'billing.event.created',
    'billing.payment.decided',
    'billing.referral.rewarded',
    'club.referred',
  ])
    t.get(EventEmitter2).on(name, (payload: Record<string, unknown>) => {
      seen.push({ name, payload });
    });
  return seen;
}

const JPEG = Buffer.from([0xff, 0xd8, 0xff, 0xe0, 1, 2, 3, 4, 5, 6, 7, 8]);

describe('billing: the club side', () => {
  let t: TestApp;
  let seen: Seen;
  let proYear: number;
  let proMonth: number;

  const setCode = (clubId: string, code: string) =>
    t.db.update(clubs).set({ referralCode: code }).where(eq(clubs.id, clubId));

  /** A new owner with a new club, its own invite code, and a promo code made by an admin. */
  async function freshClub(name = 'Islamabad Eagles') {
    const owner = await createUser(t);
    const club = await createClub(t, owner, { name });
    return { owner, club };
  }

  const quote = (u: TestUser, clubId: string, period: string, code?: string) =>
    t.http
      .post(`/v1/clubs/${clubId}/billing/quote`)
      .set(u.auth)
      .send(code === undefined ? { period } : { period, code });

  async function upload(u: TestUser, clubId: string) {
    const res = await t.http
      .post(`/v1/clubs/${clubId}/billing/receipts`)
      .set(u.auth)
      .attach('file', JPEG, { filename: 'r.jpg', contentType: 'image/jpeg' })
      .expect(201);
    return res.body.path as string;
  }

  const pay = (u: TestUser, clubId: string, body: Record<string, unknown>) =>
    t.http
      .post(`/v1/clubs/${clubId}/billing/payments`)
      .set(u.auth)
      .send({ period: 'year', payerName: 'Nadia', ...body });

  beforeAll(async () => {
    t = await createTestApp();
    seen = listen(t);
    const [pro] = await t.db.select().from(plans).where(eq(plans.id, 'pro'));
    proYear = pro!.priceYearPkr;
    proMonth = pro!.priceMonthPkr;
  });
  afterAll(() => t.close());

  describe('plans', () => {
    it('anyone reads the plans, in camelCase', async () => {
      const res = await t.http.get('/v1/plans').expect(200);
      const pro = res.body.find((p: { id: string }) => p.id === 'pro');
      expect(pro).toMatchObject({
        name: 'Pro',
        priceMonthPkr: proMonth,
        priceYearPkr: proYear,
        trialDays: 7,
        graceDays: 3,
        maxMembers: null,
        liveStream: true,
      });
      expect(res.body.map((p: { id: string }) => p.id)).toEqual([
        'free',
        'pro',
      ]);
    });
  });

  describe('quote (legacy quote_pro, pro_quote, best_quote)', () => {
    it('prices the plan with no code, and only for the owner, an admin or the treasurer', async () => {
      const { owner, club } = await freshClub();
      const res = await quote(owner, club.id, 'year', '').expect(200);
      expect(res.body).toEqual({
        period: 'year',
        listPkr: proYear,
        discountPkr: 0,
        amountPkr: proYear,
        code: '',
        kind: 'none',
        promoKind: '',
        days: 0,
        label: '',
        note: '',
      });
      const treasurer = await createUser(t);
      await addMember(t, club.id, 'treasurer', treasurer);
      await quote(treasurer, club.id, 'month').expect(200);

      const member = await createUser(t);
      await addMember(t, club.id, 'member', member);
      const refused = await quote(member, club.id, 'year').expect(403);
      expect(refused.body).toMatchObject({
        code: 'ROLE_NOT_ALLOWED',
        message:
          'Only the club owner, an admin or the treasurer can pay for Pro.',
      });
      const outsider = await createUser(t);
      const out = await quote(outsider, club.id, 'year').expect(403);
      expect(out.body).toMatchObject({
        code: 'NOT_A_MEMBER',
        message:
          'Only the club owner, an admin or the treasurer can pay for Pro.',
      });
      await quote(owner, club.id, 'week').expect(400);
    });

    it('refuses its own invite code, an unknown code, and counts both as wrong codes', async () => {
      const { owner, club } = await freshClub();
      await setCode(club.id, 'EAGLE2345');
      const own = await quote(owner, club.id, 'year', 'eagle2345').expect(422);
      expect(own.body).toMatchObject({
        code: 'REFERRAL_OWN_CODE',
        message: "You can't use your own club's invite code.",
      });
      const unknown = await quote(owner, club.id, 'year', ' nope 123').expect(
        404,
      );
      expect(unknown.body).toMatchObject({
        code: 'CODE_NOT_FOUND',
        message: "That code doesn't exist. Check the spelling.",
      });
      const tries = await t.db
        .select()
        .from(codeAttempts)
        .where(eq(codeAttempts.userId, owner.id));
      expect(tries.map((x) => x.code).sort()).toEqual([
        'EAGLE2345',
        'NOPE 123',
      ]);
      expect(tries.every((x) => x.clubId === club.id)).toBe(true);
    });

    it('applies promo codes: period, active, expiry, first payment, percent and amount', async () => {
      const { owner, club } = await freshClub();
      await t.db.insert(promoCodes).values([
        { code: 'YEARONLY', kind: 'percent', value: 20, appliesTo: 'year' },
        { code: 'OFFCODE', kind: 'amount', value: 500, active: false },
        {
          code: 'OLDCODE',
          kind: 'percent',
          value: 10,
          expiresAt: new Date(Date.now() - 60_000),
        },
        { code: 'TAKE300', kind: 'amount', value: 300 },
        { code: 'TOOMUCH', kind: 'amount', value: 100_000 },
      ]);
      expect(
        (await quote(owner, club.id, 'month', 'YEARONLY').expect(422)).body,
      ).toMatchObject({
        code: 'PROMO_WRONG_PERIOD',
        message: 'This code only works on the yearly plan.',
      });
      expect(
        (await quote(owner, club.id, 'year', 'OFFCODE').expect(422)).body
          .message,
      ).toBe('This code is not active.');
      expect(
        (await quote(owner, club.id, 'year', 'OLDCODE').expect(422)).body
          .message,
      ).toBe('This code has expired.');
      expect(
        (await quote(owner, club.id, 'year', 'TOOMUCH').expect(422)).body
          .message,
      ).toBe("This code can't be used on this plan.");
      const pct = await quote(owner, club.id, 'year', 'yearonly').expect(200);
      expect(pct.body).toMatchObject({
        kind: 'promo',
        promoKind: 'percent',
        code: 'YEARONLY',
        discountPkr: Math.trunc((proYear * 20) / 100),
        amountPkr: proYear - Math.trunc((proYear * 20) / 100),
        label: '20% off',
      });
      const amount = await quote(owner, club.id, 'month', 'TAKE300').expect(
        200,
      );
      expect(amount.body).toMatchObject({
        promoKind: 'amount',
        discountPkr: 300,
        amountPkr: proMonth - 300,
        label: 'PKR 300 off',
      });
    });

    it('stops guessing: after 10 wrong codes in an hour even a good code is refused, the plain price still works', async () => {
      const { owner, club } = await freshClub();
      await t.db
        .insert(promoCodes)
        .values({ code: 'GOODONE', kind: 'percent', value: 10 });
      for (let i = 1; i <= 10; i++)
        await quote(owner, club.id, 'year', `GUESS${i}`).expect(404);
      const res = await quote(owner, club.id, 'year', 'GOODONE').expect(429);
      expect(res.body).toMatchObject({
        code: 'TOO_MANY_CODE_TRIES',
        message: 'Too many wrong codes. Try again in an hour.',
      });
      const [{ n }] = (await t.db
        .select({ n: sql<number>`count(*)::int` })
        .from(codeAttempts)
        .where(eq(codeAttempts.userId, owner.id))) as [{ n: number }];
      expect(n).toBe(11);
      expect(
        (await quote(owner, club.id, 'year', '').expect(200)).body.amountPkr,
      ).toBe(proYear);
    });
  });

  describe('receipts and payments (legacy submit_payment, payment-receipts bucket)', () => {
    it('uploads a receipt into the club folder; managers and admins read it, members cannot', async () => {
      const { owner, club } = await freshClub();
      const treasurer = await createUser(t);
      await addMember(t, club.id, 'treasurer', treasurer);
      const path = await upload(treasurer, club.id);
      expect(path).toMatch(new RegExp(`^${club.id}/[0-9a-f-]{36}\\.jpg$`));
      const name = path.split('/')[1];

      const got = await t.http
        .get(`/v1/clubs/${club.id}/billing/receipts/${name}`)
        .set(owner.auth)
        .buffer(true)
        .expect(200);
      expect(got.headers['content-type']).toBe('image/jpeg');
      expect(got.headers['cache-control']).toBe('private, no-store');
      expect(Buffer.compare(got.body as Buffer, JPEG)).toBe(0);

      const admin = await createUser(t, { platformRole: 'support' });
      await t.http
        .get(`/v1/clubs/${club.id}/billing/receipts/${name}`)
        .set(admin.auth)
        .expect(200);

      const member = await createUser(t);
      await addMember(t, club.id, 'member', member);
      await t.http
        .get(`/v1/clubs/${club.id}/billing/receipts/${name}`)
        .set(member.auth)
        .expect(403);
      await t.http
        .post(`/v1/clubs/${club.id}/billing/receipts`)
        .set(member.auth)
        .attach('file', JPEG, { filename: 'r.jpg', contentType: 'image/jpeg' })
        .expect(403);
      await t.http
        .get(`/v1/clubs/${club.id}/billing/receipts/missing.jpg`)
        .set(owner.auth)
        .expect(404);
    });

    it('refuses an upload without a file or of another type', async () => {
      const { owner, club } = await freshClub();
      const none = await t.http
        .post(`/v1/clubs/${club.id}/billing/receipts`)
        .set(owner.auth)
        .expect(400);
      expect(none.body.code).toBe('RECEIPT_REQUIRED');
      const text = await t.http
        .post(`/v1/clubs/${club.id}/billing/receipts`)
        .set(owner.auth)
        .attach('file', Buffer.from('hello'), {
          filename: 'r.txt',
          contentType: 'text/plain',
        })
        .expect(400);
      expect(text.body.code).toBe('FILE_TYPE_NOT_ALLOWED');
    });

    it('sends a payment: the amount comes from the quote; one at a time; the club sees it', async () => {
      const { owner, club } = await freshClub();
      const path = await upload(owner, club.id);
      seen.length = 0;
      const res = await pay(owner, club.id, {
        period: 'month',
        method: 'Easypaisa',
        payerName: '  Nadia Khan ',
        payerNumber: '0300 1234567',
        receiptPath: path,
      }).expect(201);
      expect(res.body).toMatchObject({
        period: 'month',
        status: 'pending',
        amountPkr: proMonth,
        listPricePkr: proMonth,
        discountPkr: 0,
        code: '',
        method: 'Easypaisa',
        payerName: 'Nadia Khan',
        payerNumber: '0300 1234567',
        receiptPath: path,
        proUntil: null,
      });
      await t.settle();
      expect(seen).toEqual([
        {
          name: 'billing.event.created',
          payload: expect.objectContaining({
            clubId: club.id,
            kind: 'payment_sent',
            amountPkr: proMonth,
            note: 'Pro monthly · Easypaisa · Nadia Khan',
            actor: owner.id,
          }),
        },
      ]);
      // A club owner isn't a platform admin: no admin log row.
      expect(
        await t.db
          .select()
          .from(adminActions)
          .where(eq(adminActions.targetId, club.id)),
      ).toHaveLength(0);

      const again = await pay(owner, club.id, { receiptPath: path }).expect(
        409,
      );
      expect(again.body).toMatchObject({
        code: 'PAYMENT_PENDING',
        message:
          "Your last payment is still being checked. You'll get Pro as soon as it is approved.",
      });
      const list = await t.http
        .get(`/v1/clubs/${club.id}/billing/payments?limit=20`)
        .set(owner.auth)
        .expect(200);
      expect(list.body.items).toHaveLength(1);
      expect(list.body.nextCursor).toBeNull();
      expect(list.body.items[0]).not.toHaveProperty('reviewNotes');
      // Sent payments show from the payments list, not twice in the history.
      const history = await t.http
        .get(`/v1/clubs/${club.id}/billing/history`)
        .set(owner.auth)
        .expect(200);
      expect(history.body).toEqual([]);
    });

    it('checks the payer name, the receipt path and free-days codes', async () => {
      const { owner, club } = await freshClub();
      const path = await upload(owner, club.id);
      const other = await freshClub();
      const otherPath = await upload(other.owner, other.club.id);
      expect(
        (
          await pay(owner, club.id, {
            payerName: ' A ',
            receiptPath: path,
          }).expect(400)
        ).body,
      ).toMatchObject({
        code: 'PAYER_NAME_REQUIRED',
        message: 'Enter the name of the person who paid.',
      });
      expect(
        (await pay(owner, club.id, { receiptPath: '' }).expect(400)).body,
      ).toMatchObject({
        code: 'RECEIPT_REQUIRED',
        message: 'Add a photo of the receipt.',
      });
      await pay(owner, club.id, { receiptPath: otherPath }).expect(400);
      await t.db
        .insert(promoCodes)
        .values({ code: 'DAYS15', kind: 'days', value: 15 });
      expect(
        (
          await pay(owner, club.id, {
            receiptPath: path,
            code: 'days15',
          }).expect(422)
        ).body,
      ).toMatchObject({
        code: 'PROMO_IS_FREE_DAYS',
        message: 'This code gives free days: use it without paying.',
      });
    });

    it('lists payments only to those who manage them (and platform admins); members get an empty list', async () => {
      const { owner, club } = await freshClub();
      await pay(owner, club.id, {
        receiptPath: await upload(owner, club.id),
      }).expect(201);
      const member = await createUser(t);
      await addMember(t, club.id, 'member', member);
      const asMember = await t.http
        .get(`/v1/clubs/${club.id}/billing/payments`)
        .set(member.auth)
        .expect(200);
      expect(asMember.body).toEqual({ items: [], nextCursor: null });
      const admin = await createUser(t, { platformRole: 'billing' });
      const asAdmin = await t.http
        .get(`/v1/clubs/${club.id}/billing/payments`)
        .set(admin.auth)
        .expect(200);
      expect(asAdmin.body.items).toHaveLength(1);
      const outsider = await createUser(t);
      await t.http
        .get(`/v1/clubs/${club.id}/billing/payments`)
        .set(outsider.auth)
        .expect(403);
      await t.db
        .update(clubs)
        .set({ status: 'suspended' })
        .where(eq(clubs.id, club.id));
      const suspended = await t.http
        .get(`/v1/clubs/${club.id}/billing/payments`)
        .set(owner.auth)
        .expect(200);
      expect(suspended.body.items).toEqual([]);
    });

    it('pages through payments with a cursor', async () => {
      const { owner, club } = await freshClub();
      for (const status of ['approved', 'rejected', 'approved'])
        await t.db.insert(paymentRequests).values({
          clubId: club.id,
          period: 'month',
          amountPkr: 999,
          payerName: 'Nadia',
          receiptPath: `${club.id}/x.jpg`,
          status,
        });
      const first = await t.http
        .get(`/v1/clubs/${club.id}/billing/payments?limit=2`)
        .set(owner.auth)
        .expect(200);
      expect(first.body.items).toHaveLength(2);
      const second = await t.http
        .get(
          `/v1/clubs/${club.id}/billing/payments?limit=2&cursor=${first.body.nextCursor}`,
        )
        .set(owner.auth)
        .expect(200);
      expect(second.body.items).toHaveLength(1);
      expect(second.body.nextCursor).toBeNull();
      const ids = [...first.body.items, ...second.body.items].map(
        (p: { id: string }) => p.id,
      );
      expect(new Set(ids).size).toBe(3);
    });
  });

  describe('trial (legacy start_trial)', () => {
    it('starts the one free trial for the Pro plan’s days, once', async () => {
      const { owner, club } = await freshClub();
      seen.length = 0;
      const res = await t.http
        .post(`/v1/clubs/${club.id}/billing/trial`)
        .set(owner.auth)
        .expect(200);
      expect(res.body).toMatchObject({
        clubId: club.id,
        plan: 'free',
        currentPlan: 'pro',
      });
      const ends = new Date(res.body.trialEndsAt).getTime();
      expect(ends).toBeGreaterThan(Date.now() + 6.9 * 86_400_000);
      expect(ends).toBeLessThan(Date.now() + 7.1 * 86_400_000);
      expect(res.body.trialStartedAt).toBeTruthy();
      await t.settle();
      expect(seen.map((e) => [e.name, e.payload.kind, e.payload.note])).toEqual(
        [['billing.event.created', 'trial_started', '7 days']],
      );
      const again = await t.http
        .post(`/v1/clubs/${club.id}/billing/trial`)
        .set(owner.auth)
        .expect(409);
      expect(again.body).toMatchObject({
        code: 'TRIAL_ALREADY_USED',
        message: 'This club has already used its free trial.',
      });
      const history = await t.http
        .get(`/v1/clubs/${club.id}/billing/history`)
        .set(owner.auth)
        .expect(200);
      expect(history.body).toEqual([
        expect.objectContaining({
          kind: 'trial_started',
          note: '7 days',
          amountPkr: 0,
        }),
      ]);
    });

    it('follows the Pro plan’s trial days, refuses a club with Pro, members and suspended clubs', async () => {
      await t.db
        .update(plans)
        .set({ trialDays: 10 })
        .where(eq(plans.id, 'pro'));
      try {
        const { club } = await freshClub();
        const treasurer = await createUser(t);
        await addMember(t, club.id, 'treasurer', treasurer);
        const res = await t.http
          .post(`/v1/clubs/${club.id}/billing/trial`)
          .set(treasurer.auth)
          .expect(200);
        expect(new Date(res.body.trialEndsAt).getTime()).toBeGreaterThan(
          Date.now() + 9.9 * 86_400_000,
        );
        const member = await createUser(t);
        await addMember(t, club.id, 'scorer', member);
        const refused = await t.http
          .post(`/v1/clubs/${club.id}/billing/trial`)
          .set(member.auth)
          .expect(403);
        expect(refused.body.message).toBe(
          'Only the club owner or an admin can start the trial.',
        );
      } finally {
        await t.db
          .update(plans)
          .set({ trialDays: 7 })
          .where(eq(plans.id, 'pro'));
      }
      const pro = await freshClub();
      await t.db
        .update(clubs)
        .set({ plan: 'pro', planExpiresAt: new Date(Date.now() + 86_400_000) })
        .where(eq(clubs.id, pro.club.id));
      expect(
        (
          await t.http
            .post(`/v1/clubs/${pro.club.id}/billing/trial`)
            .set(pro.owner.auth)
            .expect(409)
        ).body,
      ).toMatchObject({
        code: 'ALREADY_PRO',
        message: 'This club already has Pro.',
      });
      const suspended = await freshClub();
      await t.db
        .update(clubs)
        .set({ status: 'suspended' })
        .where(eq(clubs.id, suspended.club.id));
      expect(
        (
          await t.http
            .post(`/v1/clubs/${suspended.club.id}/billing/trial`)
            .set(suspended.owner.auth)
            .expect(403)
        ).body.code,
      ).toBe('CLUB_SUSPENDED');
    });
  });

  describe('free-days codes (legacy redeem_promo_days)', () => {
    it('adds the days after a running trial, once per club, and keeps max uses', async () => {
      const { owner, club } = await freshClub();
      await t.db
        .insert(promoCodes)
        .values({ code: 'FREE30', kind: 'days', value: 30, maxUses: 1 });
      const trialEnds = new Date(Date.now() + 5 * 86_400_000);
      await t.db
        .update(clubs)
        .set({ trialEndsAt: trialEnds, trialStartedAt: new Date() })
        .where(eq(clubs.id, club.id));
      seen.length = 0;
      const res = await t.http
        .post(`/v1/clubs/${club.id}/billing/promo`)
        .set(owner.auth)
        .send({ code: ' free30 ' })
        .expect(200);
      expect(res.body).toMatchObject({ plan: 'pro', currentPlan: 'pro' });
      expect(new Date(res.body.planExpiresAt).getTime()).toBeCloseTo(
        trialEnds.getTime() + 30 * 86_400_000,
        -3,
      );
      await t.settle();
      expect(seen.map((e) => [e.payload.kind, e.payload.note])).toEqual([
        ['promo_days', '30 days free · code FREE30'],
      ]);
      const again = await t.http
        .post(`/v1/clubs/${club.id}/billing/promo`)
        .set(owner.auth)
        .send({ code: 'FREE30' })
        .expect(422);
      expect(again.body.message).toBe('Your club has already used this code.');

      const other = await freshClub();
      const usedUp = await t.http
        .post(`/v1/clubs/${other.club.id}/billing/promo`)
        .set(other.owner.auth)
        .send({ code: 'FREE30' })
        .expect(422);
      expect(usedUp.body).toMatchObject({
        code: 'PROMO_USED_UP',
        message: 'This code has been used up.',
      });
      const history = await t.http
        .get(`/v1/clubs/${club.id}/billing/history`)
        .set(owner.auth)
        .expect(200);
      expect(history.body.map((h: { kind: string }) => h.kind)).toEqual([
        'promo_days',
      ]);
    });

    it('refuses a discount code (and an empty one), and members', async () => {
      const { owner, club } = await freshClub();
      await t.db
        .insert(promoCodes)
        .values({ code: 'TENOFF', kind: 'percent', value: 10 });
      for (const code of ['TENOFF', ''])
        expect(
          (
            await t.http
              .post(`/v1/clubs/${club.id}/billing/promo`)
              .set(owner.auth)
              .send({ code })
              .expect(422)
          ).body,
        ).toMatchObject({
          code: 'PROMO_IS_DISCOUNT',
          message: 'This code is a discount: choose a plan and pay with it.',
        });
      const member = await createUser(t);
      await addMember(t, club.id, 'member', member);
      expect(
        (
          await t.http
            .post(`/v1/clubs/${club.id}/billing/promo`)
            .set(member.auth)
            .send({ code: 'TENOFF' })
            .expect(403)
        ).body.message,
      ).toBe('Only the club owner, an admin or the treasurer can use a code.');
    });
  });

  describe('signup codes (legacy check_signup_code)', () => {
    it('says what a code is: an invite, a promo code or a join code', async () => {
      const lionsOwner = await createUser(t);
      const lions = await createClub(t, lionsOwner, { name: 'Lahore Lions' });
      await t.db
        .update(clubs)
        .set({ referralCode: 'LAHOR7KQM', city: 'Lahore' })
        .where(eq(clubs.id, lions.id));
      await t.db
        .insert(promoCodes)
        .values({ code: 'EID5', kind: 'percent', value: 5 });
      const someone = await createUser(t);
      const check = (u: TestUser, code: string) =>
        t.http.post('/v1/signup-codes/check').set(u.auth).send({ code });

      expect((await check(someone, 'lahor7kqm').expect(200)).body).toEqual({
        kind: 'referral',
        code: 'LAHOR7KQM',
        club: 'Lahore Lions',
        city: 'Lahore',
        discountPct: 10,
      });
      expect((await check(someone, 'eid5').expect(200)).body).toEqual({
        kind: 'promo',
        code: 'EID5',
      });
      expect(
        (await check(someone, lions.inviteCode.toLowerCase()).expect(200)).body,
      ).toEqual({ kind: 'join', code: lions.inviteCode, club: 'Lahore Lions' });
      expect((await check(someone, 'NOPE99').expect(404)).body).toMatchObject({
        code: 'CODE_NOT_FOUND',
        message: "That code doesn't exist. Check the spelling.",
      });
      expect((await check(someone, '  ').expect(400)).body).toMatchObject({
        code: 'CODE_REQUIRED',
        message: 'Type the code.',
      });
      // The Lions owner can't use the Lions code for a new club.
      expect(
        (await check(lionsOwner, 'LAHOR7KQM').expect(422)).body,
      ).toMatchObject({
        code: 'REFERRAL_SAME_PEOPLE',
        message:
          'Invite codes only work between different clubs, not clubs run by the same people.',
      });
      // Only the wrong ones count (not the empty one).
      const tries = await t.db
        .select()
        .from(codeAttempts)
        .where(eq(codeAttempts.userId, someone.id));
      expect(tries.map((x) => [x.code, x.clubId])).toEqual([['NOPE99', null]]);

      await t.db.update(appSettings).set({ referralsOn: false });
      try {
        expect(
          (await check(someone, 'LAHOR7KQM').expect(422)).body.message,
        ).toBe('Invite codes are switched off right now.');
      } finally {
        await t.db.update(appSettings).set({ referralsOn: true });
      }
      await t.http
        .post('/v1/signup-codes/check')
        .send({ code: 'EID5' })
        .expect(401);
    });

    it('refuses codes after 10 wrong ones in an hour', async () => {
      const u = await createUser(t);
      await t.db.insert(codeAttempts).values(
        Array.from({ length: 10 }, (_, i) => ({
          userId: u.id,
          code: `X${i}`,
        })),
      );
      const res = await t.http
        .post('/v1/signup-codes/check')
        .set(u.auth)
        .send({ code: 'ANY' })
        .expect(429);
      expect(res.body.code).toBe('TOO_MANY_CODE_TRIES');
    });
  });

  describe('subscriptions and the plan', () => {
    it('shows store subscriptions to the owner and platform admins only', async () => {
      const { owner, club } = await freshClub();
      await t.db.insert(subscriptions).values({
        clubId: club.id,
        store: 'google_play',
        productId: 'pro_yearly',
        purchaseToken: 'secret-token',
        status: 'active',
      });
      const res = await t.http
        .get(`/v1/clubs/${club.id}/billing/subscription`)
        .set(owner.auth)
        .expect(200);
      expect(res.body).toEqual([
        expect.objectContaining({
          store: 'google_play',
          productId: 'pro_yearly',
          status: 'active',
        }),
      ]);
      expect(res.body[0]).not.toHaveProperty('purchaseToken');
      const admin = await createUser(t);
      await addMember(t, club.id, 'admin', admin);
      await t.http
        .get(`/v1/clubs/${club.id}/billing/subscription`)
        .set(admin.auth)
        .expect(403);
      const support = await createUser(t, { platformRole: 'support' });
      await t.http
        .get(`/v1/clubs/${club.id}/billing/subscription`)
        .set(support.auth)
        .expect(200);
    });

    it('tells any member the plan the club gets now', async () => {
      const { club } = await freshClub();
      const supporter = await createUser(t);
      await addMember(t, club.id, 'supporter', supporter);
      const res = await t.http
        .get(`/v1/clubs/${club.id}/billing/plan`)
        .set(supporter.auth)
        .expect(200);
      expect(res.body).toMatchObject({
        clubId: club.id,
        plan: 'free',
        currentPlan: 'free',
        trialEndsAt: null,
      });
      const outsider = await createUser(t);
      await t.http
        .get(`/v1/clubs/${club.id}/billing/plan`)
        .set(outsider.auth)
        .expect(403);
    });

    it('keeps Pro during the grace days and while a renewal is checked (legacy club_plan)', async () => {
      const { owner, club } = await freshClub();
      const plan = async () =>
        (
          await t.http
            .get(`/v1/clubs/${club.id}/billing/plan`)
            .set(owner.auth)
            .expect(200)
        ).body.currentPlan;
      const ended = (days: number) =>
        t.db
          .update(clubs)
          .set({
            plan: 'pro',
            planExpiresAt: new Date(Date.now() - days * 86_400_000),
          })
          .where(eq(clubs.id, club.id));
      await ended(2);
      expect(await plan()).toBe('pro');
      await ended(4);
      expect(await plan()).toBe('free');
      await t.db.insert(paymentRequests).values({
        clubId: club.id,
        period: 'month',
        amountPkr: 999,
        payerName: 'Kamran',
        receiptPath: `${club.id}/x.jpg`,
      });
      expect(await plan()).toBe('pro');
      await ended(20);
      expect(await plan()).toBe('free');
      await t.db
        .delete(paymentRequests)
        .where(eq(paymentRequests.clubId, club.id));
      await t.db.update(plans).set({ graceDays: 0 }).where(eq(plans.id, 'pro'));
      try {
        await t.db
          .update(clubs)
          .set({ planExpiresAt: new Date(Date.now() - 3_600_000) })
          .where(eq(clubs.id, club.id));
        expect(await plan()).toBe('free');
      } finally {
        await t.db
          .update(plans)
          .set({ graceDays: 3 })
          .where(eq(plans.id, 'pro'));
      }
    });
  });

  it('writes nothing to the admin log for club people, but does for a platform admin acting in their club', async () => {
    const admin = await createUser(t, { platformRole: 'billing' });
    const club = await createClub(t, admin, { name: 'Admin Own XI' });
    await t.http
      .post(`/v1/clubs/${club.id}/billing/trial`)
      .set(admin.auth)
      .expect(200);
    const rows = await t.db
      .select()
      .from(adminActions)
      .where(
        and(
          eq(adminActions.targetId, club.id),
          eq(adminActions.action, 'billing.trial_started'),
        ),
      );
    expect(rows).toEqual([
      expect.objectContaining({
        actor: admin.id,
        targetType: 'club',
        targetName: 'Admin Own XI',
        summary: '7 days',
      }),
    ]);
    const events = await t.db
      .select()
      .from(billingEvents)
      .where(eq(billingEvents.clubId, club.id));
    expect(events).toHaveLength(1);
  });
});
