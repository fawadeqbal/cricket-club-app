import { EventEmitter2 } from '@nestjs/event-emitter';
import { and, eq } from 'drizzle-orm';
import {
  appSettings,
  auditLog,
  clubMembers,
  clubs,
} from '../../src/database/schema/index.js';
import type { DomainEventMap } from '../../src/infra/events/domain-events.js';
import { ClubsService } from '../../src/modules/clubs/clubs.service.js';
import { referralHead } from '../../src/modules/clubs/referral-code.service.js';
import {
  addMember,
  createClub,
  createUser,
  type TestUser,
} from '../support/factories.js';
import { createTestApp, type TestApp } from '../support/test-app.js';

type Linked = DomainEventMap['club.member.linked'];

/** Codes use letters and digits that can't be mistaken for each other. */
const CODE_CHAR = '[A-HJKMNP-Z2-9]';

describe('clubs (legacy create_club, join_club, public_invite, clubs policies)', () => {
  let t: TestApp;
  const linked: Linked[] = [];

  beforeAll(async () => {
    t = await createTestApp();
    t.get(EventEmitter2).on('club.member.linked', (e: Linked) => {
      linked.push(e);
    });
  });
  afterAll(() => t.close());

  const newClub = async (
    owner: TestUser,
    body: Record<string, unknown> = { name: 'Lahore Lions', city: 'Lahore' },
  ) => {
    const res = await t.http
      .post('/v1/clubs')
      .set(owner.auth)
      .send(body)
      .expect(201);
    return res.body as {
      id: string;
      inviteCode: string;
      referralCode: string;
      membership: { memberId: string; role: string };
    };
  };

  describe('POST /v1/clubs', () => {
    it('makes a Free, active club with the caller as owner, an invite code and a referral code', async () => {
      const owner = await createUser(t);
      const res = await t.http
        .post('/v1/clubs')
        .set(owner.auth)
        .send({ name: '  Islamabad United ', city: 'Islamabad' })
        .expect(201);
      expect(res.body).toMatchObject({
        name: 'Islamabad United',
        city: 'Islamabad',
        plan: 'free',
        status: 'active',
        trialEndsAt: null,
        planExpiresAt: null,
        referredBy: null,
        createdBy: owner.id,
        membership: { role: 'owner' },
      });
      expect(res.body.referralCode).toMatch(
        new RegExp(`^ISLAM${CODE_CHAR}{4}$`),
      );
      expect(res.body.inviteCode).toMatch(new RegExp(`^${CODE_CHAR}{8}$`));
      expect(res.body).not.toHaveProperty('notes');

      const members = await t.db
        .select()
        .from(clubMembers)
        .where(eq(clubMembers.clubId, res.body.id));
      expect(members).toEqual([
        expect.objectContaining({
          id: res.body.membership.memberId,
          profileId: owner.id,
          name: 'Owner',
          role: 'owner',
          status: 'active',
          monthlyFee: 1000,
          feePeriod: 'monthly',
        }),
      ]);
    });

    it('writes the owner row to the audit log and announces the link after commit', async () => {
      const owner = await createUser(t);
      const club = await newClub(owner, {
        name: 'Karachi Kings',
        ownerName: 'Kamran',
      });
      const rows = await t.db
        .select()
        .from(auditLog)
        .where(eq(auditLog.clubId, club.id));
      expect(rows).toHaveLength(1);
      expect(rows[0]).toMatchObject({
        tableName: 'club_members',
        rowId: club.membership.memberId,
        action: 'INSERT',
        before: null,
        actor: owner.id,
      });
      expect(rows[0]!.after).toMatchObject({
        name: 'Kamran',
        role: 'owner',
        profile_id: owner.id,
        club_id: club.id,
      });
      await t.settle();
      expect(linked).toContainEqual({
        clubId: club.id,
        memberId: club.membership.memberId,
        profileId: owner.id,
        previousProfileId: null,
        role: 'owner',
      });
    });

    it('makes the referral code from the name: first five letters or digits, else CLUB', async () => {
      expect(referralHead('Islamabad United')).toBe('ISLAM');
      expect(referralHead('Élan ß Club')).toBe('LANCL');
      expect(referralHead('XI')).toBe('CLUB');
      expect(referralHead('11 Stars')).toBe('11STA');
      const owner = await createUser(t);
      const club = await newClub(owner, { name: 'XI' });
      expect(club.referralCode).toMatch(new RegExp(`^CLUB${CODE_CHAR}{4}$`));
    });

    it('refuses bad input, plan or referral fields, and callers who are not signed in', async () => {
      const owner = await createUser(t);
      await t.http.post('/v1/clubs').send({ name: 'Nobody' }).expect(401);
      const short = await t.http
        .post('/v1/clubs')
        .set(owner.auth)
        .send({ name: 'A' })
        .expect(400);
      expect(short.body.code).toBe('VALIDATION_FAILED');
      // Legacy clubs_guard_billing: a new club can't pick its plan or referrer.
      for (const extra of [
        { plan: 'pro' },
        { trialEndsAt: '2030-01-01T00:00:00Z' },
        { referredBy: owner.id },
        { status: 'suspended' },
      ]) {
        const res = await t.http
          .post('/v1/clubs')
          .set(owner.auth)
          .send({ name: 'Sneaky XI', ...extra })
          .expect(400);
        expect(res.body.code).toBe('VALIDATION_FAILED');
      }
    });
  });

  describe('GET /v1/clubs', () => {
    it("lists the caller's active memberships by club name, with role and member id", async () => {
      const me = await createUser(t);
      const other = await createUser(t);
      const mine = await createClub(t, me, { name: 'Zebra XI' });
      const theirs = await createClub(t, other, { name: 'Alpha XI' });
      const left = await createClub(t, other, { name: 'Beta XI' });
      const m = await addMember(t, theirs.id, 'treasurer', me);
      const gone = await addMember(t, left.id, 'member', me);
      await t.db
        .update(clubMembers)
        .set({ status: 'inactive' })
        .where(eq(clubMembers.id, gone.id));
      await createClub(t, other, { name: 'Not mine' });

      const res = await t.http.get('/v1/clubs').set(me.auth).expect(200);
      expect(res.body).toEqual([
        expect.objectContaining({
          clubId: theirs.id,
          name: 'Alpha XI',
          memberId: m.id,
          role: 'treasurer',
          plan: 'free',
          status: 'active',
        }),
        expect.objectContaining({
          clubId: mine.id,
          name: 'Zebra XI',
          role: 'owner',
        }),
      ]);
      await t.http.get('/v1/clubs').expect(401);
    });
  });

  describe('POST /v1/clubs/join', () => {
    it("joins with the invite code on the club's fees, and a second join changes nothing", async () => {
      const owner = await createUser(t);
      const club = await newClub(owner);
      await t.http
        .patch(`/v1/clubs/${club.id}`)
        .set(owner.auth)
        .send({
          defaultFeePeriod: 'weekly',
          weeklyFeePkr: 300,
          admissionFeePkr: 500,
        })
        .expect(200);

      const joiner = await createUser(t);
      const res = await t.http
        .post('/v1/clubs/join')
        .set(joiner.auth)
        .send({
          code: ` ${club.inviteCode.toLowerCase()} `,
          name: 'Ali',
          phone: '03001112222',
        })
        .expect(200);
      expect(res.body).toEqual({
        clubId: club.id,
        memberId: expect.any(String),
        result: 'joined',
      });
      const [row] = await t.db
        .select()
        .from(clubMembers)
        .where(eq(clubMembers.id, res.body.memberId));
      expect(row).toMatchObject({
        profileId: joiner.id,
        name: 'Ali',
        phone: '03001112222',
        role: 'member',
        status: 'active',
        feePeriod: 'weekly',
        monthlyFee: 300,
        admissionFee: 500,
      });
      const [audit] = await t.db
        .select()
        .from(auditLog)
        .where(and(eq(auditLog.rowId, row!.id), eq(auditLog.action, 'INSERT')));
      expect(audit).toMatchObject({ actor: joiner.id });

      const again = await t.http
        .post('/v1/clubs/join')
        .set(joiner.auth)
        .send({ code: club.inviteCode, name: 'Ali again' })
        .expect(200);
      expect(again.body).toEqual({
        clubId: club.id,
        memberId: res.body.memberId,
        result: 'member',
      });
      const rows = await t.db
        .select()
        .from(clubMembers)
        .where(eq(clubMembers.clubId, club.id));
      expect(rows).toHaveLength(2);
      await t.settle();
      expect(linked).toContainEqual(
        expect.objectContaining({
          memberId: res.body.memberId,
          profileId: joiner.id,
          previousProfileId: null,
          role: 'member',
        }),
      );
    });

    it('takes over a member row without a sign-in that has exactly the same phone', async () => {
      const owner = await createUser(t);
      const club = await newClub(owner);
      const added = await t.http
        .post(`/v1/clubs/${club.id}/members`)
        .set(owner.auth)
        .send({ name: 'Bilal', phone: '03001234567', monthlyFee: 700 })
        .expect(201);
      const joiner = await createUser(t);
      const res = await t.http
        .post('/v1/clubs/join')
        .set(joiner.auth)
        .send({ code: club.inviteCode, name: 'B', phone: '03001234567' })
        .expect(200);
      expect(res.body).toEqual({
        clubId: club.id,
        memberId: added.body.id,
        result: 'linked',
      });
      const [row] = await t.db
        .select()
        .from(clubMembers)
        .where(eq(clubMembers.id, added.body.id));
      expect(row).toMatchObject({
        profileId: joiner.id,
        name: 'Bilal',
        monthlyFee: 700,
      });
      const [audit] = await t.db
        .select()
        .from(auditLog)
        .where(and(eq(auditLog.rowId, row!.id), eq(auditLog.action, 'UPDATE')));
      expect(audit!.before).toMatchObject({ profile_id: null });
      expect(audit!.after).toMatchObject({ profile_id: joiner.id });
      await t.settle();
      expect(linked).toContainEqual({
        clubId: club.id,
        memberId: added.body.id,
        profileId: joiner.id,
        previousProfileId: null,
        role: 'member',
      });

      // A phone that differs at all makes a new row instead.
      const other = await createUser(t);
      const fresh = await t.http
        .post('/v1/clubs/join')
        .set(other.auth)
        .send({ code: club.inviteCode, phone: '+923001234567' })
        .expect(200);
      expect(fresh.body.result).toBe('joined');
      const [made] = await t.db
        .select()
        .from(clubMembers)
        .where(eq(clubMembers.id, fresh.body.memberId));
      expect(made!.name).toBe('Member');
    });

    it('answers "Invite code not found" for an unknown code', async () => {
      const joiner = await createUser(t);
      const res = await t.http
        .post('/v1/clubs/join')
        .set(joiner.auth)
        .send({ code: 'NOPE2345' })
        .expect(404);
      expect(res.body).toMatchObject({
        code: 'INVITE_CODE_NOT_FOUND',
        message: 'Invite code not found',
      });
      await t.http
        .post('/v1/clubs/join')
        .send({ code: 'NOPE2345' })
        .expect(401);
    });

    it("stops at the Free plan's member limit (legacy enforce_member_limit)", async () => {
      const owner = await createUser(t);
      const club = await createClub(t, owner);
      // The owner plus 24 more: 25, the Free plan's limit. Inactive rows don't count.
      await t.db.insert(clubMembers).values(
        Array.from({ length: 24 }, (_, i) => ({
          clubId: club.id,
          name: `M${i}`,
        })),
      );
      await t.db
        .insert(clubMembers)
        .values({ clubId: club.id, name: 'Left', status: 'inactive' });
      const joiner = await createUser(t);
      const res = await t.http
        .post('/v1/clubs/join')
        .set(joiner.auth)
        .send({ code: club.inviteCode })
        .expect(403);
      expect(res.body).toMatchObject({
        code: 'MEMBER_LIMIT_REACHED',
        message: 'Your plan allows up to 25 members. Upgrade to Pro for more.',
      });
      // On Pro (or a trial) there is no limit.
      await t.db
        .update(clubs)
        .set({ trialEndsAt: new Date(Date.now() + 86_400_000) })
        .where(eq(clubs.id, club.id));
      await t.http
        .post('/v1/clubs/join')
        .set(joiner.auth)
        .send({ code: club.inviteCode })
        .expect(200);
    });
  });

  describe('GET /v1/clubs/:clubId', () => {
    it('shows the club to its members and platform admins (with notes only for admins)', async () => {
      const owner = await createUser(t);
      const member = await createUser(t);
      const outsider = await createUser(t);
      const billing = await createUser(t, { platformRole: 'billing' });
      const club = await createClub(t, owner);
      const m = await addMember(t, club.id, 'member', member);
      await t.db
        .update(clubs)
        .set({ notes: 'Paid in cash' })
        .where(eq(clubs.id, club.id));

      const res = await t.http
        .get(`/v1/clubs/${club.id}`)
        .set(member.auth)
        .expect(200);
      expect(res.body).toMatchObject({
        id: club.id,
        name: club.name,
        membership: { memberId: m.id, role: 'member' },
      });
      expect(res.body).not.toHaveProperty('notes');

      const admin = await t.http
        .get(`/v1/clubs/${club.id}`)
        .set(billing.auth)
        .expect(200);
      expect(admin.body).toMatchObject({
        notes: 'Paid in cash',
        membership: null,
      });

      const refused = await t.http
        .get(`/v1/clubs/${club.id}`)
        .set(outsider.auth)
        .expect(403);
      expect(refused.body.code).toBe('NOT_A_MEMBER');
      await t.http.get('/v1/clubs/not-a-uuid').set(owner.auth).expect(404);
      await t.http.get(`/v1/clubs/${club.id}`).expect(401);
    });

    it('still shows a suspended club to its members', async () => {
      const owner = await createUser(t);
      const club = await createClub(t, owner, { status: 'suspended' });
      const res = await t.http
        .get(`/v1/clubs/${club.id}`)
        .set(owner.auth)
        .expect(200);
      expect(res.body.status).toBe('suspended');
    });
  });

  describe('PATCH /v1/clubs/:clubId', () => {
    it("lets the owner change the club's settings, not an admin", async () => {
      const owner = await createUser(t);
      const admin = await createUser(t);
      const club = await createClub(t, owner);
      await addMember(t, club.id, 'admin', admin);
      const res = await t.http
        .patch(`/v1/clubs/${club.id}`)
        .set(owner.auth)
        .send({
          name: 'Renamed XI',
          city: 'Multan',
          monthlyFeePkr: 1500,
          logoUrl: 'https://cdn.example.com/logo.png',
        })
        .expect(200);
      expect(res.body).toMatchObject({
        name: 'Renamed XI',
        city: 'Multan',
        monthlyFeePkr: 1500,
        logoUrl: 'https://cdn.example.com/logo.png',
        membership: { role: 'owner' },
      });
      const refused = await t.http
        .patch(`/v1/clubs/${club.id}`)
        .set(admin.auth)
        .send({ name: 'Admin XI' })
        .expect(403);
      expect(refused.body.code).toBe('ROLE_NOT_ALLOWED');
    });

    it('lets platform support rename a club, not billing (admin_panel_test)', async () => {
      const owner = await createUser(t);
      const support = await createUser(t, { platformRole: 'support' });
      const billing = await createUser(t, { platformRole: 'billing' });
      const club = await createClub(t, owner);
      await t.http
        .patch(`/v1/clubs/${club.id}`)
        .set(support.auth)
        .send({ name: 'Support Renamed' })
        .expect(200);
      await t.http
        .patch(`/v1/clubs/${club.id}`)
        .set(billing.auth)
        .send({ name: 'Billing Renamed' })
        .expect(403);
      const [row] = await t.db
        .select()
        .from(clubs)
        .where(eq(clubs.id, club.id));
      expect(row!.name).toBe('Support Renamed');
    });

    it('never changes plan, trial, status or referral fields (legacy clubs_guard_billing), and a suspended club is read-only', async () => {
      const owner = await createUser(t);
      const club = await createClub(t, owner);
      const other = await createClub(t, owner);
      for (const body of [
        { plan: 'pro' },
        { trialEndsAt: '2030-01-01T00:00:00Z' },
        { planExpiresAt: '2030-01-01T00:00:00Z' },
        { status: 'suspended' },
        { referredBy: other.id },
        { referralCode: 'MINE1234' },
        { notes: 'hi' },
        { name: 'X' },
        { defaultFeePeriod: 'yearly' },
        { monthlyFeePkr: -1 },
        { logoUrl: 'javascript:alert(1)' },
      ]) {
        const res = await t.http
          .patch(`/v1/clubs/${club.id}`)
          .set(owner.auth)
          .send(body)
          .expect(400);
        expect(res.body.code).toBe('VALIDATION_FAILED');
      }
      const [row] = await t.db
        .select()
        .from(clubs)
        .where(eq(clubs.id, club.id));
      expect(row).toMatchObject({ plan: 'free', referredBy: null });

      const suspended = await createClub(t, owner, { status: 'suspended' });
      const res = await t.http
        .patch(`/v1/clubs/${suspended.id}`)
        .set(owner.auth)
        .send({ name: 'Still here' })
        .expect(403);
      expect(res.body.code).toBe('CLUB_SUSPENDED');
    });
  });

  describe('GET /v1/public/invites/:code (legacy public_invite)', () => {
    it('shows the club behind a referral code and the discount, for any capitalisation', async () => {
      const owner = await createUser(t);
      const club = await newClub(owner, {
        name: 'Peshawar Zalmi',
        city: 'Peshawar',
      });
      const res = await t.http
        .get(`/v1/public/invites/${club.referralCode.toLowerCase()}`)
        .expect(200);
      expect(res.body).toEqual({
        code: club.referralCode,
        club: 'Peshawar Zalmi',
        city: 'Peshawar',
        logo: null,
        discountPct: 10,
      });
    });

    it('shows the logo only when its address is https', async () => {
      const owner = await createUser(t);
      const club = await newClub(owner, { name: 'Quetta Gladiators' });
      await t.db
        .update(clubs)
        .set({ logoUrl: 'http://insecure.example.com/l.png' })
        .where(eq(clubs.id, club.id));
      const plain = await t.http
        .get(`/v1/public/invites/${club.referralCode}`)
        .expect(200);
      expect(plain.body.logo).toBeNull();
      await t.db
        .update(clubs)
        .set({ logoUrl: 'https://cdn.example.com/l.png' })
        .where(eq(clubs.id, club.id));
      const secure = await t.http
        .get(`/v1/public/invites/${club.referralCode}`)
        .expect(200);
      expect(secure.body.logo).toBe('https://cdn.example.com/l.png');
    });

    it('finds nothing for unknown or odd codes, paused clubs, or while invites are off', async () => {
      const owner = await createUser(t);
      const club = await newClub(owner, { name: 'Multan Sultans' });
      for (const code of ['ZZZZZZ99', '%25', '%20', 'AB', 'A'.repeat(13)]) {
        const res = await t.http.get(`/v1/public/invites/${code}`).expect(404);
        expect(res.body.code).toBe('INVITE_NOT_FOUND');
      }
      await t.db
        .update(clubs)
        .set({ status: 'suspended' })
        .where(eq(clubs.id, club.id));
      await t.http.get(`/v1/public/invites/${club.referralCode}`).expect(404);
      await t.db
        .update(clubs)
        .set({ status: 'active' })
        .where(eq(clubs.id, club.id));
      await t.http.get(`/v1/public/invites/${club.referralCode}`).expect(200);

      await t.db
        .update(appSettings)
        .set({ referralsOn: false })
        .where(eq(appSettings.id, 1));
      try {
        await t.http.get(`/v1/public/invites/${club.referralCode}`).expect(404);
      } finally {
        await t.db
          .update(appSettings)
          .set({ referralsOn: true })
          .where(eq(appSettings.id, 1));
      }
    });
  });

  describe('GET /v1/clubs/:clubId/audit', () => {
    it('lets owner, admin and treasurer and platform admins read it, newest first; not scorers or members', async () => {
      const owner = await createUser(t);
      const club = await newClub(owner);
      const people: Record<string, TestUser> = {};
      for (const role of ['admin', 'treasurer', 'scorer', 'member'] as const) {
        people[role] = await createUser(t);
        await t.http
          .post(`/v1/clubs/${club.id}/members`)
          .set(owner.auth)
          .send({ name: role })
          .expect(201);
        await addMember(t, club.id, role, people[role]);
      }
      const billing = await createUser(t, { platformRole: 'billing' });

      for (const who of [owner, people.admin!, people.treasurer!, billing]) {
        const res = await t.http
          .get(`/v1/clubs/${club.id}/audit`)
          .set(who.auth)
          .expect(200);
        // The owner row (create_club) and four added through the API.
        expect(res.body.items).toHaveLength(5);
        expect(res.body.items[0]).toMatchObject({
          clubId: club.id,
          tableName: 'club_members',
          action: 'INSERT',
          actor: owner.id,
        });
        expect(typeof res.body.items[0].id).toBe('string');
        expect(Number(res.body.items[0].id)).toBeGreaterThan(
          Number(res.body.items[4].id),
        );
      }
      for (const who of [people.scorer!, people.member!]) {
        const res = await t.http
          .get(`/v1/clubs/${club.id}/audit`)
          .set(who.auth)
          .expect(403);
        expect(res.body.code).toBe('ROLE_NOT_ALLOWED');
      }
    });

    it('pages with a cursor and filters by table and row', async () => {
      const owner = await createUser(t);
      const club = await newClub(owner);
      const added = await t.http
        .post(`/v1/clubs/${club.id}/members`)
        .set(owner.auth)
        .send({ name: 'Zain' })
        .expect(201);
      await t.http
        .patch(`/v1/members/${added.body.id}`)
        .set(owner.auth)
        .send({ name: 'Zain Ahmed' })
        .expect(200);

      const first = await t.http
        .get(`/v1/clubs/${club.id}/audit?limit=2`)
        .set(owner.auth)
        .expect(200);
      expect(first.body.items.map((e: { action: string }) => e.action)).toEqual(
        ['UPDATE', 'INSERT'],
      );
      expect(first.body.nextCursor).toEqual(expect.any(String));
      const second = await t.http
        .get(`/v1/clubs/${club.id}/audit`)
        .query({ limit: 2, cursor: first.body.nextCursor })
        .set(owner.auth)
        .expect(200);
      expect(second.body.items).toHaveLength(1);
      expect(second.body.items[0].rowId).toBe(club.membership.memberId);
      expect(second.body.nextCursor).toBeNull();

      const one = await t.http
        .get(`/v1/clubs/${club.id}/audit`)
        .query({ table: 'club_members', rowId: added.body.id })
        .set(owner.auth)
        .expect(200);
      expect(one.body.items).toHaveLength(2);
      expect(one.body.items[0].before).toMatchObject({ name: 'Zain' });
      expect(one.body.items[0].after).toMatchObject({ name: 'Zain Ahmed' });
      const none = await t.http
        .get(`/v1/clubs/${club.id}/audit`)
        .query({ table: 'transactions' })
        .set(owner.auth)
        .expect(200);
      expect(none.body.items).toEqual([]);

      const bad = await t.http
        .get(`/v1/clubs/${club.id}/audit`)
        .query({ cursor: 'garbage' })
        .set(owner.auth)
        .expect(400);
      expect(bad.body.code).toBe('INVALID_CURSOR');
    });

    it('is still readable while the club is suspended', async () => {
      const owner = await createUser(t);
      const club = await createClub(t, owner, { status: 'suspended' });
      await t.http
        .get(`/v1/clubs/${club.id}/audit`)
        .set(owner.auth)
        .expect(200);
    });
  });

  describe('ClubsService.sharePeople (legacy clubs_share_people, for billing)', () => {
    it('is true when two clubs share a manager by sign-in or by the last ten digits of a phone', async () => {
      const clubsService = t.get(ClubsService);
      const a = await createUser(t);
      const b = await createUser(t);
      const c = await createUser(t);
      const clubA = await createClub(t, a);
      const clubB = await createClub(t, b);
      const clubC = await createClub(t, c);
      expect(await clubsService.sharePeople(clubA.id, clubB.id)).toBe(false);

      // Same person as treasurer of club B.
      await addMember(t, clubB.id, 'treasurer', a);
      expect(await clubsService.sharePeople(clubA.id, clubB.id)).toBe(true);

      // Same phone, written differently, on managers of A and C.
      await t.db
        .update(clubMembers)
        .set({ phone: '+92 300 1234567' })
        .where(
          and(eq(clubMembers.clubId, clubA.id), eq(clubMembers.role, 'owner')),
        );
      const [cAdmin] = await t.db
        .insert(clubMembers)
        .values({
          clubId: clubC.id,
          name: 'Admin',
          role: 'admin',
          phone: '0300-1234567',
        })
        .returning();
      expect(await clubsService.sharePeople(clubA.id, clubC.id)).toBe(true);

      // Not when the matching row in C is a plain member.
      await t.db
        .update(clubMembers)
        .set({ role: 'member' })
        .where(eq(clubMembers.id, cAdmin!.id));
      expect(await clubsService.sharePeople(clubA.id, clubC.id)).toBe(false);
    });
  });
});
