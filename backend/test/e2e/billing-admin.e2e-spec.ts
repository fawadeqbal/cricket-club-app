import { EventEmitter2 } from '@nestjs/event-emitter';
import { eq, type SQL, sql } from 'drizzle-orm';
import {
  adminActions,
  appSettings,
  billingEvents,
  clubs,
  codeAttempts,
  paymentRequests,
  plans,
  referralRewards,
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

const JPEG = Buffer.from([0xff, 0xd8, 0xff, 0xe0, 9, 8, 7, 6, 5, 4, 3, 2]);

interface Sent {
  id: string;
  amountPkr: number;
  discountPkr: number;
  code: string;
}

describe('billing: the admin side', () => {
  let t: TestApp;
  let seen: Seen;
  /** Platform admins: owner, billing, support; and a signed-in person who is none. */
  let owner: TestUser;
  let billing: TestUser;
  let support: TestUser;
  let nobody: TestUser;
  let proYear: number;
  let proMonth: number;

  const setCode = (clubId: string, code: string) =>
    t.db.update(clubs).set({ referralCode: code }).where(eq(clubs.id, clubId));

  async function freshClub(name: string) {
    const person = await createUser(t);
    const club = await createClub(t, person, { name });
    return { person, club };
  }

  /** Uploads a receipt and sends the payment, as the club app does. */
  async function pay(
    u: TestUser,
    clubId: string,
    body: Record<string, unknown> = {},
  ): Promise<Sent> {
    const up = await t.http
      .post(`/v1/clubs/${clubId}/billing/receipts`)
      .set(u.auth)
      .attach('file', JPEG, { filename: 'r.jpg', contentType: 'image/jpeg' })
      .expect(201);
    const res = await t.http
      .post(`/v1/clubs/${clubId}/billing/payments`)
      .set(u.auth)
      .send({
        period: 'month',
        payerName: 'Nadia',
        receiptPath: up.body.path,
        ...body,
      })
      .expect(201);
    return res.body as Sent;
  }

  const quote = (u: TestUser, clubId: string, period: string, code = '') =>
    t.http
      .post(`/v1/clubs/${clubId}/billing/quote`)
      .set(u.auth)
      .send({ period, code });

  const approve = (u: TestUser, id: string) =>
    t.http.post(`/v1/admin/payments/${id}/approve`).set(u.auth);

  const reject = (u: TestUser, id: string, reason?: string) =>
    t.http
      .post(`/v1/admin/payments/${id}/reject`)
      .set(u.auth)
      .send(reason === undefined ? {} : { reason });

  const clubRow = async (id: string) =>
    (await t.db.select().from(clubs).where(eq(clubs.id, id)))[0]!;

  /** The admin log rows about a club, oldest first. */
  const logOf = (clubId: string) =>
    t.db
      .select()
      .from(adminActions)
      .where(eq(adminActions.targetId, clubId))
      .orderBy(adminActions.id);

  /** Evaluates a boolean in the database (dates compared to the microsecond). */
  async function holds(q: SQL): Promise<boolean> {
    const r = await t.db.execute<{ ok: boolean }>(sql`select (${q}) as ok`);
    return r.rows[0]!.ok;
  }

  const expiresText = async (clubId: string) =>
    (
      await t.db.execute<{ v: string | null }>(
        sql`select plan_expires_at::text as v from clubs where id = ${clubId}`,
      )
    ).rows[0]!.v;

  beforeAll(async () => {
    t = await createTestApp();
    seen = listen(t);
    [owner, billing, support, nobody] = await Promise.all([
      createUser(t, { platformRole: 'owner' }),
      createUser(t, { platformRole: 'billing' }),
      createUser(t, { platformRole: 'support' }),
      createUser(t),
    ]);
    const [pro] = await t.db.select().from(plans).where(eq(plans.id, 'pro'));
    proYear = pro!.priceYearPkr;
    proMonth = pro!.priceMonthPkr;
  });
  afterAll(() => t.close());

  describe('payments to check (legacy admin_decide_payment, payment_requests rules)', () => {
    it('lists every club’s payments to all admins, with one payment and its receipt; others are refused', async () => {
      const { person, club } = await freshClub('Peshawar Zalmi');
      const p = await pay(person, club.id, {
        method: 'JazzCash',
        payerNumber: '0311 2223334',
      });
      const list = await t.http
        .get(`/v1/admin/payments?status=pending&clubId=${club.id}`)
        .set(support.auth)
        .expect(200);
      expect(list.body).toEqual({
        items: [
          expect.objectContaining({
            id: p.id,
            clubId: club.id,
            clubName: 'Peshawar Zalmi',
            status: 'pending',
            period: 'month',
            amountPkr: proMonth,
            method: 'JazzCash',
            payerName: 'Nadia',
            payerNumber: '0311 2223334',
            createdBy: person.id,
            decidedBy: null,
            referrerClubId: null,
            referrerName: '',
            reviewNotes: [],
          }),
        ],
        nextCursor: null,
      });
      const approved = await t.http
        .get(`/v1/admin/payments?status=approved&clubId=${club.id}`)
        .set(support.auth)
        .expect(200);
      expect(approved.body.items).toEqual([]);

      const one = await t.http
        .get(`/v1/admin/payments/${p.id}`)
        .set(billing.auth)
        .expect(200);
      expect(one.body).toMatchObject({ id: p.id, clubName: 'Peshawar Zalmi' });
      const receipt = await t.http
        .get(`/v1/admin/payments/${p.id}/receipt`)
        .set(support.auth)
        .buffer(true)
        .expect(200);
      expect(receipt.headers['content-type']).toBe('image/jpeg');
      expect(receipt.headers['cache-control']).toBe('private, no-store');
      expect(Buffer.compare(receipt.body as Buffer, JPEG)).toBe(0);

      const missing = await t.http
        .get('/v1/admin/payments/00000000-0000-4000-8000-000000000000')
        .set(support.auth)
        .expect(404);
      expect(missing.body.code).toBe('PAYMENT_NOT_FOUND');
      await t.http
        .get('/v1/admin/payments/not-a-uuid')
        .set(support.auth)
        .expect(400);
      await t.http
        .get('/v1/admin/payments?status=lost')
        .set(support.auth)
        .expect(400);

      for (const path of [
        '/v1/admin/payments',
        `/v1/admin/payments/${p.id}`,
        `/v1/admin/payments/${p.id}/receipt`,
      ]) {
        const refused = await t.http.get(path).set(person.auth).expect(403);
        expect(refused.body.code).toBe('PLATFORM_PERMISSION_REQUIRED');
      }
      await t.http.get('/v1/admin/payments').expect(401);
    });

    it('pages through payments, newest first', async () => {
      const { club } = await freshClub('Paging XI');
      for (const status of ['approved', 'rejected', 'pending'])
        await t.db.insert(paymentRequests).values({
          clubId: club.id,
          period: 'month',
          amountPkr: 999,
          payerName: 'Nadia',
          receiptPath: `${club.id}/x.jpg`,
          status,
        });
      const first = await t.http
        .get(`/v1/admin/payments?clubId=${club.id}&limit=2`)
        .set(support.auth)
        .expect(200);
      expect(first.body.items).toHaveLength(2);
      const second = await t.http
        .get(
          `/v1/admin/payments?clubId=${club.id}&limit=2&cursor=${first.body.nextCursor}`,
        )
        .set(support.auth)
        .expect(200);
      expect(second.body).toMatchObject({ nextCursor: null });
      expect(second.body.items).toHaveLength(1);
      expect(
        [...first.body.items, ...second.body.items].map(
          (x: { status: string }) => x.status,
        ),
      ).toEqual(['pending', 'rejected', 'approved']);
    });

    it('approves: a month of Pro from now, with a billing event and an admin log row; only once', async () => {
      const { person, club } = await freshClub('Multan Sultans');
      // A blank method is allowed when paying, and left out of the note.
      const p = await pay(person, club.id, { method: '' });
      seen.length = 0;

      await approve(support, p.id).expect(403);
      const res = await approve(billing, p.id).expect(200);
      expect(res.body).toMatchObject({
        id: p.id,
        status: 'approved',
        decidedBy: billing.id,
      });
      expect(
        await holds(
          sql`(select pro_until from payment_requests where id = ${p.id})
                between (((now() at time zone 'UTC') + interval '1 month') at time zone 'UTC') - interval '1 minute'
                    and ((now() at time zone 'UTC') + interval '1 month') at time zone 'UTC'`,
        ),
      ).toBe(true);
      const c = await clubRow(club.id);
      expect(c.plan).toBe('pro');
      expect(c.planExpiresAt?.toISOString()).toBe(res.body.proUntil);

      const events = await t.db
        .select()
        .from(billingEvents)
        .where(eq(billingEvents.clubId, club.id));
      expect(events.map((e) => [e.kind, e.amountPkr, e.note])).toEqual(
        expect.arrayContaining([
          ['payment_sent', proMonth, 'Pro monthly · Nadia'],
          ['payment', proMonth, 'Pro monthly · Nadia'],
        ]),
      );
      expect(await logOf(club.id)).toEqual([
        expect.objectContaining({
          actor: billing.id,
          action: 'billing.payment',
          targetType: 'club',
          targetName: 'Multan Sultans',
          summary: `Pro monthly · Nadia · PKR ${proMonth}`,
        }),
      ]);
      await t.settle();
      expect(seen).toEqual([
        {
          name: 'billing.payment.decided',
          payload: {
            paymentRequestId: p.id,
            clubId: club.id,
            status: 'approved',
            previousStatus: 'pending',
          },
        },
        {
          name: 'billing.event.created',
          payload: expect.objectContaining({
            clubId: club.id,
            kind: 'payment',
            amountPkr: proMonth,
            actor: billing.id,
          }),
        },
      ]);

      const twice = await approve(billing, p.id).expect(409);
      expect(twice.body).toMatchObject({
        code: 'PAYMENT_ALREADY_DECIDED',
        message: 'This payment was already approved.',
      });
      const late = await reject(owner, p.id, 'late').expect(409);
      expect(late.body.message).toBe('This payment was already approved.');
      const unknown = await approve(
        billing,
        '00000000-0000-4000-8000-000000000000',
      ).expect(404);
      expect(unknown.body).toMatchObject({
        code: 'PAYMENT_NOT_FOUND',
        message: 'Payment not found',
      });
    });

    it('adds a paid year after the Pro the club already has', async () => {
      const { person, club } = await freshClub('Quetta Gladiators');
      await t.db
        .update(clubs)
        .set({
          plan: 'pro',
          planExpiresAt: new Date(Date.now() + 10 * 86_400_000),
        })
        .where(eq(clubs.id, club.id));
      const before = await expiresText(club.id);
      const p = await pay(person, club.id, {
        period: 'year',
        method: 'Bank',
      });
      expect(p.amountPkr).toBe(proYear);
      await approve(owner, p.id).expect(200);
      expect(
        await holds(
          sql`(select pro_until from payment_requests where id = ${p.id})
                = (((${before}::timestamptz) at time zone 'UTC') + interval '1 year') at time zone 'UTC'
              and (select plan_expires_at from clubs where id = ${club.id})
                = (select pro_until from payment_requests where id = ${p.id})`,
        ),
      ).toBe(true);
    });

    it('rejects with a reason the club sees; the club can then pay again', async () => {
      const { person, club } = await freshClub('Hyderabad Hawks');
      const p = await pay(person, club.id);
      seen.length = 0;
      await reject(support, p.id, 'Blurry').expect(403);
      const res = await reject(billing, p.id, 'The receipt is blurry').expect(
        200,
      );
      expect(res.body).toMatchObject({
        status: 'rejected',
        rejectReason: 'The receipt is blurry',
        decidedBy: billing.id,
        proUntil: null,
      });
      expect((await clubRow(club.id)).plan).toBe('free');
      const mine = await t.http
        .get(`/v1/clubs/${club.id}/billing/payments`)
        .set(person.auth)
        .expect(200);
      expect(mine.body.items[0]).toMatchObject({
        status: 'rejected',
        rejectReason: 'The receipt is blurry',
      });
      expect(await logOf(club.id)).toEqual([
        expect.objectContaining({
          action: 'billing.payment_rejected',
          actor: billing.id,
          summary: 'Nadia · The receipt is blurry',
        }),
      ]);
      await t.settle();
      expect(
        seen.map((s) => [s.name, s.payload.status ?? s.payload.kind]),
      ).toEqual([
        ['billing.payment.decided', 'rejected'],
        ['billing.event.created', 'payment_rejected'],
      ]);

      // No reason: the note is just the payer.
      const again = await pay(person, club.id);
      const plain = await reject(billing, again.id).expect(200);
      expect(plain.body.rejectReason).toBe('');
      const notes = await t.db
        .select({ note: billingEvents.note })
        .from(billingEvents)
        .where(eq(billingEvents.kind, 'payment_rejected'));
      expect(notes.map((n) => n.note)).toContain('Nadia');
      await reject(billing, again.id, 'x'.repeat(401)).expect(400);
    });
  });

  describe('invite codes and rewards (legacy promo_referrals_test)', () => {
    let lionsOwner: TestUser;
    let lions: { id: string };
    let kings: { id: string };
    let nadia: TestUser;
    let eagles: { id: string };
    let payment: Sent;

    beforeAll(async () => {
      lionsOwner = await createUser(t);
      lions = await createClub(t, lionsOwner, { name: 'Lahore Lions' });
      kings = await createClub(t, lionsOwner, { name: 'Karachi Kings' });
      await setCode(lions.id, 'LAHOR2345');
      await setCode(kings.id, 'KARAC2345');
      nadia = await createUser(t);
      eagles = await createClub(t, nadia, { name: 'Islamabad Eagles' });
      await setCode(eagles.id, 'ISLAM2345');
    });

    it('billing makes promo codes; support cannot', async () => {
      for (const body of [
        { code: 'winter20', kind: 'percent', value: 20, appliesTo: 'year' },
        { code: 'FREE30', kind: 'days', value: 30, maxUses: 1 },
        { code: 'OLD500', kind: 'amount', value: 500, active: false },
      ])
        await t.http
          .post('/v1/admin/promo-codes')
          .set(billing.auth)
          .send(body)
          .expect(201);
      const refused = await t.http
        .post('/v1/admin/promo-codes')
        .set(support.auth)
        .send({ code: 'NOPE10', kind: 'percent', value: 10 })
        .expect(403);
      expect(refused.body.code).toBe('PLATFORM_PERMISSION_REQUIRED');
      const list = await t.http
        .get('/v1/admin/promo-codes')
        .set(support.auth)
        .expect(200);
      const winter = (list.body as { code: string; id: string }[]).find(
        (p) => p.code === 'WINTER20',
      );
      expect(winter).toBeDefined();
      await t.http
        .patch(`/v1/admin/promo-codes/${winter!.id}`)
        .set(support.auth)
        .send({ value: 90 })
        .expect(403);

      expect(
        (await quote(nadia, eagles.id, 'month', 'WINTER20').expect(422)).body
          .message,
      ).toMatch(/yearly/);
      expect(
        (await quote(nadia, eagles.id, 'year', 'OLD500').expect(422)).body
          .message,
      ).toMatch(/not active/);
      expect(
        (await quote(nadia, eagles.id, 'year', 'winter20').expect(200)).body
          .amountPkr,
      ).toBe(proYear - Math.trunc((proYear * 20) / 100));
      expect(
        (await quote(nadia, eagles.id, 'year', 'lahor2345').expect(200)).body
          .discountPkr,
      ).toBe(Math.trunc(proYear / 10));
    });

    it('pays with the invite code: the payment keeps the discount and who invited', async () => {
      payment = await pay(nadia, eagles.id, {
        period: 'year',
        method: 'Easypaisa',
        code: 'LAHOR2345',
      });
      expect(payment).toMatchObject({
        discountPkr: Math.trunc(proYear / 10),
        amountPkr: proYear - Math.trunc(proYear / 10),
        code: 'LAHOR2345',
      });
      const seenByAdmin = await t.http
        .get(`/v1/admin/payments/${payment.id}`)
        .set(billing.auth)
        .expect(200);
      expect(seenByAdmin.body).toMatchObject({
        referrerClubId: lions.id,
        referrerName: 'Lahore Lions',
      });
      expect(seenByAdmin.body.reviewNotes[0]).toMatch(/less than a day/);
      const history = await t.http
        .get(`/v1/clubs/${eagles.id}/billing/history`)
        .set(nadia.auth)
        .expect(200);
      expect(history.body).toEqual([]);
    });

    it('billing approves it: Pro for the new club, marked as invited, and 30 days for the Lions', async () => {
      expect(await expiresText(lions.id)).toBeNull();
      seen.length = 0;
      await approve(billing, payment.id).expect(200);
      expect((await clubRow(eagles.id)).plan).toBe('pro');
      expect((await clubRow(eagles.id)).referredBy).toBe(lions.id);
      const rewards = await t.db.select().from(referralRewards);
      expect(rewards).toEqual([
        expect.objectContaining({
          referrerClubId: lions.id,
          referredClubId: eagles.id,
          paymentId: payment.id,
          days: 30,
        }),
      ]);
      const l = await clubRow(lions.id);
      expect(l.plan).toBe('pro');
      expect(l.planExpiresAt?.getTime()).toBe(rewards[0]!.proUntil.getTime());
      expect(
        await holds(
          sql`(select plan_expires_at from clubs where id = ${lions.id})
                between now() + interval '30 days' - interval '1 minute' and now() + interval '30 days'`,
        ),
      ).toBe(true);

      await t.settle();
      expect(seen.map((s) => s.name)).toEqual([
        'billing.payment.decided',
        'billing.event.created',
        'club.referred',
        'billing.referral.rewarded',
        'billing.event.created',
      ]);
      expect(seen[2]!.payload).toEqual({
        clubId: eagles.id,
        referredBy: lions.id,
        previousReferredBy: null,
      });
      expect(seen[3]!.payload).toEqual({
        rewardId: rewards[0]!.id,
        clubId: lions.id,
      });
      expect(seen[4]!.payload).toMatchObject({
        clubId: lions.id,
        kind: 'referral_reward',
        note: '30 days free · invited Islamabad Eagles',
      });
      expect(await logOf(eagles.id)).toEqual([
        expect.objectContaining({
          action: 'billing.payment',
          summary: `Pro yearly · Easypaisa · Nadia · code LAHOR2345 · PKR ${payment.amountPkr}`,
        }),
      ]);
      expect(await logOf(lions.id)).toEqual([
        expect.objectContaining({
          action: 'billing.referral_reward',
          actor: billing.id,
          targetName: 'Lahore Lions',
          summary: '30 days free · invited Islamabad Eagles',
        }),
      ]);

      const referrals = await t.http
        .get('/v1/admin/referrals')
        .set(support.auth)
        .expect(200);
      expect(referrals.body).toEqual([
        expect.objectContaining({
          id: payment.id,
          referrerId: lions.id,
          referrerName: 'Lahore Lions',
          referredId: eagles.id,
          referredName: 'Islamabad Eagles',
          status: 'rewarded',
          discountPkr: payment.discountPkr,
          rewardDays: 30,
        }),
      ]);
      await t.http.get('/v1/admin/referrals').set(nobody.auth).expect(403);
    });

    it('after paying: invite codes are done, and a free-days code adds 30 days after the paid year', async () => {
      const used = await quote(nadia, eagles.id, 'year', 'LAHOR2345').expect(
        422,
      );
      expect(used.body.message).toMatch(/first payment/);
      expect(
        (await quote(nadia, eagles.id, 'year').expect(200)).body.discountPkr,
      ).toBe(0);
      await t.http
        .post(`/v1/clubs/${eagles.id}/billing/promo`)
        .set(nadia.auth)
        .send({ code: 'free30' })
        .expect(200);
      expect(
        await holds(
          sql`(select plan_expires_at from clubs where id = ${eagles.id}) > now() + interval '1 year 29 days'`,
        ),
      ).toBe(true);
      const again = await t.http
        .post(`/v1/clubs/${eagles.id}/billing/promo`)
        .set(nadia.auth)
        .send({ code: 'FREE30' })
        .expect(422);
      expect(again.body.message).toMatch(/already used/);
      const discount = await t.http
        .post(`/v1/clubs/${eagles.id}/billing/promo`)
        .set(nadia.auth)
        .send({ code: 'WINTER20' })
        .expect(422);
      expect(discount.body.message).toMatch(/discount/);
      const history = await t.http
        .get(`/v1/clubs/${eagles.id}/billing/history`)
        .set(nadia.auth)
        .expect(200);
      expect(
        (history.body as { kind: string }[]).filter(
          (h) => h.kind === 'promo_days',
        ),
      ).toHaveLength(1);
    });

    it('the Lions see their reward; other clubs’ history is private; the same people cannot invite each other; guesses stop', async () => {
      const usedUp = await t.http
        .post(`/v1/clubs/${kings.id}/billing/promo`)
        .set(lionsOwner.auth)
        .send({ code: 'FREE30' })
        .expect(422);
      expect(usedUp.body).toMatchObject({
        code: 'PROMO_USED_UP',
        message: 'This code has been used up.',
      });
      const mine = await t.http
        .get(`/v1/clubs/${lions.id}/billing/referrals`)
        .set(lionsOwner.auth)
        .expect(200);
      expect(mine.body).toMatchObject({
        code: 'LAHOR2345',
        daysEarned: 30,
        rewardsLeft: 11,
        invited: [
          expect.objectContaining({
            name: 'Islamabad Eagles',
            paid: true,
            days: 30,
          }),
        ],
      });
      const history = await t.http
        .get(`/v1/clubs/${lions.id}/billing/history`)
        .set(lionsOwner.auth)
        .expect(200);
      expect(
        (history.body as { kind: string }[]).filter(
          (h) => h.kind === 'referral_reward',
        ),
      ).toHaveLength(1);
      const privateHistory = await t.http
        .get(`/v1/clubs/${eagles.id}/billing/history`)
        .set(lionsOwner.auth)
        .expect(403);
      expect(privateHistory.body.message).toBe(
        'Only the club owner, an admin or the treasurer can see billing.',
      );

      const same = await quote(
        lionsOwner,
        kings.id,
        'year',
        'LAHOR2345',
      ).expect(422);
      expect(same.body.message).toMatch(/same people/);
      for (let g = 1; g <= 9; g++)
        expect(
          (await quote(lionsOwner, kings.id, 'year', `GUESS${g}`).expect(404))
            .body.message,
        ).toMatch(/exist/);
      const stopped = await quote(
        lionsOwner,
        kings.id,
        'year',
        'WINTER20',
      ).expect(429);
      expect(stopped.body.message).toMatch(/Too many/);
      expect(
        (await quote(lionsOwner, kings.id, 'year').expect(200)).body.amountPkr,
      ).toBeGreaterThan(0);
    });

    it('counts the uses of each code', async () => {
      const list = await t.http
        .get('/v1/admin/promo-codes')
        .set(billing.auth)
        .expect(200);
      const byCode = Object.fromEntries(
        (list.body as { code: string }[]).map((p) => [p.code, p]),
      );
      expect(byCode.FREE30).toMatchObject({ used: 1, pending: 0 });
      expect(byCode.WINTER20).toMatchObject({
        used: 0,
        pending: 0,
        discountGivenPkr: 0,
      });
    });
  });

  describe('a saved invite (legacy signup_invite_test)', () => {
    it('saves who invited the club, keeps the bigger discount, and credits the inviting club', async () => {
      for (const [code, value] of [
        ['EID5', 5],
        ['EID50', 50],
      ] as const)
        await t.http
          .post('/v1/admin/promo-codes')
          .set(billing.auth)
          .send({ code, kind: 'percent', value })
          .expect(201);
      const { person: sultansOwner, club: sultans } =
        await freshClub('Sialkot Stallions');
      const { club: other } = await freshClub('Faisalabad Wolves');
      await setCode(sultans.id, 'SIALK2345');
      await setCode(other.id, 'FAISA2345');
      const { person: nadia, club: eagles } =
        await freshClub('Rawalpindi Rams');

      const promo = await t.http
        .post(`/v1/clubs/${eagles.id}/billing/referrer`)
        .set(nadia.auth)
        .send({ code: 'EID5' })
        .expect(422);
      expect(promo.body).toMatchObject({
        code: 'NOT_AN_INVITE_CODE',
        message: 'This is a promo code. Use it when you buy Pro.',
      });
      seen.length = 0;
      const saved = await t.http
        .post(`/v1/clubs/${eagles.id}/billing/referrer`)
        .set(nadia.auth)
        .send({ code: 'sialk2345' })
        .expect(200);
      expect(saved.body).toEqual({
        kind: 'referral',
        code: 'SIALK2345',
        club: 'Sialkot Stallions',
        city: '',
        discountPct: 10,
      });
      expect((await clubRow(eagles.id)).referredBy).toBe(sultans.id);
      await t.settle();
      expect(seen).toEqual([
        {
          name: 'club.referred',
          payload: {
            clubId: eagles.id,
            referredBy: sultans.id,
            previousReferredBy: null,
          },
        },
      ]);
      const second = await t.http
        .post(`/v1/clubs/${eagles.id}/billing/referrer`)
        .set(nadia.auth)
        .send({ code: 'FAISA2345' })
        .expect(422);
      expect(second.body.message).toMatch(/another club/);

      const mine = await t.http
        .get(`/v1/clubs/${eagles.id}/billing/referrals`)
        .set(nadia.auth)
        .expect(200);
      expect(mine.body).toMatchObject({
        inviteDiscount: true,
        invitedBy: 'Sialkot Stallions',
        canAddInvite: false,
      });
      expect(
        (await quote(nadia, eagles.id, 'year').expect(200)).body,
      ).toMatchObject({
        kind: 'referral',
        amountPkr: proYear - Math.trunc(proYear / 10),
      });
      expect(
        (await quote(nadia, eagles.id, 'year', 'EID5').expect(200)).body,
      ).toMatchObject({
        kind: 'referral',
        note: 'Your invite discount is bigger, so we kept it.',
      });
      expect(
        (await quote(nadia, eagles.id, 'year', 'EID50').expect(200)).body.kind,
      ).toBe('promo');

      const p = await pay(nadia, eagles.id, {
        period: 'year',
        method: 'JazzCash',
        code: 'EID50',
      });
      expect(p).toMatchObject({
        code: 'EID50',
        discountPkr: Math.trunc((proYear * 50) / 100),
      });
      const seenByAdmin = await t.http
        .get(`/v1/admin/payments/${p.id}`)
        .set(support.auth)
        .expect(200);
      expect(seenByAdmin.body.referrerClubId).toBe(sultans.id);

      const waiting = await t.http
        .get(`/v1/clubs/${sultans.id}/billing/referrals`)
        .set(sultansOwner.auth)
        .expect(200);
      expect(waiting.body).toMatchObject({
        rewardsLeft: 12,
        daysEarned: 0,
        invited: [
          expect.objectContaining({ name: 'Rawalpindi Rams', paid: false }),
        ],
      });

      await approve(billing, p.id).expect(200);
      const rewarded = await t.http
        .get(`/v1/clubs/${sultans.id}/billing/referrals`)
        .set(sultansOwner.auth)
        .expect(200);
      expect(rewarded.body).toMatchObject({
        rewardsLeft: 11,
        daysEarned: 30,
        invited: [
          expect.objectContaining({ name: 'Rawalpindi Rams', paid: true }),
        ],
      });
      const codes = await t.http
        .get('/v1/admin/promo-codes')
        .set(support.auth)
        .expect(200);
      expect(
        (codes.body as { code: string }[]).find((c) => c.code === 'EID50'),
      ).toMatchObject({ used: 1, discountGivenPkr: p.discountPkr });
    });
  });

  describe('reward limits', () => {
    async function invitedPayment(inviterCode: string, name: string) {
      const { person, club } = await freshClub(name);
      const p = await pay(person, club.id, {
        period: 'month',
        code: inviterCode,
      });
      return { person, club, p };
    }

    it('rewards after a running trial, at most referral_max_per_year a year, and never twice for one club', async () => {
      const { club: inviter } = await freshClub('Gujranwala Giants');
      await setCode(inviter.id, 'GUJRA2345');
      await t.db
        .update(clubs)
        .set({
          trialStartedAt: new Date(),
          trialEndsAt: new Date(Date.now() + 5 * 86_400_000),
        })
        .where(eq(clubs.id, inviter.id));
      const trialEnds = (
        await t.db.execute<{ v: string }>(
          sql`select trial_ends_at::text as v from clubs where id = ${inviter.id}`,
        )
      ).rows[0]!.v;
      await t.db
        .update(appSettings)
        .set({ referralMaxPerYear: 1 })
        .where(eq(appSettings.id, 1));
      try {
        const first = await invitedPayment('GUJRA2345', 'Sargodha Stars');
        const second = await invitedPayment('GUJRA2345', 'Bahawalpur Stags');
        await approve(billing, first.p.id).expect(200);
        expect(
          await holds(
            sql`(select plan_expires_at from clubs where id = ${inviter.id})
                  = ${trialEnds}::timestamptz + interval '30 days'`,
          ),
        ).toBe(true);
        const afterFirst = await expiresText(inviter.id);

        await approve(billing, second.p.id).expect(200);
        expect(await expiresText(inviter.id)).toBe(afterFirst);
        // Over the yearly limit nothing is recorded, not even who invited.
        expect((await clubRow(second.club.id)).referredBy).toBeNull();
        const rewards = await t.db
          .select()
          .from(referralRewards)
          .where(eq(referralRewards.referrerClubId, inviter.id));
        expect(rewards).toHaveLength(1);
        const list = await t.http
          .get('/v1/admin/referrals')
          .set(support.auth)
          .expect(200);
        const statusOf = (id: string) =>
          (list.body as { referredId: string; status: string }[]).find(
            (r) => r.referredId === id,
          )?.status;
        expect(statusOf(first.club.id)).toBe('rewarded');
        expect(statusOf(second.club.id)).toBe('approved');

        // Another payment naming the same inviter gives nothing more.
        await t.db
          .update(appSettings)
          .set({ referralMaxPerYear: 12 })
          .where(eq(appSettings.id, 1));
        const [extra] = await t.db
          .insert(paymentRequests)
          .values({
            clubId: first.club.id,
            period: 'month',
            amountPkr: 999,
            payerName: 'Nadia',
            receiptPath: `${first.club.id}/y.jpg`,
            referrerClubId: inviter.id,
          })
          .returning();
        await approve(billing, extra!.id).expect(200);
        expect(
          await t.db
            .select()
            .from(referralRewards)
            .where(eq(referralRewards.referrerClubId, inviter.id)),
        ).toHaveLength(1);
        expect(await expiresText(inviter.id)).toBe(afterFirst);
      } finally {
        await t.db
          .update(appSettings)
          .set({ referralMaxPerYear: 12 })
          .where(eq(appSettings.id, 1));
      }
    });

    it('gives nothing when the two clubs came to share people before approval', async () => {
      const { person: inviterOwner, club: inviter } =
        await freshClub('Mardan Markhors');
      await setCode(inviter.id, 'MARDA2345');
      const { club, p } = await invitedPayment(
        'MARDA2345',
        'Swat Snow Leopards',
      );
      await addMember(t, club.id, 'admin', inviterOwner);
      await approve(billing, p.id).expect(200);
      expect((await clubRow(club.id)).referredBy).toBeNull();
      expect(
        await t.db
          .select()
          .from(referralRewards)
          .where(eq(referralRewards.referrerClubId, inviter.id)),
      ).toEqual([]);
      expect((await clubRow(inviter.id)).plan).toBe('free');
    });
  });

  describe('a club’s plan and trial (legacy admin_set_plan, admin_extend_trial)', () => {
    it('gives Pro until a date or with no end, and moves a club to Free, ending its trial', async () => {
      const { club } = await freshClub('Abbottabad Falcons');
      const until = new Date(Date.now() + 40 * 86_400_000);
      until.setUTCMilliseconds(0);
      seen.length = 0;
      const pro = await t.http
        .post(`/v1/admin/clubs/${club.id}/plan`)
        .set(billing.auth)
        .send({ plan: 'pro', expiresAt: until.toISOString(), note: 'Eid gift' })
        .expect(200);
      expect(pro.body).toEqual({
        clubId: club.id,
        plan: 'pro',
        planExpiresAt: until.toISOString(),
        trialStartedAt: null,
        trialEndsAt: null,
        currentPlan: 'pro',
      });
      await t.settle();
      expect(seen).toEqual([
        {
          name: 'billing.event.created',
          payload: expect.objectContaining({
            clubId: club.id,
            kind: 'plan_changed',
            note: 'pro Eid gift',
            actor: billing.id,
          }),
        },
      ]);
      const forever = await t.http
        .post(`/v1/admin/clubs/${club.id}/plan`)
        .set(owner.auth)
        .send({ plan: 'pro' })
        .expect(200);
      expect(forever.body).toMatchObject({
        planExpiresAt: null,
        currentPlan: 'pro',
      });

      await t.db
        .update(clubs)
        .set({
          trialStartedAt: new Date(),
          trialEndsAt: new Date(Date.now() + 5 * 86_400_000),
        })
        .where(eq(clubs.id, club.id));
      const free = await t.http
        .post(`/v1/admin/clubs/${club.id}/plan`)
        .set(billing.auth)
        .send({ plan: 'free', expiresAt: until.toISOString() })
        .expect(200);
      expect(free.body).toMatchObject({
        plan: 'free',
        planExpiresAt: null,
        currentPlan: 'free',
      });
      expect(new Date(free.body.trialEndsAt).getTime()).toBeLessThanOrEqual(
        Date.now(),
      );
      expect((await logOf(club.id)).map((a) => [a.action, a.summary])).toEqual([
        ['billing.plan_changed', 'pro Eid gift'],
        ['billing.plan_changed', 'pro'],
        ['billing.plan_changed', 'free'],
      ]);
    });

    it('refuses an unknown plan, an unknown club and admins without billing rights', async () => {
      const { club } = await freshClub('Larkana Lynx');
      const gold = await t.http
        .post(`/v1/admin/clubs/${club.id}/plan`)
        .set(billing.auth)
        .send({ plan: 'gold' })
        .expect(400);
      expect(gold.body).toMatchObject({
        code: 'UNKNOWN_PLAN',
        message: 'Unknown plan',
      });
      const refused = await t.http
        .post(`/v1/admin/clubs/${club.id}/plan`)
        .set(support.auth)
        .send({ plan: 'pro' })
        .expect(403);
      expect(refused.body.code).toBe('PLATFORM_PERMISSION_REQUIRED');
      const missing = await t.http
        .post('/v1/admin/clubs/00000000-0000-4000-8000-000000000000/plan')
        .set(billing.auth)
        .send({ plan: 'pro' })
        .expect(404);
      expect(missing.body.code).toBe('CLUB_NOT_FOUND');
      await t.http
        .post(`/v1/admin/clubs/${club.id}/plan`)
        .set(billing.auth)
        .send({ plan: 'pro', expiresAt: 'soon' })
        .expect(400);
      expect((await clubRow(club.id)).plan).toBe('free');
    });

    it('gives trial days (every admin role), after a running trial', async () => {
      const { club } = await freshClub('Sukkur Sharks');
      const first = await t.http
        .post(`/v1/admin/clubs/${club.id}/trial`)
        .set(support.auth)
        .send({ days: 7 })
        .expect(200);
      expect(first.body).toMatchObject({ plan: 'free', currentPlan: 'pro' });
      expect(first.body.trialStartedAt).not.toBeNull();
      expect(new Date(first.body.trialEndsAt).getTime()).toBeGreaterThan(
        Date.now() + 6 * 86_400_000,
      );
      const ends = (
        await t.db.execute<{ v: string }>(
          sql`select trial_ends_at::text as v from clubs where id = ${club.id}`,
        )
      ).rows[0]!.v;
      await t.http
        .post(`/v1/admin/clubs/${club.id}/trial`)
        .set(billing.auth)
        .send({ days: 3 })
        .expect(200);
      expect(
        await holds(
          sql`(select trial_ends_at from clubs where id = ${club.id}) = ${ends}::timestamptz + interval '3 days'`,
        ),
      ).toBe(true);
      expect(
        (await logOf(club.id)).map((a) => [a.action, a.actor, a.summary]),
      ).toEqual([
        ['billing.trial_extended', support.id, '7 days'],
        ['billing.trial_extended', billing.id, '3 days'],
      ]);
      // A trial given by an admin counts as the club's one free trial.
      const clubAdmin = await createUser(t);
      await addMember(t, club.id, 'admin', clubAdmin);
      const own = await t.http
        .post(`/v1/clubs/${club.id}/billing/trial`)
        .set(clubAdmin.auth)
        .expect(409);
      expect(own.body.code).toBe('TRIAL_ALREADY_USED');

      await t.http
        .post(`/v1/admin/clubs/${club.id}/trial`)
        .set(nobody.auth)
        .send({ days: 7 })
        .expect(403);
      for (const days of [0, 367, 1.5])
        await t.http
          .post(`/v1/admin/clubs/${club.id}/trial`)
          .set(billing.auth)
          .send({ days })
          .expect(400);
      await t.http
        .post('/v1/admin/clubs/00000000-0000-4000-8000-000000000000/trial')
        .set(billing.auth)
        .send({ days: 7 })
        .expect(404);
    });
  });

  describe('billing events (legacy billing_events rules, admin_actions_from_billing)', () => {
    it('billing records a payment received outside the app; it shows in the admin log', async () => {
      const { club } = await freshClub('Kohat Kites');
      seen.length = 0;
      const res = await t.http
        .post('/v1/admin/billing-events')
        .set(billing.auth)
        .send({
          clubId: club.id,
          kind: 'payment',
          amountPkr: 2500,
          note: 'Cash · Ahmed',
        })
        .expect(201);
      expect(res.body).toMatchObject({
        clubId: club.id,
        clubName: 'Kohat Kites',
        kind: 'payment',
        amountPkr: 2500,
        note: 'Cash · Ahmed',
        actor: billing.id,
      });
      expect(await logOf(club.id)).toEqual([
        expect.objectContaining({
          actor: billing.id,
          action: 'billing.payment',
          targetType: 'club',
          targetName: 'Kohat Kites',
          summary: 'Cash · Ahmed · PKR 2500',
        }),
      ]);
      await t.settle();
      expect(seen).toEqual([
        {
          name: 'billing.event.created',
          payload: {
            billingEventId: res.body.id,
            clubId: club.id,
            kind: 'payment',
            amountPkr: 2500,
            note: 'Cash · Ahmed',
            actor: billing.id,
          },
        },
      ]);

      await t.http
        .post('/v1/admin/billing-events')
        .set(support.auth)
        .send({ clubId: club.id, amountPkr: 1 })
        .expect(403);
      await t.http
        .post('/v1/admin/billing-events')
        .set(billing.auth)
        .send({ clubId: club.id, kind: 'gift' })
        .expect(400);
      const missing = await t.http
        .post('/v1/admin/billing-events')
        .set(billing.auth)
        .send({ clubId: '00000000-0000-4000-8000-000000000000' })
        .expect(404);
      expect(missing.body.code).toBe('CLUB_NOT_FOUND');

      // A refund with no note: the default kind is payment, the summary has no amount.
      await t.http
        .post('/v1/admin/billing-events')
        .set(owner.auth)
        .send({ clubId: club.id, kind: 'refund', note: '  ' })
        .expect(201);
      expect((await logOf(club.id)).at(-1)).toMatchObject({
        action: 'billing.refund',
        actor: owner.id,
        summary: '',
      });
    });

    it('lists billing events to every admin, by club and kind, newest first, with paging', async () => {
      const { club } = await freshClub('Mirpur Royals');
      for (const kind of ['manual_grant', 'payment', 'payment'])
        await t.http
          .post('/v1/admin/billing-events')
          .set(billing.auth)
          .send({ clubId: club.id, kind, amountPkr: 100 })
          .expect(201);
      const all = await t.http
        .get(`/v1/admin/billing-events?clubId=${club.id}&limit=2`)
        .set(support.auth)
        .expect(200);
      expect(all.body.items).toHaveLength(2);
      expect(all.body.items[0]).toMatchObject({ clubName: 'Mirpur Royals' });
      const rest = await t.http
        .get(
          `/v1/admin/billing-events?clubId=${club.id}&limit=2&cursor=${all.body.nextCursor}`,
        )
        .set(support.auth)
        .expect(200);
      expect(rest.body).toMatchObject({ nextCursor: null });
      expect(
        [...all.body.items, ...rest.body.items].map(
          (e: { kind: string }) => e.kind,
        ),
      ).toEqual(['payment', 'payment', 'manual_grant']);
      const grants = await t.http
        .get(`/v1/admin/billing-events?clubId=${club.id}&kind=manual_grant`)
        .set(support.auth)
        .expect(200);
      expect(grants.body.items).toHaveLength(1);
      await t.http.get('/v1/admin/billing-events').set(nobody.auth).expect(403);
    });
  });

  describe('plans (legacy plans rules)', () => {
    it('lists plans with how many clubs are on each, to every admin', async () => {
      const res = await t.http
        .get('/v1/admin/plans')
        .set(support.auth)
        .expect(200);
      const counts = await t.db.execute<{ plan: string; n: number }>(
        sql`select plan, count(*)::int as n from clubs group by plan`,
      );
      const n = Object.fromEntries(counts.rows.map((r) => [r.plan, r.n]));
      expect(
        (res.body as { id: string; clubs: number }[]).map((p) => [
          p.id,
          p.clubs,
        ]),
      ).toEqual([
        ['free', n.free ?? 0],
        ['pro', n.pro ?? 0],
      ]);
      await t.http.get('/v1/admin/plans').set(nobody.auth).expect(403);
    });

    it('only the platform owner changes prices, limits and days', async () => {
      try {
        const res = await t.http
          .patch('/v1/admin/plans/pro')
          .set(owner.auth)
          .send({ priceMonthPkr: 1099, graceDays: 5 })
          .expect(200);
        expect(res.body).toMatchObject({
          id: 'pro',
          priceMonthPkr: 1099,
          graceDays: 5,
          priceYearPkr: proYear,
        });
        const shown = await t.http.get('/v1/plans').expect(200);
        expect(
          (shown.body as { id: string; priceMonthPkr: number }[]).find(
            (p) => p.id === 'pro',
          )?.priceMonthPkr,
        ).toBe(1099);
        const free = await t.http
          .patch('/v1/admin/plans/free')
          .set(owner.auth)
          .send({ maxMembers: null, liveStream: false })
          .expect(200);
        expect(free.body.maxMembers).toBeNull();

        const refused = await t.http
          .patch('/v1/admin/plans/pro')
          .set(billing.auth)
          .send({ priceMonthPkr: 1 })
          .expect(403);
        expect(refused.body.code).toBe('PLATFORM_PERMISSION_REQUIRED');
        for (const body of [
          { trialDays: 91 },
          { graceDays: -1 },
          { priceYearPkr: 'a lot' },
          { colour: 'gold' },
          { name: null },
        ])
          await t.http
            .patch('/v1/admin/plans/pro')
            .set(owner.auth)
            .send(body)
            .expect(400);
        const missing = await t.http
          .patch('/v1/admin/plans/gold')
          .set(owner.auth)
          .send({ priceMonthPkr: 1 })
          .expect(404);
        expect(missing.body.code).toBe('PLAN_NOT_FOUND');
      } finally {
        await t.db
          .update(plans)
          .set({ priceMonthPkr: proMonth, graceDays: 3 })
          .where(eq(plans.id, 'pro'));
        await t.db
          .update(plans)
          .set({ maxMembers: 25 })
          .where(eq(plans.id, 'free'));
      }
    });
  });

  describe('promo codes (legacy promo_codes rules, admin_promo_uses)', () => {
    it('makes, changes and deletes codes; checks the values', async () => {
      const made = await t.http
        .post('/v1/admin/promo-codes')
        .set(owner.auth)
        .send({
          code: ' spring15 ',
          kind: 'percent',
          value: 15,
          firstPaymentOnly: true,
          note: 'Spring offer',
        })
        .expect(201);
      expect(made.body).toMatchObject({
        code: 'SPRING15',
        kind: 'percent',
        value: 15,
        appliesTo: 'both',
        firstPaymentOnly: true,
        maxUses: null,
        expiresAt: null,
        active: true,
        note: 'Spring offer',
        createdBy: owner.id,
        used: 0,
        pending: 0,
        discountGivenPkr: 0,
      });
      const taken = await t.http
        .post('/v1/admin/promo-codes')
        .set(billing.auth)
        .send({ code: 'SPRING15', kind: 'amount', value: 100 })
        .expect(409);
      expect(taken.body.code).toBe('PROMO_CODE_TAKEN');
      for (const [body, message] of [
        [
          { code: 'BIG95', kind: 'percent', value: 95 },
          'A percent code takes 1 to 90% off.',
        ],
        [
          { code: 'LONG400', kind: 'days', value: 400 },
          'A free-days code gives 366 days at most.',
        ],
      ] as const) {
        const bad = await t.http
          .post('/v1/admin/promo-codes')
          .set(billing.auth)
          .send(body)
          .expect(400);
        expect(bad.body).toMatchObject({
          code: 'PROMO_VALUE_INVALID',
          message,
        });
      }
      for (const body of [
        { code: 'AB', kind: 'percent', value: 10 },
        { code: 'NO-DASH', kind: 'percent', value: 10 },
        { code: 'GIFT10', kind: 'gift', value: 10 },
        { code: 'ZERO0', kind: 'amount', value: 0 },
      ])
        await t.http
          .post('/v1/admin/promo-codes')
          .set(billing.auth)
          .send(body)
          .expect(400);

      const changed = await t.http
        .patch(`/v1/admin/promo-codes/${made.body.id}`)
        .set(billing.auth)
        .send({ active: false, maxUses: 5, appliesTo: 'month' })
        .expect(200);
      expect(changed.body).toMatchObject({
        active: false,
        maxUses: 5,
        appliesTo: 'month',
        value: 15,
      });
      const tooBig = await t.http
        .patch(`/v1/admin/promo-codes/${made.body.id}`)
        .set(billing.auth)
        .send({ value: 91 })
        .expect(400);
      expect(tooBig.body.code).toBe('PROMO_VALUE_INVALID');
      await t.http
        .patch('/v1/admin/promo-codes/00000000-0000-4000-8000-000000000000')
        .set(billing.auth)
        .send({ active: true })
        .expect(404);

      await t.http
        .delete(`/v1/admin/promo-codes/${made.body.id}`)
        .set(support.auth)
        .expect(403);
      await t.http
        .delete(`/v1/admin/promo-codes/${made.body.id}`)
        .set(billing.auth)
        .expect(204);
      const gone = await t.http
        .delete(`/v1/admin/promo-codes/${made.body.id}`)
        .set(billing.auth)
        .expect(404);
      expect(gone.body.code).toBe('PROMO_NOT_FOUND');
      await t.http.get('/v1/admin/promo-codes').set(nobody.auth).expect(403);
    });

    it('counts approved, waiting and free-days uses, and the PKR given', async () => {
      await t.http
        .post('/v1/admin/promo-codes')
        .set(billing.auth)
        .send({ code: 'COUNT25', kind: 'percent', value: 25 })
        .expect(201);
      const a = await freshClub('Chitral Chargers');
      const b = await freshClub('Gilgit Gladiators');
      const paidA = await pay(a.person, a.club.id, { code: 'COUNT25' });
      await pay(b.person, b.club.id, { code: 'COUNT25' });
      await approve(billing, paidA.id).expect(200);
      const list = await t.http
        .get('/v1/admin/promo-codes')
        .set(support.auth)
        .expect(200);
      expect(
        (list.body as { code: string }[]).find((p) => p.code === 'COUNT25'),
      ).toMatchObject({
        used: 1,
        pending: 1,
        discountGivenPkr: paidA.discountPkr,
      });
      expect(paidA.discountPkr).toBe(Math.trunc((proMonth * 25) / 100));
    });

    it('lists the codes typed in the app that didn’t work, newest first, with paging', async () => {
      const { person, club } = await freshClub('Dera Dolphins');
      for (const code of ['WRONG1', 'WRONG2', 'WRONG3'])
        await quote(person, club.id, 'year', code).expect(404);
      const first = await t.http
        .get('/v1/admin/promo-codes/attempts?limit=2')
        .set(support.auth)
        .expect(200);
      expect(first.body.items).toEqual([
        expect.objectContaining({
          code: 'WRONG3',
          clubId: club.id,
          clubName: 'Dera Dolphins',
          userId: person.id,
        }),
        expect.objectContaining({ code: 'WRONG2' }),
      ]);
      expect(typeof first.body.items[0].id).toBe('string');
      const next = await t.http
        .get(
          `/v1/admin/promo-codes/attempts?limit=1&cursor=${first.body.nextCursor}`,
        )
        .set(support.auth)
        .expect(200);
      expect(next.body.items).toEqual([
        expect.objectContaining({ code: 'WRONG1' }),
      ]);
      const total = await t.db.select().from(codeAttempts);
      expect(total.length).toBeGreaterThanOrEqual(3);
      await t.http
        .get('/v1/admin/promo-codes/attempts?cursor=abc')
        .set(support.auth)
        .expect(400);
      await t.http
        .get('/v1/admin/promo-codes/attempts')
        .set(nobody.auth)
        .expect(403);
    });
  });
});
