import { randomUUID } from 'node:crypto';
import { and, eq, inArray, like } from 'drizzle-orm';
import {
  clubs,
  liveCameras,
  notifications,
  notifySent,
  relayConfig,
} from '../../src/database/schema/index.js';
import { LiveJobs } from '../../src/modules/live/live.module.js';
import { StudioWatchService } from '../../src/modules/live/studio-watch.service.js';
import {
  createClub,
  createUser,
  makeLive,
  type TestUser,
} from '../support/factories.js';
import {
  createTestApp,
  TEST_RELAY_SECRET,
  type TestApp,
} from '../support/test-app.js';

const RELAY_URL = 'https://cam.1-2-3-4.sslip.io';
const IN_A_WEEK = () => new Date(Date.now() + 7 * 86_400_000);
const SECRET = { 'x-relay-secret': TEST_RELAY_SECRET };

describe('the camera relay and studio (legacy relay_check, drone_check, studio_links, studio_feed, studio_report, studio_watch)', () => {
  let t: TestApp;

  beforeAll(async () => {
    t = await createTestApp();
    await t.db.update(relayConfig).set({ url: RELAY_URL });
  });
  afterAll(() => t.close());

  async function liveClub() {
    const owner = await createUser(t);
    const club = await createClub(t, owner, { trialEndsAt: IN_A_WEEK() });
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
    const [row] = await t.db
      .select()
      .from(liveCameras)
      .where(eq(liveCameras.id, res.body.id));
    return row!;
  }

  const setCamera = (
    id: string,
    set: Partial<typeof liveCameras.$inferInsert>,
  ) => t.db.update(liveCameras).set(set).where(eq(liveCameras.id, id));

  const check = (token: string, key?: string) =>
    t.http
      .post('/v1/relay/check')
      .set(SECRET)
      .send({ token, key })
      .expect(200)
      .then((r) => r.body.allowed as boolean);
  const droneCheck = (key: string) =>
    t.http
      .post('/v1/relay/drones/check')
      .set(SECRET)
      .send({ key })
      .expect(200)
      .then((r) => r.body.allowed as boolean);
  const links = () =>
    t.http
      .get('/v1/relay/studio/links')
      .set(SECRET)
      .expect(200)
      .then((r) => r.body.tokens as string[]);
  const feed = (token: string) =>
    t.http
      .post('/v1/relay/studio/feed')
      .set(SECRET)
      .send({ token })
      .expect(200)
      .then((r) => r.body);

  it('only the relay, with its secret, may call these', async () => {
    const admin = await createUser(t, { platformRole: 'owner' });
    const calls = [
      () => t.http.post('/v1/relay/check').send({ token: 'ABCDEFGHJK' }),
      () => t.http.post('/v1/relay/drones/check').send({ key: 'abc' }),
      () => t.http.get('/v1/relay/studio/links'),
      () => t.http.post('/v1/relay/studio/feed').send({ token: 'ABCDEFGHJK' }),
      () =>
        t.http.post('/v1/relay/studio/report').send({ token: 'ABCDEFGHJK' }),
    ];
    for (const call of calls) {
      const res = await call().set(admin.auth).expect(401);
      expect(res.body.code).toBe('SERVICE_UNAUTHORIZED');
      await call().set('x-relay-secret', 'wrong-secret').expect(401);
    }
    await t.http
      .post('/v1/relay/check')
      .set(SECRET)
      .send({ token: 'ABCDEFGHJK' })
      .expect(200, { allowed: false });
  });

  it('a page may publish to a usable link; a secure one only with its allowed key (relay_check)', async () => {
    const { owner, club } = await liveClub();
    const open = await link(owner, club.id);
    expect(await check(open.token)).toBe(true);
    expect(await check(open.token.toLowerCase())).toBe(true);
    expect(await check('NOPE123456')).toBe(false);

    const secure = await link(owner, club.id, {
      secure: true,
      approval: false,
    });
    expect(await check(secure.token)).toBe(false);
    const key = 'k'.repeat(40);
    await t.http
      .post('/v1/public/cameras/join')
      .send({ token: secure.token, key })
      .expect(200);
    expect(await check(secure.token, key)).toBe(true);
    expect(await check(secure.token, 'z'.repeat(40))).toBe(false);

    // Past its end time, a day unused, or the plan ended (and not on air): refused.
    await setCamera(open.id, { endAt: new Date(Date.now() - 1000) });
    expect(await check(open.token)).toBe(false);
    await setCamera(open.id, {
      endAt: null,
      createdAt: new Date(Date.now() - 25 * 3_600_000),
    });
    expect(await check(open.token)).toBe(false);
    await setCamera(open.id, { createdAt: new Date() });
    await t.db
      .update(clubs)
      .set({ trialEndsAt: null })
      .where(eq(clubs.id, club.id));
    expect(await check(open.token)).toBe(false);
    await setCamera(open.id, { liveSince: new Date(Date.now() - 3_600_000) });
    expect(await check(open.token)).toBe(true);
    await setCamera(open.id, {
      liveSince: new Date(Date.now() - 7 * 3_600_000),
    });
    expect(await check(open.token)).toBe(false);
  });

  it('a drone may stream while its link is in use (drone_check)', async () => {
    const { owner, club } = await liveClub();
    const cam = await link(owner, club.id);
    expect(cam.droneKey).toMatch(/^[a-z0-9]{16}$/);
    expect(await droneCheck('nope')).toBe(false);
    expect(await droneCheck(` ${cam.droneKey.toUpperCase()} `)).toBe(true);
    await setCamera(cam.id, { stopRequested: true });
    expect(await droneCheck(cam.droneKey)).toBe(false);
  });

  it('the studio picks up the links on air, including website-only ones', async () => {
    const { owner, club } = await liveClub();
    const dest = randomUUID();
    await t.http
      .put(`/v1/clubs/${club.id}/destinations/${dest}`)
      .set(owner.auth)
      .send({ name: 'Page', streamKey: 'k' })
      .expect(200);
    const onAir = await link(owner, club.id, { destinationId: dest });
    const websiteOnly = await link(owner, club.id);
    const cameraLive = await link(owner, club.id);
    const notYet = await link(owner, club.id);
    const stopped = await link(owner, club.id);
    await setCamera(onAir.id, { onAirAt: new Date() });
    await setCamera(websiteOnly.id, { onAirAt: new Date() });
    await setCamera(cameraLive.id, { liveSince: new Date() });
    await setCamera(stopped.id, { onAirAt: new Date(), stopRequested: true });

    const tokens = await links();
    expect(tokens).toEqual(
      expect.arrayContaining([
        onAir.token,
        websiteOnly.token,
        cameraLive.token,
      ]),
    );
    expect(tokens).not.toContain(notYet.token);
    expect(tokens).not.toContain(stopped.token);

    // The plan ends: links not yet live drop out, live ones may finish.
    await t.db
      .update(clubs)
      .set({ trialEndsAt: null })
      .where(eq(clubs.id, club.id));
    const after = await links();
    expect(after).toContain(cameraLive.token);
    expect(after).not.toContain(onAir.token);
  });

  it('studio links note the heartbeat at most once a minute', async () => {
    await t.db.update(relayConfig).set({ studioSeenAt: null, studio: true });
    await links();
    let [cfg] = await t.db.select().from(relayConfig);
    expect(cfg!.studioSeenAt!.getTime()).toBeGreaterThan(Date.now() - 5000);

    const recent = new Date(Date.now() - 30_000);
    await t.db.update(relayConfig).set({ studioSeenAt: recent });
    await links();
    [cfg] = await t.db.select().from(relayConfig);
    expect(cfg!.studioSeenAt).toEqual(recent);

    await t.db
      .update(relayConfig)
      .set({ studioSeenAt: new Date(Date.now() - 90_000) });
    await links();
    [cfg] = await t.db.select().from(relayConfig);
    expect(cfg!.studioSeenAt!.getTime()).toBeGreaterThan(Date.now() - 5000);
    await t.db.update(relayConfig).set({ studio: false, studioSeenAt: null });
  });

  it('the studio feed has what the studio draws, the drone and the Facebook places (studio_feed)', async () => {
    const { owner, club } = await liveClub();
    const pages = [randomUUID(), randomUUID()];
    for (const [i, id] of pages.entries())
      await t.http
        .put(`/v1/clubs/${club.id}/destinations/${id}`)
        .set(owner.auth)
        .send({ name: `Page ${i}`, streamKey: `k${i}` })
        .expect(200);
    const cam = await link(owner, club.id, {
      overlay: { score: '12/1' },
      note: 'Pavilion end',
      background: 'camera',
    });

    expect(await feed('NOPE123456')).toEqual({ stop: true });
    let f = await feed(cam.token);
    expect(f).toMatchObject({
      stop: false,
      overlay: { score: '12/1' },
      overlaySeq: 0,
      showStrip: true,
      showPopups: true,
      fans: null,
      background: 'camera',
      note: 'Pavilion end',
      onAirAt: null,
      cameraState: 'waiting',
      places: 0,
      retryAt: null,
      droneKey: cam.droneKey,
      droneShow: 'off',
      droneCutAt: null,
      droneLeft: null,
    });

    await t.http
      .patch(`/v1/cameras/${cam.id}`)
      .set(owner.auth)
      .send({
        droneShow: 'full',
        droneUntil: new Date(Date.now() + 20_000).toISOString(),
        droneCutAt: '2026-12-12T10:00:00.000Z',
        destinationId: pages[0],
      })
      .expect(200);
    f = await feed(cam.token);
    expect(f.droneShow).toBe('full');
    expect(f.droneLeft).toBeGreaterThanOrEqual(18);
    expect(f.droneLeft).toBeLessThanOrEqual(20);
    expect(f.droneCutAt).toBe('2026-12-12T10:00:00.000Z');
    expect(f.places).toBe(1);

    await setCamera(cam.id, {
      extraDestinations: [pages[1]!],
      droneUntil: new Date(Date.now() - 5000),
    });
    f = await feed(cam.token);
    expect(f.places).toBe(2);
    expect(f.droneLeft).toBe(0);

    await setCamera(cam.id, { stopRequested: true });
    expect((await feed(cam.token)).stop).toBe(true);
  });

  it("the studio's report is kept for the scorer's phone, with the time (studio_report)", async () => {
    const { owner, club } = await liveClub();
    const cam = await link(owner, club.id);
    await t.http
      .post('/v1/relay/studio/report')
      .set(SECRET)
      .send({ token: cam.token.toLowerCase(), state: { background: 'score' } })
      .expect(204);
    let [row] = await t.db
      .select()
      .from(liveCameras)
      .where(eq(liveCameras.id, cam.id));
    const studio = row!.studio as { background: string; at: string };
    expect(studio.background).toBe('score');
    expect(new Date(studio.at).getTime()).toBeGreaterThan(Date.now() - 60_000);

    await t.http
      .post('/v1/relay/studio/report')
      .set(SECRET)
      .send({ token: cam.token, state: null })
      .expect(204);
    [row] = await t.db
      .select()
      .from(liveCameras)
      .where(eq(liveCameras.id, cam.id));
    expect(Object.keys(row!.studio as object)).toEqual(['at']);
    await t.http
      .post('/v1/relay/studio/report')
      .set(SECRET)
      .send({ token: 'NOPE123456', state: {} })
      .expect(204);
  });

  describe('studio-watch (cron, every minute)', () => {
    let admins: TestUser[];
    const alerts = async (title?: string) =>
      (
        await t.db
          .select()
          .from(notifications)
          .where(
            and(
              eq(notifications.kind, 'studio_down'),
              inArray(
                notifications.userId,
                admins.map((a) => a.id),
              ),
              title ? eq(notifications.title, title) : undefined,
            ),
          )
      ).length;

    beforeAll(async () => {
      admins = [
        await createUser(t, { platformRole: 'owner' }),
        await createUser(t, { platformRole: 'support' }),
        await createUser(t, { platformRole: 'billing' }),
      ];
    });

    it('alerts every platform admin once when the studio stops checking in, and once when it is back', async () => {
      const watch = t.get(StudioWatchService);
      await t.db.update(relayConfig).set({
        studio: true,
        studioSeenAt: null,
        studioAlertedAt: null,
      });
      await links();
      expect(await watch.run()).toBe('quiet');
      expect(await alerts()).toBe(0);

      await t.db
        .update(relayConfig)
        .set({ studioSeenAt: new Date(Date.now() - 5 * 60_000) });
      expect(await watch.run()).toBe('alerted');
      expect(await watch.run()).toBe('quiet');
      expect(await alerts()).toBe(3);
      const [mine] = await t.db
        .select()
        .from(notifications)
        .where(
          and(
            eq(notifications.kind, 'studio_down'),
            eq(notifications.userId, admins[0]!.id),
          ),
        );
      expect(mine).toMatchObject({
        title: 'Live studio is not responding',
        clubId: null,
        link: '',
      });
      expect(mine!.body).toMatch(
        /^The relay's studio hasn't checked in since \d{2}:\d{2} [AP]M\. Live streams may not reach Facebook\. Check the relay server\.$/,
      );

      // The same outage never alerts twice (the once-per-key rule).
      await t.db.update(relayConfig).set({ studioAlertedAt: null });
      await watch.run();
      expect(await alerts()).toBe(3);
      const keys = await t.db
        .select()
        .from(notifySent)
        .where(like(notifySent.key, 'studio_down:%'));
      expect(keys.length).toBeGreaterThanOrEqual(3);
      expect(keys[0]!.key).toMatch(
        /^studio_down:\d{4}-\d\d-\d\d \d\d:\d\d:\d\d/,
      );

      // Back again.
      await t.db.update(relayConfig).set({
        studioAlertedAt: new Date(Date.now() - 2 * 60_000),
        studioSeenAt: new Date(),
      });
      expect(await watch.run()).toBe('back');
      expect(await alerts('Live studio is back')).toBe(3);
      let [cfg] = await t.db.select().from(relayConfig);
      expect(cfg!.studioAlertedAt).toBeNull();

      // Studio off: no alerts.
      await t.db.update(relayConfig).set({
        studio: false,
        studioSeenAt: new Date(Date.now() - 3_600_000),
      });
      expect(await watch.run()).toBe('quiet');
      expect(await alerts()).toBe(6);
      [cfg] = await t.db.select().from(relayConfig);
      expect(cfg!.studioAlertedAt).toBeNull();
    });

    it("says since when it was turned on when it never checked in, and runs as the 'studio-watch' job", async () => {
      await t.db.update(relayConfig).set({
        studio: true,
        studioSeenAt: null,
        studioAlertedAt: null,
      });
      await makeLive(t);
      expect(await t.get(LiveJobs).studioWatch()).toBe(true);
      const rows = await t.db
        .select()
        .from(notifications)
        .where(
          and(
            eq(notifications.kind, 'studio_down'),
            eq(notifications.userId, admins[1]!.id),
            like(notifications.body, '%since it was turned on.%'),
          ),
        );
      expect(rows).toHaveLength(1);
      const [cfg] = await t.db.select().from(relayConfig);
      expect(cfg!.studioAlertedAt).not.toBeNull();
      await t.db
        .update(relayConfig)
        .set({ studio: false, studioAlertedAt: null });
    });
  });
});
