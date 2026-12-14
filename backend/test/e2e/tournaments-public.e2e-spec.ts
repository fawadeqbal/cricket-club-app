import type { AddressInfo } from 'node:net';
import { randomUUID } from 'node:crypto';
import { io, type Socket } from 'socket.io-client';
import { matches, tournaments } from '../../src/database/schema/index.js';
import {
  addMember,
  createClub,
  createUser,
  type TestUser,
} from '../support/factories.js';
import { createTestApp, type TestApp } from '../support/test-app.js';

interface RoomEvent {
  room: string;
  type: string;
  data: Record<string, unknown>;
  at: string;
}

describe('public tournament page (legacy public_tournament) and the tournament room', () => {
  let t: TestApp;
  let owner: TestUser;
  let scorer: TestUser;
  let member: TestUser;
  let outsider: TestUser;
  let club: { id: string; name: string };
  const sockets: Socket[] = [];

  beforeAll(async () => {
    t = await createTestApp();
    owner = await createUser(t);
    scorer = await createUser(t);
    member = await createUser(t);
    outsider = await createUser(t);
    club = await createClub(t, owner, { name: 'Lahore Lions' });
    await addMember(t, club.id, 'scorer', scorer);
    await addMember(t, club.id, 'member', member);
  });
  afterAll(async () => {
    for (const s of sockets) s.disconnect();
    await t.close();
  });

  const page = async (code: string) =>
    (
      await t.http
        .get(`/v1/public/tournaments/${encodeURIComponent(code)}`)
        .expect(200)
    ).body as Record<string, unknown>;

  describe('the page', () => {
    it('says missing for unknown codes and private (with the club) for private tournaments', async () => {
      expect(await page('deadbeef')).toEqual({ state: 'missing' });
      expect(await page('abc')).toEqual({ state: 'missing' });
      expect(await page(randomUUID())).toEqual({ state: 'missing' });
      const [cup] = await t.db
        .insert(tournaments)
        .values({
          clubId: club.id,
          name: 'Hidden Cup',
          isPublic: false,
          publicCard: { name: 'Hidden Cup' },
        })
        .returning();
      expect(await page(cup!.shortId!)).toEqual({
        state: 'private',
        club: 'Lahore Lions',
      });
    });

    it('shows the card and the summary of each public match, by start time', async () => {
      const [cup] = await t.db
        .insert(tournaments)
        .values({
          clubId: club.id,
          name: 'Ramzan Cup',
          isPublic: true,
          publicCard: { name: 'Ramzan Cup', fixtures: [], tables: [] },
        })
        .returning();
      const later = new Date('2026-12-21T09:00:00Z');
      const sooner = new Date('2026-12-20T09:00:00Z');
      const [m2] = await t.db
        .insert(matches)
        .values({
          clubId: club.id,
          tournamentId: cup!.id,
          teamA: 'Lions XI',
          teamB: 'Kings XI',
          startsAt: later,
          status: 'live',
          publicCard: {
            summary: { a: { name: 'Lions XI', score: '120/4', overs: '15.2' } },
            innings: [],
          },
        })
        .returning();
      const [m1] = await t.db
        .insert(matches)
        .values({
          clubId: club.id,
          tournamentId: cup!.id,
          teamA: 'Kings XI',
          teamB: 'Lions XI',
          startsAt: sooner,
          status: 'completed',
        })
        .returning();
      // Private matches and other tournaments' matches stay out.
      await t.db.insert(matches).values([
        {
          clubId: club.id,
          tournamentId: cup!.id,
          teamA: 'X',
          teamB: 'Y',
          isPublic: false,
        },
        { clubId: club.id, teamA: 'X', teamB: 'Y' },
      ]);

      const res = await page(cup!.shortId!);
      expect(res).toEqual({
        state: 'ok',
        id: cup!.id,
        code: cup!.shortId,
        updatedAt: cup!.updatedAt.toISOString(),
        club: 'Lahore Lions',
        card: { name: 'Ramzan Cup', fixtures: [], tables: [] },
        matches: [
          {
            code: m1!.shortId,
            status: 'completed',
            updatedAt: m1!.updatedAt.toISOString(),
            summary: null,
          },
          {
            code: m2!.shortId,
            status: 'live',
            updatedAt: m2!.updatedAt.toISOString(),
            summary: { a: { name: 'Lions XI', score: '120/4', overs: '15.2' } },
          },
        ],
      });
      // A tournament made public without a card yet: ok with a null card.
      const [bare] = await t.db
        .insert(tournaments)
        .values({ clubId: club.id, name: 'Bare', isPublic: true })
        .returning();
      expect(await page(bare!.id)).toMatchObject({
        state: 'ok',
        card: null,
        matches: [],
      });
    });

    it('finds a tournament by its short code (any case, dashes ignored) or its full id', async () => {
      const older = 'abcdef12-0000-4000-8000-000000000001';
      const newer = 'abcdef12-0000-4000-8000-000000000002';
      await t.db.insert(tournaments).values([
        {
          id: newer,
          clubId: club.id,
          name: 'Newer',
          isPublic: true,
          createdAt: new Date('2026-06-01T00:00:00Z'),
        },
        {
          id: older,
          clubId: club.id,
          name: 'Older',
          isPublic: true,
          createdAt: new Date('2026-01-01T00:00:00Z'),
        },
      ]);
      // The same short code: the older tournament.
      expect(await page('abcdef12')).toMatchObject({ id: older });
      expect(await page('ABCD-EF12')).toMatchObject({ id: older });
      expect(await page('abcdef12-0000')).toMatchObject({ id: older });
      // A full id: exactly that one, in any case.
      expect(await page(newer)).toMatchObject({ id: newer, code: 'abcdef12' });
      expect(await page(newer.toUpperCase())).toMatchObject({ id: newer });
      expect(await page('abcdef12-0000-4000-8000-000000000009')).toEqual({
        state: 'missing',
      });
    });
  });

  describe('tournament:<id> room', () => {
    let port = 0;
    const connect = async (token?: string): Promise<Socket> => {
      const server = t.app.getHttpServer();
      if (!server.listening) await t.app.listen(0, '127.0.0.1');
      port ||= (server.address() as AddressInfo).port;
      const socket = io(`http://127.0.0.1:${port}/realtime`, {
        transports: ['websocket'],
        auth: token ? { token } : {},
        forceNew: true,
        reconnection: false,
      });
      sockets.push(socket);
      await new Promise<void>((ok, fail) => {
        socket.once('connect', () => ok());
        socket.once('connect_error', fail);
      });
      return socket;
    };
    const subscribe = (socket: Socket, room: string) =>
      socket.emitWithAck('subscribe', { room }) as Promise<{
        ok: boolean;
        error?: string;
      }>;
    /** A signed-in socket is known a moment after it connects: try again until it is. */
    const subscribeSignedIn = async (socket: Socket, room: string) => {
      for (let i = 0; i < 40; i++) {
        const r = await subscribe(socket, room);
        if (r.ok) return r;
        await new Promise((ok) => setTimeout(ok, 50));
      }
      return subscribe(socket, room);
    };
    const next = (socket: Socket, type: string) =>
      new Promise<RoomEvent>((ok, fail) => {
        const timer = setTimeout(() => {
          socket.off('event', on);
          fail(new Error(`no ${type} event`));
        }, 5000);
        const on = (e: RoomEvent) => {
          if (e.type !== type) return;
          clearTimeout(timer);
          socket.off('event', on);
          ok(e);
        };
        socket.on('event', on);
      });

    it('anyone follows a public tournament and hears its changes', async () => {
      const cup = (
        await t.http
          .post(`/v1/clubs/${club.id}/tournaments`)
          .set(owner.auth)
          .send({ name: 'Live Cup', isPublic: true })
          .expect(201)
      ).body as { id: string };
      const socket = await connect();
      expect(await subscribe(socket, `tournament:${cup.id}`)).toEqual({
        ok: true,
      });

      const changed = next(socket, 'tournament.changed');
      await t.http
        .patch(`/v1/tournaments/${cup.id}`)
        .set(owner.auth)
        .send({ publicCard: { name: 'Live Cup' } })
        .expect(200);
      const e = await changed;
      expect(e).toMatchObject({
        room: `tournament:${cup.id}`,
        type: 'tournament.changed',
        data: { tournamentId: cup.id, created: false },
      });

      const fixture = next(socket, 'fixture.changed');
      const f = await t.http
        .post(`/v1/tournaments/${cup.id}/fixtures`)
        .set(scorer.auth)
        .send({ startsAt: '2026-12-20T09:00:00Z' })
        .expect(201);
      expect((await fixture).data).toEqual({
        tournamentId: cup.id,
        fixtureId: f.body.id,
        status: 'scheduled',
        created: true,
      });

      const team = next(socket, 'team.changed');
      await t.http
        .post(`/v1/tournaments/${cup.id}/teams`)
        .set(owner.auth)
        .send({ name: 'Lions XI' })
        .expect(201);
      expect((await team).data).toMatchObject({
        tournamentId: cup.id,
        created: true,
      });

      const saved = next(socket, 'tournament.changed');
      await t.http
        .put(`/v1/clubs/${club.id}/tournaments/${cup.id}`)
        .set(owner.auth)
        .send({ name: 'Live Cup', fixtures: [] })
        .expect(200);
      expect((await saved).data).toMatchObject({
        tournamentId: cup.id,
        created: false,
      });

      const gone = next(socket, 'tournament.deleted');
      await t.http
        .delete(`/v1/tournaments/${cup.id}`)
        .set(owner.auth)
        .expect(204);
      expect((await gone).data).toEqual({ tournamentId: cup.id });
    });

    it('a private tournament is followed by its club only', async () => {
      const cup = (
        await t.http
          .post(`/v1/clubs/${club.id}/tournaments`)
          .set(owner.auth)
          .send({ name: 'Club Cup' })
          .expect(201)
      ).body as { id: string };
      const room = `tournament:${cup.id}`;

      const anonymous = await connect();
      expect(await subscribe(anonymous, room)).toEqual({
        ok: false,
        error: 'FORBIDDEN',
      });
      expect(await subscribe(anonymous, `tournament:${randomUUID()}`)).toEqual({
        ok: false,
        error: 'FORBIDDEN',
      });

      const stranger = await connect(outsider.accessToken);
      await new Promise((ok) => setTimeout(ok, 200));
      expect(await subscribe(stranger, room)).toEqual({
        ok: false,
        error: 'FORBIDDEN',
      });

      const mine = await connect(member.accessToken);
      expect(await subscribeSignedIn(mine, room)).toEqual({ ok: true });
      const changed = next(mine, 'tournament.changed');
      await t.http
        .patch(`/v1/tournaments/${cup.id}`)
        .set(owner.auth)
        .send({ name: 'Club Cup 2' })
        .expect(200);
      expect((await changed).data).toMatchObject({ tournamentId: cup.id });
    });
  });
});
