import { randomUUID } from 'node:crypto';
import { EventEmitter2 } from '@nestjs/event-emitter';
import { and, eq, ne } from 'drizzle-orm';
import {
  fbJobs,
  fbLives,
  fbPages,
  liveCameras,
  liveDestinations,
  relayConfig,
} from '../../src/database/schema/index.js';
import type { DomainEventMap } from '../../src/infra/events/domain-events.js';
import {
  type GraphAnswer,
  GraphClient,
} from '../../src/modules/facebook/graph.client.js';
import { LiveJobs } from '../../src/modules/live/live.module.js';
import { StaleLinksService } from '../../src/modules/live/stale-links.service.js';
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

const MIN = 60_000;
const HOUR = 60 * MIN;
const ago = (ms: number) => new Date(Date.now() - ms);
const SECRET = { 'x-relay-secret': TEST_RELAY_SECRET };

/** Graph calls made directly (the accounts service is down). */
const graphCalls: { method: string; path: string; params: object }[] = [];
const fakeGraph = {
  request(
    _base: string,
    method: string,
    path: string,
    params: object,
  ): Promise<GraphAnswer> {
    graphCalls.push({ method, path, params });
    return Promise.resolve({ status: 200, body: {}, usage: null });
  },
};

describe('streams left behind end by themselves (legacy end_stale_streams)', () => {
  let t: TestApp;
  let owner: TestUser;
  let clubId: string;
  let destId: string;
  let pageId: string;
  const stopped: DomainEventMap['live.camera.stopped'][] = [];

  beforeAll(async () => {
    t = await createTestApp({
      configure: (b) => b.overrideProvider(GraphClient).useValue(fakeGraph),
    });
    t.get(EventEmitter2).on(
      'live.camera.stopped',
      (e: DomainEventMap['live.camera.stopped']) => {
        stopped.push(e);
      },
    );
    await t.db
      .update(relayConfig)
      .set({ url: 'https://cam.1-2-3-4.sslip.io', studio: true })
      .where(eq(relayConfig.id, 1));
    owner = await createUser(t);
    const club = await createClub(t, owner, {
      trialEndsAt: new Date(Date.now() + 7 * 86_400_000),
    });
    clubId = club.id;
    pageId = `P${Date.now()}`;
    await t.db
      .insert(fbPages)
      .values({ clubId, pageId, token: 'page-token', kind: 'page' });
    const [d] = await t.db
      .insert(liveDestinations)
      .values({
        id: randomUUID(),
        clubId,
        name: 'Lions page',
        kind: 'page',
        streamKey: '',
        fbPageId: pageId,
        audience: 'public',
      })
      .returning();
    destId = d!.id;
  });
  afterAll(() => t?.close());

  /** A link as Go live makes it: on air, waiting for its camera. */
  async function link(title: string) {
    const res = await t.http
      .post(`/v1/clubs/${clubId}/cameras`)
      .set(owner.auth)
      .send({ matchId: 'live-match', title, destinationId: destId })
      .expect(201);
    await setLink(res.body.id, { onAirAt: new Date() });
    return { id: res.body.id as string, token: res.body.token as string };
  }

  /** Changes a link in the database, past every rule (as the legacy tests did with plain updates). */
  const setLink = (id: string, set: Partial<typeof liveCameras.$inferInsert>) =>
    t.db.update(liveCameras).set(set).where(eq(liveCameras.id, id));

  const row = async (id: string) =>
    (await t.db.select().from(liveCameras).where(eq(liveCameras.id, id)))[0]!;

  const stop = (id: string, body: Record<string, unknown> = {}) =>
    t.http
      .patch(`/v1/cameras/${id}`)
      .set(owner.auth)
      .send({ stopRequested: true, ...body })
      .expect(200);

  const report = (token: string, state: string) =>
    t.http
      .post('/v1/public/cameras/report')
      .send({ token, state })
      .expect(200)
      .then((r) => r.body as Record<string, unknown>);

  const usable = (token: string) =>
    t.http
      .post('/v1/relay/check')
      .set(SECRET)
      .send({ token })
      .expect(200)
      .then((r) => r.body.allowed as boolean);

  const studioLinks = () =>
    t.http
      .get('/v1/relay/studio/links')
      .set(SECRET)
      .expect(200)
      .then((r) => r.body.tokens as string[]);

  const near = (d: Date | string | null, to: Date | number, ms = 2_000) =>
    Math.abs(new Date(d!).getTime() - new Date(to).getTime()) < ms;

  // ------------------------------------------------------ End in the match

  describe('stopping a link ends it at once', () => {
    it('End in the match: ended now, the camera page is told, nothing can send on it', async () => {
      const l = await link('ended');
      await setLink(l.id, {
        state: 'live',
        liveSince: ago(20 * MIN),
        cameraSeenAt: new Date(),
      });

      const res = await stop(l.id);
      expect(res.body).toMatchObject({ state: 'ended', stopRequested: true });
      expect(near(res.body.endedAt, Date.now(), 10_000)).toBe(true);
      expect(await report(l.token, 'live')).toMatchObject({
        state: 'ended',
        stop: true,
      });
      expect(await usable(l.token)).toBe(false);
      await t.settle();
      expect(stopped).toContainEqual({
        cameraId: l.id,
        clubId,
        reason: 'stopped',
      });
    });

    it("keeps the app's own end time when it already ends the link", async () => {
      const l = await link('never_came');
      const sent = new Date(Date.now() - 1_000);
      await stop(l.id, { state: 'ended', endedAt: sent.toISOString() });
      const r = await row(l.id);
      expect(r.state).toBe('ended');
      expect(r.endedAt!.getTime()).toBe(sent.getTime());
    });

    it('a new live for the match ends the old link, not itself', async () => {
      const old = await link('old');
      const fresh = await link('new_one');
      await stop(old.id);
      expect((await row(old.id)).state).toBe('ended');
      expect((await row(fresh.id)).state).toBe('waiting');
    });

    it('stopping again changes nothing', async () => {
      const l = await link('twice');
      await stop(l.id);
      const first = await row(l.id);
      await stop(l.id);
      expect((await row(l.id)).endedAt).toEqual(first.endedAt);
    });
  });

  // ---------------------------------------------- its Facebook video ends

  describe("an ended link's Facebook video", () => {
    it('is ended at once through the queue while the accounts service runs', async () => {
      const l = await link('fb');
      await t.db.insert(fbLives).values({
        cameraId: l.id,
        pageId,
        liveId: 'V7',
        streamUrl: 'rtmps://fb/7',
      });
      await t.db
        .update(relayConfig)
        .set({ accountsSeenAt: new Date() })
        .where(eq(relayConfig.id, 1));
      try {
        await stop(l.id);
        await t.settle();
        const jobs = await t.db
          .select()
          .from(fbJobs)
          .where(eq(fbJobs.key, 'end:V7'));
        expect(jobs).toHaveLength(1);
        expect(jobs[0]).toMatchObject({
          state: 'queued',
          method: 'POST',
          path: 'V7',
        });
        expect(jobs[0]!.params).toMatchObject({ end_live_video: 'true' });
        const [live] = await t.db
          .select()
          .from(fbLives)
          .where(eq(fbLives.cameraId, l.id));
        expect(live!.endedAt).not.toBeNull();
      } finally {
        await t.db
          .update(relayConfig)
          .set({ accountsSeenAt: null })
          .where(eq(relayConfig.id, 1));
      }
    });

    it('with the accounts service down, the link still ends and the video is ended with a direct call', async () => {
      const l = await link('fb_down');
      await t.db.insert(fbLives).values({
        cameraId: l.id,
        pageId,
        liveId: 'V8',
        streamUrl: 'rtmps://fb/8',
      });
      graphCalls.length = 0;
      await stop(l.id);
      expect((await row(l.id)).state).toBe('ended');
      await t.settle();
      expect(graphCalls).toContainEqual({
        method: 'POST',
        path: 'V8',
        params: expect.objectContaining({ end_live_video: 'true' }),
      });
      expect(
        await t.db.select().from(fbJobs).where(eq(fbJobs.key, 'end:V8')),
      ).toHaveLength(0);
    });
  });

  // ------------------------------------------ nobody there for 2 hours

  describe('a link nobody was heard from for 2 hours', () => {
    it('stops when neither a camera nor the scorer was heard for 2 hours, studio or not', async () => {
      const l = await link('left');
      await setLink(l.id, {
        createdAt: ago(5 * HOUR),
        onAirAt: ago(5 * HOUR),
        liveSince: ago(5 * HOUR),
        cameraSeenAt: ago(3 * HOUR),
        directorSeenAt: ago(150 * MIN),
        studio: { output: 'sending', at: ago(5_000).toISOString() },
      });
      expect(await usable(l.token)).toBe(false);
      expect(await studioLinks()).not.toContain(l.token);
    });

    it("stays while the scorer's phone checks in, while its camera films, and over an hour's break", async () => {
      const scoring = await link('scoring');
      await setLink(scoring.id, {
        createdAt: ago(5 * HOUR),
        onAirAt: ago(5 * HOUR),
        directorSeenAt: ago(20_000),
      });
      const filming = await link('filming');
      await setLink(filming.id, {
        createdAt: ago(5 * HOUR),
        onAirAt: ago(5 * HOUR),
        state: 'live',
        liveSince: ago(5 * HOUR),
        cameraSeenAt: ago(2_000),
      });
      const quietHour = await link('quiet_hour');
      await setLink(quietHour.id, {
        createdAt: ago(3 * HOUR),
        onAirAt: ago(3 * HOUR),
        directorSeenAt: ago(70 * MIN),
      });
      expect(await usable(scoring.token)).toBe(true);
      expect(await usable(filming.token)).toBe(true);
      expect(await usable(quietHour.token)).toBe(true);
    });
  });

  // ------------------------------------------------------------- the sweep

  it('the every-minute sweep ends the links left behind, with the time they were last heard from', async () => {
    // Start from no open links (the tests above leave some).
    await t.db
      .update(liveCameras)
      .set({ state: 'ended' })
      .where(ne(liveCameras.state, 'ended'));
    stopped.length = 0;

    // Stopped before this change, but the camera page was gone, so it stayed
    // live. The studio noted when it stopped sending.
    const stuck = await link('stuck');
    const stuckSentAt = ago(3 * 24 * HOUR - 22 * MIN);
    await setLink(stuck.id, {
      createdAt: ago(3 * 24 * HOUR),
      state: 'live',
      liveSince: ago(3 * 24 * HOUR),
      cameraSeenAt: ago(3 * 24 * HOUR - 20 * MIN),
      stopRequested: true,
      studio: {
        output: 'idle',
        note: 'Link ended',
        at: stuckSentAt.toISOString(),
      },
    });
    // The match ended: the link stops a minute after the result. Its camera
    // is gone in one, still there in the other.
    const resultGone = await link('result_gone');
    const goneEndAt = ago(4 * MIN);
    await setLink(resultGone.id, {
      createdAt: ago(2 * HOUR),
      state: 'live',
      liveSince: ago(2 * HOUR),
      cameraSeenAt: ago(6 * MIN),
      endAt: goneEndAt,
    });
    const resultThere = await link('result_there');
    await setLink(resultThere.id, {
      createdAt: ago(2 * HOUR),
      state: 'live',
      liveSince: ago(2 * HOUR),
      cameraSeenAt: ago(30_000),
      endAt: ago(10_000),
    });
    // A live nobody was at, though the studio kept sending it.
    const left = await link('left_again');
    const studioAt = ago(5_000);
    await setLink(left.id, {
      createdAt: ago(5 * HOUR),
      liveSince: ago(5 * HOUR),
      cameraSeenAt: ago(3 * HOUR),
      directorSeenAt: ago(150 * MIN),
      studio: { output: 'sending', at: studioAt.toISOString() },
    });
    // Junk in the notes doesn't stop the sweep.
    const junk = await link('junk');
    const junkSeen = ago(3 * HOUR);
    await setLink(junk.id, {
      createdAt: ago(4 * HOUR),
      cameraSeenAt: junkSeen,
      studio: { at: 'soon' },
      relay: { at: 5 },
    });
    // Lives still going.
    const scoring = await link('scoring_on');
    await setLink(scoring.id, {
      createdAt: ago(5 * HOUR),
      directorSeenAt: ago(20_000),
    });
    const filming = await link('filming_on');
    await setLink(filming.id, {
      createdAt: ago(5 * HOUR),
      state: 'live',
      liveSince: ago(5 * HOUR),
      cameraSeenAt: ago(2_000),
    });
    const fresh = await link('just_made');

    expect(await t.get(StaleLinksService).run()).toBe(4);

    const s = await row(stuck.id);
    expect(s.state).toBe('ended');
    expect(near(s.endedAt, stuckSentAt, 5)).toBe(true);
    const g = await row(resultGone.id);
    expect(g.state).toBe('ended');
    expect(g.endedAt).toEqual(goneEndAt);
    const l = await row(left.id);
    expect(l.state).toBe('ended');
    expect(near(l.endedAt, studioAt, 5)).toBe(true);
    const j = await row(junk.id);
    expect(j.state).toBe('ended');
    expect(j.endedAt).toEqual(junkSeen);

    await t.settle();
    expect(stopped).toHaveLength(4);
    expect(stopped).toEqual(
      expect.arrayContaining(
        [stuck.id, resultGone.id, left.id, junk.id].map((cameraId) => ({
          cameraId,
          clubId,
          reason: 'stale',
        })),
      ),
    );

    // A camera still there is left to end the link itself: told to stop,
    // it reports ended, and that ends the link.
    expect((await row(resultThere.id)).state).toBe('live');
    expect(await report(resultThere.token, 'live')).toMatchObject({
      state: 'ok',
      stop: true,
    });
    expect(await report(resultThere.token, 'ended')).toMatchObject({
      state: 'ok',
    });
    expect((await row(resultThere.id)).state).toBe('ended');

    // Lives still going are left alone.
    expect((await row(scoring.id)).state).toBe('waiting');
    expect((await row(filming.id)).state).toBe('live');
    expect((await row(fresh.id)).state).toBe('waiting');

    expect(await t.get(StaleLinksService).run()).toBe(0);
    await makeLive(t);
    expect(await t.get(LiveJobs).endStaleLinks()).toBe(true);
    expect(
      await t.db
        .select({ id: liveCameras.id })
        .from(liveCameras)
        .where(
          and(eq(liveCameras.clubId, clubId), ne(liveCameras.state, 'ended')),
        ),
    ).toHaveLength(3);
  });
});
