import { randomUUID } from 'node:crypto';
import { EventEmitter2 } from '@nestjs/event-emitter';
import { and, eq } from 'drizzle-orm';
import {
  cameraDevices,
  clubs,
  fbExtraLives,
  fbLives,
  liveCameras,
  relayConfig,
} from '../../src/database/schema/index.js';
import type { DomainEventMap } from '../../src/infra/events/domain-events.js';
import {
  addMember,
  createClub,
  createUser,
  type TestUser,
} from '../support/factories.js';
import {
  createTestApp,
  TEST_RELAY_SECRET,
  type TestApp,
} from '../support/test-app.js';

const RELAY_URL = 'https://cam.1-2-3-4.sslip.io';
const IN_A_WEEK = () => new Date(Date.now() + 7 * 86_400_000);
const KEY_A = 'a'.repeat(40);
const KEY_B = 'b'.repeat(40);
const KEY_C = 'c'.repeat(40);

describe('camera links in the app (legacy live_cameras, camera_direct, camera_self, camera_retry, drone_address, camera_pair_code, camera_decide, camera_remove)', () => {
  let t: TestApp;
  const stopped: DomainEventMap['live.camera.stopped'][] = [];

  beforeAll(async () => {
    t = await createTestApp();
    await t.db.update(relayConfig).set({ url: RELAY_URL });
    t.get(EventEmitter2).on(
      'live.camera.stopped',
      (e: DomainEventMap['live.camera.stopped']) => {
        stopped.push(e);
      },
    );
  });
  afterAll(() => t.close());

  async function liveClub() {
    const owner = await createUser(t);
    const club = await createClub(t, owner, { trialEndsAt: IN_A_WEEK() });
    const scorer = await createUser(t);
    await addMember(t, club.id, 'scorer', scorer, 'Sana');
    return { owner, scorer, club };
  }

  async function destination(who: TestUser, clubId: string, name = 'Page') {
    const id = randomUUID();
    await t.http
      .put(`/v1/clubs/${clubId}/destinations/${id}`)
      .set(who.auth)
      .send({ name, streamKey: `${name}-key` })
      .expect(200);
    return id;
  }

  async function link(
    who: TestUser,
    clubId: string,
    body: Record<string, unknown> = {},
  ) {
    const res = await t.http
      .post(`/v1/clubs/${clubId}/cameras`)
      .set(who.auth)
      .send({ matchId: 'm-1', title: 'Lions v Kings', ...body })
      .expect(201);
    return res.body as { id: string; token: string } & Record<string, unknown>;
  }

  const relayCheck = (token: string, key?: string) =>
    t.http
      .post('/v1/relay/check')
      .set('x-relay-secret', TEST_RELAY_SECRET)
      .send({ token, key })
      .expect(200)
      .then((r) => r.body.allowed as boolean);

  it('scorers make links for a match and read them; treasurers and outsiders cannot', async () => {
    const { owner, scorer, club } = await liveClub();
    const dest = await destination(owner, club.id, 'Lions');
    const first = await link(scorer, club.id, {
      destinationId: dest,
      subtitle: 'Final',
      auto: true,
    });
    expect(first).toMatchObject({
      clubId: club.id,
      matchId: 'm-1',
      destinationId: dest,
      title: 'Lions v Kings',
      subtitle: 'Final',
      state: 'waiting',
      stopRequested: false,
      auto: true,
      secure: false,
      approval: true,
      overlaySeq: 0,
      droneShow: 'off',
      poll: null,
      dest: { kind: 'page', name: 'Lions' },
    });
    expect(first.token).toMatch(/^[A-Z0-9]{10}$/);
    const second = await link(owner, club.id);
    await link(owner, club.id, { matchId: 'm-2' });

    const list = await t.http
      .get(`/v1/clubs/${club.id}/cameras?matchId=m-1`)
      .set(scorer.auth)
      .expect(200);
    expect(list.body.map((c: { id: string }) => c.id)).toEqual([
      first.id,
      second.id,
    ]);
    const active = await t.http
      .get(`/v1/clubs/${club.id}/cameras/active?matchId=m-1`)
      .set(scorer.auth)
      .expect(200);
    expect(active.body.camera.id).toBe(second.id);
    const none = await t.http
      .get(`/v1/clubs/${club.id}/cameras/active?matchId=m-9`)
      .set(scorer.auth)
      .expect(200);
    expect(none.body).toEqual({ camera: null });
    const one = await t.http
      .get(`/v1/cameras/${first.id}`)
      .set(owner.auth)
      .expect(200);
    expect(one.body).toMatchObject({ id: first.id, token: first.token });
    await t.http
      .get(`/v1/clubs/${club.id}/cameras`)
      .set(owner.auth)
      .expect(400);

    const treasurer = await createUser(t);
    await addMember(t, club.id, 'treasurer', treasurer);
    const outsider = await createUser(t);
    const refused = await t.http
      .post(`/v1/clubs/${club.id}/cameras`)
      .set(treasurer.auth)
      .send({ matchId: 'm-1' })
      .expect(403);
    expect(refused.body.code).toBe('ROLE_NOT_ALLOWED');
    const stranger = await t.http
      .get(`/v1/cameras/${first.id}`)
      .set(outsider.auth)
      .expect(403);
    expect(stranger.body.code).toBe('NOT_A_MEMBER');
    await t.http.get(`/v1/cameras/${randomUUID()}`).set(owner.auth).expect(404);
  });

  it("making a link needs Live in the plan and the club's own destination", async () => {
    const owner = await createUser(t);
    const free = await createClub(t, owner);
    const res = await t.http
      .post(`/v1/clubs/${free.id}/cameras`)
      .set(owner.auth)
      .send({ matchId: 'm-1' })
      .expect(403);
    expect(res.body.code).toBe('PLAN_REQUIRED');

    const a = await liveClub();
    const b = await liveClub();
    const kings = await destination(b.owner, b.club.id, 'Kings');
    const other = await t.http
      .post(`/v1/clubs/${a.club.id}/cameras`)
      .set(a.owner.auth)
      .send({ matchId: 'm-1', destinationId: kings })
      .expect(403);
    expect(other.body).toMatchObject({
      code: 'DESTINATION_OTHER_CLUB',
      message: 'That destination belongs to another club',
    });
    const mine = await link(a.owner, a.club.id);
    await t.http
      .patch(`/v1/cameras/${mine.id}`)
      .set(a.owner.auth)
      .send({ destinationId: kings })
      .expect(403);

    // Once made, a link keeps working for edits after the plan ends.
    await t.db
      .update(clubs)
      .set({ trialEndsAt: null })
      .where(eq(clubs.id, a.club.id));
    await t.http
      .patch(`/v1/cameras/${mine.id}`)
      .set(a.owner.auth)
      .send({ note: 'Pavilion end' })
      .expect(200);
  });

  it("the app edits a link but not its token, club, drone key or the relay's fields", async () => {
    const { scorer, club } = await liveClub();
    const cam = await link(scorer, club.id);
    const edited = await t.http
      .patch(`/v1/cameras/${cam.id}`)
      .set(scorer.auth)
      .send({
        note: 'Pavilion end',
        background: 'score',
        droneShow: 'full',
        droneUntil: new Date(Date.now() + 20_000).toISOString(),
        showStrip: false,
        token: cam.token,
      })
      .expect(200);
    expect(edited.body).toMatchObject({
      note: 'Pavilion end',
      background: 'score',
      droneShow: 'full',
      showStrip: false,
    });

    for (const body of [
      { token: 'ABCDEFGHJK' },
      { relay: { state: 'failed' } },
      { fans: { viewers: 5 } },
      { droneKey: 'x'.repeat(16) },
      { clubId: randomUUID() },
    ]) {
      const res = await t.http
        .patch(`/v1/cameras/${cam.id}`)
        .set(scorer.auth)
        .send(body)
        .expect(403);
      expect(res.body).toMatchObject({
        code: 'CAMERA_FIELD_LOCKED',
        message: "These camera link details can't be changed from the app",
      });
    }
    await t.http
      .patch(`/v1/cameras/${cam.id}`)
      .set(scorer.auth)
      .send({ droneShow: 'sideways' })
      .expect(400);
    await t.http
      .patch(`/v1/cameras/${cam.id}`)
      .set(scorer.auth)
      .send({ background: 'drone' })
      .expect(400);
    await t.http
      .patch(`/v1/cameras/${cam.id}`)
      .set(scorer.auth)
      .send({ title: 'x'.repeat(121) })
      .expect(400);
    const [row] = await t.db
      .select()
      .from(liveCameras)
      .where(eq(liveCameras.id, cam.id));
    expect(row).toMatchObject({ token: cam.token, relay: {}, fans: null });
  });

  it('stopping, ending or deleting a link tells the facebook area', async () => {
    const { owner, club } = await liveClub();
    const a = await link(owner, club.id);
    const b = await link(owner, club.id);
    const c = await link(owner, club.id);

    await t.http
      .patch(`/v1/cameras/${a.id}`)
      .set(owner.auth)
      .send({ stopRequested: true })
      .expect(200);
    // Stopping again changes nothing new.
    await t.http
      .patch(`/v1/cameras/${a.id}`)
      .set(owner.auth)
      .send({ stopRequested: true })
      .expect(200);
    await t.http
      .patch(`/v1/cameras/${b.id}`)
      .set(owner.auth)
      .send({ state: 'ended', endedAt: new Date().toISOString() })
      .expect(200);
    await t.http.delete(`/v1/cameras/${c.id}`).set(owner.auth).expect(204);
    await t.settle();
    const mine = stopped.filter((e) => e.clubId === club.id);
    expect(mine).toEqual([
      { cameraId: a.id, clubId: club.id, reason: 'stopped' },
      { cameraId: b.id, clubId: club.id, reason: 'ended' },
      { cameraId: c.id, clubId: club.id, reason: 'deleted' },
    ]);
    await t.http.get(`/v1/cameras/${c.id}`).set(owner.auth).expect(404);
    const active = await t.http
      .get(`/v1/clubs/${club.id}/cameras/active?matchId=m-1`)
      .set(owner.auth)
      .expect(200);
    expect(active.body).toEqual({ camera: null });
    await t.http
      .patch(`/v1/cameras/${a.id}`)
      .set(owner.auth)
      .send({ state: 'paused' })
      .expect(400);
  });

  it('one phone directs a link; others watch until it is quiet for a minute or they take over (camera_direct)', async () => {
    const { owner, scorer, club } = await liveClub();
    const cam = await link(owner, club.id);
    const direct = (who: TestUser, body: Record<string, unknown>) =>
      t.http
        .post(`/v1/cameras/${cam.id}/direct`)
        .set(who.auth)
        .send(body)
        .expect(200)
        .then((r) => r.body);

    const bad = await t.http
      .post(`/v1/cameras/${cam.id}/direct`)
      .set(owner.auth)
      .send({ device: 'short' })
      .expect(400);
    expect(bad.body).toMatchObject({
      code: 'BAD_DEVICE',
      message: 'bad device',
    });

    expect(
      await direct(owner, { device: 'phone-aaaa', overlay: { score: '1/0' } }),
    ).toEqual({ ok: true, directorName: 'Owner', seq: 1 });
    const watching = await direct(scorer, {
      device: 'phone-bbbb',
      overlay: { score: '9/9' },
    });
    expect(watching).toMatchObject({
      ok: false,
      directorName: 'Owner',
      seq: 1,
    });
    expect(watching.directorSeenAt).toBeTruthy();
    // The director's newer strip goes; an older one doesn't.
    expect(
      await direct(owner, {
        device: 'phone-aaaa',
        overlay: { score: '5/0' },
        seq: 5,
      }),
    ).toEqual({ ok: true, directorName: 'Owner', seq: 5 });
    expect(
      await direct(owner, {
        device: 'phone-aaaa',
        overlay: { score: '3/0' },
        seq: 3,
      }),
    ).toEqual({ ok: true, directorName: 'Owner', seq: 5 });
    let [row] = await t.db
      .select()
      .from(liveCameras)
      .where(eq(liveCameras.id, cam.id));
    expect(row!.overlay).toEqual({ score: '5/0' });

    // Take over: a new director's strip always goes.
    expect(
      await direct(scorer, {
        device: 'phone-bbbb',
        overlay: { score: '6/0' },
        take: true,
      }),
    ).toEqual({ ok: true, directorName: 'Sana', seq: 6 });

    // The director goes quiet for over a minute: the link is free again.
    await t.db
      .update(liveCameras)
      .set({ directorSeenAt: new Date(Date.now() - 2 * 60_000) })
      .where(eq(liveCameras.id, cam.id));
    expect(await direct(owner, { device: 'phone-aaaa' })).toEqual({
      ok: true,
      directorName: 'Owner',
      seq: 6,
    });
    [row] = await t.db
      .select()
      .from(liveCameras)
      .where(eq(liveCameras.id, cam.id));
    expect(
      (row!.directorLog as { name: string; how: string }[]).map(
        (e) => `${e.name}:${e.how}`,
      ),
    ).toEqual(['Owner:after a quiet minute', 'Sana:took over', 'Owner:first']);
    expect(row).toMatchObject({
      director: 'phone-aaaa',
      directorUser: owner.id,
    });
  });

  it("Retry asks the studio again and clears the places' errors (camera_retry)", async () => {
    const { owner, club } = await liveClub();
    const cam = await link(owner, club.id);
    await t.db.insert(fbLives).values({
      cameraId: cam.id,
      pageId: 'p1',
      error: 'Busy',
      errorAt: new Date(),
    });
    await t.db.insert(fbExtraLives).values({
      cameraId: cam.id,
      pageId: 'p2',
      error: 'Needs 100 followers',
      errorAt: new Date(),
      errorKind: 'followers',
    });
    const res = await t.http
      .post(`/v1/cameras/${cam.id}/retry`)
      .set(owner.auth)
      .expect(200);
    expect(new Date(res.body.retryAt).getTime()).toBeGreaterThan(
      Date.now() - 60_000,
    );
    const [life] = await t.db
      .select()
      .from(fbLives)
      .where(eq(fbLives.cameraId, cam.id));
    expect(life!.errorAt).toBeNull();
    const [extra] = await t.db
      .select()
      .from(fbExtraLives)
      .where(eq(fbExtraLives.cameraId, cam.id));
    expect(extra).toMatchObject({ errorAt: null, errorKind: null });
    const treasurer = await createUser(t);
    await addMember(t, club.id, 'treasurer', treasurer);
    await t.http
      .post(`/v1/cameras/${cam.id}/retry`)
      .set(treasurer.auth)
      .expect(403);
  });

  it("the scorer's phone films the link itself (camera_self)", async () => {
    const { scorer, club } = await liveClub();
    const cam = await link(scorer, club.id, { secure: true });
    const self = (key: string, device?: string) =>
      t.http
        .post(`/v1/cameras/${cam.id}/self`)
        .set(scorer.auth)
        .send({ key, device });

    const outsider = await createUser(t);
    await t.http
      .post(`/v1/cameras/${cam.id}/self`)
      .set(outsider.auth)
      .send({ key: KEY_A })
      .expect(403);
    const short = await self('short').expect(400);
    expect(short.body).toMatchObject({ code: 'BAD_KEY', message: 'bad key' });

    const ok = await self(KEY_A, 'Pixel 8').expect(200);
    expect(ok.body).toEqual({
      state: 'ok',
      token: cam.token,
      url: `rtmp://cam.1-2-3-4.sslip.io/cam_${cam.token}?key=${KEY_A}`,
    });
    const [row] = await t.db
      .select()
      .from(liveCameras)
      .where(eq(liveCameras.id, cam.id));
    expect(row!.onAirAt).not.toBeNull();
    expect(await relayCheck(cam.token, KEY_A)).toBe(true);
    expect(await relayCheck(cam.token, KEY_B)).toBe(false);
    const devices = await t.db
      .select()
      .from(cameraDevices)
      .where(eq(cameraDevices.linkId, cam.id));
    expect(devices.map((d) => `${d.via}:${d.status}:${d.name}`)).toEqual([
      'phone:allowed:Pixel 8',
    ]);

    // A second phone takes over: the first one is removed.
    expect((await self(KEY_C).expect(200)).body.state).toBe('ok');
    expect(await relayCheck(cam.token, KEY_A)).toBe(false);
    expect(await relayCheck(cam.token, KEY_C)).toBe(true);
    const after = await t.db
      .select()
      .from(cameraDevices)
      .where(
        and(
          eq(cameraDevices.linkId, cam.id),
          eq(cameraDevices.status, 'removed'),
        ),
      );
    expect(after).toHaveLength(1);
    expect(after[0]!.decidedName).toBe('This phone');
    // Go live keeps its first time.
    const [again] = await t.db
      .select()
      .from(liveCameras)
      .where(eq(liveCameras.id, cam.id));
    expect(again!.onAirAt).toEqual(row!.onAirAt);

    // No relay address yet, then an ended link.
    await t.db.update(relayConfig).set({ url: '' });
    expect((await self(KEY_A).expect(200)).body).toEqual({
      state: 'no_relay',
    });
    await t.db.update(relayConfig).set({ url: RELAY_URL });
    await t.db
      .update(liveCameras)
      .set({ state: 'ended', endedAt: new Date() })
      .where(eq(liveCameras.id, cam.id));
    expect((await self(KEY_A).expect(200)).body).toEqual({ state: 'ended' });
  });

  it('a link without keys gives the plain address and keeps no devices', async () => {
    const { owner, club } = await liveClub();
    const cam = await link(owner, club.id);
    const res = await t.http
      .post(`/v1/cameras/${cam.id}/self`)
      .set(owner.auth)
      .send({ key: KEY_A })
      .expect(200);
    expect(res.body.url).toBe(`rtmp://cam.1-2-3-4.sslip.io/cam_${cam.token}`);
    const devices = await t.db
      .select()
      .from(cameraDevices)
      .where(eq(cameraDevices.linkId, cam.id));
    expect(devices).toEqual([]);
    expect(await relayCheck(cam.token)).toBe(true);
  });

  it("the drone's address is the relay's host and the link's own key (drone_address)", async () => {
    const { owner, club } = await liveClub();
    const cam = await link(owner, club.id);
    const [row] = await t.db
      .select()
      .from(liveCameras)
      .where(eq(liveCameras.id, cam.id));
    expect(row!.droneKey).toMatch(/^[a-z0-9]{16}$/);
    const res = await t.http
      .get(`/v1/cameras/${cam.id}/drone-address`)
      .set(owner.auth)
      .expect(200);
    expect(res.body).toEqual({
      address: {
        server: 'rtmp://cam.1-2-3-4.sslip.io/live',
        key: row!.droneKey,
        url: `rtmp://cam.1-2-3-4.sslip.io/live/${row!.droneKey}`,
      },
    });
    const outsider = await createUser(t);
    await t.http
      .get(`/v1/cameras/${cam.id}/drone-address`)
      .set(outsider.auth)
      .expect(403);
    await t.db.update(relayConfig).set({ url: '' });
    const none = await t.http
      .get(`/v1/cameras/${cam.id}/drone-address`)
      .set(owner.auth)
      .expect(200);
    expect(none.body).toEqual({ address: null });
    await t.db.update(relayConfig).set({ url: RELAY_URL });
  });

  it('a pairing code works for two minutes and makes the link secure (camera_pair_code)', async () => {
    const { scorer, club } = await liveClub();
    const cam = await link(scorer, club.id);
    const res = await t.http
      .post(`/v1/cameras/${cam.id}/pair-code`)
      .set(scorer.auth)
      .expect(200);
    expect(res.body.code).toMatch(/^[23456789ABCDEFGHJKLMNPQRSTUVWXYZ]{8}$/);
    const left = new Date(res.body.until).getTime() - Date.now();
    expect(left).toBeGreaterThan(100_000);
    expect(left).toBeLessThanOrEqual(120_000);
    const [row] = await t.db
      .select()
      .from(liveCameras)
      .where(eq(liveCameras.id, cam.id));
    expect(row).toMatchObject({ secure: true, pairCode: res.body.code });
  });

  it("the scorer sees a secure link's cameras and allows one at a time (camera_decide, camera_remove)", async () => {
    const { owner, scorer, club } = await liveClub();
    const cam = await link(owner, club.id, { secure: true, approval: true });
    const join = (key: string, device: string) =>
      t.http
        .post('/v1/public/cameras/join')
        .send({ token: cam.token, key, device })
        .expect(200);
    expect((await join(KEY_A, 'Phone A')).body.device).toMatchObject({
      status: 'waiting',
    });
    expect((await join(KEY_B, 'Phone B')).body.device).toMatchObject({
      status: 'waiting',
    });
    const list = await t.http
      .get(`/v1/cameras/${cam.id}/devices`)
      .set(scorer.auth)
      .expect(200);
    expect(list.body.map((d: { name: string }) => d.name)).toEqual([
      'Phone B',
      'Phone A',
    ]);
    expect(list.body[0]).toMatchObject({
      linkId: cam.id,
      via: 'link',
      status: 'waiting',
    });
    expect(list.body[0].code).toMatch(/^\d{4}$/);
    const [b, a] = list.body as { id: string }[];

    const decide = (who: TestUser, id: string, allow: boolean) =>
      t.http
        .post(`/v1/camera-devices/${id}/decide`)
        .set(who.auth)
        .send({ allow });
    expect((await decide(scorer, a!.id, true).expect(200)).body).toEqual({
      ok: true,
    });
    expect((await decide(owner, b!.id, true).expect(200)).body).toEqual({
      ok: false,
      reason: 'taken',
    });
    expect((await decide(owner, b!.id, false).expect(200)).body).toEqual({
      ok: true,
    });
    expect(await relayCheck(cam.token, KEY_A)).toBe(true);
    expect(await relayCheck(cam.token, KEY_B)).toBe(false);

    const removed = await t.http
      .post(`/v1/camera-devices/${a!.id}/remove`)
      .set(scorer.auth)
      .expect(200);
    expect(removed.body).toMatchObject({
      id: a!.id,
      status: 'removed',
      decidedName: 'Sana',
    });
    expect(await relayCheck(cam.token, KEY_A)).toBe(false);
    // Now B may be allowed after all.
    expect((await decide(scorer, b!.id, true).expect(200)).body).toEqual({
      ok: true,
    });

    const treasurer = await createUser(t);
    await addMember(t, club.id, 'treasurer', treasurer);
    await decide(treasurer, b!.id, false).expect(403);
    const outsider = await createUser(t);
    const stranger = await t.http
      .post(`/v1/camera-devices/${b!.id}/remove`)
      .set(outsider.auth)
      .expect(403);
    expect(stranger.body.code).toBe('NOT_A_MEMBER');
    await decide(owner, randomUUID(), true).expect(404);
    await t.http
      .post(`/v1/camera-devices/${b!.id}/decide`)
      .set(owner.auth)
      .send({})
      .expect(400);
  });

  it('a live as its parts: sources, studio and outputs (legacy broadcast views)', async () => {
    const { owner, club } = await liveClub();
    const lions = await destination(owner, club.id, 'Lions');
    const juniors = await destination(owner, club.id, 'Juniors');
    const cam = await link(owner, club.id, {
      destinationId: lions,
      extraDestinations: [juniors],
    });
    await t.db
      .update(liveCameras)
      .set({
        onAirAt: new Date(),
        studio: {
          web: 'sending',
          output: 'sending',
          at: new Date().toISOString(),
          targets: { [juniors]: 'failed' },
        },
        lives: { [juniors]: { state: 'failed', error: 'Needs 100 followers' } },
      })
      .where(eq(liveCameras.id, cam.id));
    const parts = () =>
      t.http
        .get(`/v1/cameras/${cam.id}/broadcast`)
        .set(owner.auth)
        .expect(200)
        .then((r) => r.body);

    let b = await parts();
    expect(b.broadcast).toMatchObject({ id: cam.id, state: 'live' });
    expect(b.sources.map((s: { kind: string }) => s.kind)).toEqual([
      'camera_link',
      'drone',
    ]);
    expect(b.outputs).toMatchObject([
      { position: 0, kind: 'website', state: 'live' },
      { position: 1, kind: 'facebook', destinationId: lions, state: 'live' },
      {
        position: 2,
        kind: 'facebook',
        destinationId: juniors,
        state: 'failed',
        error: 'Needs 100 followers',
      },
    ]);
    expect(b.studio).toMatchObject({
      title: 'Lions v Kings',
      studioHeard: true,
    });

    // The website alone.
    await t.db
      .update(liveCameras)
      .set({ destinationId: null, extraDestinations: [] })
      .where(eq(liveCameras.id, cam.id));
    b = await parts();
    expect(b.outputs.map((o: { kind: string }) => o.kind)).toEqual(['website']);

    // Ended: every place ends.
    await t.db
      .update(liveCameras)
      .set({
        destinationId: lions,
        state: 'ended',
        endedAt: new Date(),
      })
      .where(eq(liveCameras.id, cam.id));
    b = await parts();
    expect(b.broadcast.state).toBe('ended');
    expect(b.outputs.map((o: { state: string }) => o.state)).toEqual([
      'ended',
      'ended',
    ]);

    const outsider = await createUser(t);
    await t.http
      .get(`/v1/cameras/${cam.id}/broadcast`)
      .set(outsider.auth)
      .expect(403);
  });
});
