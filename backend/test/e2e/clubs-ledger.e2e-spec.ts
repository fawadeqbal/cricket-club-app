import { randomUUID } from 'node:crypto';
import { EventEmitter2 } from '@nestjs/event-emitter';
import { asc, eq } from 'drizzle-orm';
import {
  auditLog,
  clubs,
  transactions,
} from '../../src/database/schema/index.js';
import type { DomainEventMap } from '../../src/infra/events/domain-events.js';
import {
  addMember,
  createClub,
  createUser,
  type TestUser,
} from '../support/factories.js';
import { createTestApp, type TestApp } from '../support/test-app.js';

type Created = DomainEventMap['money.transaction.created'];

const FUND_GOALS_PRO =
  'Fund goals are a Pro feature. Start the free trial or upgrade to Pro.';

describe('ledger and fund goals (legacy transactions and fund_goals policies, forbid_delete, audit)', () => {
  let t: TestApp;
  const created: Created[] = [];

  beforeAll(async () => {
    t = await createTestApp();
    t.get(EventEmitter2).on('money.transaction.created', (e: Created) => {
      created.push(e);
    });
  });
  afterAll(() => t.close());

  async function staffedClub(
    opts: { plan?: 'free' | 'pro'; status?: 'active' | 'suspended' } = {},
  ) {
    const owner = await createUser(t);
    const club = await createClub(t, owner, opts);
    const people: Record<string, TestUser> = { owner };
    const rows: Record<string, string> = {};
    for (const role of ['admin', 'treasurer', 'scorer', 'member'] as const) {
      people[role] = await createUser(t);
      rows[role] = (await addMember(t, club.id, role, people[role], role)).id;
    }
    return { club, owner, people, rows };
  }

  const entry = (over: Record<string, unknown> = {}) => ({
    direction: 'in',
    amountPkr: 1000,
    category: 'Monthly fee',
    ...over,
  });

  const auditOf = (rowId: string) =>
    t.db
      .select()
      .from(auditLog)
      .where(eq(auditLog.rowId, rowId))
      .orderBy(asc(auditLog.id));

  describe('POST /v1/clubs/:clubId/transactions', () => {
    it('lets owner, admin and treasurer add entries, not scorers or members', async () => {
      const { club, people } = await staffedClub();
      for (const role of ['owner', 'admin', 'treasurer']) {
        await t.http
          .post(`/v1/clubs/${club.id}/transactions`)
          .set(people[role]!.auth)
          .send(entry())
          .expect(201);
      }
      for (const role of ['scorer', 'member']) {
        const res = await t.http
          .post(`/v1/clubs/${club.id}/transactions`)
          .set(people[role]!.auth)
          .send(entry())
          .expect(403);
        expect(res.body.code).toBe('ROLE_NOT_ALLOWED');
      }
      const outsider = await createUser(t);
      await t.http
        .post(`/v1/clubs/${club.id}/transactions`)
        .set(outsider.auth)
        .send(entry())
        .expect(403);
    });

    it('fills the defaults, records who wrote it, logs it and announces it after commit', async () => {
      const { club, people, rows } = await staffedClub();
      const res = await t.http
        .post(`/v1/clubs/${club.id}/transactions`)
        .set(people.treasurer!.auth)
        .send(entry({ memberId: rows.member, partyType: 'member' }))
        .expect(201);
      const today = new Date().toISOString().slice(0, 10);
      expect(res.body).toMatchObject({
        clubId: club.id,
        direction: 'in',
        amountPkr: 1000,
        category: 'Monthly fee',
        memberId: rows.member,
        partyType: 'member',
        partyName: '',
        method: 'Cash',
        note: '',
        status: 'active',
        voidReason: null,
        createdBy: people.treasurer!.id,
        date: today,
      });
      const [audit] = await auditOf(res.body.id);
      expect(audit).toMatchObject({
        clubId: club.id,
        tableName: 'transactions',
        action: 'INSERT',
        actor: people.treasurer!.id,
      });
      expect(audit!.after).toMatchObject({
        amount_pkr: 1000,
        created_by: people.treasurer!.id,
      });
      await t.settle();
      expect(created).toContainEqual({
        clubId: club.id,
        transactionId: res.body.id,
        direction: 'in',
        amountPkr: 1000,
        category: 'Monthly fee',
        memberId: rows.member,
        createdBy: people.treasurer!.id,
      });
    });

    it('refuses bad input and fields the API does not take', async () => {
      const { club, owner } = await staffedClub();
      for (const body of [
        entry({ amountPkr: 0 }),
        entry({ amountPkr: 10.5 }),
        entry({ direction: 'sideways' }),
        entry({ category: undefined }),
        entry({ date: '14/12/2026' }),
        entry({ partyType: 'friend' }),
        entry({ status: 'deleted' }),
        entry({ createdBy: owner.id }),
        entry({ clubId: club.id }),
        entry({ memberId: 'x' }),
      ]) {
        const res = await t.http
          .post(`/v1/clubs/${club.id}/transactions`)
          .set(owner.auth)
          .send(body)
          .expect(400);
        expect(res.body.code).toBe('VALIDATION_FAILED');
      }
    });

    it("refuses links to another club's member, supporter or fund goal", async () => {
      const a = await staffedClub();
      const b = await staffedClub({ plan: 'pro' });
      const supporter = await t.http
        .post(`/v1/clubs/${b.club.id}/supporters`)
        .set(b.owner.auth)
        .send({ name: 'B sponsor' })
        .expect(201);
      const goal = await t.http
        .post(`/v1/clubs/${b.club.id}/fund-goals`)
        .set(b.owner.auth)
        .send({ title: 'B goal', targetPkr: 5000 })
        .expect(201);
      for (const [link, code] of [
        [{ memberId: b.rows.member }, 'MEMBER_NOT_FOUND'],
        [{ supporterId: supporter.body.id }, 'SUPPORTER_NOT_FOUND'],
        [{ fundGoalId: goal.body.id }, 'FUND_GOAL_NOT_FOUND'],
      ] as const) {
        const res = await t.http
          .post(`/v1/clubs/${a.club.id}/transactions`)
          .set(a.owner.auth)
          .send(entry(link))
          .expect(422);
        expect(res.body.code).toBe(code);
      }
    });

    it('is refused while the club is suspended, but the ledger can still be read', async () => {
      const { club, owner } = await staffedClub({ status: 'suspended' });
      const res = await t.http
        .post(`/v1/clubs/${club.id}/transactions`)
        .set(owner.auth)
        .send(entry())
        .expect(403);
      expect(res.body.code).toBe('CLUB_SUSPENDED');
      await t.http
        .get(`/v1/clubs/${club.id}/transactions`)
        .set(owner.auth)
        .expect(200);
    });
  });

  describe('GET /v1/clubs/:clubId/transactions', () => {
    it('lists newest date first for members and platform admins, page by page', async () => {
      const { club, people } = await staffedClub();
      const ids: Record<string, string> = {};
      for (const date of ['2026-10-01', '2026-12-01', '2026-11-01']) {
        const res = await t.http
          .post(`/v1/clubs/${club.id}/transactions`)
          .set(people.owner!.auth)
          .send(entry({ date }))
          .expect(201);
        ids[date] = res.body.id;
      }
      const first = await t.http
        .get(`/v1/clubs/${club.id}/transactions?limit=2`)
        .set(people.member!.auth)
        .expect(200);
      expect(first.body.items.map((e: { date: string }) => e.date)).toEqual([
        '2026-12-01',
        '2026-11-01',
      ]);
      const second = await t.http
        .get(`/v1/clubs/${club.id}/transactions`)
        .query({ limit: 2, cursor: first.body.nextCursor })
        .set(people.member!.auth)
        .expect(200);
      expect(second.body).toEqual({
        items: [expect.objectContaining({ id: ids['2026-10-01'] })],
        nextCursor: null,
      });

      const billing = await createUser(t, { platformRole: 'billing' });
      await t.http
        .get(`/v1/clubs/${club.id}/transactions`)
        .set(billing.auth)
        .expect(200);
      const outsider = await createUser(t);
      await t.http
        .get(`/v1/clubs/${club.id}/transactions`)
        .set(outsider.auth)
        .expect(403);
      await t.http
        .get(`/v1/clubs/${club.id}/transactions?cursor=bad`)
        .set(people.member!.auth)
        .expect(400);
    });
  });

  describe('PUT /v1/clubs/:clubId/transactions/:transactionId (the offline outbox)', () => {
    it('makes the entry once, announces it once, and saves later changes to it', async () => {
      const { club, people } = await staffedClub();
      const id = randomUUID();
      await t.http
        .put(`/v1/clubs/${club.id}/transactions/${id}`)
        .set(people.admin!.auth)
        .send(entry({ amountPkr: 700 }))
        .expect(200);
      await t.http
        .put(`/v1/clubs/${club.id}/transactions/${id}`)
        .set(people.admin!.auth)
        .send(entry({ amountPkr: 750, note: 'fixed' }))
        .expect(200)
        .expect((r) =>
          expect(r.body).toMatchObject({ id, amountPkr: 750, note: 'fixed' }),
        );
      await t.settle();
      expect(created.filter((e) => e.transactionId === id)).toHaveLength(1);
      expect((await auditOf(id)).map((a) => a.action)).toEqual([
        'INSERT',
        'UPDATE',
      ]);

      const other = await staffedClub();
      const res = await t.http
        .put(`/v1/clubs/${other.club.id}/transactions/${id}`)
        .set(other.owner.auth)
        .send(entry())
        .expect(409);
      expect(res.body.code).toBe('ID_TAKEN');
    });
  });

  describe('PATCH, void and DELETE /v1/transactions/:transactionId', () => {
    it('lets money roles and platform billing edit and void entries; not scorers or platform support (admin_panel_test)', async () => {
      const { club, people } = await staffedClub();
      const billing = await createUser(t, { platformRole: 'billing' });
      const support = await createUser(t, { platformRole: 'support' });
      const made = await t.http
        .post(`/v1/clubs/${club.id}/transactions`)
        .set(people.owner!.auth)
        .send(entry())
        .expect(201);
      const id = made.body.id as string;

      await t.http
        .patch(`/v1/transactions/${id}`)
        .set(people.treasurer!.auth)
        .send({ amountPkr: 1200, method: 'JazzCash' })
        .expect(200)
        .expect((r) =>
          expect(r.body).toMatchObject({ amountPkr: 1200, method: 'JazzCash' }),
        );
      const scorer = await t.http
        .patch(`/v1/transactions/${id}`)
        .set(people.scorer!.auth)
        .send({ amountPkr: 1 })
        .expect(403);
      expect(scorer.body.code).toBe('ROLE_NOT_ALLOWED');
      await t.http
        .patch(`/v1/transactions/${id}`)
        .set(billing.auth)
        .send({ note: 'checked by billing' })
        .expect(200);

      await t.http
        .post(`/v1/transactions/${id}/void`)
        .set(support.auth)
        .send({ reason: 'support' })
        .expect(403);
      await t.http
        .post(`/v1/transactions/${id}/void`)
        .set(billing.auth)
        .send({})
        .expect(400);
      const voided = await t.http
        .post(`/v1/transactions/${id}/void`)
        .set(billing.auth)
        .send({ reason: 'Entered twice' })
        .expect(200);
      expect(voided.body).toMatchObject({
        status: 'void',
        voidReason: 'Entered twice',
        note: 'checked by billing',
        createdBy: people.owner!.id,
      });
      const audit = await auditOf(id);
      expect(audit.map((a) => [a.action, a.actor])).toEqual([
        ['INSERT', people.owner!.id],
        ['UPDATE', people.treasurer!.id],
        ['UPDATE', billing.id],
        ['UPDATE', billing.id],
      ]);

      const other = await staffedClub();
      await t.http
        .post(`/v1/transactions/${id}/void`)
        .set(other.people.treasurer!.auth)
        .send({ reason: 'not mine' })
        .expect(403);
      await t.http
        .patch(`/v1/transactions/${randomUUID()}`)
        .set(people.owner!.auth)
        .send({ note: 'ghost' })
        .expect(404);
    });

    it('never deletes an entry: "Entries cannot be deleted. Void them instead."', async () => {
      const { club, people } = await staffedClub();
      const billing = await createUser(t, { platformRole: 'billing' });
      const made = await t.http
        .post(`/v1/clubs/${club.id}/transactions`)
        .set(people.owner!.auth)
        .send(entry())
        .expect(201);
      for (const who of [people.owner!, people.treasurer!, billing]) {
        const res = await t.http
          .delete(`/v1/transactions/${made.body.id}`)
          .set(who.auth)
          .expect(422);
        expect(res.body).toMatchObject({
          code: 'ENTRY_NOT_DELETABLE',
          message: 'Entries cannot be deleted. Void them instead.',
        });
      }
      await t.http
        .delete(`/v1/transactions/${made.body.id}`)
        .set(people.member!.auth)
        .expect(403);
      const rows = await t.db
        .select()
        .from(transactions)
        .where(eq(transactions.id, made.body.id));
      expect(rows).toHaveLength(1);
    });
  });

  describe('GET /v1/transactions (admin panel)', () => {
    it("lists every club's entries with the club's name for platform admins only", async () => {
      const { club, people } = await staffedClub();
      const made = await t.http
        .post(`/v1/clubs/${club.id}/transactions`)
        .set(people.owner!.auth)
        .send(entry({ amountPkr: 4321 }))
        .expect(201);
      const billing = await createUser(t, { platformRole: 'billing' });
      const res = await t.http
        .get('/v1/transactions?limit=1')
        .set(billing.auth)
        .expect(200);
      expect(res.body.items).toEqual([
        expect.objectContaining({
          id: made.body.id,
          amountPkr: 4321,
          clubName: club.name,
        }),
      ]);
      expect(res.body.nextCursor).toEqual(expect.any(String));
      const next = await t.http
        .get('/v1/transactions')
        .query({ limit: 1, cursor: res.body.nextCursor })
        .set(billing.auth)
        .expect(200);
      expect(next.body.items[0].id).not.toBe(made.body.id);
      await t.http.get('/v1/transactions').set(people.owner!.auth).expect(403);
    });
  });

  describe('fund goals', () => {
    it('are a Pro feature: refused on Free, allowed on Pro or during a trial', async () => {
      const free = await staffedClub();
      const res = await t.http
        .post(`/v1/clubs/${free.club.id}/fund-goals`)
        .set(free.owner.auth)
        .send({ title: 'New mat', targetPkr: 50000 })
        .expect(403);
      expect(res.body).toMatchObject({
        code: 'PLAN_REQUIRED',
        message: FUND_GOALS_PRO,
      });
      await t.http
        .put(`/v1/clubs/${free.club.id}/fund-goals/${randomUUID()}`)
        .set(free.owner.auth)
        .send({ title: 'New mat', targetPkr: 50000 })
        .expect(403);

      await t.db
        .update(clubs)
        .set({ trialEndsAt: new Date(Date.now() + 86_400_000) })
        .where(eq(clubs.id, free.club.id));
      await t.http
        .post(`/v1/clubs/${free.club.id}/fund-goals`)
        .set(free.owner.auth)
        .send({ title: 'New mat', targetPkr: 50000, deadline: '2027-03-31' })
        .expect(201)
        .expect((r) =>
          expect(r.body).toMatchObject({
            clubId: free.club.id,
            title: 'New mat',
            targetPkr: 50000,
            deadline: '2027-03-31',
            raisedPkr: 0,
          }),
        );
    });

    it('lets owner, admin and treasurer manage them, not scorers; members and platform admins read them', async () => {
      const { club, people } = await staffedClub({ plan: 'pro' });
      for (const role of ['owner', 'admin', 'treasurer']) {
        await t.http
          .post(`/v1/clubs/${club.id}/fund-goals`)
          .set(people[role]!.auth)
          .send({ title: `Goal by ${role}`, targetPkr: 1000 })
          .expect(201);
      }
      const refused = await t.http
        .post(`/v1/clubs/${club.id}/fund-goals`)
        .set(people.scorer!.auth)
        .send({ title: 'Scorer goal', targetPkr: 1000 })
        .expect(403);
      expect(refused.body.code).toBe('ROLE_NOT_ALLOWED');
      const list = await t.http
        .get(`/v1/clubs/${club.id}/fund-goals`)
        .set(people.member!.auth)
        .expect(200);
      expect(list.body.map((g: { title: string }) => g.title)).toEqual([
        'Goal by owner',
        'Goal by admin',
        'Goal by treasurer',
      ]);
      const billing = await createUser(t, { platformRole: 'billing' });
      await t.http
        .get(`/v1/clubs/${club.id}/fund-goals`)
        .set(billing.auth)
        .expect(200);
      await t.http
        .post(`/v1/clubs/${club.id}/fund-goals`)
        .set(billing.auth)
        .send({ title: 'Billing goal', targetPkr: 1000 })
        .expect(403);
      for (const body of [
        { title: 'X', targetPkr: 0 },
        { title: 'X' },
        { title: 'X', targetPkr: 10, deadline: 'soon' },
      ]) {
        await t.http
          .post(`/v1/clubs/${club.id}/fund-goals`)
          .set(people.owner!.auth)
          .send(body)
          .expect(400);
      }
    });

    it('count active money in towards the goal as raised', async () => {
      const { club, people } = await staffedClub({ plan: 'pro' });
      const goal = await t.http
        .post(`/v1/clubs/${club.id}/fund-goals`)
        .set(people.owner!.auth)
        .send({ title: 'Nets', targetPkr: 10000 })
        .expect(201);
      const add = (over: Record<string, unknown>) =>
        t.http
          .post(`/v1/clubs/${club.id}/transactions`)
          .set(people.treasurer!.auth)
          .send(
            entry({ category: 'Donation', fundGoalId: goal.body.id, ...over }),
          )
          .expect(201);
      await add({ amountPkr: 500 });
      await add({ amountPkr: 300 });
      await add({ amountPkr: 100, direction: 'out', category: 'Kits' });
      const voided = await add({ amountPkr: 9000 });
      await t.http
        .post(`/v1/transactions/${voided.body.id}/void`)
        .set(people.treasurer!.auth)
        .send({ reason: 'Wrong goal' })
        .expect(200);
      const list = await t.http
        .get(`/v1/clubs/${club.id}/fund-goals`)
        .set(people.member!.auth)
        .expect(200);
      expect(list.body).toEqual([
        expect.objectContaining({ id: goal.body.id, raisedPkr: 800 }),
      ]);
    });

    it('can be changed while on Pro, and deleted on Pro only; payments towards them stay', async () => {
      const { club, people } = await staffedClub({ plan: 'pro' });
      const goal = await t.http
        .post(`/v1/clubs/${club.id}/fund-goals`)
        .set(people.owner!.auth)
        .send({ title: 'Roller', targetPkr: 20000 })
        .expect(201);
      const paid = await t.http
        .post(`/v1/clubs/${club.id}/transactions`)
        .set(people.owner!.auth)
        .send(entry({ fundGoalId: goal.body.id }))
        .expect(201);
      await t.http
        .patch(`/v1/fund-goals/${goal.body.id}`)
        .set(people.admin!.auth)
        .send({ title: 'Heavy roller', deadline: null })
        .expect(200)
        .expect((r) =>
          expect(r.body).toMatchObject({
            title: 'Heavy roller',
            deadline: null,
            raisedPkr: 1000,
          }),
        );

      await t.db
        .update(clubs)
        .set({ plan: 'free' })
        .where(eq(clubs.id, club.id));
      await t.http
        .patch(`/v1/fund-goals/${goal.body.id}`)
        .set(people.owner!.auth)
        .send({ title: 'On Free' })
        .expect(403);
      const refused = await t.http
        .delete(`/v1/fund-goals/${goal.body.id}`)
        .set(people.owner!.auth)
        .expect(403);
      expect(refused.body.code).toBe('PLAN_REQUIRED');

      await t.db
        .update(clubs)
        .set({ plan: 'pro' })
        .where(eq(clubs.id, club.id));
      await t.http
        .delete(`/v1/fund-goals/${goal.body.id}`)
        .set(people.scorer!.auth)
        .expect(403);
      await t.http
        .delete(`/v1/fund-goals/${goal.body.id}`)
        .set(people.treasurer!.auth)
        .expect(204);
      const [kept] = await t.db
        .select()
        .from(transactions)
        .where(eq(transactions.id, paid.body.id));
      expect(kept).toMatchObject({ fundGoalId: null, status: 'active' });
      const audit = await auditOf(paid.body.id);
      expect(audit.at(-1)).toMatchObject({
        action: 'UPDATE',
        actor: people.treasurer!.id,
      });
      expect(audit.at(-1)!.after).toMatchObject({ fund_goal_id: null });
      await t.http
        .delete(`/v1/fund-goals/${goal.body.id}`)
        .set(people.treasurer!.auth)
        .expect(404);
    });

    it('upsert with the id from the phone, and list for the admin panel', async () => {
      const { club, people } = await staffedClub({ plan: 'pro' });
      const id = randomUUID();
      await t.http
        .put(`/v1/clubs/${club.id}/fund-goals/${id}`)
        .set(people.owner!.auth)
        .send({ title: 'Offline goal', targetPkr: 3000 })
        .expect(200);
      await t.http
        .put(`/v1/clubs/${club.id}/fund-goals/${id}`)
        .set(people.owner!.auth)
        .send({ title: 'Offline goal 2', targetPkr: 3500 })
        .expect(200)
        .expect((r) =>
          expect(r.body).toMatchObject({
            id,
            title: 'Offline goal 2',
            targetPkr: 3500,
          }),
        );
      const admin = await createUser(t, { platformRole: 'support' });
      const res = await t.http
        .get('/v1/fund-goals')
        .set(admin.auth)
        .expect(200);
      expect(res.body.items).toContainEqual(
        expect.objectContaining({
          id,
          clubName: club.name,
          raisedPkr: 0,
        }),
      );
      await t.http.get('/v1/fund-goals').set(people.owner!.auth).expect(403);
    });
  });
});
