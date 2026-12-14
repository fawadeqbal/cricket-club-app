import { randomUUID } from 'node:crypto';
import { EventEmitter2 } from '@nestjs/event-emitter';
import { and, asc, eq } from 'drizzle-orm';
import {
  auditLog,
  clubMembers,
  clubs,
  dues,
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

type Linked = DomainEventMap['club.member.linked'];

describe('club members (legacy club_members policies, enforce_member_limit, guard_member_fees, audit)', () => {
  let t: TestApp;
  const linked: Linked[] = [];

  beforeAll(async () => {
    t = await createTestApp();
    t.get(EventEmitter2).on('club.member.linked', (e: Linked) => {
      linked.push(e);
    });
  });
  afterAll(() => t.close());

  /** A club with a signed-in person in every role. */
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

  const auditOf = (rowId: string) =>
    t.db
      .select()
      .from(auditLog)
      .where(eq(auditLog.rowId, rowId))
      .orderBy(asc(auditLog.id));

  describe('GET /v1/clubs/:clubId/members', () => {
    it('lists members by name for any member and platform admins, not outsiders', async () => {
      const { club, people } = await staffedClub();
      const res = await t.http
        .get(`/v1/clubs/${club.id}/members`)
        .set(people.member!.auth)
        .expect(200);
      // By name in the database's order (C collation, as in Supabase).
      expect(res.body.map((m: { name: string }) => m.name)).toEqual([
        'Owner',
        'admin',
        'member',
        'scorer',
        'treasurer',
      ]);
      expect(res.body[1]).toMatchObject({
        clubId: club.id,
        role: 'admin',
        status: 'active',
        monthlyFee: 1000,
        feePeriod: 'monthly',
        feePlans: [],
      });
      const billing = await createUser(t, { platformRole: 'billing' });
      await t.http
        .get(`/v1/clubs/${club.id}/members`)
        .set(billing.auth)
        .expect(200);
      const outsider = await createUser(t);
      const refused = await t.http
        .get(`/v1/clubs/${club.id}/members`)
        .set(outsider.auth)
        .expect(403);
      expect(refused.body.code).toBe('NOT_A_MEMBER');
    });
  });

  describe('POST /v1/clubs/:clubId/members', () => {
    it('lets owner, admin and treasurer add members (with the audit entry), not scorers or members', async () => {
      const { club, people } = await staffedClub();
      for (const role of ['owner', 'admin', 'treasurer']) {
        const res = await t.http
          .post(`/v1/clubs/${club.id}/members`)
          .set(people[role]!.auth)
          .send({ name: `Added by ${role}`, phone: '0300', monthlyFee: 800 })
          .expect(201);
        expect(res.body).toMatchObject({
          clubId: club.id,
          name: `Added by ${role}`,
          phone: '0300',
          role: 'member',
          status: 'active',
          monthlyFee: 800,
          profileId: null,
        });
        const [audit] = await auditOf(res.body.id);
        expect(audit).toMatchObject({
          clubId: club.id,
          tableName: 'club_members',
          action: 'INSERT',
          actor: people[role]!.id,
          before: null,
        });
        expect(audit!.after).toMatchObject({
          name: `Added by ${role}`,
          monthly_fee: 800,
        });
      }
      for (const role of ['scorer', 'member']) {
        const res = await t.http
          .post(`/v1/clubs/${club.id}/members`)
          .set(people[role]!.auth)
          .send({ name: 'Nope' })
          .expect(403);
        expect(res.body.code).toBe('ROLE_NOT_ALLOWED');
      }
    });

    it('lets platform support add, edit and remove members, not billing (admin_panel_test)', async () => {
      const owner = await createUser(t);
      const club = await createClub(t, owner);
      const support = await createUser(t, { platformRole: 'support' });
      const billing = await createUser(t, { platformRole: 'billing' });
      const res = await t.http
        .post(`/v1/clubs/${club.id}/members`)
        .set(support.auth)
        .send({ name: 'From support', role: 'scorer', monthlyFee: 300 })
        .expect(201);
      await t.http
        .patch(`/v1/members/${res.body.id}`)
        .set(support.auth)
        .send({ name: 'Edited by support', monthlyFee: 400 })
        .expect(200)
        .expect((r) =>
          expect(r.body).toMatchObject({
            name: 'Edited by support',
            monthlyFee: 400,
          }),
        );
      await t.http
        .post(`/v1/clubs/${club.id}/members`)
        .set(billing.auth)
        .send({ name: 'From billing' })
        .expect(403);
      await t.http
        .patch(`/v1/members/${res.body.id}`)
        .set(billing.auth)
        .send({ name: 'Billing edit' })
        .expect(403);
      await t.http
        .delete(`/v1/members/${res.body.id}`)
        .set(billing.auth)
        .expect(403);
      await t.http
        .delete(`/v1/members/${res.body.id}`)
        .set(support.auth)
        .expect(204);
      const left = await t.db
        .select()
        .from(clubMembers)
        .where(eq(clubMembers.id, res.body.id));
      expect(left).toEqual([]);
    });

    it('refuses bad fields, and fields the API does not take (profileId, clubId)', async () => {
      const owner = await createUser(t);
      const club = await createClub(t, owner);
      const other = await createUser(t);
      for (const body of [
        {},
        { name: 'X', role: 'king' },
        { name: 'X', status: 'gone' },
        { name: 'X', feePeriod: 'yearly' },
        { name: 'X', monthlyFee: -5 },
        { name: 'X', monthlyFee: 1.5 },
        { name: 'X', feePlans: 'monthly' },
        { name: 'X', joinedOn: '2026-13-01' },
        { name: 'X', profileId: other.id },
        { name: 'X', clubId: club.id },
        { name: 'X', id: 'not-a-uuid' },
        { name: null },
      ]) {
        const res = await t.http
          .post(`/v1/clubs/${club.id}/members`)
          .set(owner.auth)
          .send(body)
          .expect(400);
        expect(res.body.code).toBe('VALIDATION_FAILED');
      }
    });

    it('is refused while the club is suspended', async () => {
      const owner = await createUser(t);
      const club = await createClub(t, owner, { status: 'suspended' });
      const res = await t.http
        .post(`/v1/clubs/${club.id}/members`)
        .set(owner.auth)
        .send({ name: 'Late' })
        .expect(403);
      expect(res.body.code).toBe('CLUB_SUSPENDED');
    });

    it("stops at the plan's member limit, counting active members only; Pro has none", async () => {
      const owner = await createUser(t);
      const club = await createClub(t, owner);
      await t.db.insert(clubMembers).values(
        Array.from({ length: 23 }, (_, i) => ({
          clubId: club.id,
          name: `M${i}`,
        })),
      );
      await t.db
        .insert(clubMembers)
        .values({ clubId: club.id, name: 'Old', status: 'inactive' });
      // 24 active: one more fits.
      await t.http
        .post(`/v1/clubs/${club.id}/members`)
        .set(owner.auth)
        .send({ name: 'Twenty-fifth' })
        .expect(201);
      const res = await t.http
        .post(`/v1/clubs/${club.id}/members`)
        .set(owner.auth)
        .send({ name: 'Twenty-sixth', status: 'inactive' })
        .expect(403);
      expect(res.body).toMatchObject({
        code: 'MEMBER_LIMIT_REACHED',
        message: 'Your plan allows up to 25 members. Upgrade to Pro for more.',
      });
      // Saving an existing row again is not a new member (legacy: skipped when the id exists).
      const [someone] = await t.db
        .select()
        .from(clubMembers)
        .where(
          and(eq(clubMembers.clubId, club.id), eq(clubMembers.name, 'M0')),
        );
      await t.http
        .put(`/v1/clubs/${club.id}/members/${someone!.id}`)
        .set(owner.auth)
        .send({ name: 'M0 renamed' })
        .expect(200);

      await t.db
        .update(clubs)
        .set({ plan: 'pro' })
        .where(eq(clubs.id, club.id));
      await t.http
        .post(`/v1/clubs/${club.id}/members`)
        .set(owner.auth)
        .send({ name: 'On Pro' })
        .expect(201);
    });
  });

  describe('fees (legacy guard_member_fees)', () => {
    it("keeps an existing member's fees when anyone but the owner edits them, but saves the rest", async () => {
      const { club, people } = await staffedClub();
      const created = await t.http
        .post(`/v1/clubs/${club.id}/members`)
        .set(people.treasurer!.auth)
        .send({
          name: 'Usman',
          monthlyFee: 900,
          feePeriod: 'weekly',
          admissionFee: 200,
          feePlans: [{ period: 'weekly', amount: 900 }],
        })
        .expect(201);
      // A treasurer sets the fees of a new member...
      expect(created.body).toMatchObject({
        monthlyFee: 900,
        feePeriod: 'weekly',
        admissionFee: 200,
        feePlans: [{ period: 'weekly', amount: 900 }],
      });
      // ...but not of an existing one.
      for (const role of ['treasurer', 'admin']) {
        const res = await t.http
          .patch(`/v1/members/${created.body.id}`)
          .set(people[role]!.auth)
          .send({
            name: `Usman (${role})`,
            monthlyFee: 1,
            feePeriod: 'none',
            admissionFee: 0,
            admissionWaived: true,
            feePlans: [],
          })
          .expect(200);
        expect(res.body).toMatchObject({
          name: `Usman (${role})`,
          monthlyFee: 900,
          feePeriod: 'weekly',
          admissionFee: 200,
          admissionWaived: false,
          feePlans: [{ period: 'weekly', amount: 900 }],
        });
      }
      const byOwner = await t.http
        .patch(`/v1/members/${created.body.id}`)
        .set(people.owner!.auth)
        .send({ monthlyFee: 1200, feePeriod: 'monthly', admissionWaived: true })
        .expect(200);
      expect(byOwner.body).toMatchObject({
        name: 'Usman (admin)',
        monthlyFee: 1200,
        feePeriod: 'monthly',
        admissionWaived: true,
      });
      const audit = await auditOf(created.body.id);
      expect(audit.map((a) => a.action)).toEqual([
        'INSERT',
        'UPDATE',
        'UPDATE',
        'UPDATE',
      ]);
      expect(audit[3]!.before).toMatchObject({ monthly_fee: 900 });
      expect(audit[3]!.after).toMatchObject({ monthly_fee: 1200 });
      expect(audit[3]!.actor).toBe(people.owner!.id);
    });
  });

  describe('PUT /v1/clubs/:clubId/members/:memberId (the offline outbox)', () => {
    it('makes the row once with the id from the phone, then saves changes to it', async () => {
      const { club, people } = await staffedClub();
      const id = randomUUID();
      const first = await t.http
        .put(`/v1/clubs/${club.id}/members/${id}`)
        .set(people.admin!.auth)
        .send({ id, name: 'Offline', monthlyFee: 600 })
        .expect(200);
      expect(first.body).toMatchObject({
        id,
        name: 'Offline',
        monthlyFee: 600,
      });
      const retry = await t.http
        .put(`/v1/clubs/${club.id}/members/${id.toUpperCase()}`)
        .set(people.admin!.auth)
        .send({ name: 'Offline edited', monthlyFee: 50 })
        .expect(200);
      // The admin's fee change on the existing row is not saved.
      expect(retry.body).toMatchObject({
        id,
        name: 'Offline edited',
        monthlyFee: 600,
      });
      const rows = await t.db
        .select()
        .from(clubMembers)
        .where(eq(clubMembers.id, id));
      expect(rows).toHaveLength(1);
      expect((await auditOf(id)).map((a) => a.action)).toEqual([
        'INSERT',
        'UPDATE',
      ]);

      // POST with an id is the same upsert.
      const posted = await t.http
        .post(`/v1/clubs/${club.id}/members`)
        .set(people.owner!.auth)
        .send({ id, name: 'Posted again' })
        .expect(201);
      expect(posted.body).toMatchObject({ id, name: 'Posted again' });
    });

    it("refuses another club's id, a different id in the body, and ids that are not uuids", async () => {
      const a = await staffedClub();
      const b = await staffedClub();
      const res = await t.http
        .put(`/v1/clubs/${a.club.id}/members/${b.rows.member}`)
        .set(a.owner.auth)
        .send({ name: 'Stolen' })
        .expect(409);
      expect(res.body.code).toBe('ID_TAKEN');
      const mismatch = await t.http
        .put(`/v1/clubs/${a.club.id}/members/${randomUUID()}`)
        .set(a.owner.auth)
        .send({ id: randomUUID(), name: 'Two ids' })
        .expect(400);
      expect(mismatch.body.code).toBe('ID_MISMATCH');
      const bad = await t.http
        .put(`/v1/clubs/${a.club.id}/members/abc`)
        .set(a.owner.auth)
        .send({ name: 'Bad' })
        .expect(400);
      expect(bad.body.code).toBe('INVALID_ID');
      const [row] = await t.db
        .select()
        .from(clubMembers)
        .where(eq(clubMembers.id, b.rows.member!));
      expect(row!.name).toBe('member');
    });
  });

  describe('PATCH /v1/members/:memberId', () => {
    it("finds the club from the member: managers of another club can't touch it", async () => {
      const a = await staffedClub();
      const b = await staffedClub();
      const res = await t.http
        .patch(`/v1/members/${b.rows.member}`)
        .set(a.owner.auth)
        .send({ name: 'Hijack' })
        .expect(403);
      expect(res.body.code).toBe('NOT_A_MEMBER');
      await t.http
        .patch(`/v1/members/${randomUUID()}`)
        .set(a.owner.auth)
        .send({ name: 'Ghost' })
        .expect(404);
      const scorer = await t.http
        .patch(`/v1/members/${a.rows.member}`)
        .set(a.people.scorer!.auth)
        .send({ name: 'Scorer edit' })
        .expect(403);
      expect(scorer.body.code).toBe('ROLE_NOT_ALLOWED');
      await t.http
        .patch(`/v1/members/${a.rows.member}`)
        .set(a.people.treasurer!.auth)
        .send({ role: 'scorer', status: 'inactive', joinedOn: '2025-01-31' })
        .expect(200)
        .expect((r) =>
          expect(r.body).toMatchObject({
            role: 'scorer',
            status: 'inactive',
            joinedOn: '2025-01-31',
          }),
        );
    });

    it("lets only the owner make someone an owner or change the owner's role", async () => {
      const a = await staffedClub();
      const [ownerRow] = await t.db
        .select({ id: clubMembers.id })
        .from(clubMembers)
        .where(
          and(eq(clubMembers.clubId, a.club.id), eq(clubMembers.role, 'owner')),
        );
      for (const who of ['admin', 'treasurer'] as const) {
        const self = await t.http
          .patch(`/v1/members/${a.rows[who]}`)
          .set(a.people[who]!.auth)
          .send({ role: 'owner' })
          .expect(403);
        expect(self.body.code).toBe('OWNER_ONLY');
        await t.http
          .patch(`/v1/members/${ownerRow!.id}`)
          .set(a.people[who]!.auth)
          .send({ role: 'member' })
          .expect(403);
      }
      const added = await t.http
        .post(`/v1/clubs/${a.club.id}/members`)
        .set(a.people.admin!.auth)
        .send({ name: 'New boss', role: 'owner' })
        .expect(403);
      expect(added.body.code).toBe('OWNER_ONLY');
      // Edits that keep the owner's role, and the owner's own changes, still work.
      await t.http
        .patch(`/v1/members/${ownerRow!.id}`)
        .set(a.people.admin!.auth)
        .send({ name: 'Owner renamed', role: 'owner' })
        .expect(200);
      await t.http
        .patch(`/v1/members/${a.rows.member}`)
        .set(a.owner.auth)
        .send({ role: 'owner' })
        .expect(200)
        .expect((r) => expect(r.body.role).toBe('owner'));
    });

    it('does not announce a link for edits that leave the sign-in alone', async () => {
      const { rows, people } = await staffedClub();
      const before = linked.length;
      await t.http
        .patch(`/v1/members/${rows.member}`)
        .set(people.owner!.auth)
        .send({ name: 'Renamed' })
        .expect(200);
      await t.settle();
      expect(linked.length).toBe(before);
    });
  });

  describe('DELETE /v1/members/:memberId', () => {
    it('lets only the owner remove members; their dues go, their ledger entries stay without them', async () => {
      const { club, people, rows } = await staffedClub();
      for (const role of ['admin', 'treasurer', 'member']) {
        const res = await t.http
          .delete(`/v1/members/${rows.member}`)
          .set(people[role]!.auth)
          .expect(403);
        expect(res.body.code).toBe('ROLE_NOT_ALLOWED');
      }
      const entry = await t.http
        .post(`/v1/clubs/${club.id}/transactions`)
        .set(people.treasurer!.auth)
        .send({
          direction: 'in',
          amountPkr: 1000,
          category: 'Monthly fee',
          memberId: rows.member,
        })
        .expect(201);
      await t.http
        .post(`/v1/clubs/${club.id}/dues`)
        .set(people.treasurer!.auth)
        .send({ memberId: rows.member, period: '2026-12-01', amountPkr: 1000 })
        .expect(201);

      await t.http
        .delete(`/v1/members/${rows.member}`)
        .set(people.owner!.auth)
        .expect(204);

      expect(
        await t.db
          .select()
          .from(clubMembers)
          .where(eq(clubMembers.id, rows.member!)),
      ).toEqual([]);
      expect(
        await t.db.select().from(dues).where(eq(dues.memberId, rows.member!)),
      ).toEqual([]);
      const [kept] = await t.db
        .select()
        .from(transactions)
        .where(eq(transactions.id, entry.body.id));
      expect(kept).toMatchObject({ memberId: null, amountPkr: 1000 });
      expect(kept!.updatedAt.getTime()).toBeGreaterThanOrEqual(
        new Date(entry.body.updatedAt).getTime(),
      );

      const memberAudit = await auditOf(rows.member!);
      expect(memberAudit.at(-1)).toMatchObject({
        action: 'DELETE',
        actor: people.owner!.id,
        after: null,
      });
      expect(memberAudit.at(-1)!.before).toMatchObject({ name: 'member' });
      const entryAudit = await auditOf(entry.body.id);
      expect(entryAudit.map((a) => a.action)).toEqual(['INSERT', 'UPDATE']);
      expect(entryAudit[1]!.before).toMatchObject({ member_id: rows.member });
      expect(entryAudit[1]!.after).toMatchObject({ member_id: null });

      await t.http
        .delete(`/v1/members/${rows.member}`)
        .set(people.owner!.auth)
        .expect(404);
    });
  });

  describe('GET /v1/members (admin panel)', () => {
    it("lists every club's members for platform admins, newest first, page by page", async () => {
      const owner = await createUser(t);
      const club = await createClub(t, owner, { name: 'Paging XI' });
      const added: string[] = [];
      for (const name of ['P1', 'P2', 'P3']) {
        const res = await t.http
          .post(`/v1/clubs/${club.id}/members`)
          .set(owner.auth)
          .send({ name })
          .expect(201);
        added.push(res.body.id);
      }
      const admin = await createUser(t, { platformRole: 'support' });
      const first = await t.http
        .get('/v1/members?limit=2')
        .set(admin.auth)
        .expect(200);
      expect(first.body.items).toHaveLength(2);
      expect(first.body.items[0]).toMatchObject({
        id: added[2],
        name: 'P3',
        clubName: 'Paging XI',
      });
      expect(first.body.items[0]).not.toHaveProperty('cursorAt');
      const second = await t.http
        .get('/v1/members')
        .query({ limit: 2, cursor: first.body.nextCursor })
        .set(admin.auth)
        .expect(200);
      expect(second.body.items[0].id).toBe(added[0]);

      const res = await t.http.get('/v1/members').set(owner.auth).expect(403);
      expect(res.body.code).toBe('PLATFORM_PERMISSION_REQUIRED');
    });
  });
});
