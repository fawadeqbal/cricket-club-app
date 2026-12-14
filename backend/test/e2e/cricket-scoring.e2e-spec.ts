import { randomUUID } from 'node:crypto';
import { and, eq } from 'drizzle-orm';
import {
  ballEvents,
  clubMembers,
  clubs,
  matches,
} from '../../src/database/schema/index.js';
import {
  addMember,
  createClub,
  createUser,
  type TestUser,
} from '../support/factories.js';
import { createTestApp, type TestApp } from '../support/test-app.js';

const ball = (
  inningsNo: number,
  seq: number,
  payload: object = { runs: 1 },
) => ({
  id: randomUUID(),
  inningsNo,
  seq,
  payload,
});

describe('cricket: balls and availability (legacy RLS on ball_events and availability)', () => {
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
  let publicId: string;
  let privateId: string;
  let otherMatchId: string;

  const newMatch = async (club: string, isPublic = true) => {
    const [m] = await t.db
      .insert(matches)
      .values({ clubId: club, teamA: 'Lions', teamB: 'Tigers', isPublic })
      .returning();
    return m!.id;
  };
  const putBalls = (u: TestUser | null, matchId: string, balls: object[]) => {
    const req = t.http.put(`/v1/matches/${matchId}/balls`);
    return (u ? req.set(u.auth) : req).send({ balls });
  };
  const getBalls = (u: TestUser, matchId: string) =>
    t.http.get(`/v1/matches/${matchId}/balls`).set(u.auth);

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
    await addMember(t, clubId, 'member', member, 'Ali');
    otherClubId = (await createClub(t, outsider, { name: 'Kings CC' })).id;
    publicId = await newMatch(clubId);
    privateId = await newMatch(clubId, false);
    otherMatchId = await newMatch(otherClubId);
  });
  afterAll(() => t.close());

  describe('balls', () => {
    it('owner, admin and scorer write balls; treasurers, members, outsiders and platform admins cannot', async () => {
      for (const [seq, u] of [owner, admin, scorer].entries()) {
        const res = await putBalls(u, publicId, [ball(0, seq)]).expect(200);
        expect(res.body).toEqual({ saved: 1 });
      }
      const r1 = await putBalls(treasurer, publicId, [ball(0, 9)]).expect(403);
      expect(r1.body.code).toBe('ROLE_NOT_ALLOWED');
      await putBalls(member, publicId, [ball(0, 9)]).expect(403);
      const r2 = await putBalls(outsider, publicId, [ball(0, 9)]).expect(403);
      expect(r2.body.code).toBe('NOT_A_MEMBER');
      // No platform rule on ball_events: support reads, but never scores.
      await putBalls(support, publicId, [ball(0, 9)]).expect(403);
      await putBalls(null, publicId, [ball(0, 9)]).expect(401);
      await putBalls(owner, randomUUID(), [ball(0, 0)]).expect(404);
      await t.http
        .put('/v1/matches/not-an-id/balls')
        .set(owner.auth)
        .send({ balls: [ball(0, 0)] })
        .expect(404);
    });

    it('a ball sent twice stays one row; sending it again with changes fixes it', async () => {
      const matchId = await newMatch(clubId);
      const b = ball(0, 0, { runs: 1 });
      await putBalls(scorer, matchId, [b]).expect(200);
      await putBalls(scorer, matchId, [b]).expect(200);
      await putBalls(owner, matchId, [
        { ...b, payload: { runs: 4, four: true } },
      ]).expect(200);
      const res = await getBalls(member, matchId).expect(200);
      expect(res.body).toEqual([
        {
          id: b.id,
          inningsNo: 0,
          seq: 0,
          payload: { runs: 4, four: true },
          createdAt: expect.any(String),
        },
      ]);
      const [row] = await t.db
        .select()
        .from(ballEvents)
        .where(eq(ballEvents.id, b.id));
      expect(row!.createdBy).toBe(scorer.id);
      // The same id twice in one batch: the later one wins.
      const twice = await putBalls(scorer, matchId, [
        { ...b, payload: { runs: 0 } },
        { ...b, payload: { runs: 6 } },
      ]).expect(200);
      expect(twice.body).toEqual({ saved: 1 });
      const after = await getBalls(member, matchId).expect(200);
      expect(after.body.map((x: { payload: object }) => x.payload)).toEqual([
        { runs: 6 },
      ]);
    });

    it('another ball at the same place (innings and ball number) is refused', async () => {
      const matchId = await newMatch(clubId);
      await putBalls(scorer, matchId, [ball(0, 0)]).expect(200);
      const res = await putBalls(scorer, matchId, [ball(0, 0)]).expect(409);
      expect(res.body.code).toBe('ALREADY_EXISTS');
      expect((await getBalls(member, matchId).expect(200)).body).toHaveLength(
        1,
      );
    });

    it('balls come back in scoring order: innings, then ball number', async () => {
      const matchId = await newMatch(clubId);
      await putBalls(scorer, matchId, [
        ball(1, 1),
        ball(0, 2),
        ball(1, 0),
        ball(0, 0),
        ball(0, 1),
      ]).expect(200);
      const res = await getBalls(member, matchId).expect(200);
      expect(
        res.body.map((b: { inningsNo: number; seq: number }) => [
          b.inningsNo,
          b.seq,
        ]),
      ).toEqual([
        [0, 0],
        [0, 1],
        [0, 2],
        [1, 0],
        [1, 1],
      ]);
    });

    it("a ball id that belongs to another match is refused (it can't be moved or overwritten)", async () => {
      const taken = randomUUID();
      await t.db.insert(ballEvents).values({
        id: taken,
        matchId: otherMatchId,
        inningsNo: 0,
        seq: 0,
        payload: { runs: 2 },
      });
      const res = await putBalls(owner, publicId, [
        ball(0, 50),
        { id: taken, inningsNo: 0, seq: 51, payload: { runs: 6 } },
      ]).expect(409);
      expect(res.body.code).toBe('BALL_IN_OTHER_MATCH');
      expect(res.body.details).toEqual({ ids: [taken] });
      const [row] = await t.db
        .select()
        .from(ballEvents)
        .where(eq(ballEvents.id, taken));
      expect(row).toMatchObject({
        matchId: otherMatchId,
        payload: { runs: 2 },
      });
    });

    it('checks the balls', async () => {
      for (const balls of [
        [],
        [{ ...ball(0, 0), inningsNo: 20 }],
        [{ ...ball(0, 0), seq: -1 }],
        [{ ...ball(0, 0), id: 'ball-1' }],
        [{ ...ball(0, 0), payload: 'four' }],
        [{ inningsNo: 0, seq: 0, payload: {} }],
      ]) {
        const res = await putBalls(scorer, publicId, balls).expect(400);
        expect(res.body.code).toBe('VALIDATION_FAILED');
      }
      // Super Overs use innings 2 to 19.
      await putBalls(scorer, publicId, [ball(19, 0)]).expect(200);
    });

    it('undo drops the end of one innings, or whole innings', async () => {
      const matchId = await newMatch(clubId);
      await putBalls(scorer, matchId, [
        ball(0, 0),
        ball(0, 1),
        ball(0, 2),
        ball(0, 3),
        ball(1, 0),
        ball(1, 1),
        ball(2, 0),
      ]).expect(200);
      const trim = (u: TestUser, q: string) =>
        t.http.delete(`/v1/matches/${matchId}/balls?${q}`).set(u.auth);
      expect(
        (await trim(scorer, 'inningsNo=0&fromSeq=2').expect(200)).body,
      ).toEqual({
        deleted: 2,
      });
      expect(
        (await trim(scorer, 'inningsNo=0&fromSeq=2').expect(200)).body,
      ).toEqual({
        deleted: 0,
      });
      expect((await trim(admin, 'fromInnings=1').expect(200)).body).toEqual({
        deleted: 3,
      });
      const left = await getBalls(member, matchId).expect(200);
      expect(
        left.body.map((b: { inningsNo: number; seq: number }) => [
          b.inningsNo,
          b.seq,
        ]),
      ).toEqual([
        [0, 0],
        [0, 1],
      ]);
      for (const q of [
        '',
        'inningsNo=0',
        'fromSeq=1',
        'inningsNo=0&fromSeq=1&fromInnings=1',
      ]) {
        const res = await trim(scorer, q).expect(400);
        expect(res.body.code).toBe('VALIDATION_FAILED');
      }
      await trim(scorer, 'fromInnings=x').expect(400);
      const refused = await trim(member, 'fromInnings=0').expect(403);
      expect(refused.body.code).toBe('ROLE_NOT_ALLOWED');
      await trim(treasurer, 'fromInnings=0').expect(403);
      await trim(support, 'fromInnings=0').expect(403);
      expect((await getBalls(member, matchId).expect(200)).body).toHaveLength(
        2,
      );
    });

    it("members read the balls; platform admins read public matches' balls only; outsiders cannot", async () => {
      await putBalls(scorer, privateId, [ball(0, 0)]).expect(200);
      expect((await getBalls(member, privateId).expect(200)).body).toHaveLength(
        1,
      );
      expect(
        (await getBalls(treasurer, publicId).expect(200)).body.length,
      ).toBeGreaterThan(0);
      expect(
        (await getBalls(billing, publicId).expect(200)).body.length,
      ).toBeGreaterThan(0);
      expect((await getBalls(billing, privateId).expect(200)).body).toEqual([]);
      const res = await getBalls(outsider, publicId).expect(403);
      expect(res.body.code).toBe('NOT_A_MEMBER');
      await t.http.get(`/v1/matches/${publicId}/balls`).expect(401);
      await getBalls(member, randomUUID()).expect(404);
    });

    it('a suspended club keeps its balls readable, but nobody scores', async () => {
      const boss = await createUser(t);
      const club = await createClub(t, boss, { status: 'suspended' });
      const matchId = await newMatch(club.id);
      const res = await putBalls(boss, matchId, [ball(0, 0)]).expect(403);
      expect(res.body.code).toBe('CLUB_SUSPENDED');
      await t.http
        .delete(`/v1/matches/${matchId}/balls?fromInnings=0`)
        .set(boss.auth)
        .expect(403);
      expect((await getBalls(boss, matchId).expect(200)).body).toEqual([]);
    });
  });

  describe('availability', () => {
    let matchId: string;
    let ownerRow: string;
    let adminRow: string;
    let scorerRow: string;
    let treasurerRow: string;
    let memberRow: string;
    let hassan: string;
    let kingsMember: string;

    /** The club_members row of a signed-in member. */
    const rowOf = async (club: string, u: TestUser) => {
      const [m] = await t.db
        .select({ id: clubMembers.id })
        .from(clubMembers)
        .where(
          and(eq(clubMembers.clubId, club), eq(clubMembers.profileId, u.id)),
        );
      return m!.id;
    };
    const answer = (
      u: TestUser | null,
      answers: { memberId: string; answer: string }[],
      match = matchId,
    ) => {
      const req = t.http.put(`/v1/matches/${match}/availability`);
      return (u ? req.set(u.auth) : req).send({ answers });
    };
    const list = (u: TestUser, match = matchId) =>
      t.http.get(`/v1/matches/${match}/availability`).set(u.auth);

    beforeAll(async () => {
      matchId = await newMatch(clubId);
      ownerRow = await rowOf(clubId, owner);
      adminRow = await rowOf(clubId, admin);
      scorerRow = await rowOf(clubId, scorer);
      treasurerRow = await rowOf(clubId, treasurer);
      memberRow = await rowOf(clubId, member);
      hassan = (await addMember(t, clubId, 'member', undefined, 'Hassan')).id;
      kingsMember = (
        await addMember(t, otherClubId, 'member', undefined, 'Babar')
      ).id;
    });

    it('every member answers for themselves, and can change their answer', async () => {
      const first = await answer(member, [
        { memberId: memberRow, answer: 'yes' },
      ]).expect(200);
      expect(first.body).toEqual([
        { memberId: memberRow, answer: 'yes', updatedAt: expect.any(String) },
      ]);
      for (const [u, row] of [
        [scorer, scorerRow],
        [treasurer, treasurerRow],
      ] as const)
        await answer(u, [{ memberId: row, answer: 'maybe' }]).expect(200);
      await answer(member, [{ memberId: memberRow, answer: 'no' }]).expect(200);
      const res = await list(member).expect(200);
      expect(res.body).toHaveLength(3);
      expect(
        res.body.find((a: { memberId: string }) => a.memberId === memberRow),
      ).toMatchObject({
        answer: 'no',
      });
    });

    it('only owners and admins answer for other members', async () => {
      for (const u of [member, scorer, treasurer]) {
        const res = await answer(u, [
          { memberId: hassan, answer: 'yes' },
        ]).expect(403);
        expect(res.body).toMatchObject({
          code: 'AVAILABILITY_NOT_YOURS',
          message:
            'Only the club owner and admins can answer for other members',
        });
      }
      // Mixing your own answer with someone else's still needs the role.
      await answer(member, [
        { memberId: memberRow, answer: 'yes' },
        { memberId: hassan, answer: 'yes' },
      ]).expect(403);
      await answer(admin, [{ memberId: hassan, answer: 'yes' }]).expect(200);
      const res = await answer(owner, [
        { memberId: hassan, answer: 'no' },
        { memberId: ownerRow, answer: 'yes' },
        { memberId: adminRow, answer: 'maybe' },
      ]).expect(200);
      expect(
        res.body.find((a: { memberId: string }) => a.memberId === hassan),
      ).toMatchObject({
        answer: 'no',
      });
    });

    it("answers are for members of the match's club", async () => {
      for (const memberId of [kingsMember, randomUUID()]) {
        const res = await answer(owner, [{ memberId, answer: 'yes' }]).expect(
          422,
        );
        expect(res.body.code).toBe('MEMBER_NOT_IN_CLUB');
      }
      const theirs = await answer(outsider, [
        { memberId: kingsMember, answer: 'yes' },
      ]).expect(403);
      expect(theirs.body.code).toBe('NOT_A_MEMBER');
    });

    it('checks the answers', async () => {
      for (const answers of [
        [],
        [{ memberId: memberRow, answer: 'perhaps' }],
        [{ memberId: 'ali', answer: 'yes' }],
      ]) {
        const res = await answer(member, answers).expect(400);
        expect(res.body.code).toBe('VALIDATION_FAILED');
      }
    });

    it('outsiders, platform admins and signed-out callers neither read nor answer', async () => {
      const res = await list(outsider).expect(403);
      expect(res.body.code).toBe('NOT_A_MEMBER');
      // No platform rule on availability (legacy RLS): support and billing are refused.
      await list(support).expect(403);
      await list(billing).expect(403);
      await answer(support, [{ memberId: hassan, answer: 'yes' }]).expect(403);
      await t.http.get(`/v1/matches/${matchId}/availability`).expect(401);
      await answer(null, [{ memberId: memberRow, answer: 'yes' }]).expect(401);
      await list(member, randomUUID()).expect(404);
    });

    it('taking an answer back: your own, or anyone’s for owners and admins', async () => {
      const del = (u: TestUser, memberId: string) =>
        t.http
          .delete(`/v1/matches/${matchId}/availability/${memberId}`)
          .set(u.auth);
      await answer(member, [{ memberId: memberRow, answer: 'yes' }]).expect(
        200,
      );
      await answer(owner, [{ memberId: hassan, answer: 'yes' }]).expect(200);
      await del(member, memberRow).expect(204);
      const again = await del(member, memberRow).expect(404);
      expect(again.body.code).toBe('AVAILABILITY_NOT_FOUND');
      const notYours = await del(scorer, hassan).expect(403);
      expect(notYours.body.code).toBe('AVAILABILITY_NOT_YOURS');
      await del(admin, hassan).expect(204);
      await del(outsider, hassan).expect(403);
      const res = await list(member).expect(200);
      expect(
        res.body.map((a: { memberId: string }) => a.memberId),
      ).not.toContain(memberRow);
      expect(
        res.body.map((a: { memberId: string }) => a.memberId),
      ).not.toContain(hassan);
    });

    it('members who left, and suspended clubs, cannot answer', async () => {
      const leaver = await createUser(t);
      const row = await addMember(t, clubId, 'member', leaver);
      await answer(leaver, [{ memberId: row.id, answer: 'yes' }]).expect(200);
      await t.db
        .update(clubMembers)
        .set({ status: 'inactive' })
        .where(eq(clubMembers.id, row.id));
      const gone = await answer(leaver, [
        { memberId: row.id, answer: 'no' },
      ]).expect(403);
      expect(gone.body.code).toBe('NOT_A_MEMBER');

      const boss = await createUser(t);
      const club = await createClub(t, boss);
      const player = await createUser(t);
      const playerRow = await addMember(t, club.id, 'member', player);
      const suspendedMatch = await newMatch(club.id);
      await answer(
        player,
        [{ memberId: playerRow.id, answer: 'yes' }],
        suspendedMatch,
      ).expect(200);
      await t.db
        .update(clubs)
        .set({ status: 'suspended' })
        .where(eq(clubs.id, club.id));
      const res = await answer(
        player,
        [{ memberId: playerRow.id, answer: 'no' }],
        suspendedMatch,
      ).expect(403);
      expect(res.body.code).toBe('CLUB_SUSPENDED');
      await t.http
        .delete(`/v1/matches/${suspendedMatch}/availability/${playerRow.id}`)
        .set(player.auth)
        .expect(403);
      const read = await list(player, suspendedMatch).expect(200);
      expect(read.body).toEqual([expect.objectContaining({ answer: 'yes' })]);
    });
  });
});
