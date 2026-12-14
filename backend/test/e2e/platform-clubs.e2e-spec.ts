import { EventEmitter2 } from '@nestjs/event-emitter';
import { and, eq } from 'drizzle-orm';
import {
  adminActions,
  auditLog,
  billingEvents,
  clubMembers,
  clubs,
  liveCameras,
  matches,
  paymentRequests,
  players,
  supportTickets,
  teams,
  tournamentTeams,
  tournaments,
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

/**
 * The panel's dashboard and Clubs pages. Cases ported from
 * supabase/tests/admin_panel_test.sql (dashboard, club changes, deleting) and
 * admin_alerts_test.sql (pausing and turning back on are told once each).
 */
describe('platform: dashboard and clubs', () => {
  let t: TestApp;
  let owner: TestUser;
  let billing: TestUser;
  let support: TestUser;
  let clubOwner: TestUser;
  const statusEvents: DomainEventMap['club.status.changed'][] = [];

  const dashboard = async (as: TestUser = billing, query = '') =>
    (await t.http.get(`/v1/admin/dashboard${query}`).set(as.auth).expect(200))
      .body;

  beforeAll(async () => {
    t = await createTestApp();
    owner = await createUser(t, { platformRole: 'owner' });
    billing = await createUser(t, { platformRole: 'billing' });
    support = await createUser(t, { platformRole: 'support' });
    clubOwner = await createUser(t, {
      email: 'club@test.local',
      name: 'Kamran',
    });
    t.get(EventEmitter2).on(
      'club.status.changed',
      (e: DomainEventMap['club.status.changed']) => {
        statusEvents.push(e);
      },
    );
  });
  afterAll(() => t.close());

  describe('GET /v1/admin/dashboard (admin_dashboard)', () => {
    it('counts clubs, queues, live viewers, revenue and the monthly Pro revenue', async () => {
      const before = await dashboard();
      const lions = await createClub(t, clubOwner, {
        name: 'Lahore Lions',
        plan: 'pro',
      });
      const kings = await createClub(t, clubOwner, { name: 'Karachi Kings' });
      await t.db
        .update(clubs)
        .set({ city: 'Lahore' })
        .where(eq(clubs.id, lions.id));
      await t.db.insert(paymentRequests).values({
        clubId: kings.id,
        period: 'month',
        amountPkr: 999,
        payerName: 'Kamran',
        receiptPath: `${kings.id}/receipt.jpg`,
      });
      await t.db.insert(matches).values({
        clubId: lions.id,
        teamA: 'Lions XI',
        teamB: 'Kings XI',
        status: 'live',
        startsAt: new Date(),
      });
      await t.db.insert(liveCameras).values({
        clubId: lions.id,
        matchId: 'dash-1',
        fans: { peak: 150, comments: [] },
        liveSince: new Date(),
      });
      await t.db.insert(billingEvents).values({
        clubId: lions.id,
        kind: 'payment',
        amountPkr: 2500,
        note: 'Cash · Ahmed',
      });
      await t.db.insert(supportTickets).values({ subject: 'Cannot score' });

      const after = await dashboard();
      expect(after.days).toBe(7);
      expect(after.generatedAt).toEqual(expect.any(String));
      expect(after.clubs.total - before.clubs.total).toBe(2);
      expect(after.clubs.pro - before.clubs.pro).toBe(1);
      expect(after.clubs.free - before.clubs.free).toBe(1);
      expect(after.queues.paymentsToCheck - before.queues.paymentsToCheck).toBe(
        1,
      );
      expect(after.queues.liveNow - before.queues.liveNow).toBe(1);
      expect(after.queues.supportToAnswer - before.queues.supportToAnswer).toBe(
        1,
      );
      expect(after.current.liveViewers - before.current.liveViewers).toBe(150);
      expect(after.current.newClubs - before.current.newClubs).toBe(2);
      expect(after.current.matches - before.current.matches).toBe(1);
      expect(after.current.revenuePkr - before.current.revenuePkr).toBe(2500);
      expect(after.mrrPkr - before.mrrPkr).toBe(999);
      expect(after.daily).toHaveLength(7);
      expect(after.daily.at(-1).day).toBe(
        new Date().toISOString().slice(0, 10),
      );
      expect(
        after.daily.at(-1).revenuePkr - before.daily.at(-1).revenuePkr,
      ).toBe(2500);
      expect(after.topCities).toContainEqual({ label: 'Lahore', value: 1 });
      expect(after.previous).toMatchObject({
        newClubs: 0,
        revenuePkr: 0,
        liveViewers: 0,
      });
    });

    it('gives one row per day, within 1..365 days', async () => {
      expect((await dashboard(support, '?days=30')).daily).toHaveLength(30);
      const one = await dashboard(owner, '?days=0');
      expect(one.days).toBe(1);
      expect(one.daily).toHaveLength(1);
      expect((await dashboard(billing, '?days=1000')).days).toBe(365);
      await t.http
        .get('/v1/admin/dashboard?days=soon')
        .set(billing.auth)
        .expect(400);
    });

    it('a club owner or nobody signed in cannot read it', async () => {
      const res = await t.http
        .get('/v1/admin/dashboard')
        .set(clubOwner.auth)
        .expect(403);
      expect(res.body.code).toBe('PLATFORM_PERMISSION_REQUIRED');
      await t.http.get('/v1/admin/dashboard').expect(401);
    });
  });

  describe('GET /v1/admin/clubs (admin_clubs)', () => {
    it('lists every club with its owner and numbers', async () => {
      const club = await createClub(t, clubOwner, { name: 'Multan Sultans' });
      await t.db
        .update(clubs)
        .set({ city: 'Multan', notes: 'VIP' })
        .where(eq(clubs.id, club.id));
      await addMember(t, club.id, 'member', undefined, 'Ali');
      const gone = await addMember(t, club.id, 'member', undefined, 'Gone');
      await t.db
        .update(clubMembers)
        .set({ status: 'inactive' })
        .where(eq(clubMembers.id, gone.id));
      await t.db.insert(transactions).values([
        { clubId: club.id, direction: 'in', amountPkr: 1000, category: 'Fee' },
        { clubId: club.id, direction: 'in', amountPkr: 500, category: 'Fee' },
        { clubId: club.id, direction: 'out', amountPkr: 300, category: 'Kits' },
        {
          clubId: club.id,
          direction: 'in',
          amountPkr: 999,
          category: 'Fee',
          status: 'void',
        },
      ]);
      await t.db.insert(matches).values([
        { clubId: club.id, teamA: 'A', teamB: 'B', startsAt: new Date() },
        {
          clubId: club.id,
          teamA: 'C',
          teamB: 'D',
          startsAt: new Date('2020-01-05T10:00:00Z'),
        },
      ]);
      await t.db
        .insert(tournaments)
        .values({ clubId: club.id, name: 'Ramzan Cup' });
      await t.db.insert(paymentRequests).values({
        clubId: club.id,
        period: 'year',
        amountPkr: 9999,
        payerName: 'Kamran',
        receiptPath: `${club.id}/r.jpg`,
      });

      const res = await t.http
        .get('/v1/admin/clubs?limit=200')
        .set(billing.auth)
        .expect(200);
      const row = res.body.items.find((c: { id: string }) => c.id === club.id);
      expect(row).toMatchObject({
        name: 'Multan Sultans',
        city: 'Multan',
        plan: 'free',
        status: 'active',
        notes: 'VIP',
        ownerName: 'Owner',
        ownerEmail: 'club@test.local',
        members: 2,
        transactions: 3,
        moneyInPkr: 1500,
        moneyOutPkr: 300,
        matches: 2,
        matchesThisMonth: 1,
        tournaments: 1,
        pendingPayments: 1,
        inviteCode: expect.any(String),
        lastActivity: expect.any(String),
      });
      expect(row).not.toHaveProperty('cursorAt');
      // Newest club first.
      expect(res.body.items[0].id).toBe(club.id);
    });

    it('pages newest first', async () => {
      const all = await t.http
        .get('/v1/admin/clubs?limit=200')
        .set(support.auth)
        .expect(200);
      expect(all.body.items.length).toBeGreaterThanOrEqual(3);
      const first = await t.http
        .get('/v1/admin/clubs?limit=2')
        .set(support.auth)
        .expect(200);
      const second = await t.http
        .get('/v1/admin/clubs')
        .query({ limit: 2, cursor: first.body.nextCursor })
        .set(support.auth)
        .expect(200);
      expect(
        [...first.body.items, ...second.body.items].map(
          (c: { id: string }) => c.id,
        ),
      ).toEqual(all.body.items.slice(0, 4).map((c: { id: string }) => c.id));
    });

    it('a club owner sees no clubs list', async () => {
      await t.http.get('/v1/admin/clubs').set(clubOwner.auth).expect(403);
    });
  });

  describe('GET /v1/admin/clubs/:clubId', () => {
    it("shows the club's members, matches, payments, tournaments, billing and teams", async () => {
      const club = await createClub(t, clubOwner, { name: 'Peshawar Zalmi' });
      await addMember(t, club.id, 'treasurer', undefined, 'Usman');
      const [team] = await t.db
        .insert(teams)
        .values({ clubId: club.id, name: 'Zalmi A' })
        .returning();
      await t.db.insert(players).values([
        { clubId: club.id, name: 'Babar', teamId: team!.id },
        { clubId: club.id, name: 'Shaheen', teamId: team!.id },
      ]);
      const [cup] = await t.db
        .insert(tournaments)
        .values({ clubId: club.id, name: 'Eid Cup' })
        .returning();
      await t.db.insert(tournamentTeams).values([
        { tournamentId: cup!.id, name: 'Zalmi' },
        { tournamentId: cup!.id, name: 'Qalandars' },
      ]);
      await t.db.insert(matches).values({
        clubId: club.id,
        tournamentId: cup!.id,
        teamA: 'Zalmi',
        teamB: 'Qalandars',
        status: 'completed',
        startsAt: new Date(),
        publicCard: { summary: { result: 'Zalmi won' } },
      });
      await t.db.insert(paymentRequests).values({
        clubId: club.id,
        period: 'month',
        amountPkr: 999,
        payerName: 'Kamran',
        receiptPath: `${club.id}/r.jpg`,
      });
      await t.db.insert(billingEvents).values({
        clubId: club.id,
        kind: 'manual_grant',
        note: 'Gift',
      });

      const res = await t.http
        .get(`/v1/admin/clubs/${club.id}`)
        .set(billing.auth)
        .expect(200);
      expect(res.body.club).toMatchObject({
        id: club.id,
        name: 'Peshawar Zalmi',
        members: 2,
        matches: 1,
      });
      expect(
        res.body.members.map((m: { name: string; email: string }) => [
          m.name,
          m.email,
        ]),
      ).toEqual([
        ['Owner', 'club@test.local'],
        ['Usman', ''],
      ]);
      expect(res.body.members[0]).toMatchObject({
        clubName: 'Peshawar Zalmi',
        role: 'owner',
      });
      expect(res.body.matches).toEqual([
        expect.objectContaining({
          teamA: 'Zalmi',
          tournament: 'Eid Cup',
          summary: { result: 'Zalmi won' },
          clubName: 'Peshawar Zalmi',
        }),
      ]);
      expect(res.body.payments).toEqual([
        expect.objectContaining({
          amountPkr: 999,
          status: 'pending',
          clubName: 'Peshawar Zalmi',
          referrerName: null,
        }),
      ]);
      expect(res.body.tournaments).toEqual([
        expect.objectContaining({
          name: 'Eid Cup',
          teams: 2,
          matchesPlayed: 1,
          matchesTotal: 1,
        }),
      ]);
      expect(res.body.billing).toEqual([
        expect.objectContaining({ kind: 'manual_grant', note: 'Gift' }),
      ]);
      expect(res.body.teams).toEqual([
        expect.objectContaining({ name: 'Zalmi A', players: 2 }),
      ]);
    });

    it('answers 404 for a club that does not exist, and refuses club owners', async () => {
      const missing = await t.http
        .get('/v1/admin/clubs/00000000-0000-0000-0000-000000000000')
        .set(billing.auth)
        .expect(404);
      expect(missing.body).toMatchObject({
        code: 'CLUB_NOT_FOUND',
        message: 'Club not found',
      });
      await t.http.get('/v1/admin/clubs/nope').set(billing.auth).expect(400);
      const club = await createClub(t, clubOwner);
      await t.http
        .get(`/v1/admin/clubs/${club.id}`)
        .set(clubOwner.auth)
        .expect(403);
    });
  });

  describe('club changes', () => {
    it('support renames a club; billing cannot', async () => {
      const club = await createClub(t, clubOwner, { name: 'Lions' });
      const res = await t.http
        .patch(`/v1/admin/clubs/${club.id}`)
        .set(support.auth)
        .send({ name: ' Lahore Lions CC ', city: 'Lahore' })
        .expect(200);
      expect(res.body).toEqual({
        id: club.id,
        name: 'Lahore Lions CC',
        city: 'Lahore',
      });
      const refused = await t.http
        .patch(`/v1/admin/clubs/${club.id}`)
        .set(billing.auth)
        .send({ name: 'Nope' })
        .expect(403);
      expect(refused.body.code).toBe('PLATFORM_PERMISSION_REQUIRED');
      await t.http
        .patch(`/v1/admin/clubs/${club.id}`)
        .set(support.auth)
        .send({ name: 'X' })
        .expect(400);
      // The plan is billing's: not a field here.
      await t.http
        .patch(`/v1/admin/clubs/${club.id}`)
        .set(support.auth)
        .send({ plan: 'pro' })
        .expect(400);
      await t.http
        .patch('/v1/admin/clubs/00000000-0000-0000-0000-000000000000')
        .set(support.auth)
        .send({ city: 'Lahore' })
        .expect(404);
      const [row] = await t.db
        .select()
        .from(clubs)
        .where(eq(clubs.id, club.id));
      expect(row).toMatchObject({
        name: 'Lahore Lions CC',
        city: 'Lahore',
        plan: 'free',
      });
    });

    it('support pauses a club and turns it back on; the club hears about each change once', async () => {
      const club = await createClub(t, clubOwner, { name: 'Karachi Kings' });
      statusEvents.length = 0;
      const paused = await t.http
        .put(`/v1/admin/clubs/${club.id}/status`)
        .set(support.auth)
        .send({ status: 'suspended', reason: 'Unpaid dues.' })
        .expect(200);
      expect(paused.body).toEqual({
        id: club.id,
        status: 'suspended',
        suspendedReason: 'Unpaid dues.',
      });
      await t.http
        .put(`/v1/admin/clubs/${club.id}/status`)
        .set(support.auth)
        .send({ status: 'suspended', reason: 'Unpaid dues.' })
        .expect(200);
      const active = await t.http
        .put(`/v1/admin/clubs/${club.id}/status`)
        .set(owner.auth)
        .send({ status: 'active', reason: null })
        .expect(200);
      expect(active.body).toMatchObject({
        status: 'active',
        suspendedReason: null,
      });
      await t.settle();
      expect(statusEvents).toEqual([
        {
          clubId: club.id,
          status: 'suspended',
          previousStatus: 'active',
          reason: 'Unpaid dues.',
        },
        {
          clubId: club.id,
          status: 'active',
          previousStatus: 'suspended',
          reason: null,
        },
      ]);
    });

    it('billing cannot pause a club; bad statuses and unknown clubs are refused', async () => {
      const club = await createClub(t, clubOwner);
      await t.http
        .put(`/v1/admin/clubs/${club.id}/status`)
        .set(billing.auth)
        .send({ status: 'suspended' })
        .expect(403);
      await t.http
        .put(`/v1/admin/clubs/${club.id}/status`)
        .set(support.auth)
        .send({ status: 'closed' })
        .expect(400);
      const missing = await t.http
        .put('/v1/admin/clubs/00000000-0000-0000-0000-000000000000/status')
        .set(support.auth)
        .send({ status: 'suspended' })
        .expect(404);
      expect(missing.body.code).toBe('CLUB_NOT_FOUND');
      const [row] = await t.db
        .select()
        .from(clubs)
        .where(eq(clubs.id, club.id));
      expect(row!.status).toBe('active');
    });

    it('any admin keeps notes on a club; null clears them; club owners cannot', async () => {
      const club = await createClub(t, clubOwner);
      const res = await t.http
        .put(`/v1/admin/clubs/${club.id}/notes`)
        .set(billing.auth)
        .send({ notes: 'Called on Monday' })
        .expect(200);
      expect(res.body).toEqual({ id: club.id, notes: 'Called on Monday' });
      const cleared = await t.http
        .put(`/v1/admin/clubs/${club.id}/notes`)
        .set(support.auth)
        .send({ notes: null })
        .expect(200);
      expect(cleared.body.notes).toBe('');
      await t.http
        .put(`/v1/admin/clubs/${club.id}/notes`)
        .set(clubOwner.auth)
        .send({ notes: 'mine' })
        .expect(403);
      await t.http
        .put(`/v1/admin/clubs/${club.id}/notes`)
        .set(support.auth)
        .send({ notes: 5 })
        .expect(400);
      await t.http
        .put('/v1/admin/clubs/00000000-0000-0000-0000-000000000000/notes')
        .set(support.auth)
        .send({ notes: 'x' })
        .expect(404);
    });
  });

  describe('DELETE /v1/admin/clubs/:clubId (admin_delete_club)', () => {
    it('support and billing cannot delete a club', async () => {
      const club = await createClub(t, clubOwner);
      await t.http
        .delete(`/v1/admin/clubs/${club.id}?confirm=DELETE`)
        .set(support.auth)
        .expect(403);
      await t.http
        .delete(`/v1/admin/clubs/${club.id}?confirm=DELETE`)
        .set(billing.auth)
        .expect(403);
    });

    it('the owner has to type DELETE', async () => {
      const club = await createClub(t, clubOwner);
      const res = await t.http
        .delete(`/v1/admin/clubs/${club.id}`)
        .set(owner.auth)
        .expect(400);
      expect(res.body).toMatchObject({
        code: 'CONFIRMATION_REQUIRED',
        message: 'Type DELETE to confirm deleting the club.',
      });
      await t.http
        .delete(`/v1/admin/clubs/${club.id}?confirm=delete`)
        .set(owner.auth)
        .expect(400);
      expect(
        await t.db.select().from(clubs).where(eq(clubs.id, club.id)),
      ).toHaveLength(1);
    });

    it('the owner deletes a club with its money, matches, streams and change log, and it is logged', async () => {
      const club = await createClub(t, clubOwner, { name: 'Lahore Lions CC' });
      await t.db.insert(transactions).values({
        clubId: club.id,
        direction: 'in',
        amountPkr: 2500,
        category: 'Fee',
      });
      await t.db
        .insert(matches)
        .values({ clubId: club.id, teamA: 'A', teamB: 'B' });
      await t.db
        .insert(liveCameras)
        .values({ clubId: club.id, matchId: 'del-1' });
      await t.db.insert(auditLog).values({
        clubId: club.id,
        tableName: 'transactions',
        action: 'insert',
      });
      const other = await createClub(t, clubOwner, { name: 'Stays' });
      await t.db.insert(auditLog).values({
        clubId: other.id,
        tableName: 'transactions',
        action: 'insert',
      });

      await t.http
        .delete(`/v1/admin/clubs/${club.id}?confirm=DELETE`)
        .set(owner.auth)
        .expect(204);

      expect(
        await t.db.select().from(clubs).where(eq(clubs.id, club.id)),
      ).toHaveLength(0);
      for (const table of [transactions, matches, liveCameras, auditLog])
        expect(
          await t.db.select().from(table).where(eq(table.clubId, club.id)),
        ).toHaveLength(0);
      expect(
        await t.db.select().from(auditLog).where(eq(auditLog.clubId, other.id)),
      ).toHaveLength(1);
      const logged = await t.db
        .select()
        .from(adminActions)
        .where(
          and(
            eq(adminActions.action, 'club.delete'),
            eq(adminActions.targetId, club.id),
          ),
        );
      expect(logged).toEqual([
        expect.objectContaining({
          actor: owner.id,
          targetType: 'club',
          targetName: 'Lahore Lions CC',
          summary: 'Deleted the club and everything in it',
        }),
      ]);
      // The owner's account stays.
      await t.http.get('/v1/me').set(clubOwner.auth).expect(200);

      const again = await t.http
        .delete(`/v1/admin/clubs/${club.id}?confirm=DELETE`)
        .set(owner.auth)
        .expect(404);
      expect(again.body).toMatchObject({
        code: 'CLUB_NOT_FOUND',
        message: 'Club not found',
      });
    });
  });
});
