import { randomUUID } from 'node:crypto';
import { EventEmitter2 } from '@nestjs/event-emitter';
import { and, eq } from 'drizzle-orm';
import {
  availability,
  ballEvents,
  fixtures,
  matches,
  tournaments,
} from '../../src/database/schema/index.js';
import type { DomainEventMap } from '../../src/infra/events/domain-events.js';
import {
  addMember,
  createClub,
  createUser,
  type TestUser,
} from '../support/factories.js';
import { createTestApp, type TestApp } from '../support/test-app.js';

type MatchChanged = DomainEventMap['match.changed'];
type CardChanged = DomainEventMap['match.card.changed'];

const LIMIT_MESSAGE =
  'Your plan allows 4 scored matches a month. Upgrade to Pro for unlimited matches.';

/** Midday on the 2nd of the current UTC month: always this month, whatever today is. */
const thisMonth = () => {
  const d = new Date();
  return new Date(
    Date.UTC(d.getUTCFullYear(), d.getUTCMonth(), 2, 12),
  ).toISOString();
};

describe('cricket: matches (legacy RLS on matches, enforce_match_limit, notify triggers)', () => {
  let t: TestApp;
  let owner: TestUser;
  let admin: TestUser;
  let treasurer: TestUser;
  let scorer: TestUser;
  let member: TestUser;
  let outsider: TestUser;
  let billing: TestUser;
  let support: TestUser;
  let clubId: string;
  let otherClubId: string;
  const changed: MatchChanged[] = [];
  const cards: CardChanged[] = [];

  const put = (u: TestUser, id: string, body: object, club = clubId) =>
    t.http.put(`/v1/clubs/${club}/matches/${id}`).set(u.auth).send(body);

  beforeAll(async () => {
    t = await createTestApp();
    const emitter = t.get(EventEmitter2);
    emitter.on('match.changed', (e: MatchChanged) => changed.push(e));
    emitter.on('match.card.changed', (e: CardChanged) => cards.push(e));
    owner = await createUser(t);
    admin = await createUser(t);
    treasurer = await createUser(t);
    scorer = await createUser(t);
    member = await createUser(t);
    outsider = await createUser(t);
    billing = await createUser(t, { platformRole: 'billing' });
    support = await createUser(t, { platformRole: 'support' });
    // Pro (trial) so the monthly limit stays out of the way here.
    clubId = (
      await createClub(t, owner, {
        name: 'Lions CC',
        trialEndsAt: new Date(Date.now() + 7 * 86_400_000),
      })
    ).id;
    await addMember(t, clubId, 'admin', admin);
    await addMember(t, clubId, 'treasurer', treasurer);
    await addMember(t, clubId, 'scorer', scorer);
    await addMember(t, clubId, 'member', member);
    otherClubId = (await createClub(t, outsider, { name: 'Kings CC' })).id;
  });
  afterAll(() => t.close());

  describe('writing', () => {
    it('owner, admin and scorer save matches; treasurer, members and outsiders cannot', async () => {
      for (const u of [owner, admin, scorer])
        await put(u, randomUUID(), { teamA: 'Lions', teamB: 'Tigers' }).expect(
          200,
        );
      const r1 = await put(treasurer, randomUUID(), {
        teamA: 'A',
        teamB: 'B',
      }).expect(403);
      expect(r1.body.code).toBe('ROLE_NOT_ALLOWED');
      await put(member, randomUUID(), { teamA: 'A', teamB: 'B' }).expect(403);
      const r2 = await put(outsider, randomUUID(), {
        teamA: 'A',
        teamB: 'B',
      }).expect(403);
      expect(r2.body.code).toBe('NOT_A_MEMBER');
      await t.http
        .post(`/v1/clubs/${clubId}/matches`)
        .send({ teamA: 'A', teamB: 'B' })
        .expect(401);
    });

    it('creates a match with the phone-made id (scorer = whoever saved it), then updates only the fields sent', async () => {
      const id = randomUUID();
      const created = await put(scorer, id, {
        teamA: 'Lions',
        teamB: 'Tigers',
        format: 'T10',
        overs: 10,
        venue: 'Model Town',
        startsAt: '2026-12-20T09:30:00.000',
        squadA: [{ id: 'p1', name: 'Ali', member_id: null }],
        awards: {},
        details: { umpires: 'Aleem Dar' },
        publicHide: ['Ali'],
      }).expect(200);
      expect(created.body).toMatchObject({
        id,
        clubId,
        scorerId: scorer.id,
        teamA: 'Lions',
        status: 'upcoming',
        kind: 'match',
        format: 'T10',
        overs: 10,
        ballsPerOver: 6,
        ballType: 'tape',
        isPublic: true,
        scoredByUs: true,
        freeHit: true,
        startsAt: '2026-12-20T09:30:00.000Z',
        squadA: [{ id: 'p1', name: 'Ali', member_id: null }],
        details: { umpires: 'Aleem Dar' },
        publicHide: ['Ali'],
        shortId: id.replace(/-/g, '').slice(0, 8),
        publicCard: null,
      });
      const updated = await put(owner, id, {
        tossWinner: 'Lions',
        tossDecision: 'bat',
      }).expect(200);
      expect(updated.body).toMatchObject({
        teamA: 'Lions',
        venue: 'Model Town',
        tossWinner: 'Lions',
        scorerId: scorer.id,
      });
      expect(new Date(updated.body.updatedAt).getTime()).toBeGreaterThanOrEqual(
        new Date(created.body.updatedAt).getTime(),
      );
      // A retry of the same write keeps one row.
      await put(owner, id, { tossWinner: 'Lions' }).expect(200);
      expect(
        await t.db.select().from(matches).where(eq(matches.id, id)),
      ).toHaveLength(1);
      // Clearing a nullable field with null.
      const cleared = await put(owner, id, { tossWinner: null }).expect(200);
      expect(cleared.body.tossWinner).toBeNull();
    });

    it('checks the fields', async () => {
      const missing = await put(owner, randomUUID(), {
        teamA: 'Only A',
      }).expect(400);
      expect(missing.body.code).toBe('VALIDATION_FAILED');
      await put(owner, randomUUID(), {
        teamA: 'A',
        teamB: 'B',
        status: 'finished',
      }).expect(400);
      await put(owner, randomUUID(), {
        teamA: 'A',
        teamB: 'B',
        kind: 'friendly',
      }).expect(400);
      await put(owner, randomUUID(), {
        teamA: 'A',
        teamB: 'B',
        clubId: otherClubId,
      }).expect(400);
      await put(owner, randomUUID(), { teamA: null, teamB: 'B' }).expect(400);
      await put(owner, randomUUID(), {
        teamA: 'A',
        teamB: 'B',
        squadA: 'nope',
      }).expect(400);
      await put(owner, randomUUID(), {
        teamA: 'A',
        teamB: 'B',
        startsAt: 'tomorrow',
      }).expect(400);
      await t.http
        .put(`/v1/clubs/${clubId}/matches/not-an-id`)
        .set(owner.auth)
        .send({ teamA: 'A', teamB: 'B' })
        .expect(400);
    });

    it("another club's match can't be taken over with its id", async () => {
      const id = randomUUID();
      await put(owner, id, { teamA: 'A', teamB: 'B' }).expect(200);
      const res = await put(
        outsider,
        id,
        { teamA: 'Mine', teamB: 'Now' },
        otherClubId,
      ).expect(409);
      expect(res.body.code).toBe('MATCH_IN_OTHER_CLUB');
      const [row] = await t.db.select().from(matches).where(eq(matches.id, id));
      expect(row?.teamA).toBe('A');
    });

    it('creates with POST (id made here) and edits with PATCH', async () => {
      const made = await t.http
        .post(`/v1/clubs/${clubId}/matches`)
        .set(admin.auth)
        .send({ teamA: 'Lions', teamB: 'Hawks', kind: 'practice' })
        .expect(201);
      expect(made.body).toMatchObject({
        clubId,
        kind: 'practice',
        scorerId: admin.id,
      });
      const edited = await t.http
        .patch(`/v1/matches/${made.body.id}`)
        .set(scorer.auth)
        .send({ venue: 'Bagh-e-Jinnah', isPublic: false })
        .expect(200);
      expect(edited.body).toMatchObject({
        venue: 'Bagh-e-Jinnah',
        isPublic: false,
        teamB: 'Hawks',
      });
      await t.http
        .patch(`/v1/matches/${made.body.id}`)
        .set(member.auth)
        .send({ venue: 'x' })
        .expect(403);
      await t.http
        .patch(`/v1/matches/${randomUUID()}`)
        .set(owner.auth)
        .send({ venue: 'x' })
        .expect(404);
    });

    it('owner and admin delete matches with their balls and availability; scorers cannot', async () => {
      const id = randomUUID();
      await put(scorer, id, { teamA: 'A', teamB: 'B' }).expect(200);
      const m = await addMember(t, clubId, 'member');
      await t.db.insert(availability).values({
        matchId: id,
        memberId: m.id,
        answer: 'yes',
      });
      await t.db.insert(ballEvents).values({
        id: randomUUID(),
        matchId: id,
        inningsNo: 0,
        seq: 0,
        payload: { runs: 4 },
      });
      const refused = await t.http
        .delete(`/v1/matches/${id}`)
        .set(scorer.auth)
        .expect(403);
      expect(refused.body.code).toBe('ROLE_NOT_ALLOWED');
      await t.http.delete(`/v1/matches/${id}`).set(admin.auth).expect(204);
      await t.http.delete(`/v1/matches/${id}`).set(admin.auth).expect(404);
      expect(
        await t.db.select().from(ballEvents).where(eq(ballEvents.matchId, id)),
      ).toHaveLength(0);
      expect(
        await t.db
          .select()
          .from(availability)
          .where(eq(availability.matchId, id)),
      ).toHaveLength(0);
    });

    it('a match points only at the club’s own tournament and fixture', async () => {
      const [cup] = await t.db
        .insert(tournaments)
        .values({ clubId, name: 'Ramzan Cup' })
        .returning();
      const [kingsCup] = await t.db
        .insert(tournaments)
        .values({ clubId: otherClubId, name: 'Kings Cup' })
        .returning();
      const [fx] = await t.db
        .insert(fixtures)
        .values({ tournamentId: kingsCup!.id, startsAt: new Date() })
        .returning();
      const ok = await put(owner, randomUUID(), {
        teamA: 'A',
        teamB: 'B',
        tournamentId: cup!.id,
      }).expect(200);
      expect(ok.body.tournamentId).toBe(cup!.id);
      const r1 = await put(owner, randomUUID(), {
        teamA: 'A',
        teamB: 'B',
        tournamentId: kingsCup!.id,
      }).expect(422);
      expect(r1.body.code).toBe('TOURNAMENT_NOT_IN_CLUB');
      const r2 = await put(owner, randomUUID(), {
        teamA: 'A',
        teamB: 'B',
        fixtureId: fx!.id,
      }).expect(422);
      expect(r2.body.code).toBe('FIXTURE_NOT_IN_CLUB');
    });

    it('platform owner and support add, edit and delete any club’s matches; billing cannot', async () => {
      // supabase/tests/admin_panel_test.sql
      const made = await t.http
        .post(`/v1/clubs/${clubId}/matches`)
        .set(support.auth)
        .send({
          teamA: 'A',
          teamB: 'B',
          startsAt: new Date(Date.now() + 2 * 86_400_000).toISOString(),
        })
        .expect(201);
      await t.http
        .patch(`/v1/matches/${made.body.id}`)
        .set(support.auth)
        .send({ venue: 'Bagh-e-Jinnah', isPublic: false })
        .expect(200);
      await t.http
        .post(`/v1/clubs/${clubId}/matches`)
        .set(billing.auth)
        .send({ teamA: 'C', teamB: 'D' })
        .expect(403);
      await t.http
        .patch(`/v1/matches/${made.body.id}`)
        .set(billing.auth)
        .send({ venue: 'Nope' })
        .expect(403);
      await t.http
        .delete(`/v1/matches/${made.body.id}`)
        .set(billing.auth)
        .expect(403);
      await t.http
        .delete(`/v1/matches/${made.body.id}`)
        .set(support.auth)
        .expect(204);
      // A club owner still edits their own matches.
      const own = randomUUID();
      await put(owner, own, { teamA: 'A', teamB: 'B' }).expect(200);
      await put(owner, own, { venue: 'Home ground' }).expect(200);
    });

    it('a suspended club is read-only for its members, not for platform support', async () => {
      const club = await createClub(t, owner, { status: 'suspended' });
      const [m] = await t.db
        .insert(matches)
        .values({ clubId: club.id, teamA: 'A', teamB: 'B' })
        .returning();
      await t.http
        .get(`/v1/clubs/${club.id}/matches`)
        .set(owner.auth)
        .expect(200);
      const res = await t.http
        .patch(`/v1/matches/${m!.id}`)
        .set(owner.auth)
        .send({ venue: 'x' })
        .expect(403);
      expect(res.body.code).toBe('CLUB_SUSPENDED');
      await t.http
        .patch(`/v1/matches/${m!.id}`)
        .set(support.auth)
        .send({ venue: 'x' })
        .expect(200);
    });
  });

  describe('events (legacy matches_notify and matches_live_push triggers)', () => {
    it('match.changed when a match is made, and when its status or result changes, with the previous values', async () => {
      const id = randomUUID();
      const seen = () => changed.filter((e) => e.matchId === id);
      await put(scorer, id, { teamA: 'Lions', teamB: 'Tigers' }).expect(200);
      await t.settle();
      expect(seen()).toEqual([
        {
          matchId: id,
          clubId,
          created: true,
          status: 'upcoming',
          previousStatus: null,
          result: '',
          previousResult: null,
        },
      ]);
      await put(scorer, id, { status: 'live' }).expect(200);
      await put(scorer, id, { status: 'live', venue: 'Same status' }).expect(
        200,
      );
      await put(scorer, id, {
        status: 'completed',
        result: 'Lions won by 23 runs',
      }).expect(200);
      await t.settle();
      expect(seen().slice(1)).toEqual([
        expect.objectContaining({
          created: false,
          status: 'live',
          previousStatus: 'upcoming',
        }),
        expect.objectContaining({
          status: 'completed',
          previousStatus: 'live',
          result: 'Lions won by 23 runs',
          previousResult: '',
        }),
      ]);
    });

    it('match.card.changed when the public card changes (not when it is the same card)', async () => {
      const id = randomUUID();
      const seen = () => cards.filter((e) => e.matchId === id);
      const card1 = {
        status: 'live',
        summary: { a: { name: 'Lions' } },
        innings: [],
      };
      await put(scorer, id, {
        teamA: 'Lions',
        teamB: 'Tigers',
        publicCard: card1,
      }).expect(200);
      // The same card with its keys in another order is not a change.
      await put(scorer, id, {
        publicCard: {
          innings: [],
          summary: { a: { name: 'Lions' } },
          status: 'live',
        },
      }).expect(200);
      await t.settle();
      expect(seen()).toHaveLength(0);
      const card2 = { ...card1, innings: [{ team: 'Lions', score: 4 }] };
      await put(scorer, id, { publicCard: card2 }).expect(200);
      await t.settle();
      expect(seen()).toEqual([
        {
          matchId: id,
          clubId,
          shortId: id.replace(/-/g, '').slice(0, 8),
          isPublic: true,
          card: card2,
          previousCard: card1,
        },
      ]);
    });
  });

  describe('reading', () => {
    let matchId: string;
    let privateId: string;
    beforeAll(async () => {
      matchId = randomUUID();
      privateId = randomUUID();
      await put(scorer, matchId, {
        teamA: 'Lions',
        teamB: 'Tigers',
        startsAt: '2030-01-02T10:00:00Z',
        publicCard: { summary: { a: { score: '12/1', overs: '2' } } },
      }).expect(200);
      await put(scorer, privateId, {
        teamA: 'Lions',
        teamB: 'Eagles',
        isPublic: false,
        startsAt: '2030-01-01T10:00:00Z',
      }).expect(200);
      const m = await addMember(t, clubId, 'member', undefined, 'Hassan');
      for (const id of [matchId, privateId]) {
        await t.db.insert(ballEvents).values([
          {
            id: randomUUID(),
            matchId: id,
            inningsNo: 0,
            seq: 1,
            payload: { runs: 1 },
          },
          {
            id: randomUUID(),
            matchId: id,
            inningsNo: 0,
            seq: 0,
            payload: { runs: 4 },
          },
        ]);
        await t.db
          .insert(availability)
          .values({ matchId: id, memberId: m.id, answer: 'maybe' });
      }
    });

    it('members read the club’s matches, latest start first, with balls and availability when asked', async () => {
      const res = await t.http
        .get(`/v1/clubs/${clubId}/matches?withBalls=true&withAvailability=true`)
        .set(member.auth)
        .expect(200);
      const ids = res.body.items.map((m: { id: string }) => m.id);
      expect(ids.slice(0, 2)).toEqual([matchId, privateId]);
      const first = res.body.items[0];
      expect(first.balls.map((b: { seq: number }) => b.seq)).toEqual([0, 1]);
      expect(first.balls[0]).toMatchObject({
        inningsNo: 0,
        payload: { runs: 4 },
      });
      expect(first.availability).toEqual([
        expect.objectContaining({ answer: 'maybe' }),
      ]);
      const plain = await t.http
        .get(`/v1/clubs/${clubId}/matches?limit=1`)
        .set(member.auth)
        .expect(200);
      expect(plain.body.items[0].balls).toBeUndefined();
      expect(plain.body.nextCursor).toEqual(expect.any(String));
      const next = await t.http
        .get(
          `/v1/clubs/${clubId}/matches?limit=1&cursor=${plain.body.nextCursor}`,
        )
        .set(member.auth)
        .expect(200);
      expect(next.body.items[0].id).toBe(privateId);
      await t.http
        .get(`/v1/clubs/${clubId}/matches`)
        .set(outsider.auth)
        .expect(403);
    });

    it('one match by id: members and platform admins; others (even for a public match) use the public page', async () => {
      const one = await t.http
        .get(`/v1/matches/${privateId}?withBalls=true`)
        .set(member.auth)
        .expect(200);
      expect(one.body.balls).toHaveLength(2);
      await t.http.get(`/v1/matches/${matchId}`).set(outsider.auth).expect(403);
      await t.http.get(`/v1/matches/${matchId}`).expect(401);
      await t.http
        .get(`/v1/matches/${randomUUID()}`)
        .set(owner.auth)
        .expect(404);
    });

    it("platform admins read every club's matches: public matches' balls only, no availability", async () => {
      const res = await t.http
        .get(
          `/v1/clubs/${clubId}/matches?withBalls=true&withAvailability=true&limit=200`,
        )
        .set(billing.auth)
        .expect(200);
      const pub = res.body.items.find((m: { id: string }) => m.id === matchId);
      const priv = res.body.items.find(
        (m: { id: string }) => m.id === privateId,
      );
      expect(pub.balls).toHaveLength(2);
      expect(priv.balls).toEqual([]);
      expect(pub.availability).toEqual([]);
      const admin = await t.http
        .get(`/v1/matches?clubId=${clubId}&limit=200`)
        .set(billing.auth)
        .expect(200);
      expect(
        admin.body.items.find((m: { id: string }) => m.id === matchId),
      ).toMatchObject({
        clubName: 'Lions CC',
        tournamentName: null,
        teamA: 'Lions',
        summary: { a: { score: '12/1', overs: '2' } },
        shortId: matchId.replace(/-/g, '').slice(0, 8),
      });
      const all = await t.http.get('/v1/matches').set(support.auth).expect(200);
      expect(all.body.items.length).toBeGreaterThan(0);
      await t.http.get('/v1/matches').set(owner.auth).expect(403);
    });
  });

  describe('scored matches a month (legacy enforce_match_limit)', () => {
    let free: string;
    let freeOwner: TestUser;
    beforeAll(async () => {
      freeOwner = await createUser(t);
      free = (await createClub(t, freeOwner, { plan: 'free' })).id;
      await t.db.insert(matches).values(
        Array.from({ length: 4 }, () => ({
          clubId: free,
          teamA: 'A',
          teamB: 'B',
          status: 'completed',
          startsAt: new Date(thisMonth()),
        })),
      );
    });
    const save = (body: object, id = randomUUID()) =>
      put(
        freeOwner,
        id,
        { teamA: 'A', teamB: 'B', startsAt: thisMonth(), ...body },
        free,
      );

    it('refuses a fifth scored match started in the month', async () => {
      const res = await save({ status: 'live' }).expect(403);
      expect(res.body).toMatchObject({
        code: 'MATCH_LIMIT_REACHED',
        message: LIMIT_MESSAGE,
      });
      await save({ status: 'completed' }).expect(403);
      await t.http
        .post(`/v1/clubs/${free}/matches`)
        .set(freeOwner.auth)
        .send({ teamA: 'A', teamB: 'B', status: 'live', startsAt: thisMonth() })
        .expect(403);
    });

    it('lets an upcoming match be saved, but not started', async () => {
      const id = randomUUID();
      await save({ status: 'upcoming' }, id).expect(200);
      const res = await put(freeOwner, id, { status: 'live' }, free).expect(
        403,
      );
      expect(res.body.message).toBe(LIMIT_MESSAGE);
      // The platform's own edits follow the same limit.
      await t.http
        .patch(`/v1/matches/${id}`)
        .set(support.auth)
        .send({ status: 'live' })
        .expect(403);
    });

    it('does not count practice matches, results typed in, or other months', async () => {
      await save({ status: 'live', kind: 'practice' }).expect(200);
      await save({ status: 'completed', scoredByUs: false }).expect(200);
      await save({
        status: 'completed',
        startsAt: new Date(Date.now() - 40 * 86_400_000).toISOString(),
      }).expect(200);
    });

    it('keeps saving a match that already started', async () => {
      const [started] = await t.db
        .select()
        .from(matches)
        .where(
          and(
            eq(matches.clubId, free),
            eq(matches.status, 'completed'),
            eq(matches.scoredByUs, true),
            eq(matches.kind, 'match'),
          ),
        )
        .limit(1);
      await put(
        freeOwner,
        started!.id,
        { venue: 'Moved', result: 'A won' },
        free,
      ).expect(200);
    });

    it('counts the match being saved only once, and a Pro club has no limit', async () => {
      const owner2 = await createUser(t);
      const club2 = (await createClub(t, owner2)).id;
      const ids = Array.from({ length: 4 }, () => randomUUID());
      for (const id of ids)
        await put(
          owner2,
          id,
          { teamA: 'A', teamB: 'B', status: 'live', startsAt: thisMonth() },
          club2,
        ).expect(200);
      // The fourth one again (a retry): still allowed.
      await put(owner2, ids[3]!, { status: 'completed' }, club2).expect(200);
      await put(
        owner2,
        randomUUID(),
        { teamA: 'A', teamB: 'B', status: 'live', startsAt: thisMonth() },
        club2,
      ).expect(403);
      // On Pro (here: the trial), no limit.
      for (let i = 0; i < 5; i++)
        await put(scorer, randomUUID(), {
          teamA: 'A',
          teamB: 'B',
          status: 'live',
          startsAt: thisMonth(),
        }).expect(200);
    });
  });
});
