import { randomUUID } from 'node:crypto';
import { eq } from 'drizzle-orm';
import { fixtures, matches } from '../../src/database/schema/index.js';
import {
  addMember,
  createClub,
  createUser,
  type TestUser,
} from '../support/factories.js';
import { createTestApp, type TestApp } from '../support/test-app.js';

describe('tournament teams, fixtures and the points table', () => {
  let t: TestApp;
  let owner: TestUser;
  let admin: TestUser;
  let scorer: TestUser;
  let treasurer: TestUser;
  let member: TestUser;
  let outsider: TestUser;
  let club: { id: string };

  beforeAll(async () => {
    t = await createTestApp();
    owner = await createUser(t);
    admin = await createUser(t);
    scorer = await createUser(t);
    treasurer = await createUser(t);
    member = await createUser(t);
    outsider = await createUser(t);
    club = await createClub(t, owner);
    await addMember(t, club.id, 'admin', admin);
    await addMember(t, club.id, 'scorer', scorer);
    await addMember(t, club.id, 'treasurer', treasurer);
    await addMember(t, club.id, 'member', member);
    await createClub(t, outsider);
  });
  afterAll(() => t.close());

  const newCup = async (isPublic = false) =>
    (
      await t.http
        .post(`/v1/clubs/${club.id}/tournaments`)
        .set(owner.auth)
        .send({ name: 'Cup', isPublic })
        .expect(201)
    ).body.id as string;

  const addTeam = async (cup: string, name: string, groupName = 'A') =>
    (
      await t.http
        .post(`/v1/tournaments/${cup}/teams`)
        .set(owner.auth)
        .send({ name, groupName })
        .expect(201)
    ).body.id as string;

  const addFixture = async (cup: string, body: Record<string, unknown>) =>
    (
      await t.http
        .post(`/v1/tournaments/${cup}/fixtures`)
        .set(owner.auth)
        .send({ startsAt: '2026-12-20T09:00:00Z', ...body })
        .expect(201)
    ).body as { id: string };

  describe('teams (legacy "admins write teams": owner and admin)', () => {
    it('owner and admins add, change and remove teams; scorers, treasurers and members cannot', async () => {
      const cup = await newCup();
      const id = randomUUID();
      const res = await t.http
        .post(`/v1/tournaments/${cup}/teams`)
        .set(admin.auth)
        .send({ id, name: 'Kings XI' })
        .expect(201);
      expect(res.body).toEqual({
        id,
        tournamentId: cup,
        name: 'Kings XI',
        groupName: 'A',
        entryPaid: false,
      });
      for (const u of [scorer, treasurer, member])
        await t.http
          .post(`/v1/tournaments/${cup}/teams`)
          .set(u.auth)
          .send({ name: 'No' })
          .expect(403);
      await t.http
        .post(`/v1/tournaments/${cup}/teams`)
        .set(outsider.auth)
        .send({ name: 'No' })
        .expect(403);

      const changed = await t.http
        .patch(`/v1/tournament-teams/${id}`)
        .set(owner.auth)
        .send({ groupName: 'B', entryPaid: true })
        .expect(200);
      expect(changed.body).toMatchObject({
        name: 'Kings XI',
        groupName: 'B',
        entryPaid: true,
      });
      await t.http
        .patch(`/v1/tournament-teams/${id}`)
        .set(scorer.auth)
        .send({ name: 'No' })
        .expect(403);
      await t.http
        .patch(`/v1/tournament-teams/${id}`)
        .set(owner.auth)
        .send({ entryPaid: null })
        .expect(400);
      await t.http
        .patch(`/v1/tournament-teams/${randomUUID()}`)
        .set(owner.auth)
        .send({ name: 'No' })
        .expect(404);

      await t.http
        .delete(`/v1/tournament-teams/${id}`)
        .set(scorer.auth)
        .expect(403);
      await t.http
        .delete(`/v1/tournament-teams/${id}`)
        .set(admin.auth)
        .expect(204);
      await t.http
        .delete(`/v1/tournament-teams/${id}`)
        .set(admin.auth)
        .expect(404);
    });

    it('removing a team removes the fixtures it plays, and unlinks their matches', async () => {
      const cup = await newCup();
      const a = await addTeam(cup, 'A');
      const b = await addTeam(cup, 'B');
      const c = await addTeam(cup, 'C');
      const ab = await addFixture(cup, { teamA: a, teamB: b });
      const bc = await addFixture(cup, { teamA: b, teamB: c });
      const old = new Date('2020-01-01T00:00:00Z');
      const [m] = await t.db
        .insert(matches)
        .values({
          clubId: club.id,
          tournamentId: cup,
          fixtureId: ab.id,
          teamA: 'A',
          teamB: 'B',
          updatedAt: old,
        })
        .returning();

      await t.http
        .delete(`/v1/tournament-teams/${a}`)
        .set(owner.auth)
        .expect(204);
      const left = await t.http
        .get(`/v1/tournaments/${cup}/fixtures`)
        .set(member.auth)
        .expect(200);
      expect(left.body.map((f: { id: string }) => f.id)).toEqual([bc.id]);
      const [after] = await t.db
        .select()
        .from(matches)
        .where(eq(matches.id, m!.id));
      expect(after).toMatchObject({ fixtureId: null, tournamentId: cup });
      expect(after!.updatedAt.getTime()).toBeGreaterThan(old.getTime());
    });
  });

  describe('fixtures (legacy "organisers write fixtures": owner, admin and scorer)', () => {
    it('scorers add and score fixtures; treasurers, members and other clubs cannot', async () => {
      const cup = await newCup();
      const a = await addTeam(cup, 'A');
      const b = await addTeam(cup, 'B');
      const id = randomUUID();
      const made = await t.http
        .post(`/v1/tournaments/${cup}/fixtures`)
        .set(scorer.auth)
        .send({
          id,
          teamA: a,
          teamB: b,
          startsAt: '2026-12-20T09:00:00+05:00',
          ground: 'Bagh-e-Jinnah',
        })
        .expect(201);
      expect(made.body).toMatchObject({
        id,
        tournamentId: cup,
        teamA: a,
        teamB: b,
        startsAt: '2026-12-20T04:00:00.000Z',
        ground: 'Bagh-e-Jinnah',
        stage: 'group',
        groupName: '',
        status: 'scheduled',
      });
      for (const u of [treasurer, member, outsider])
        await t.http
          .post(`/v1/tournaments/${cup}/fixtures`)
          .set(u.auth)
          .send({ startsAt: '2026-12-20T09:00:00Z' })
          .expect(403);
      await t.http
        .post(`/v1/tournaments/${cup}/fixtures`)
        .send({ startsAt: '2026-12-20T09:00:00Z' })
        .expect(401);

      const scored = await t.http
        .patch(`/v1/fixtures/${id}`)
        .set(scorer.auth)
        .send({
          status: 'done',
          aRuns: 140,
          aWkts: 7,
          aBalls: 120,
          bRuns: 141,
          bWkts: 3,
          bBalls: 110,
          winner: b,
        })
        .expect(200);
      expect(scored.body).toMatchObject({
        status: 'done',
        winner: b,
        bRuns: 141,
        ground: 'Bagh-e-Jinnah',
      });
      for (const u of [treasurer, member])
        await t.http
          .patch(`/v1/fixtures/${id}`)
          .set(u.auth)
          .send({ status: 'live' })
          .expect(403);

      // Postponed: no date yet; a team not known yet is null.
      const postponed = await t.http
        .patch(`/v1/fixtures/${id}`)
        .set(admin.auth)
        .send({ noDate: true, teamB: '' })
        .expect(200);
      expect(postponed.body).toMatchObject({
        noDate: true,
        teamB: null,
        teamA: a,
      });
    });

    it('checks stages, statuses and links like the database did', async () => {
      const cup = await newCup();
      const a = await addTeam(cup, 'A');
      const other = await newCup();
      const stranger = await addTeam(other, 'Stranger');
      const post = (body: Record<string, unknown>) =>
        t.http
          .post(`/v1/tournaments/${cup}/fixtures`)
          .set(owner.auth)
          .send({ startsAt: '2026-12-20T09:00:00Z', ...body });
      await post({ stage: 'playoff' }).expect(400);
      await post({ status: 'abandoned' }).expect(400);
      await post({ startsAt: 'tomorrow' }).expect(400);
      await post({ aRuns: 1.5 }).expect(400);
      await post({ startsAt: undefined }).expect(400);
      expect(
        (await post({ teamA: a, teamB: stranger }).expect(422)).body.code,
      ).toBe('FIXTURE_TEAM_NOT_IN_TOURNAMENT');
      const theirClub = await createClub(t, outsider);
      const [theirs] = await t.db
        .insert(matches)
        .values({ clubId: theirClub.id, teamA: 'X', teamB: 'Y' })
        .returning();
      expect((await post({ matchId: theirs!.id }).expect(422)).body.code).toBe(
        'FIXTURE_MATCH_NOT_IN_CLUB',
      );
      // Every knockout stage and a named round.
      for (const stage of [
        'group',
        'super',
        'r32',
        'r16',
        'quarter',
        'semi',
        'final',
        'ko',
      ])
        await post({ stage, round: stage === 'ko' ? 'Eliminator' : '' }).expect(
          201,
        );

      const f = await addFixture(cup, { teamA: a });
      const res = await t.http
        .patch(`/v1/fixtures/${f.id}`)
        .set(owner.auth)
        .send({ teamB: stranger })
        .expect(422);
      expect(res.body.code).toBe('FIXTURE_TEAM_NOT_IN_TOURNAMENT');
      await t.http
        .patch(`/v1/fixtures/${f.id}`)
        .set(owner.auth)
        .send({ startsAt: null })
        .expect(400);
    });

    it('links a fixture to its match, and deleting the fixture unlinks the match', async () => {
      const cup = await newCup();
      const old = new Date('2020-01-01T00:00:00Z');
      const [m] = await t.db
        .insert(matches)
        .values({
          clubId: club.id,
          tournamentId: cup,
          teamA: 'A',
          teamB: 'B',
          updatedAt: old,
        })
        .returning();
      const f = await addFixture(cup, { matchId: m!.id });
      await t.db
        .update(matches)
        .set({ fixtureId: f.id, updatedAt: old })
        .where(eq(matches.id, m!.id));

      await t.http.delete(`/v1/fixtures/${f.id}`).set(member.auth).expect(403);
      await t.http.delete(`/v1/fixtures/${f.id}`).set(scorer.auth).expect(204);
      expect(
        await t.db.select().from(fixtures).where(eq(fixtures.id, f.id)),
      ).toEqual([]);
      const [after] = await t.db
        .select()
        .from(matches)
        .where(eq(matches.id, m!.id));
      expect(after).toMatchObject({ fixtureId: null, tournamentId: cup });
      expect(after!.updatedAt.getTime()).toBeGreaterThan(old.getTime());
      await t.http.delete(`/v1/fixtures/${f.id}`).set(scorer.auth).expect(404);
    });

    it('a fixture is read like its tournament: public for anyone, private for the club', async () => {
      const cup = await newCup();
      const f = await addFixture(cup, {});
      await t.http.get(`/v1/fixtures/${f.id}`).expect(404);
      await t.http.get(`/v1/fixtures/${f.id}`).set(outsider.auth).expect(404);
      const res = await t.http
        .get(`/v1/fixtures/${f.id}`)
        .set(member.auth)
        .expect(200);
      expect(res.body).toMatchObject({ id: f.id, tournamentId: cup });
      const open = await newCup(true);
      const g = await addFixture(open, {});
      await t.http.get(`/v1/fixtures/${g.id}`).expect(200);
      await t.http.get('/v1/fixtures/nope').expect(404);
    });

    it("platform support writes any club's teams and fixtures; billing cannot", async () => {
      const support = await createUser(t, { platformRole: 'support' });
      const billing = await createUser(t, { platformRole: 'billing' });
      const cup = await newCup();
      const team = await t.http
        .post(`/v1/tournaments/${cup}/teams`)
        .set(support.auth)
        .send({ name: 'Support XI' })
        .expect(201);
      await t.http
        .post(`/v1/tournaments/${cup}/teams`)
        .set(billing.auth)
        .send({ name: 'No' })
        .expect(403);
      const f = await t.http
        .post(`/v1/tournaments/${cup}/fixtures`)
        .set(support.auth)
        .send({ teamA: team.body.id, startsAt: '2026-12-20T09:00:00Z' })
        .expect(201);
      await t.http
        .patch(`/v1/fixtures/${f.body.id}`)
        .set(billing.auth)
        .send({ status: 'live' })
        .expect(403);
      await t.http
        .patch(`/v1/fixtures/${f.body.id}`)
        .set(support.auth)
        .send({ status: 'live' })
        .expect(200);
      // Billing admins read them (legacy "platform reads fixtures / tournament teams").
      const read = await t.http
        .get(`/v1/tournaments/${cup}/fixtures`)
        .set(billing.auth)
        .expect(200);
      expect(read.body).toHaveLength(1);
      const teams = await t.http
        .get(`/v1/tournaments/${cup}/teams`)
        .set(billing.auth)
        .expect(200);
      expect(teams.body).toHaveLength(1);
    });
  });

  describe('points table (legacy points_table view)', () => {
    it('counts done group-stage fixtures: 2 for a win, 1 for a tie or no result', async () => {
      const cup = await newCup();
      const A = await addTeam(cup, 'Alpha');
      const B = await addTeam(cup, 'Bravo');
      const C = await addTeam(cup, 'Charlie');
      const D = await addTeam(cup, 'Delta');
      const E = await addTeam(cup, 'Echo', 'B');
      const done = (
        teamA: string,
        teamB: string,
        winner: string | null,
        extra: object = {},
      ) => addFixture(cup, { teamA, teamB, status: 'done', winner, ...extra });
      await done(A, B, A); // Alpha beat Bravo
      await done(A, C, 'tie');
      await done(B, C, 'nr');
      await done(C, D, null); // played, no winner recorded
      await addFixture(cup, { teamA: A, teamB: D, winner: D }); // scheduled: not counted
      await done(A, B, B, { stage: 'semi' }); // knockout: not counted
      await done(D, E, E, { stage: 'super' }); // super league: not counted
      await addFixture(cup, { teamA: B, teamB: D, status: 'live', winner: B }); // live: not counted

      const res = await t.http
        .get(`/v1/tournaments/${cup}/points-table`)
        .set(member.auth)
        .expect(200);
      const row = (
        teamId: string,
        name: string,
        groupName: string,
        played: number,
        won: number,
        lost: number,
        noResult: number,
        points: number,
      ) => ({
        tournamentId: cup,
        teamId,
        name,
        groupName,
        played,
        won,
        lost,
        noResult,
        points,
      });
      expect(res.body).toEqual([
        row(A, 'Alpha', 'A', 2, 1, 0, 1, 3),
        row(C, 'Charlie', 'A', 3, 0, 0, 2, 2),
        row(B, 'Bravo', 'A', 2, 0, 1, 1, 1),
        row(D, 'Delta', 'A', 1, 0, 0, 0, 0),
        row(E, 'Echo', 'B', 0, 0, 0, 0, 0),
      ]);
    });

    it('is read like the tournament', async () => {
      const cup = await newCup();
      await t.http.get(`/v1/tournaments/${cup}/points-table`).expect(404);
      await t.http
        .get(`/v1/tournaments/${cup}/points-table`)
        .set(outsider.auth)
        .expect(404);
      await t.http
        .get(`/v1/tournaments/${cup}/points-table`)
        .set(member.auth)
        .expect(200, []);
    });
  });
});
