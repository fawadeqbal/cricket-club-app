import { randomUUID } from 'node:crypto';
import { eq } from 'drizzle-orm';
import { players, teams } from '../../src/database/schema/index.js';
import {
  addMember,
  createClub,
  createUser,
  type TestUser,
} from '../support/factories.js';
import { createTestApp, type TestApp } from '../support/test-app.js';

describe('cricket: teams and players (legacy RLS on teams, players)', () => {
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

  beforeAll(async () => {
    t = await createTestApp();
    owner = await createUser(t);
    admin = await createUser(t);
    treasurer = await createUser(t);
    scorer = await createUser(t);
    member = await createUser(t);
    outsider = await createUser(t);
    billing = await createUser(t, { platformRole: 'billing' });
    support = await createUser(t, { platformRole: 'support' });
    clubId = (await createClub(t, owner, { name: 'Lions CC' })).id;
    await addMember(t, clubId, 'admin', admin);
    await addMember(t, clubId, 'treasurer', treasurer);
    await addMember(t, clubId, 'scorer', scorer);
    await addMember(t, clubId, 'member', member);
    otherClubId = (await createClub(t, outsider, { name: 'Kings CC' })).id;
  });
  afterAll(() => t.close());

  describe('teams', () => {
    it('owner, admin, treasurer and scorer add teams; members and outsiders cannot', async () => {
      for (const u of [owner, admin, treasurer, scorer]) {
        const res = await t.http
          .post(`/v1/clubs/${clubId}/teams`)
          .set(u.auth)
          .send({ name: `Side ${u.id.slice(0, 4)}` })
          .expect(201);
        expect(res.body).toMatchObject({
          clubId,
          shortName: '',
          color: 4279208012,
          isOwn: false,
        });
      }
      const refused = await t.http
        .post(`/v1/clubs/${clubId}/teams`)
        .set(member.auth)
        .send({ name: 'Nope' })
        .expect(403);
      expect(refused.body.code).toBe('ROLE_NOT_ALLOWED');
      const stranger = await t.http
        .post(`/v1/clubs/${clubId}/teams`)
        .set(outsider.auth)
        .send({ name: 'Nope' })
        .expect(403);
      expect(stranger.body.code).toBe('NOT_A_MEMBER');
      await t.http
        .post(`/v1/clubs/${clubId}/teams`)
        .send({ name: 'Nope' })
        .expect(401);
    });

    it('checks the name (1 to 60 characters) and the other fields', async () => {
      const missing = await t.http
        .post(`/v1/clubs/${clubId}/teams`)
        .set(owner.auth)
        .send({ shortName: 'X' })
        .expect(400);
      expect(missing.body.code).toBe('VALIDATION_FAILED');
      await t.http
        .post(`/v1/clubs/${clubId}/teams`)
        .set(owner.auth)
        .send({ name: '' })
        .expect(400);
      await t.http
        .post(`/v1/clubs/${clubId}/teams`)
        .set(owner.auth)
        .send({ name: 'x'.repeat(61) })
        .expect(400);
      await t.http
        .post(`/v1/clubs/${clubId}/teams`)
        .set(owner.auth)
        .send({ name: 'Ok', color: 'red' })
        .expect(400);
      await t.http
        .post(`/v1/clubs/${clubId}/teams`)
        .set(owner.auth)
        .send({ name: 'Ok', clubId: otherClubId })
        .expect(400);
    });

    it('saves a team with the phone-made id: created once, then updated with only the fields sent', async () => {
      const id = randomUUID();
      const first = await t.http
        .put(`/v1/clubs/${clubId}/teams/${id}`)
        .set(scorer.auth)
        .send({
          name: 'Eagles Gulberg',
          shortName: 'EG',
          color: 4279208012,
          isOwn: true,
          createdAt: '2026-12-01T10:00:00.000',
        })
        .expect(200);
      expect(first.body).toMatchObject({
        id,
        clubId,
        name: 'Eagles Gulberg',
        shortName: 'EG',
        isOwn: true,
        createdAt: '2026-12-01T10:00:00.000Z',
      });
      // The same write again (a retry) keeps one row.
      await t.http
        .put(`/v1/clubs/${clubId}/teams/${id}`)
        .set(scorer.auth)
        .send({ name: 'Eagles Gulberg', shortName: 'EG' })
        .expect(200);
      const second = await t.http
        .put(`/v1/clubs/${clubId}/teams/${id}`)
        .set(scorer.auth)
        .send({ shortName: 'EAG' })
        .expect(200);
      expect(second.body).toMatchObject({
        name: 'Eagles Gulberg',
        shortName: 'EAG',
        isOwn: true,
      });
      expect(
        await t.db.select().from(teams).where(eq(teams.id, id)),
      ).toHaveLength(1);
      // A new team needs a name.
      await t.http
        .put(`/v1/clubs/${clubId}/teams/${randomUUID()}`)
        .set(scorer.auth)
        .send({ shortName: 'X' })
        .expect(400);
      // Another club's team can't be taken over with its id.
      const conflict = await t.http
        .put(`/v1/clubs/${otherClubId}/teams/${id}`)
        .set(outsider.auth)
        .send({ name: 'Mine now' })
        .expect(409);
      expect(conflict.body.code).toBe('TEAM_IN_OTHER_CLUB');
      await t.http
        .put(`/v1/clubs/${clubId}/teams/not-a-uuid`)
        .set(owner.auth)
        .send({ name: 'x' })
        .expect(400);
    });

    it('members and platform admins read teams; outsiders cannot', async () => {
      const res = await t.http
        .get(`/v1/clubs/${clubId}/teams`)
        .set(member.auth)
        .expect(200);
      expect(res.body.items.length).toBeGreaterThan(0);
      expect(
        res.body.items.every((x: { clubId: string }) => x.clubId === clubId),
      ).toBe(true);
      await t.http
        .get(`/v1/clubs/${clubId}/teams`)
        .set(billing.auth)
        .expect(200);
      await t.http
        .get(`/v1/clubs/${clubId}/teams`)
        .set(outsider.auth)
        .expect(403);
      const one = res.body.items[0];
      await t.http.get(`/v1/teams/${one.id}`).set(member.auth).expect(200);
      await t.http.get(`/v1/teams/${one.id}`).set(outsider.auth).expect(403);
      await t.http.get(`/v1/teams/${randomUUID()}`).set(owner.auth).expect(404);
    });

    it('pages through teams in the order they were made', async () => {
      const club = await createClub(t, owner);
      for (let i = 0; i < 5; i++)
        await t.http
          .post(`/v1/clubs/${club.id}/teams`)
          .set(owner.auth)
          .send({
            name: `T${i}`,
            createdAt: `2026-12-0${i + 1}T00:00:00.000Z`,
          })
          .expect(201);
      const p1 = await t.http
        .get(`/v1/clubs/${club.id}/teams?limit=2`)
        .set(owner.auth)
        .expect(200);
      expect(p1.body.items.map((x: { name: string }) => x.name)).toEqual([
        'T0',
        'T1',
      ]);
      const p2 = await t.http
        .get(`/v1/clubs/${club.id}/teams?limit=2&cursor=${p1.body.nextCursor}`)
        .set(owner.auth)
        .expect(200);
      expect(p2.body.items.map((x: { name: string }) => x.name)).toEqual([
        'T2',
        'T3',
      ]);
      const p3 = await t.http
        .get(`/v1/clubs/${club.id}/teams?limit=2&cursor=${p2.body.nextCursor}`)
        .set(owner.auth)
        .expect(200);
      expect(p3.body.items.map((x: { name: string }) => x.name)).toEqual([
        'T4',
      ]);
      expect(p3.body.nextCursor).toBeNull();
      const bad = await t.http
        .get(`/v1/clubs/${club.id}/teams?cursor=nonsense`)
        .set(owner.auth)
        .expect(400);
      expect(bad.body.code).toBe('INVALID_CURSOR');
    });

    it('edits teams (squad managers) and deletes them (owner, admin); players stay without a squad', async () => {
      const team = (
        await t.http
          .post(`/v1/clubs/${clubId}/teams`)
          .set(owner.auth)
          .send({ name: 'To go' })
          .expect(201)
      ).body;
      const p = (
        await t.http
          .post(`/v1/clubs/${clubId}/players`)
          .set(owner.auth)
          .send({ name: 'Babar', teamId: team.id })
          .expect(201)
      ).body;
      const edited = await t.http
        .patch(`/v1/teams/${team.id}`)
        .set(treasurer.auth)
        .send({ name: 'Renamed', color: 4280000000 })
        .expect(200);
      expect(edited.body).toMatchObject({ name: 'Renamed', color: 4280000000 });
      await t.http
        .patch(`/v1/teams/${team.id}`)
        .set(member.auth)
        .send({ name: 'x' })
        .expect(403);
      const refused = await t.http
        .delete(`/v1/teams/${team.id}`)
        .set(scorer.auth)
        .expect(403);
      expect(refused.body.code).toBe('ROLE_NOT_ALLOWED');
      await t.http.delete(`/v1/teams/${team.id}`).set(admin.auth).expect(204);
      await t.http.delete(`/v1/teams/${team.id}`).set(admin.auth).expect(404);
      const [left] = await t.db
        .select()
        .from(players)
        .where(eq(players.id, p.id));
      expect(left?.teamId).toBeNull();
    });

    it('platform owner and support manage any club’s teams; billing only reads', async () => {
      const made = await t.http
        .post(`/v1/clubs/${clubId}/teams`)
        .set(support.auth)
        .send({ name: 'Lions B' })
        .expect(201);
      await t.http
        .post(`/v1/clubs/${clubId}/teams`)
        .set(billing.auth)
        .send({ name: 'Nope' })
        .expect(403);
      await t.http
        .patch(`/v1/teams/${made.body.id}`)
        .set(billing.auth)
        .send({ name: 'Nope' })
        .expect(403);
      await t.http
        .delete(`/v1/teams/${made.body.id}`)
        .set(billing.auth)
        .expect(403);
      await t.http
        .get(`/v1/teams/${made.body.id}`)
        .set(billing.auth)
        .expect(200);
      await t.http
        .delete(`/v1/teams/${made.body.id}`)
        .set(support.auth)
        .expect(204);
    });

    it('lists every club’s teams for the admin panel, with club name and squad size', async () => {
      const team = (
        await t.http
          .post(`/v1/clubs/${otherClubId}/teams`)
          .set(outsider.auth)
          .send({ name: 'Kings XI' })
          .expect(201)
      ).body;
      await t.http
        .post(`/v1/clubs/${otherClubId}/players`)
        .set(outsider.auth)
        .send({ name: 'Shaheen', teamId: team.id })
        .expect(201);
      const all = await t.http.get('/v1/teams').set(billing.auth).expect(200);
      expect(
        all.body.items.find((x: { id: string }) => x.id === team.id),
      ).toMatchObject({
        clubName: 'Kings CC',
        players: 1,
      });
      const one = await t.http
        .get(`/v1/teams?clubId=${otherClubId}`)
        .set(billing.auth)
        .expect(200);
      expect(
        one.body.items.every(
          (x: { clubId: string }) => x.clubId === otherClubId,
        ),
      ).toBe(true);
      await t.http.get('/v1/teams').set(owner.auth).expect(403);
    });

    it('a suspended club can still be read but not changed', async () => {
      const club = await createClub(t, owner, { status: 'suspended' });
      await t.http
        .get(`/v1/clubs/${club.id}/teams`)
        .set(owner.auth)
        .expect(200);
      const res = await t.http
        .post(`/v1/clubs/${club.id}/teams`)
        .set(owner.auth)
        .send({ name: 'x' })
        .expect(403);
      expect(res.body.code).toBe('CLUB_SUSPENDED');
    });
  });

  describe('players', () => {
    let teamId: string;
    beforeAll(async () => {
      teamId = (
        await t.http
          .post(`/v1/clubs/${clubId}/teams`)
          .set(owner.auth)
          .send({ name: 'Lions XI', isOwn: true })
          .expect(201)
      ).body.id;
    });

    it('squad managers add players (a name is enough); members cannot', async () => {
      for (const u of [owner, admin, treasurer, scorer]) {
        const res = await t.http
          .post(`/v1/clubs/${clubId}/players`)
          .set(u.auth)
          .send({ name: 'Guest' })
          .expect(201);
        expect(res.body).toMatchObject({
          clubId,
          teamId: null,
          role: '',
          status: 'active',
          memberId: null,
        });
      }
      await t.http
        .post(`/v1/clubs/${clubId}/players`)
        .set(member.auth)
        .send({ name: 'Nope' })
        .expect(403);
      await t.http
        .post(`/v1/clubs/${clubId}/players`)
        .set(owner.auth)
        .send({ name: 'Bad role', role: 'captain' })
        .expect(400);
      await t.http
        .post(`/v1/clubs/${clubId}/players`)
        .set(owner.auth)
        .send({ name: 'Bad status', status: 'gone' })
        .expect(400);
    });

    it('links a player only to the club’s own team and member', async () => {
      const kingsTeam = (
        await t.http
          .post(`/v1/clubs/${otherClubId}/teams`)
          .set(outsider.auth)
          .send({ name: 'Kings' })
          .expect(201)
      ).body.id;
      const res = await t.http
        .post(`/v1/clubs/${clubId}/players`)
        .set(owner.auth)
        .send({ name: 'Sneaky', teamId: kingsTeam })
        .expect(422);
      expect(res.body.code).toBe('TEAM_NOT_IN_CLUB');
      const kingsMember = await addMember(t, otherClubId, 'member');
      const res2 = await t.http
        .post(`/v1/clubs/${clubId}/players`)
        .set(owner.auth)
        .send({ name: 'Sneaky', memberId: kingsMember.id })
        .expect(422);
      expect(res2.body.code).toBe('MEMBER_NOT_IN_CLUB');
      const ours = await addMember(t, clubId, 'member', undefined, 'Ali');
      const ok = await t.http
        .post(`/v1/clubs/${clubId}/players`)
        .set(owner.auth)
        .send({
          name: 'Ali',
          teamId,
          memberId: ours.id,
          role: 'allrounder',
          phone: '03001234567',
        })
        .expect(201);
      expect(ok.body).toMatchObject({
        teamId,
        memberId: ours.id,
        role: 'allrounder',
      });
    });

    it('saves a batch of phone-made players, merging one into another of the same batch', async () => {
      const keep = randomUUID();
      const dupe = randomUUID();
      const res = await t.http
        .put(`/v1/clubs/${clubId}/players`)
        .set(scorer.auth)
        .send({
          players: [
            {
              id: dupe,
              teamId,
              name: 'M Rizwan',
              role: 'keeper',
              status: 'merged',
              mergedInto: keep,
              mergedAt: '2026-12-10T12:00:00.000',
              createdAt: '2026-12-01T09:00:00.000',
            },
            {
              id: keep,
              teamId,
              name: 'Mohammad Rizwan',
              role: 'keeper',
              status: 'active',
              addedInMatch: randomUUID(),
              createdAt: '2026-12-01T09:00:01.000',
            },
          ],
        })
        .expect(200);
      expect(res.body.map((p: { id: string }) => p.id)).toEqual([dupe, keep]);
      expect(res.body[0]).toMatchObject({
        status: 'merged',
        mergedInto: keep,
        mergedAt: '2026-12-10T12:00:00.000Z',
      });
      // Sent again with a change: still two rows, the change kept.
      const again = await t.http
        .put(`/v1/clubs/${clubId}/players`)
        .set(scorer.auth)
        .send({ players: [{ id: keep, phone: '03211234567' }] })
        .expect(200);
      expect(again.body[0]).toMatchObject({
        name: 'Mohammad Rizwan',
        phone: '03211234567',
        role: 'keeper',
      });
      // A new player needs a name; another club's player can't be taken over.
      await t.http
        .put(`/v1/clubs/${clubId}/players`)
        .set(scorer.auth)
        .send({ players: [{ id: randomUUID(), role: 'batter' }] })
        .expect(400);
      const conflict = await t.http
        .put(`/v1/clubs/${otherClubId}/players`)
        .set(outsider.auth)
        .send({ players: [{ id: keep, name: 'x' }] })
        .expect(409);
      expect(conflict.body.code).toBe('PLAYER_IN_OTHER_CLUB');
      await t.http
        .put(`/v1/clubs/${clubId}/players`)
        .set(member.auth)
        .send({ players: [{ id: randomUUID(), name: 'x' }] })
        .expect(403);
      await t.http
        .put(`/v1/clubs/${clubId}/players`)
        .set(scorer.auth)
        .send({ players: [] })
        .expect(400);
    });

    it('reads, edits and deletes players with the role rules', async () => {
      const p = (
        await t.http
          .post(`/v1/clubs/${clubId}/players`)
          .set(owner.auth)
          .send({ name: 'Fakhar', teamId })
          .expect(201)
      ).body;
      const list = await t.http
        .get(`/v1/clubs/${clubId}/players?limit=200`)
        .set(member.auth)
        .expect(200);
      expect(list.body.items.some((x: { id: string }) => x.id === p.id)).toBe(
        true,
      );
      await t.http
        .get(`/v1/clubs/${clubId}/players`)
        .set(outsider.auth)
        .expect(403);
      await t.http.get(`/v1/players/${p.id}`).set(member.auth).expect(200);
      await t.http.get(`/v1/players/${p.id}`).set(outsider.auth).expect(403);
      const edited = await t.http
        .patch(`/v1/players/${p.id}`)
        .set(scorer.auth)
        .send({ status: 'inactive', teamId: null })
        .expect(200);
      expect(edited.body).toMatchObject({ status: 'inactive', teamId: null });
      await t.http
        .patch(`/v1/players/${p.id}`)
        .set(member.auth)
        .send({ name: 'x' })
        .expect(403);
      await t.http
        .delete(`/v1/players/${p.id}`)
        .set(treasurer.auth)
        .expect(403);
      await t.http.delete(`/v1/players/${p.id}`).set(owner.auth).expect(204);
      await t.http.get(`/v1/players/${p.id}`).set(owner.auth).expect(404);
    });

    it('platform support adds players to any club; billing cannot; the admin list leaves merged players out', async () => {
      const made = await t.http
        .post(`/v1/clubs/${clubId}/players`)
        .set(support.auth)
        .send({ name: 'Fakhar Zaman' })
        .expect(201);
      await t.http
        .post(`/v1/clubs/${clubId}/players`)
        .set(billing.auth)
        .send({ name: 'Nope' })
        .expect(403);
      await t.http
        .delete(`/v1/players/${made.body.id}`)
        .set(billing.auth)
        .expect(403);
      const list = await t.http
        .get(`/v1/players?clubId=${clubId}&limit=200`)
        .set(billing.auth)
        .expect(200);
      const items = list.body.items as {
        status: string;
        clubName: string;
        teamName: string | null;
      }[];
      expect(items.length).toBeGreaterThan(0);
      expect(items.every((x) => x.status !== 'merged')).toBe(true);
      expect(items[0]!.clubName).toBe('Lions CC');
      const withMerged = await t.http
        .get(`/v1/players?clubId=${clubId}&limit=200&includeMerged=true`)
        .set(billing.auth)
        .expect(200);
      expect(
        (withMerged.body.items as { status: string }[]).some(
          (x) => x.status === 'merged',
        ),
      ).toBe(true);
      await t.http.get('/v1/players').set(owner.auth).expect(403);
    });
  });
});
