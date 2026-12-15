import { randomUUID } from 'node:crypto';
import { EventEmitter2 } from '@nestjs/event-emitter';
import { eq } from 'drizzle-orm';
import {
  appSettings,
  cameraDevices,
  clubLive,
  clubs,
  liveCameras,
  relayConfig,
} from '../../src/database/schema/index.js';
import type { DomainEventMap } from '../../src/infra/events/domain-events.js';
import { createClub, createUser, type TestUser } from '../support/factories.js';
import { createTestApp, type TestApp } from '../support/test-app.js';

const RELAY_URL = 'https://cam.1-2-3-4.sslip.io';
const IN_A_WEEK = () => new Date(Date.now() + 7 * 86_400_000);
const key = (c: string) => c.repeat(40);

describe('the public camera page (legacy camera_join, camera_pair, camera_report, camera_studio, club_camera_report)', () => {
  let t: TestApp;
  const stopped: DomainEventMap['live.camera.stopped'][] = [];

  beforeAll(async () => {
    t = await createTestApp();
    await t.db.update(relayConfig).set({ url: RELAY_URL, studio: false });
    t.get(EventEmitter2).on(
      'live.camera.stopped',
      (e: DomainEventMap['live.camera.stopped']) => {
        stopped.push(e);
      },
    );
  });
  afterAll(() => t.close());

  async function liveClub(name = 'Lions CC') {
    const owner = await createUser(t);
    const club = await createClub(t, owner, {
      name,
      trialEndsAt: IN_A_WEEK(),
    });
    return { owner, club };
  }

  async function link(
    owner: TestUser,
    clubId: string,
    body: Record<string, unknown> = {},
  ) {
    const res = await t.http
      .post(`/v1/clubs/${clubId}/cameras`)
      .set(owner.auth)
      .send({ matchId: 'm-1', title: 'Lions v Kings', ...body })
      .expect(201);
    return res.body as { id: string; token: string };
  }

  const join = (body: Record<string, unknown>) =>
    t.http.post('/v1/public/cameras/join').send(body);
  const report = (body: Record<string, unknown>) =>
    t.http.post('/v1/public/cameras/report').send(body);
  const pair = (body: Record<string, unknown>) =>
    t.http.post('/v1/public/cameras/pair').send(body);
  const cameraRow = async (id: string) =>
    (await t.db.select().from(liveCameras).where(eq(liveCameras.id, id)))[0]!;

  describe('join', () => {
    it('opens a link with what the page needs, never the stream key', async () => {
      const { owner, club } = await liveClub();
      const dest = randomUUID();
      await t.http
        .put(`/v1/clubs/${club.id}/destinations/${dest}`)
        .set(owner.auth)
        .send({ name: 'Lions page', streamKey: 'very-secret-stream-key' })
        .expect(200);
      const cam = await link(owner, club.id, {
        destinationId: dest,
        subtitle: 'Final',
        overlay: { score: '0/0' },
      });

      const res = await join({ token: ` ${cam.token.toLowerCase()} ` }).expect(
        200,
      );
      expect(res.body).toEqual({
        state: 'ok',
        id: cam.id,
        token: cam.token,
        title: 'Lions v Kings',
        subtitle: 'Final',
        club: 'Lions CC',
        destination: { name: 'Lions page', kind: 'page' },
        overlay: { score: '0/0' },
        overlaySeq: 0,
        showStrip: true,
        showPopups: true,
        cameraState: 'waiting',
        relay: RELAY_URL,
        secure: false,
        device: null,
      });
      expect(JSON.stringify(res.body)).not.toContain('very-secret-stream-key');

      expect((await join({ token: 'NOPE123456' }).expect(200)).body).toEqual({
        state: 'missing',
      });

      await t.http
        .patch(`/v1/cameras/${cam.id}`)
        .set(owner.auth)
        .send({ stopRequested: true })
        .expect(200);
      expect((await join({ token: cam.token }).expect(200)).body).toMatchObject(
        { state: 'ended', title: 'Lions v Kings', club: 'Lions CC' },
      );
    });

    it("a link stops working once the plan ends, unless it's on air", async () => {
      const { owner, club } = await liveClub();
      const cam = await link(owner, club.id);
      await t.db
        .update(clubs)
        .set({ trialEndsAt: null })
        .where(eq(clubs.id, club.id));
      expect((await join({ token: cam.token }).expect(200)).body.state).toBe(
        'ended',
      );
      // A stream already on air may finish.
      await t.db
        .update(liveCameras)
        .set({ liveSince: new Date() })
        .where(eq(liveCameras.id, cam.id));
      expect((await join({ token: cam.token }).expect(200)).body.state).toBe(
        'ok',
      );
    });

    it('a secure link needs a key: devices wait for the scorer, at most five, none once one is allowed', async () => {
      const { owner, club } = await liveClub();
      const cam = await link(owner, club.id, { secure: true, approval: true });
      expect((await join({ token: cam.token }).expect(200)).body).toEqual({
        state: 'update',
        title: 'Lions v Kings',
      });
      const bad = await join({ token: cam.token, key: 'short' }).expect(400);
      expect(bad.body).toMatchObject({ code: 'BAD_KEY', message: 'bad key' });

      const first = await join({
        token: cam.token,
        key: key('a'),
        device: 'Pixel 8',
      }).expect(200);
      expect(first.body).toMatchObject({ state: 'ok', secure: true });
      expect(first.body.device.status).toBe('waiting');
      expect(first.body.device.code).toMatch(/^\d{4}$/);
      // The same device again: the same pass, a fresh name.
      const again = await join({
        token: cam.token,
        key: key('a'),
        device: 'Pixel 8 Pro',
      }).expect(200);
      expect(again.body.device).toEqual(first.body.device);
      const rows = await t.db
        .select()
        .from(cameraDevices)
        .where(eq(cameraDevices.linkId, cam.id));
      expect(rows.map((d) => d.name)).toEqual(['Pixel 8 Pro']);

      for (const c of ['b', 'c', 'd', 'e'])
        expect(
          (await join({ token: cam.token, key: key(c) }).expect(200)).body
            .device.status,
        ).toBe('waiting');
      expect(
        (await join({ token: cam.token, key: key('f') }).expect(200)).body,
      ).toEqual({ state: 'busy', title: 'Lions v Kings' });

      await t.db
        .update(cameraDevices)
        .set({ status: 'allowed' })
        .where(eq(cameraDevices.id, rows[0]!.id));
      expect(
        (await join({ token: cam.token, key: key('g') }).expect(200)).body,
      ).toEqual({ state: 'taken', title: 'Lions v Kings' });
    });

    it('without approval a new device is allowed at once; after join_until only known devices get in', async () => {
      const { owner, club } = await liveClub();
      const cam = await link(owner, club.id, { secure: true, approval: false });
      const res = await join({ token: cam.token, key: key('a') }).expect(200);
      expect(res.body.device.status).toBe('allowed');

      const other = await link(owner, club.id, {
        secure: true,
        joinUntil: new Date(Date.now() - 1000).toISOString(),
      });
      expect(
        (await join({ token: other.token, key: key('a') }).expect(200)).body,
      ).toEqual({ state: 'expired', title: 'Lions v Kings' });
    });
  });

  describe('pair', () => {
    it("the scorer's QR allows the page at once, works once, and replaces the allowed device", async () => {
      const { owner, club } = await liveClub();
      const cam = await link(owner, club.id, { approval: false, secure: true });
      expect(
        (await join({ token: cam.token, key: key('a') }).expect(200)).body
          .device.status,
      ).toBe('allowed');
      const { body: qr } = await t.http
        .post(`/v1/cameras/${cam.id}/pair-code`)
        .set(owner.auth)
        .expect(200);

      const bad = await pair({ code: qr.code, key: 'short' }).expect(400);
      expect(bad.body.code).toBe('BAD_KEY');
      expect(
        (await pair({ code: 'WRONG234', key: key('b') }).expect(200)).body,
      ).toEqual({ state: 'expired' });

      const paired = await pair({
        code: qr.code.toLowerCase(),
        key: key('b'),
        device: 'Tripod phone',
      }).expect(200);
      expect(paired.body).toMatchObject({
        state: 'ok',
        id: cam.id,
        token: cam.token,
        secure: true,
        device: { status: 'allowed' },
      });
      expect(
        (await pair({ code: qr.code, key: key('c') }).expect(200)).body,
      ).toEqual({ state: 'expired' });

      const devices = await t.db
        .select()
        .from(cameraDevices)
        .where(eq(cameraDevices.linkId, cam.id));
      const byStatus = Object.fromEntries(
        devices.map((d) => [d.status, `${d.via}:${d.decidedName}:${d.name}`]),
      );
      expect(byStatus).toEqual({
        allowed: 'qr:Pairing QR:Tripod phone',
        removed: 'link:Pairing QR:',
      });
    });

    it('an old code has expired', async () => {
      const { owner, club } = await liveClub();
      const cam = await link(owner, club.id);
      const { body: qr } = await t.http
        .post(`/v1/cameras/${cam.id}/pair-code`)
        .set(owner.auth)
        .expect(200);
      await t.db
        .update(liveCameras)
        .set({ pairUntil: new Date(Date.now() - 1000) })
        .where(eq(liveCameras.id, cam.id));
      expect(
        (await pair({ code: qr.code, key: key('a') }).expect(200)).body,
      ).toEqual({ state: 'expired' });
    });
  });

  describe('report', () => {
    it('saves how the stream is going and sends the strip when it changed', async () => {
      const { owner, club } = await liveClub();
      const cam = await link(owner, club.id, {
        overlay: { score: '10/1' },
        overlaySeq: 3,
      });
      expect(
        (await report({ token: 'NOPE123456', state: 'live' }).expect(200)).body,
      ).toEqual({ state: 'missing', device: null });
      const badState = await report({
        token: cam.token,
        state: 'dancing',
      }).expect(400);
      expect(badState.body).toMatchObject({
        code: 'BAD_STATE',
        message: 'bad state',
      });
      const long = await report({
        token: cam.token,
        state: 'live',
        camera: { note: 'x'.repeat(2000) },
      }).expect(400);
      expect(long.body).toMatchObject({
        code: 'CAMERA_INFO_TOO_LONG',
        message: 'camera info too long',
      });

      const res = await report({
        token: cam.token,
        state: 'live',
        camera: { battery: 80 },
        seq: 1,
      }).expect(200);
      expect(res.body).toEqual({
        state: 'ok',
        stop: false,
        overlay: { score: '10/1' },
        overlaySeq: 3,
        showStrip: true,
        showPopups: true,
        relay: {},
        studio: false,
        onAir: false,
        device: null,
      });
      let row = await cameraRow(cam.id);
      expect(row).toMatchObject({ state: 'live', camera: { battery: 80 } });
      expect(row.liveSince).not.toBeNull();
      expect(row.cameraSeenAt).not.toBeNull();

      // The page has the strip: none comes back; the stream is on air now.
      const second = await report({
        token: cam.token,
        state: 'live',
        seq: 3,
      }).expect(200);
      expect(second.body).toMatchObject({ overlay: null, onAir: false });
      expect((await cameraRow(cam.id)).liveSince).toEqual(row.liveSince);

      // A camera that says it ended while the link is in use only leaves.
      const left = await report({ token: cam.token, state: 'ended' }).expect(
        200,
      );
      expect(left.body).toMatchObject({ state: 'ok', stop: true });
      row = await cameraRow(cam.id);
      expect(row).toMatchObject({ state: 'waiting', endedAt: null });
    });

    it('with the studio on, a camera that is live before Go live counts as waiting', async () => {
      const { owner, club } = await liveClub();
      const cam = await link(owner, club.id);
      await t.db.update(relayConfig).set({ studio: true });
      try {
        const res = await report({ token: cam.token, state: 'live' }).expect(
          200,
        );
        expect(res.body).toMatchObject({ studio: true, onAir: false });
        expect((await cameraRow(cam.id)).state).toBe('waiting');
        expect(
          (await t.http.get('/v1/public/cameras/studio').expect(200)).body,
        ).toEqual({ studio: true, website: true });
        // The platform switched website video off: the studio still runs.
        await t.db.update(appSettings).set({ websiteVideoOn: false });
        try {
          expect(
            (await t.http.get('/v1/public/cameras/studio').expect(200)).body,
          ).toEqual({ studio: true, website: false });
        } finally {
          await t.db.update(appSettings).set({ websiteVideoOn: true });
        }
        await t.db
          .update(liveCameras)
          .set({ onAirAt: new Date() })
          .where(eq(liveCameras.id, cam.id));
        const onAir = await report({ token: cam.token, state: 'live' }).expect(
          200,
        );
        expect(onAir.body.onAir).toBe(true);
        expect((await cameraRow(cam.id)).state).toBe('live');
      } finally {
        await t.db.update(relayConfig).set({ studio: false });
      }
      expect(
        (await t.http.get('/v1/public/cameras/studio').expect(200)).body,
      ).toEqual({ studio: false, website: false });
    });

    it('a stopped link tells the page to stop; its last report ends it and tells the facebook area', async () => {
      const { owner, club } = await liveClub();
      const cam = await link(owner, club.id);
      await report({ token: cam.token, state: 'live' }).expect(200);
      await t.db
        .update(liveCameras)
        .set({ stopRequested: true })
        .where(eq(liveCameras.id, cam.id));
      expect(
        (await report({ token: cam.token, state: 'live' }).expect(200)).body,
      ).toEqual({ state: 'ok', stop: true, device: null });
      expect(
        (await report({ token: cam.token, state: 'ended' }).expect(200)).body,
      ).toMatchObject({ state: 'ok', stop: true });
      const row = await cameraRow(cam.id);
      expect(row.state).toBe('ended');
      expect(row.endedAt).not.toBeNull();
      await t.settle();
      expect(stopped).toContainEqual({
        cameraId: cam.id,
        clubId: club.id,
        reason: 'ended',
      });
      expect(
        (await report({ token: cam.token, state: 'live' }).expect(200)).body,
      ).toEqual({ state: 'ended', stop: true, device: null });
    });

    it('on a secure link only the allowed device reports; a waiting one keeps waiting', async () => {
      const { owner, club } = await liveClub();
      const cam = await link(owner, club.id, { secure: true, approval: true });
      await join({ token: cam.token, key: key('a') }).expect(200);
      await join({ token: cam.token, key: key('b') }).expect(200);

      expect(
        (await report({ token: cam.token, state: 'live' }).expect(200)).body,
      ).toEqual({ state: 'ok', stop: true, device: null });
      const waiting = await report({
        token: cam.token,
        state: 'live',
        key: key('a'),
      }).expect(200);
      expect(waiting.body).toMatchObject({
        state: 'ok',
        stop: false,
        device: { status: 'waiting' },
      });
      expect(waiting.body.overlaySeq).toBeUndefined();
      expect(
        (
          await report({
            token: cam.token,
            state: 'live',
            key: key('z'),
          }).expect(200)
        ).body,
      ).toEqual({ state: 'ok', stop: true, device: null });

      const [a, b] = (
        await t.http
          .get(`/v1/cameras/${cam.id}/devices`)
          .set(owner.auth)
          .expect(200)
      ).body.reverse() as { id: string }[];
      await t.http
        .post(`/v1/camera-devices/${a!.id}/decide`)
        .set(owner.auth)
        .send({ allow: true })
        .expect(200);
      await t.http
        .post(`/v1/camera-devices/${b!.id}/decide`)
        .set(owner.auth)
        .send({ allow: false })
        .expect(200);
      const allowed = await report({
        token: cam.token,
        state: 'live',
        key: key('a'),
      }).expect(200);
      expect(allowed.body).toMatchObject({
        state: 'ok',
        stop: false,
        overlaySeq: 0,
        device: { status: 'allowed' },
      });
      expect((await cameraRow(cam.id)).state).toBe('live');
      expect(
        (
          await report({
            token: cam.token,
            state: 'live',
            key: key('b'),
          }).expect(200)
        ).body,
      ).toMatchObject({ stop: true, device: { status: 'denied' } });
    });
  });

  describe("the club's always-on camera", () => {
    it('checks in and gets the match link to join', async () => {
      const { owner, club } = await liveClub('Kings XI');
      const dest = randomUUID();
      await t.http
        .put(`/v1/clubs/${club.id}/destinations/${dest}`)
        .set(owner.auth)
        .send({ name: 'Kings page', kind: 'group', streamKey: 'k' })
        .expect(200);
      const settings = await t.http
        .put(`/v1/clubs/${club.id}/club-live`)
        .set(owner.auth)
        .send({ destinationId: dest })
        .expect(200);
      const token = settings.body.cameraToken as string;
      const clubReport = (body: Record<string, unknown>) =>
        t.http.post('/v1/public/cameras/club-report').send(body);

      expect(
        (await clubReport({ token: 'NOPE12345678' }).expect(200)).body,
      ).toEqual({ state: 'missing' });
      const first = await clubReport({
        token: token.toLowerCase(),
        camera: { battery: 64 },
      }).expect(200);
      expect(first.body).toEqual({
        state: 'ok',
        club: 'Kings XI',
        destination: { name: 'Kings page', kind: 'group' },
        relay: RELAY_URL,
        link: null,
      });
      const [row] = await t.db
        .select()
        .from(clubLive)
        .where(eq(clubLive.clubId, club.id));
      expect(row!.camera).toEqual({ battery: 64 });
      expect(row!.cameraSeenAt).not.toBeNull();

      const auto = await link(owner, club.id, { auto: true, title: 'Today' });
      const stoppedAuto = await link(owner, club.id, { auto: true });
      await t.db
        .update(liveCameras)
        .set({ stopRequested: true })
        .where(eq(liveCameras.id, stoppedAuto.id));
      await link(owner, club.id, { auto: false });
      expect((await clubReport({ token }).expect(200)).body.link).toEqual({
        token: auto.token,
        title: 'Today',
      });
      // Without Live in the plan the club camera gets no link.
      await t.db
        .update(clubs)
        .set({ trialEndsAt: null })
        .where(eq(clubs.id, club.id));
      expect((await clubReport({ token }).expect(200)).body.link).toBeNull();

      const long = await clubReport({
        token,
        camera: { note: 'x'.repeat(2000) },
      }).expect(400);
      expect(long.body.code).toBe('CAMERA_INFO_TOO_LONG');
    });
  });

  it('is rate limited per caller', async () => {
    let status = 200;
    for (let i = 0; i < 31 && status !== 429; i++)
      status = (await pair({ code: 'WRONG234', key: key('q') })).status;
    expect(status).toBe(429);
    const res = await pair({ code: 'WRONG234', key: key('q') }).expect(429);
    expect(res.body.code).toBe('TOO_MANY_REQUESTS');
  });
});
