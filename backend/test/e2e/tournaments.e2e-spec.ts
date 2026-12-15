import { randomUUID } from 'node:crypto';
import { eq } from 'drizzle-orm';
import {
  fixtures,
  matches,
  tournaments,
  tournamentTeams,
} from '../../src/database/schema/index.js';
import {
  addMember,
  createClub,
  createUser,
  type TestUser,
} from '../support/factories.js';
import { createTestApp, type TestApp } from '../support/test-app.js';

const fx = (
  id: string,
  teamA: string | null,
  teamB: string | null,
  extra: Record<string, unknown> = {},
) => ({ id, teamA, teamB, startsAt: '2026-12-20T09:00:00.000Z', ...extra });

describe('tournaments (legacy RLS on tournaments, the app sync, the admin panel)', () => {
  let t: TestApp;
  let owner: TestUser;
  let admin: TestUser;
  let scorer: TestUser;
  let member: TestUser;
  let outsider: TestUser;
  let club: { id: string; name: string };

  beforeAll(async () => {
    t = await createTestApp();
    owner = await createUser(t);
    admin = await createUser(t);
    scorer = await createUser(t);
    member = await createUser(t);
    outsider = await createUser(t);
    club = await createClub(t, owner, { name: 'Lions' });
    await addMember(t, club.id, 'admin', admin);
    await addMember(t, club.id, 'scorer', scorer);
    await addMember(t, club.id, 'member', member);
    await createClub(t, outsider);
  });
  afterAll(() => t.close());

  const make = async (by: TestUser = owner, body: object = {}) =>
    (
      await t.http
        .post(`/v1/clubs/${club.id}/tournaments`)
        .set(by.auth)
        .send({ name: 'Cup', ...body })
        .expect(201)
    ).body as { id: string; shortId: string; updatedAt: string };

  describe('making tournaments (owner and admin)', () => {
    it('makes a tournament with the database defaults', async () => {
      const res = await t.http
        .post(`/v1/clubs/${club.id}/tournaments`)
        .set(owner.auth)
        .send({ name: 'Ramzan Cup' })
        .expect(201);
      expect(res.body).toMatchObject({
        clubId: club.id,
        name: 'Ramzan Cup',
        format: 'groups_knockout',
        overs: 20,
        ballType: 'tape',
        organiser: true,
        organiserName: '',
        entryFeePkr: 0,
        isPublic: false,
        groupCount: 2,
        qualify: 2,
        open: false,
        awards: {},
        awardsPublished: false,
        publicCard: null,
        schedule: null,
        teams: [],
        fixtures: [],
      });
      expect(res.body.startDate).toMatch(/^\d{4}-\d{2}-\d{2}$/);
      expect(res.body.shortId).toBe(
        (res.body.id as string).replace(/-/g, '').slice(0, 8),
      );
    });

    it('keeps an id made on the phone and every setting given', async () => {
      const id = randomUUID();
      const res = await t.http
        .post(`/v1/clubs/${club.id}/tournaments`)
        .set(admin.auth)
        .send({
          id,
          name: 'Super Six',
          format: 'super',
          overs: 10,
          ballType: 'hard',
          startDate: '2027-01-05',
          organiser: false,
          organiserName: 'Gymkhana',
          entryFeePkr: 5000,
          isPublic: true,
          groupCount: 3,
          qualify: 1,
          open: true,
          awards: { pot: 'p1' },
          awardsPublished: true,
          publicCard: { name: 'Super Six' },
        })
        .expect(201);
      expect(res.body).toMatchObject({
        id,
        format: 'super',
        overs: 10,
        startDate: '2027-01-05',
        organiser: false,
        organiserName: 'Gymkhana',
        entryFeePkr: 5000,
        isPublic: true,
        groupCount: 3,
        qualify: 1,
        open: true,
        awards: { pot: 'p1' },
        awardsPublished: true,
        publicCard: { name: 'Super Six' },
      });
      // The same id twice is a conflict.
      const again = await t.http
        .post(`/v1/clubs/${club.id}/tournaments`)
        .set(admin.auth)
        .send({ id, name: 'Again' })
        .expect(409);
      expect(again.body.code).toBe('ALREADY_EXISTS');
    });

    it('refuses scorers, members, other clubs and people not signed in', async () => {
      const post = (u?: TestUser) => {
        const r = t.http
          .post(`/v1/clubs/${club.id}/tournaments`)
          .send({ name: 'Nope' });
        return u ? r.set(u.auth) : r;
      };
      expect((await post(scorer).expect(403)).body.code).toBe(
        'ROLE_NOT_ALLOWED',
      );
      expect((await post(member).expect(403)).body.code).toBe(
        'ROLE_NOT_ALLOWED',
      );
      expect((await post(outsider).expect(403)).body.code).toBe('NOT_A_MEMBER');
      await post().expect(401);
    });

    it('a suspended club can only read its tournaments', async () => {
      const suspended = await createClub(t, owner, { status: 'suspended' });
      const res = await t.http
        .post(`/v1/clubs/${suspended.id}/tournaments`)
        .set(owner.auth)
        .send({ name: 'Cup' })
        .expect(403);
      expect(res.body.code).toBe('CLUB_SUSPENDED');
      await t.http
        .get(`/v1/clubs/${suspended.id}/tournaments`)
        .set(owner.auth)
        .expect(200, []);
    });

    it('checks the values the database checked', async () => {
      const bad = async (body: object) =>
        (
          await t.http
            .post(`/v1/clubs/${club.id}/tournaments`)
            .set(owner.auth)
            .send(body)
            .expect(400)
        ).body.code as string;
      expect(await bad({ name: 'X', format: 'swiss' })).toBe(
        'VALIDATION_FAILED',
      );
      expect(await bad({})).toBe('VALIDATION_FAILED');
      expect(await bad({ name: 'X', startDate: '2026-02-30' })).toBe(
        'VALIDATION_FAILED',
      );
      expect(await bad({ name: 'X', overs: 1e12 })).toBe('VALIDATION_FAILED');
      expect(await bad({ name: 'X', groupCount: 40000 })).toBe(
        'VALIDATION_FAILED',
      );
      expect(await bad({ name: 'X', isPublic: null })).toBe(
        'VALIDATION_FAILED',
      );
      expect(await bad({ name: 'X', clubId: club.id })).toBe(
        'VALIDATION_FAILED',
      );
      expect(await bad({ name: 'X', id: 'tt1' })).toBe('VALIDATION_FAILED');
    });

    it('keeps the match days: times, days off, cleared with null', async () => {
      const made = await make(owner, {
        schedule: { times: ['10:00', '14:00'], rest: [5] },
      });
      const path = `/v1/tournaments/${made.id}`;
      const read = async () =>
        (await t.http.get(path).set(member.auth).expect(200)).body as {
          schedule: unknown;
        };
      expect((await read()).schedule).toEqual({
        times: ['10:00', '14:00'],
        rest: [5],
      });
      // Days off can be left out; a change of other settings keeps it.
      await t.http
        .patch(path)
        .set(admin.auth)
        .send({ schedule: { times: ['14:00'] } })
        .expect(200);
      await t.http.patch(path).set(admin.auth).send({ overs: 8 }).expect(200);
      expect((await read()).schedule).toEqual({ times: ['14:00'], rest: [] });
      await t.http
        .patch(path)
        .set(admin.auth)
        .send({ schedule: null })
        .expect(200);
      expect((await read()).schedule).toBeNull();

      const bad = async (schedule: unknown) =>
        (
          await t.http
            .patch(path)
            .set(admin.auth)
            .send({ schedule })
            .expect(400)
        ).body.code as string;
      expect(await bad({ times: [] })).toBe('VALIDATION_FAILED');
      expect(await bad({ times: ['25:00'] })).toBe('VALIDATION_FAILED');
      expect(await bad({ times: ['9:00'] })).toBe('VALIDATION_FAILED');
      expect(await bad({ times: Array(9).fill('10:00') })).toBe(
        'VALIDATION_FAILED',
      );
      expect(await bad({ times: ['10:00'], rest: [0] })).toBe(
        'VALIDATION_FAILED',
      );
      expect(await bad({ times: ['10:00'], rest: [1, 2, 3, 4, 5, 6, 7] })).toBe(
        'VALIDATION_FAILED',
      );
      expect(await bad({ times: ['10:00'], extra: 1 })).toBe(
        'VALIDATION_FAILED',
      );
      // Members only read.
      await t.http
        .patch(path)
        .set(member.auth)
        .send({ schedule: { times: ['10:00'] } })
        .expect(403);
    });
  });

  describe('reading', () => {
    it("members read the club's tournaments with teams, fixtures and match counts", async () => {
      const other = await createClub(t, owner, { name: 'Counts' });
      const cup = (
        await t.http
          .put(`/v1/clubs/${other.id}/tournaments/${randomUUID()}`)
          .set(owner.auth)
          .send({
            name: 'Counted Cup',
            teams: [
              { id: randomUUID(), name: 'A' },
              { id: randomUUID(), name: 'B' },
            ],
          })
          .expect(200)
      ).body as { id: string; teams: { id: string }[] };
      await t.db.insert(matches).values([
        {
          clubId: other.id,
          tournamentId: cup.id,
          teamA: 'A',
          teamB: 'B',
          status: 'completed',
        },
        {
          clubId: other.id,
          tournamentId: cup.id,
          teamA: 'A',
          teamB: 'B',
          status: 'live',
        },
        {
          clubId: other.id,
          tournamentId: cup.id,
          teamA: 'B',
          teamB: 'A',
          status: 'upcoming',
        },
      ]);
      await addMember(t, other.id, 'supporter', member);

      const res = await t.http
        .get(`/v1/clubs/${other.id}/tournaments`)
        .set(member.auth)
        .expect(200);
      expect(res.body).toHaveLength(1);
      expect(res.body[0]).toMatchObject({
        id: cup.id,
        name: 'Counted Cup',
        clubName: 'Counts',
        teamCount: 2,
        matchesPlayed: 1,
        matchesTotal: 3,
        fixtures: [],
      });
      expect(res.body[0].teams.map((x: { name: string }) => x.name)).toEqual([
        'A',
        'B',
      ]);

      // Not a member: refused. Platform admins (any role) read every club.
      await t.http
        .get(`/v1/clubs/${other.id}/tournaments`)
        .set(outsider.auth)
        .expect(403);
      const billing = await createUser(t, { platformRole: 'billing' });
      const viaAdmin = await t.http
        .get(`/v1/clubs/${other.id}/tournaments`)
        .set(billing.auth)
        .expect(200);
      expect(viaAdmin.body[0].teams).toHaveLength(2);
    });

    it('a private tournament is for its club and platform admins; a public one for anyone', async () => {
      const cup = await make(owner, { name: 'Private Cup' });
      const team = (
        await t.http
          .post(`/v1/tournaments/${cup.id}/teams`)
          .set(owner.auth)
          .send({ name: 'Lions XI' })
          .expect(201)
      ).body as { id: string };
      const billing = await createUser(t, { platformRole: 'billing' });
      const paths = [
        `/v1/tournaments/${cup.id}`,
        `/v1/tournaments/${cup.id}/teams`,
        `/v1/tournaments/${cup.id}/fixtures`,
        `/v1/tournaments/${cup.id}/points-table`,
      ];
      for (const p of paths) {
        expect((await t.http.get(p).expect(404)).body.code).toBe(
          'TOURNAMENT_NOT_FOUND',
        );
        await t.http.get(p).set(outsider.auth).expect(404);
        await t.http.get(p).set(member.auth).expect(200);
        await t.http.get(p).set(billing.auth).expect(200);
      }
      const one = await t.http
        .get(`/v1/tournaments/${cup.id}`)
        .set(member.auth)
        .expect(200);
      expect(one.body).toMatchObject({
        id: cup.id,
        name: 'Private Cup',
        teams: [
          { id: team.id, name: 'Lions XI', groupName: 'A', entryPaid: false },
        ],
        fixtures: [],
      });

      await t.http
        .patch(`/v1/tournaments/${cup.id}`)
        .set(owner.auth)
        .send({ isPublic: true })
        .expect(200);
      for (const p of paths) await t.http.get(p).expect(200);
      await t.http.get(`/v1/tournaments/not-an-id`).expect(404);
      await t.http.get(`/v1/tournaments/${randomUUID()}`).expect(404);
    });
  });

  describe('changing and deleting (owner and admin)', () => {
    it('admins change settings and updated_at moves; scorers and members cannot', async () => {
      const cup = await make();
      await new Promise((r) => setTimeout(r, 5));
      const res = await t.http
        .patch(`/v1/tournaments/${cup.id}`)
        .set(admin.auth)
        .send({ name: 'Renamed', overs: 8, publicCard: { name: 'Renamed' } })
        .expect(200);
      expect(res.body).toMatchObject({
        name: 'Renamed',
        overs: 8,
        publicCard: { name: 'Renamed' },
        format: 'groups_knockout',
      });
      expect(new Date(res.body.updatedAt).getTime()).toBeGreaterThan(
        new Date(cup.updatedAt).getTime(),
      );
      // publicCard can be cleared; NOT NULL columns cannot be set to null.
      const cleared = await t.http
        .patch(`/v1/tournaments/${cup.id}`)
        .set(owner.auth)
        .send({ publicCard: null })
        .expect(200);
      expect(cleared.body.publicCard).toBeNull();
      await t.http
        .patch(`/v1/tournaments/${cup.id}`)
        .set(owner.auth)
        .send({ name: null })
        .expect(400);

      for (const u of [scorer, member])
        await t.http
          .patch(`/v1/tournaments/${cup.id}`)
          .set(u.auth)
          .send({ name: 'No' })
          .expect(403);
      await t.http
        .patch(`/v1/tournaments/${cup.id}`)
        .set(outsider.auth)
        .send({ name: 'No' })
        .expect(403);
      await t.http
        .patch(`/v1/tournaments/${randomUUID()}`)
        .set(owner.auth)
        .send({ name: 'No' })
        .expect(404);
    });

    it('deleting takes the teams and fixtures; its matches stay, unlinked and touched', async () => {
      const id = randomUUID();
      const [a, b] = [randomUUID(), randomUUID()];
      const f1 = randomUUID();
      await t.http
        .put(`/v1/clubs/${club.id}/tournaments/${id}`)
        .set(owner.auth)
        .send({
          name: 'Gone Cup',
          teams: [
            { id: a, name: 'A' },
            { id: b, name: 'B' },
          ],
          fixtures: [fx(f1, a, b)],
        })
        .expect(200);
      const old = new Date('2020-01-01T00:00:00Z');
      const [m] = await t.db
        .insert(matches)
        .values({
          clubId: club.id,
          tournamentId: id,
          fixtureId: f1,
          teamA: 'A',
          teamB: 'B',
          updatedAt: old,
        })
        .returning();

      for (const u of [scorer, member])
        await t.http.delete(`/v1/tournaments/${id}`).set(u.auth).expect(403);
      await t.http.delete(`/v1/tournaments/${id}`).set(admin.auth).expect(204);

      await t.http.get(`/v1/tournaments/${id}`).set(owner.auth).expect(404);
      expect(
        await t.db
          .select()
          .from(tournamentTeams)
          .where(eq(tournamentTeams.tournamentId, id)),
      ).toEqual([]);
      expect(
        await t.db.select().from(fixtures).where(eq(fixtures.tournamentId, id)),
      ).toEqual([]);
      const [after] = await t.db
        .select()
        .from(matches)
        .where(eq(matches.id, m!.id));
      expect(after).toMatchObject({ tournamentId: null, fixtureId: null });
      expect(after!.updatedAt.getTime()).toBeGreaterThan(old.getTime());
      await t.http.delete(`/v1/tournaments/${id}`).set(owner.auth).expect(404);
    });
  });

  describe('platform admins (legacy "platform manages tournaments": owner and support)', () => {
    it('support edits, adds and deletes any club tournament; billing only reads', async () => {
      const support = await createUser(t, { platformRole: 'support' });
      const billing = await createUser(t, { platformRole: 'billing' });
      const cup = await make(owner, { name: 'Ramzan Cup' });

      const res = await t.http
        .patch(`/v1/tournaments/${cup.id}`)
        .set(support.auth)
        .send({ name: 'Ramzan Cup 2026' })
        .expect(200);
      expect(res.body.name).toBe('Ramzan Cup 2026');
      await t.http
        .patch(`/v1/tournaments/${cup.id}`)
        .set(billing.auth)
        .send({ name: 'No' })
        .expect(403);

      const made = await t.http
        .post(`/v1/clubs/${club.id}/tournaments`)
        .set(support.auth)
        .send({ name: 'Admin Cup', format: 'league', startDate: '2027-02-01' })
        .expect(201);
      expect(made.body.clubId).toBe(club.id);
      await t.http
        .post(`/v1/clubs/${club.id}/tournaments`)
        .set(billing.auth)
        .send({ name: 'No' })
        .expect(403);

      await t.http
        .delete(`/v1/tournaments/${made.body.id}`)
        .set(billing.auth)
        .expect(403);
      await t.http
        .delete(`/v1/tournaments/${made.body.id}`)
        .set(support.auth)
        .expect(204);
    });

    it("lists every club's tournaments, newest start date first, page by page", async () => {
      const billing = await createUser(t, { platformRole: 'billing' });
      const far = await createClub(t, outsider, { name: 'Far Club' });
      await t.db.insert(tournaments).values([
        { clubId: far.id, name: 'Future Cup', startDate: '2099-03-01' },
        { clubId: far.id, name: 'Next Cup', startDate: '2099-02-01' },
        { clubId: far.id, name: 'Later Cup', startDate: '2099-01-01' },
      ]);
      const first = await t.http
        .get('/v1/tournaments?limit=2')
        .set(billing.auth)
        .expect(200);
      expect(first.body.items.map((x: { name: string }) => x.name)).toEqual([
        'Future Cup',
        'Next Cup',
      ]);
      expect(first.body.items[0]).toMatchObject({
        clubId: far.id,
        clubName: 'Far Club',
        teamCount: 0,
        matchesPlayed: 0,
        matchesTotal: 0,
        startDate: '2099-03-01',
      });
      expect(first.body.items[0].publicCard).toBeUndefined();
      expect(first.body.nextCursor).toEqual(expect.any(String));
      const second = await t.http
        .get(`/v1/tournaments?limit=2&cursor=${first.body.nextCursor}`)
        .set(billing.auth)
        .expect(200);
      expect(second.body.items[0].name).toBe('Later Cup');

      const all = await t.http
        .get('/v1/tournaments?limit=200')
        .set(billing.auth)
        .expect(200);
      expect(all.body.nextCursor).toBeNull();
      const dates: string[] = all.body.items.map(
        (x: { startDate: string }) => x.startDate,
      );
      expect([...dates].sort((x, y) => y.localeCompare(x))).toEqual(dates);

      await t.http.get('/v1/tournaments').set(owner.auth).expect(403);
      await t.http.get('/v1/tournaments').expect(401);
      const bad = await t.http
        .get('/v1/tournaments?cursor=nonsense')
        .set(billing.auth)
        .expect(400);
      expect(bad.body.code).toBe('INVALID_CURSOR');
    });
  });

  describe('saving a whole tournament (the app sync: row, teams, fixtures)', () => {
    it('makes it, then replaces the teams and fixtures lists as the app did', async () => {
      const id = randomUUID();
      const [a, b, c] = [randomUUID(), randomUUID(), randomUUID()];
      const [f1, f2, f3, f4] = [
        randomUUID(),
        randomUUID(),
        randomUUID(),
        randomUUID(),
      ];
      const first = await t.http
        .put(`/v1/clubs/${club.id}/tournaments/${id}`)
        .set(owner.auth)
        .send({
          name: 'Sync Cup',
          format: 'league',
          qualify: 0,
          isPublic: true,
          publicCard: { name: 'Sync Cup' },
          teams: [
            { id: a, name: 'Alpha', groupName: 'A', entryPaid: true },
            { id: b, name: 'Bravo', groupName: 'A' },
            { id: c, name: 'Charlie', groupName: 'B' },
          ],
          fixtures: [
            fx(f1, a, b, { ground: 'Model Town', groupName: 'A' }),
            fx(f2, b, c),
          ],
        })
        .expect(200);
      expect(first.body).toMatchObject({
        id,
        clubId: club.id,
        name: 'Sync Cup',
        format: 'league',
        qualify: 0,
        isPublic: true,
        publicCard: { name: 'Sync Cup' },
      });
      expect(first.body.teams.map((x: { name: string }) => x.name)).toEqual([
        'Alpha',
        'Bravo',
        'Charlie',
      ]);
      expect(first.body.teams[0]).toEqual({
        id: a,
        tournamentId: id,
        name: 'Alpha',
        groupName: 'A',
        entryPaid: true,
      });
      expect(first.body.fixtures[0]).toEqual({
        id: f1,
        tournamentId: id,
        teamA: a,
        teamB: b,
        startsAt: '2026-12-20T09:00:00.000Z',
        ground: 'Model Town',
        stage: 'group',
        groupName: 'A',
        status: 'scheduled',
        aRuns: 0,
        aWkts: 0,
        aBalls: 0,
        aAllOut: false,
        bRuns: 0,
        bWkts: 0,
        bBalls: 0,
        bAllOut: false,
        winner: null,
        matchId: null,
        srcA: '',
        srcB: '',
        round: '',
        noDate: false,
      });

      // Second save: Charlie is taken out, f2 deleted from the schedule, f1
      // has its result, f3 is new, f4 still plays Charlie (it goes with him).
      const second = await t.http
        .put(`/v1/clubs/${club.id}/tournaments/${id}`)
        .set(admin.auth)
        .send({
          name: 'Sync Cup',
          teams: [
            { id: a, name: 'Alpha', groupName: 'A', entryPaid: true },
            { id: b, name: 'Bravo Renamed', groupName: 'A' },
          ],
          fixtures: [
            fx(f1, a, b, {
              status: 'done',
              aRuns: 150,
              aWkts: 6,
              aBalls: 120,
              bRuns: 120,
              bWkts: 10,
              bBalls: 101,
              bAllOut: true,
              winner: a,
            }),
            fx(f3, null, '', {
              stage: 'final',
              srcA: `W:${f1}`,
              srcB: 'G:A:2',
              round: 'Final',
            }),
            fx(f4, a, c),
          ],
        })
        .expect(200);
      expect(second.body.teams.map((x: { name: string }) => x.name)).toEqual([
        'Alpha',
        'Bravo Renamed',
      ]);
      const byId = Object.fromEntries(
        second.body.fixtures.map((f: { id: string }) => [f.id, f]),
      );
      expect(new Set(Object.keys(byId))).toEqual(new Set([f1, f3]));
      expect(byId[f1]).toMatchObject({
        status: 'done',
        winner: a,
        bAllOut: true,
        ground: '',
      });
      expect(byId[f3]).toMatchObject({
        teamA: null,
        teamB: null,
        stage: 'final',
        srcA: `W:${f1}`,
        srcB: 'G:A:2',
        round: 'Final',
      });
      // Settings left out keep their value.
      expect(second.body).toMatchObject({
        format: 'league',
        isPublic: true,
        qualify: 0,
      });
      expect(
        await t.db
          .select()
          .from(tournamentTeams)
          .where(eq(tournamentTeams.id, c)),
      ).toEqual([]);
    });

    it('leaves the lists alone when left out, and empties them when empty', async () => {
      const id = randomUUID();
      const a = randomUUID();
      await t.http
        .put(`/v1/clubs/${club.id}/tournaments/${id}`)
        .set(owner.auth)
        .send({
          name: 'Keep',
          teams: [{ id: a, name: 'A' }],
          fixtures: [fx(randomUUID(), a, null)],
        })
        .expect(200);
      const kept = await t.http
        .put(`/v1/clubs/${club.id}/tournaments/${id}`)
        .set(owner.auth)
        .send({ name: 'Keep 2' })
        .expect(200);
      expect(kept.body).toMatchObject({ name: 'Keep 2' });
      expect(kept.body.teams).toHaveLength(1);
      expect(kept.body.fixtures).toHaveLength(1);
      const emptied = await t.http
        .put(`/v1/clubs/${club.id}/tournaments/${id}`)
        .set(owner.auth)
        .send({ name: 'Keep 2', teams: [], fixtures: [] })
        .expect(200);
      expect(emptied.body.teams).toEqual([]);
      expect(emptied.body.fixtures).toEqual([]);
    });

    it("refuses ids already used by another club's tournament, team or fixture, and changes nothing", async () => {
      const theirClub = await createClub(t, outsider, { name: 'Theirs' });
      const theirs = randomUUID();
      const theirTeam = randomUUID();
      const theirFixture = randomUUID();
      await t.http
        .put(`/v1/clubs/${theirClub.id}/tournaments/${theirs}`)
        .set(outsider.auth)
        .send({
          name: 'Their Cup',
          teams: [{ id: theirTeam, name: 'Them' }],
          fixtures: [fx(theirFixture, theirTeam, null)],
        })
        .expect(200);

      const taken = await t.http
        .put(`/v1/clubs/${club.id}/tournaments/${theirs}`)
        .set(owner.auth)
        .send({ name: 'Mine now' })
        .expect(409);
      expect(taken.body.code).toBe('TOURNAMENT_ID_TAKEN');

      const mine = randomUUID();
      const team = await t.http
        .put(`/v1/clubs/${club.id}/tournaments/${mine}`)
        .set(owner.auth)
        .send({ name: 'Mine', teams: [{ id: theirTeam, name: 'Stolen' }] })
        .expect(409);
      expect(team.body.code).toBe('TEAM_ID_TAKEN');
      // Rolled back: not even the tournament was made.
      await t.http.get(`/v1/tournaments/${mine}`).set(owner.auth).expect(404);

      const fixture = await t.http
        .put(`/v1/clubs/${club.id}/tournaments/${mine}`)
        .set(owner.auth)
        .send({ name: 'Mine', fixtures: [fx(theirFixture, null, null)] })
        .expect(409);
      expect(fixture.body.code).toBe('FIXTURE_ID_TAKEN');

      const [their] = await t.db
        .select()
        .from(tournaments)
        .where(eq(tournaments.id, theirs));
      expect(their).toMatchObject({ name: 'Their Cup', clubId: theirClub.id });
      const [tt] = await t.db
        .select()
        .from(tournamentTeams)
        .where(eq(tournamentTeams.id, theirTeam));
      expect(tt).toMatchObject({ name: 'Them', tournamentId: theirs });
    });

    it("fixtures are played by the tournament's own teams and linked to the club's own matches", async () => {
      const id = randomUUID();
      const a = randomUUID();
      const otherCup = randomUUID();
      const otherTeam = randomUUID();
      await t.http
        .put(`/v1/clubs/${club.id}/tournaments/${otherCup}`)
        .set(owner.auth)
        .send({ name: 'Other', teams: [{ id: otherTeam, name: 'O' }] })
        .expect(200);
      const wrongTeam = await t.http
        .put(`/v1/clubs/${club.id}/tournaments/${id}`)
        .set(owner.auth)
        .send({
          name: 'Links',
          teams: [{ id: a, name: 'A' }],
          fixtures: [fx(randomUUID(), a, otherTeam)],
        })
        .expect(422);
      expect(wrongTeam.body.code).toBe('FIXTURE_TEAM_NOT_IN_TOURNAMENT');

      const theirClub = await createClub(t, outsider);
      const [theirMatch] = await t.db
        .insert(matches)
        .values({ clubId: theirClub.id, teamA: 'X', teamB: 'Y' })
        .returning();
      const wrongMatch = await t.http
        .put(`/v1/clubs/${club.id}/tournaments/${id}`)
        .set(owner.auth)
        .send({
          name: 'Links',
          teams: [{ id: a, name: 'A' }],
          fixtures: [fx(randomUUID(), a, null, { matchId: theirMatch!.id })],
        })
        .expect(422);
      expect(wrongMatch.body.code).toBe('FIXTURE_MATCH_NOT_IN_CLUB');

      const [ours] = await t.db
        .insert(matches)
        .values({ clubId: club.id, teamA: 'A', teamB: 'B' })
        .returning();
      const ok = await t.http
        .put(`/v1/clubs/${club.id}/tournaments/${id}`)
        .set(owner.auth)
        .send({
          name: 'Links',
          teams: [{ id: a, name: 'A' }],
          fixtures: [fx(randomUUID(), a, null, { matchId: ours!.id })],
        })
        .expect(200);
      expect(ok.body.fixtures[0].matchId).toBe(ours!.id);
    });

    it('reads a local time without a zone as UTC, and refuses repeated ids and bad dates', async () => {
      const id = randomUUID();
      const f = randomUUID();
      const res = await t.http
        .put(`/v1/clubs/${club.id}/tournaments/${id}`)
        .set(owner.auth)
        .send({
          name: 'Times',
          fixtures: [
            {
              id: f,
              teamA: null,
              teamB: null,
              startsAt: '2026-12-20T09:00:00.000',
            },
          ],
        })
        .expect(200);
      expect(res.body.fixtures[0].startsAt).toBe('2026-12-20T09:00:00.000Z');

      const dup = await t.http
        .put(`/v1/clubs/${club.id}/tournaments/${id}`)
        .set(owner.auth)
        .send({
          name: 'Times',
          fixtures: [fx(f, null, null), fx(f, null, null)],
        })
        .expect(400);
      expect(dup.body.code).toBe('DUPLICATE_FIXTURE_ID');
      const a = randomUUID();
      const dupTeam = await t.http
        .put(`/v1/clubs/${club.id}/tournaments/${id}`)
        .set(owner.auth)
        .send({
          name: 'Times',
          teams: [
            { id: a, name: 'A' },
            { id: a, name: 'B' },
          ],
        })
        .expect(400);
      expect(dupTeam.body.code).toBe('DUPLICATE_TEAM_ID');
      await t.http
        .put(`/v1/clubs/${club.id}/tournaments/${id}`)
        .set(owner.auth)
        .send({ name: 'Times', fixtures: [{ id: f, startsAt: 'soon' }] })
        .expect(400);
      await t.http
        .put(`/v1/clubs/${club.id}/tournaments/${id}`)
        .set(owner.auth)
        .send({
          name: 'Times',
          fixtures: [
            { id: f, startsAt: '2026-12-20T09:00:00Z', stage: 'playoff' },
          ],
        })
        .expect(400);
      const badId = await t.http
        .put(`/v1/clubs/${club.id}/tournaments/not-a-uuid`)
        .set(owner.auth)
        .send({ name: 'Times' })
        .expect(400);
      expect(badId.body.code).toBe('INVALID_ID');
    });

    it('saves a big schedule in the order it was sent', async () => {
      const id = randomUUID();
      const ids = Array.from({ length: 1100 }, () => randomUUID());
      const res = await t.http
        .put(`/v1/clubs/${club.id}/tournaments/${id}`)
        .set(owner.auth)
        .send({
          name: 'Big League',
          fixtures: ids.map((f) => fx(f, null, null)),
        })
        .expect(200);
      expect(res.body.fixtures.map((f: { id: string }) => f.id)).toEqual(ids);
    });

    it('scorers cannot save a whole tournament (the tournament row was owner and admin only)', async () => {
      const res = await t.http
        .put(`/v1/clubs/${club.id}/tournaments/${randomUUID()}`)
        .set(scorer.auth)
        .send({ name: 'Scorer Cup' })
        .expect(403);
      expect(res.body.code).toBe('ROLE_NOT_ALLOWED');
      await t.http
        .put(`/v1/clubs/${club.id}/tournaments/${randomUUID()}`)
        .set(member.auth)
        .send({ name: 'Member Cup' })
        .expect(403);
    });
  });
});
