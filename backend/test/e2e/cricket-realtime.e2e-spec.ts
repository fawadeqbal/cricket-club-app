import { randomUUID } from 'node:crypto';
import type { AddressInfo } from 'node:net';
import { io, type Socket } from 'socket.io-client';
import { tournaments } from '../../src/database/schema/index.js';
import { RealtimeService } from '../../src/infra/realtime/realtime.service.js';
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

/**
 * Supabase Realtime on matches and ball_events becomes Socket.IO rooms:
 * `match:<id>` for open scorecards and `tournament:<id>` for open
 * tournament pages (that room kind is registered by the tournaments area).
 */
describe('cricket: live updates (legacy Supabase Realtime on matches and ball_events)', () => {
  let t: TestApp;
  let url: string;
  let scorer: TestUser;
  let member: TestUser;
  let outsider: TestUser;
  let clubId: string;
  let publicId: string;
  let privateId: string;
  const sockets: Socket[] = [];

  const connect = async (token?: string) => {
    const s = io(`${url}/realtime`, {
      transports: ['websocket'],
      forceNew: true,
      reconnection: false,
      auth: token ? { token } : {},
    });
    sockets.push(s);
    await new Promise<void>((resolve, reject) => {
      s.once('connect', () => resolve());
      s.once('connect_error', reject);
    });
    return s;
  };
  const subscribe = (s: Socket, room: string) =>
    s.timeout(5000).emitWithAck('subscribe', { room }) as Promise<{
      ok: boolean;
      error?: string;
    }>;
  /** The gateway reads the token after connecting: wait until it knows who this is. */
  const signedIn = async (s: Socket, user: TestUser) => {
    for (let i = 0; i < 50; i++) {
      if ((await subscribe(s, `user:${user.id}`)).ok) return;
      await new Promise((r) => setTimeout(r, 20));
    }
    throw new Error('socket never signed in');
  };
  /** The next event of `type` in `room` this socket hears. */
  const next = (s: Socket, room: string, type: string) =>
    new Promise<RoomEvent>((resolve, reject) => {
      const timer = setTimeout(
        () => reject(new Error(`no ${type} in ${room}`)),
        5000,
      );
      const on = (e: RoomEvent) => {
        if (e.room !== room || e.type !== type) return;
        clearTimeout(timer);
        s.off('event', on);
        resolve(e);
      };
      s.on('event', on);
    });
  const putMatch = (id: string, body: object) =>
    t.http
      .put(`/v1/clubs/${clubId}/matches/${id}`)
      .set(scorer.auth)
      .send({ teamA: 'Lions', teamB: 'Tigers', ...body });

  beforeAll(async () => {
    t = await createTestApp();
    await t.app.listen(0, '127.0.0.1');
    const { port } = t.app.getHttpServer().address() as AddressInfo;
    url = `http://127.0.0.1:${port}`;
    const owner = await createUser(t);
    scorer = await createUser(t);
    member = await createUser(t);
    outsider = await createUser(t);
    clubId = (
      await createClub(t, owner, {
        trialEndsAt: new Date(Date.now() + 7 * 86_400_000),
      })
    ).id;
    await addMember(t, clubId, 'scorer', scorer);
    await addMember(t, clubId, 'member', member);
    await createClub(t, outsider);
    publicId = randomUUID();
    privateId = randomUUID();
    await putMatch(publicId, {}).expect(200);
    await putMatch(privateId, { isPublic: false }).expect(200);
  });
  afterAll(async () => {
    for (const s of sockets) s.disconnect();
    await t.close();
  });

  it('anyone follows a public match; a private one only its club', async () => {
    const anon = await connect();
    expect(await subscribe(anon, `match:${publicId}`)).toEqual({ ok: true });
    expect(await subscribe(anon, `match:${privateId}`)).toEqual({
      ok: false,
      error: 'FORBIDDEN',
    });
    expect(await subscribe(anon, `match:${randomUUID()}`)).toEqual({
      ok: false,
      error: 'FORBIDDEN',
    });

    const theirs = await connect(outsider.accessToken);
    await signedIn(theirs, outsider);
    expect(await subscribe(theirs, `match:${privateId}`)).toMatchObject({
      ok: false,
    });

    const ours = await connect(member.accessToken);
    await signedIn(ours, member);
    expect(await subscribe(ours, `match:${privateId}`)).toEqual({ ok: true });
  });

  it('a saved match reaches the match room', async () => {
    const anon = await connect();
    const room = `match:${publicId}`;
    expect(await subscribe(anon, room)).toEqual({ ok: true });
    const heard = next(anon, room, 'match.updated');
    await putMatch(publicId, { status: 'live' }).expect(200);
    const e = await heard;
    expect(e).toEqual({
      room,
      type: 'match.updated',
      data: {
        matchId: publicId,
        status: 'live',
        updatedAt: expect.any(String),
        tournamentId: null,
      },
      at: expect.any(String),
    });
  });

  it('balls added and undone reach the match room; private matches reach members', async () => {
    const ours = await connect(member.accessToken);
    await signedIn(ours, member);
    const room = `match:${privateId}`;
    expect(await subscribe(ours, room)).toEqual({ ok: true });

    const added = next(ours, room, 'balls.changed');
    await t.http
      .put(`/v1/matches/${privateId}/balls`)
      .set(scorer.auth)
      .send({
        balls: [
          { id: randomUUID(), inningsNo: 0, seq: 0, payload: { runs: 4 } },
          { id: randomUUID(), inningsNo: 0, seq: 1, payload: { runs: 1 } },
        ],
      })
      .expect(200);
    expect((await added).data).toEqual({
      matchId: privateId,
      tournamentId: null,
      saved: 2,
      deleted: 0,
      innings: [0],
    });

    const undone = next(ours, room, 'balls.changed');
    await t.http
      .delete(`/v1/matches/${privateId}/balls?inningsNo=0&fromSeq=1`)
      .set(scorer.auth)
      .expect(200);
    expect((await undone).data).toMatchObject({
      saved: 0,
      deleted: 1,
      innings: [0],
    });

    const updated = next(ours, room, 'match.updated');
    await putMatch(privateId, { result: 'Lions won by 3 runs' }).expect(200);
    expect((await updated).data).toMatchObject({ matchId: privateId });
  });

  it('a deleted match tells its room', async () => {
    const id = randomUUID();
    await putMatch(id, {}).expect(200);
    const anon = await connect();
    const room = `match:${id}`;
    expect(await subscribe(anon, room)).toEqual({ ok: true });
    const gone = next(anon, room, 'match.deleted');
    await t.http.delete(`/v1/matches/${id}`).set(scorer.auth).expect(403);
    const admin = await createUser(t);
    await addMember(t, clubId, 'admin', admin);
    await t.http.delete(`/v1/matches/${id}`).set(admin.auth).expect(204);
    expect((await gone).data).toEqual({ matchId: id, tournamentId: null });
  });

  it("a tournament's matches and balls also go to the tournament room (moving out tells the old one)", async () => {
    const realtime = t.get(RealtimeService);
    const publish = vi.spyOn(realtime, 'publish');
    try {
      const [cup] = await t.db
        .insert(tournaments)
        .values({ clubId, name: 'Ramzan Cup', isPublic: true })
        .returning();
      const room = `tournament:${cup!.id}`;
      const id = randomUUID();
      await putMatch(id, { tournamentId: cup!.id }).expect(200);
      expect(publish).toHaveBeenCalledWith(
        room,
        'match.created',
        expect.objectContaining({ matchId: id, tournamentId: cup!.id }),
      );
      expect(publish).toHaveBeenCalledWith(
        `match:${id}`,
        'match.created',
        expect.objectContaining({ matchId: id }),
      );

      await t.http
        .put(`/v1/matches/${id}/balls`)
        .set(scorer.auth)
        .send({
          balls: [{ id: randomUUID(), inningsNo: 0, seq: 0, payload: {} }],
        })
        .expect(200);
      expect(publish).toHaveBeenCalledWith(
        room,
        'balls.changed',
        expect.objectContaining({ matchId: id, saved: 1 }),
      );

      publish.mockClear();
      await putMatch(id, { tournamentId: null }).expect(200);
      expect(publish).toHaveBeenCalledWith(
        room,
        'match.updated',
        expect.objectContaining({ matchId: id, tournamentId: null }),
      );
      publish.mockClear();
      await putMatch(id, { venue: 'Model Town' }).expect(200);
      expect(publish.mock.calls.map((c) => c[0])).toEqual([`match:${id}`]);
    } finally {
      publish.mockRestore();
    }
  });
});
