import { randomUUID } from 'node:crypto';
import { asc, eq } from 'drizzle-orm';
import {
  auditLog,
  categories,
  clubs,
  transactions,
} from '../../src/database/schema/index.js';
import {
  addMember,
  createClub,
  createUser,
  type TestUser,
} from '../support/factories.js';
import { createTestApp, type TestApp } from '../support/test-app.js';

const CATEGORIES_PRO =
  'Custom categories are a Pro feature. Start the free trial or upgrade to Pro.';

describe('supporters, categories, fee plans and dues (legacy policies)', () => {
  let t: TestApp;

  beforeAll(async () => {
    t = await createTestApp();
  });
  afterAll(() => t.close());

  async function staffedClub(opts: { plan?: 'free' | 'pro' } = {}) {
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

  describe('supporters', () => {
    it('are added by owner, admin and treasurer (not scorers) and read by every member', async () => {
      const { club, people } = await staffedClub();
      for (const [role, name] of [
        ['owner', 'Zubair Traders'],
        ['admin', 'Ahmed Sweets'],
        ['treasurer', 'Malik Sports'],
      ] as const) {
        await t.http
          .post(`/v1/clubs/${club.id}/supporters`)
          .set(people[role]!.auth)
          .send({ name, ...(role === 'admin' ? { type: 'sponsor' } : {}) })
          .expect(201);
      }
      const refused = await t.http
        .post(`/v1/clubs/${club.id}/supporters`)
        .set(people.scorer!.auth)
        .send({ name: 'Nope' })
        .expect(403);
      expect(refused.body.code).toBe('ROLE_NOT_ALLOWED');
      const list = await t.http
        .get(`/v1/clubs/${club.id}/supporters`)
        .set(people.member!.auth)
        .expect(200);
      expect(list.body).toEqual([
        expect.objectContaining({ name: 'Ahmed Sweets', type: 'sponsor' }),
        expect.objectContaining({
          name: 'Malik Sports',
          type: 'donor',
          phone: null,
        }),
        expect.objectContaining({ name: 'Zubair Traders', type: 'donor' }),
      ]);
      const outsider = await createUser(t);
      await t.http
        .get(`/v1/clubs/${club.id}/supporters`)
        .set(outsider.auth)
        .expect(403);
      await t.http
        .post(`/v1/clubs/${club.id}/supporters`)
        .set(people.owner!.auth)
        .send({ name: 'X', type: 'friend' })
        .expect(400);
    });

    it("keep one row per id from the phone, and refuse another club's id", async () => {
      const a = await staffedClub();
      const b = await staffedClub();
      const id = randomUUID();
      await t.http
        .post(`/v1/clubs/${a.club.id}/supporters`)
        .set(a.owner.auth)
        .send({ id, name: 'First', phone: '0300' })
        .expect(201);
      await t.http
        .post(`/v1/clubs/${a.club.id}/supporters`)
        .set(a.owner.auth)
        .send({ id, name: 'Second' })
        .expect(201)
        .expect((r) =>
          expect(r.body).toMatchObject({ id, name: 'Second', phone: '0300' }),
        );
      const res = await t.http
        .post(`/v1/clubs/${b.club.id}/supporters`)
        .set(b.owner.auth)
        .send({ id, name: 'Stolen' })
        .expect(409);
      expect(res.body.code).toBe('ID_TAKEN');
    });

    it("are changed and removed by the club's money roles; entries from them stay without the link", async () => {
      const a = await staffedClub();
      const b = await staffedClub();
      const sup = await t.http
        .post(`/v1/clubs/${a.club.id}/supporters`)
        .set(a.owner.auth)
        .send({ name: 'Old name' })
        .expect(201);
      await t.http
        .patch(`/v1/supporters/${sup.body.id}`)
        .set(a.people.treasurer!.auth)
        .send({ name: 'New name', phone: null, type: 'sponsor' })
        .expect(200)
        .expect((r) =>
          expect(r.body).toMatchObject({
            name: 'New name',
            phone: null,
            type: 'sponsor',
          }),
        );
      await t.http
        .patch(`/v1/supporters/${sup.body.id}`)
        .set(b.owner.auth)
        .send({ name: 'Hijack' })
        .expect(403);
      await t.http
        .delete(`/v1/supporters/${sup.body.id}`)
        .set(a.people.member!.auth)
        .expect(403);

      const paid = await t.http
        .post(`/v1/clubs/${a.club.id}/transactions`)
        .set(a.owner.auth)
        .send({
          direction: 'in',
          amountPkr: 5000,
          category: 'Sponsorship',
          supporterId: sup.body.id,
          partyType: 'sponsor',
        })
        .expect(201);
      await t.http
        .delete(`/v1/supporters/${sup.body.id}`)
        .set(a.people.admin!.auth)
        .expect(204);
      const [kept] = await t.db
        .select()
        .from(transactions)
        .where(eq(transactions.id, paid.body.id));
      expect(kept).toMatchObject({ supporterId: null, amountPkr: 5000 });
      const audit = await t.db
        .select()
        .from(auditLog)
        .where(eq(auditLog.rowId, paid.body.id))
        .orderBy(asc(auditLog.id));
      expect(audit.map((x) => x.action)).toEqual(['INSERT', 'UPDATE']);
      expect(audit[1]).toMatchObject({ actor: a.people.admin!.id });
      expect(audit[1]!.after).toMatchObject({ supporter_id: null });
      await t.http
        .patch(`/v1/supporters/${sup.body.id}`)
        .set(a.owner.auth)
        .send({ name: 'Gone' })
        .expect(404);
    });
  });

  describe('categories', () => {
    it("lists the default categories and the club's own, by direction", async () => {
      const { club, people } = await staffedClub({ plan: 'pro' });
      const other = await staffedClub({ plan: 'pro' });
      await t.http
        .post(`/v1/clubs/${club.id}/categories`)
        .set(people.treasurer!.auth)
        .send({ name: 'Umpire fees', direction: 'out' })
        .expect(201)
        .expect((r) =>
          expect(r.body).toMatchObject({
            clubId: club.id,
            name: 'Umpire fees',
            direction: 'out',
            isDefault: false,
          }),
        );
      await t.http
        .post(`/v1/clubs/${other.club.id}/categories`)
        .set(other.owner.auth)
        .send({ name: 'Secret', direction: 'out' })
        .expect(201);

      const all = await t.http
        .get(`/v1/clubs/${club.id}/categories`)
        .set(people.member!.auth)
        .expect(200);
      expect(all.body).toHaveLength(17);
      const names = all.body.map((c: { name: string }) => c.name);
      expect(names).toContain('Umpire fees');
      expect(names).not.toContain('Secret');
      expect(all.body[0]).toMatchObject({
        clubId: null,
        direction: 'in',
        isDefault: true,
      });
      // The club's own come after the defaults of the same direction.
      expect(all.body.at(-1)).toMatchObject({ name: 'Umpire fees' });

      const out = await t.http
        .get(`/v1/clubs/${club.id}/categories?direction=out`)
        .set(people.member!.auth)
        .expect(200);
      expect(out.body).toHaveLength(9);
      expect(
        out.body.every((c: { direction: string }) => c.direction === 'out'),
      ).toBe(true);
      await t.http
        .get(`/v1/clubs/${club.id}/categories?direction=up`)
        .set(people.member!.auth)
        .expect(400);
      const outsider = await createUser(t);
      await t.http
        .get(`/v1/clubs/${club.id}/categories`)
        .set(outsider.auth)
        .expect(403);
    });

    it('can only be added by money roles of a Pro club (or one on a trial)', async () => {
      const { club, people } = await staffedClub();
      const res = await t.http
        .post(`/v1/clubs/${club.id}/categories`)
        .set(people.owner!.auth)
        .send({ name: 'Umpire fees', direction: 'out' })
        .expect(403);
      expect(res.body).toMatchObject({
        code: 'PLAN_REQUIRED',
        message: CATEGORIES_PRO,
      });
      await t.db
        .update(clubs)
        .set({ trialEndsAt: new Date(Date.now() + 86_400_000) })
        .where(eq(clubs.id, club.id));
      await t.http
        .post(`/v1/clubs/${club.id}/categories`)
        .set(people.admin!.auth)
        .send({ name: 'Umpire fees', direction: 'out' })
        .expect(201);
      await t.http
        .post(`/v1/clubs/${club.id}/categories`)
        .set(people.scorer!.auth)
        .send({ name: 'Scorer fees', direction: 'out' })
        .expect(403);
      await t.http
        .post(`/v1/clubs/${club.id}/categories`)
        .set(people.owner!.auth)
        .send({ name: '', direction: 'out' })
        .expect(400);
      const own = await t.db
        .select()
        .from(categories)
        .where(eq(categories.clubId, club.id));
      expect(own).toHaveLength(1);
    });
  });

  describe('fee plans', () => {
    it('are written by owner and treasurer (not admins) and read by every member', async () => {
      const { club, people } = await staffedClub();
      const plan = await t.http
        .post(`/v1/clubs/${club.id}/fee-plans`)
        .set(people.treasurer!.auth)
        .send({ type: 'monthly', amountPkr: 1500 })
        .expect(201);
      expect(plan.body).toMatchObject({
        clubId: club.id,
        type: 'monthly',
        amountPkr: 1500,
      });
      await t.http
        .post(`/v1/clubs/${club.id}/fee-plans`)
        .set(people.owner!.auth)
        .send({ type: 'per_match', amountPkr: 300 })
        .expect(201);
      const refused = await t.http
        .post(`/v1/clubs/${club.id}/fee-plans`)
        .set(people.admin!.auth)
        .send({ type: 'monthly', amountPkr: 1 })
        .expect(403);
      expect(refused.body.code).toBe('ROLE_NOT_ALLOWED');
      await t.http
        .post(`/v1/clubs/${club.id}/fee-plans`)
        .set(people.owner!.auth)
        .send({ type: 'yearly', amountPkr: 1 })
        .expect(400);
      const list = await t.http
        .get(`/v1/clubs/${club.id}/fee-plans`)
        .set(people.member!.auth)
        .expect(200);
      expect(list.body).toHaveLength(2);

      await t.http
        .patch(`/v1/fee-plans/${plan.body.id}`)
        .set(people.admin!.auth)
        .send({ amountPkr: 1 })
        .expect(403);
      await t.http
        .patch(`/v1/fee-plans/${plan.body.id}`)
        .set(people.owner!.auth)
        .send({ amountPkr: 1800 })
        .expect(200)
        .expect((r) => expect(r.body.amountPkr).toBe(1800));
      await t.http
        .delete(`/v1/fee-plans/${plan.body.id}`)
        .set(people.treasurer!.auth)
        .expect(204);
      await t.http
        .delete(`/v1/fee-plans/${plan.body.id}`)
        .set(people.treasurer!.auth)
        .expect(404);
    });
  });

  describe('dues', () => {
    it('are written by owner and treasurer, one per member and period', async () => {
      const { club, people, rows } = await staffedClub();
      const due = await t.http
        .post(`/v1/clubs/${club.id}/dues`)
        .set(people.treasurer!.auth)
        .send({ memberId: rows.member, period: '2026-12-01', amountPkr: 1000 })
        .expect(201);
      expect(due.body).toMatchObject({
        clubId: club.id,
        memberId: rows.member,
        period: '2026-12-01',
        amountPkr: 1000,
        status: 'pending',
      });
      const twice = await t.http
        .post(`/v1/clubs/${club.id}/dues`)
        .set(people.owner!.auth)
        .send({ memberId: rows.member, period: '2026-12-01', amountPkr: 1 })
        .expect(409);
      expect(twice.body.code).toBe('DUE_EXISTS');
      await t.http
        .post(`/v1/clubs/${club.id}/dues`)
        .set(people.admin!.auth)
        .send({ memberId: rows.member, period: '2026-11-01', amountPkr: 1 })
        .expect(403);

      const other = await staffedClub();
      const foreign = await t.http
        .post(`/v1/clubs/${club.id}/dues`)
        .set(people.owner!.auth)
        .send({
          memberId: other.rows.member,
          period: '2026-12-01',
          amountPkr: 1,
        })
        .expect(422);
      expect(foreign.body.code).toBe('MEMBER_NOT_FOUND');

      await t.http
        .patch(`/v1/dues/${due.body.id}`)
        .set(people.owner!.auth)
        .send({ status: 'paid' })
        .expect(200)
        .expect((r) => expect(r.body.status).toBe('paid'));
      await t.http
        .patch(`/v1/dues/${due.body.id}`)
        .set(people.owner!.auth)
        .send({ status: 'late' })
        .expect(400);
      await t.http
        .patch(`/v1/dues/${due.body.id}`)
        .set(other.owner.auth)
        .send({ status: 'waived' })
        .expect(403);
      await t.http
        .delete(`/v1/dues/${due.body.id}`)
        .set(people.member!.auth)
        .expect(403);
      await t.http
        .delete(`/v1/dues/${due.body.id}`)
        .set(people.treasurer!.auth)
        .expect(204);
    });

    it('are listed newest period first for members and platform admins, with filters and pages', async () => {
      const { club, people, rows } = await staffedClub();
      for (const [memberId, period, status] of [
        [rows.member, '2026-10-01', 'paid'],
        [rows.member, '2026-11-01', 'pending'],
        [rows.scorer, '2026-11-01', 'pending'],
        [rows.member, '2026-12-01', 'pending'],
      ] as const) {
        await t.http
          .post(`/v1/clubs/${club.id}/dues`)
          .set(people.owner!.auth)
          .send({ memberId, period, amountPkr: 1000, status })
          .expect(201);
      }
      const first = await t.http
        .get(`/v1/clubs/${club.id}/dues?limit=3`)
        .set(people.member!.auth)
        .expect(200);
      expect(first.body.items.map((d: { period: string }) => d.period)).toEqual(
        ['2026-12-01', '2026-11-01', '2026-11-01'],
      );
      const second = await t.http
        .get(`/v1/clubs/${club.id}/dues`)
        .query({ limit: 3, cursor: first.body.nextCursor })
        .set(people.member!.auth)
        .expect(200);
      expect(second.body).toEqual({
        items: [expect.objectContaining({ period: '2026-10-01' })],
        nextCursor: null,
      });
      const mine = await t.http
        .get(`/v1/clubs/${club.id}/dues`)
        .query({ memberId: rows.member, status: 'pending' })
        .set(people.member!.auth)
        .expect(200);
      expect(mine.body.items).toHaveLength(2);

      const billing = await createUser(t, { platformRole: 'billing' });
      await t.http
        .get(`/v1/clubs/${club.id}/dues`)
        .set(billing.auth)
        .expect(200);
      const outsider = await createUser(t);
      await t.http
        .get(`/v1/clubs/${club.id}/dues`)
        .set(outsider.auth)
        .expect(403);
    });
  });
});
