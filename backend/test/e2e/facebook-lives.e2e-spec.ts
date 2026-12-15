import { randomUUID } from 'node:crypto';
import { and, eq } from 'drizzle-orm';
import {
  fbConfig,
  fbExtraLives,
  fbJobs,
  fbLiveComments,
  fbLives,
  fbPages,
  fbPhoneLives,
  liveCameras,
  liveDestinations,
  notifications,
  relayConfig,
} from '../../src/database/schema/index.js';
import { DomainEvents } from '../../src/infra/events/domain-events.service.js';
import { FbJobs } from '../../src/modules/facebook/fb-jobs.service.js';
import { CamerasService } from '../../src/modules/live/cameras.service.js';
import {
  type GraphAnswer,
  GraphClient,
} from '../../src/modules/facebook/graph.client.js';
import { addMember, createClub, createUser } from '../support/factories.js';
import {
  createTestApp,
  TEST_RELAY_SECRET,
  type TestApp,
} from '../support/test-app.js';

// ------------------------------------------------- a scripted Graph API

interface GraphCall {
  base: string;
  method: 'GET' | 'POST';
  path: string;
  params: Record<string, unknown>;
}
type Reply = Partial<GraphAnswer> | ((c: GraphCall) => Partial<GraphAnswer>);

/** Records every Graph call; answers from the newest matching route, else `200 {}`. */
class FakeGraph {
  calls: GraphCall[] = [];
  private routes: {
    method: string;
    path: string | RegExp;
    reply: Reply;
    times: number;
  }[] = [];

  on(method: 'GET' | 'POST', path: string | RegExp, reply: Reply, times = 1e9) {
    this.routes.push({ method, path, reply, times });
    return this;
  }

  reset() {
    this.calls = [];
    this.routes = [];
  }

  request(
    base: string,
    method: 'GET' | 'POST',
    path: string,
    params: Record<string, unknown>,
  ): Promise<GraphAnswer> {
    const c = { base, method, path, params };
    this.calls.push(c);
    for (let i = this.routes.length - 1; i >= 0; i--) {
      const r = this.routes[i]!;
      const hit =
        r.method === method &&
        r.times > 0 &&
        (typeof r.path === 'string' ? r.path === path : r.path.test(path));
      if (!hit) continue;
      r.times--;
      const a = typeof r.reply === 'function' ? r.reply(c) : r.reply;
      return Promise.resolve({
        status: a.status ?? 200,
        body: a.body ?? {},
        usage: a.usage ?? null,
      });
    }
    return Promise.resolve({ status: 200, body: {}, usage: null });
  }
}

const made = (id: string) => ({
  body: { id, secure_stream_url: `rtmps://fb.test/${id}` },
});

describe('facebook lives (relay targets, report, queue, accounts service, jobs)', () => {
  let t: TestApp;
  const fb = new FakeGraph();
  let n = 0;
  const uniq = () => `${Date.now()}${++n}`;

  const relay = (path: string) =>
    t.http.post(`/v1/relay${path}`).set('x-relay-secret', TEST_RELAY_SECRET);

  async function proClub(plan: 'pro' | 'free' = 'pro') {
    const owner = await createUser(t);
    const club = await createClub(t, owner, { plan, name: `Club ${uniq()}` });
    return { owner, club };
  }

  /** A connected page (or profile) and its stream destination. */
  async function connect(
    clubId: string,
    opts: {
      kind?: 'page' | 'profile';
      audience?: 'public' | 'friends' | 'only_me';
      token?: string | null;
    } = {},
  ) {
    const pageId = `p${uniq()}`;
    if (opts.token !== null)
      await t.db.insert(fbPages).values({
        clubId,
        pageId,
        token: opts.token ?? `tok-${pageId}`,
        kind: opts.kind ?? 'page',
      });
    const [d] = await t.db
      .insert(liveDestinations)
      .values({
        id: randomUUID(),
        clubId,
        name: `Page ${pageId}`,
        kind: opts.kind ?? 'page',
        streamKey: '',
        fbPageId: pageId,
        audience: opts.audience ?? 'public',
      })
      .returning();
    return { pageId, dest: d!.id, token: opts.token ?? `tok-${pageId}` };
  }

  async function streamKeyDest(clubId: string, key: string) {
    const [d] = await t.db
      .insert(liveDestinations)
      .values({ id: randomUUID(), clubId, name: 'Key', streamKey: key })
      .returning();
    return d!.id;
  }

  async function camera(
    clubId: string,
    destinationId: string | null,
    extra: Partial<typeof liveCameras.$inferInsert> = {},
  ) {
    const [c] = await t.db
      .insert(liveCameras)
      .values({
        clubId,
        matchId: `m${uniq()}`,
        destinationId,
        title: 'Lions v Tigers',
        subtitle: 'T20 final',
        state: 'live',
        ...extra,
      })
      .returning();
    return c!;
  }

  const cam = async (id: string) =>
    (await t.db.select().from(liveCameras).where(eq(liveCameras.id, id)))[0]!;
  const live = async (cameraId: string) =>
    (
      await t.db.select().from(fbLives).where(eq(fbLives.cameraId, cameraId))
    )[0];
  const ago = (ms: number) => new Date(Date.now() - ms);

  beforeAll(async () => {
    t = await createTestApp({
      configure: (b) => b.overrideProvider(GraphClient).useValue(fb),
    });
  });
  afterAll(() => t.close());
  beforeEach(async () => {
    fb.reset();
    // Each test starts with the accounts service off and no busy Facebook.
    await t.db
      .update(relayConfig)
      .set({ accountsSeenAt: null, studio: false })
      .where(eq(relayConfig.id, 1));
    await t.db
      .update(fbConfig)
      .set({ usage: null, usageAt: null, busyUntil: null })
      .where(eq(fbConfig.id, 1));
  });

  // ------------------------------------------------------------ access

  it('refuses relay calls without the relay secret, or with a wrong one', async () => {
    await t.http
      .post('/v1/relay/facebook/target')
      .send({ token: 'X' })
      .expect(401);
    const res = await t.http
      .post('/v1/relay/facebook/targets')
      .set('x-relay-secret', 'wrong')
      .send({ token: 'X' })
      .expect(401);
    expect(res.body.code).toBe('SERVICE_UNAUTHORIZED');
    await t.http.post('/v1/relay/accounts/claim').send({}).expect(401);
    await t.http
      .post('/v1/relay/accounts/jobs/1/done')
      .set('x-relay-secret', 'nope')
      .send({ status: 200, body: {} })
      .expect(401);
    await t.http
      .post('/v1/relay/facebook/report')
      .send({ token: 'X', state: 'idle' })
      .expect(401);
  });

  // ---------------------------------------------------- relay_target

  it("makes the camera's live video on its page and hands back the stream address (legacy relay_target / live_target)", async () => {
    const { club } = await proClub();
    const p = await connect(club.id);
    const c = await camera(club.id, p.dest);
    fb.on('POST', `${p.pageId}/live_videos`, made('v1'));

    const res = await relay('/facebook/target')
      .send({ token: ` ${c.token.toLowerCase()} ` })
      .expect(200);
    expect(res.body).toEqual({ url: 'rtmps://fb.test/v1' });
    expect(fb.calls).toHaveLength(1);
    expect(fb.calls[0]).toMatchObject({
      base: 'https://graph.facebook.com/v26.0',
      method: 'POST',
      path: `${p.pageId}/live_videos`,
      params: {
        status: 'LIVE_NOW',
        title: 'Lions v Tigers',
        description: `T20 final · ${club.name}`,
        access_token: p.token,
      },
    });
    expect(await live(c.id)).toMatchObject({
      pageId: p.pageId,
      liveId: 'v1',
      streamUrl: 'rtmps://fb.test/v1',
      endedAt: null,
      error: null,
    });
    const lives = (await cam(c.id)).lives as Record<string, any>;
    expect(lives[p.dest]).toMatchObject({ state: 'made' });
    expect(lives[p.dest].since).toBeTruthy();

    // Checked less than 90 s ago: no call to Facebook.
    await relay('/facebook/target')
      .send({ token: c.token })
      .expect(200, { url: 'rtmps://fb.test/v1' });
    expect(fb.calls).toHaveLength(1);
  });

  it('checks the video after 90 s, keeps the address while Facebook takes it, and makes a new one once Facebook ended it', async () => {
    const { club } = await proClub();
    const p = await connect(club.id);
    const c = await camera(club.id, p.dest);
    fb.on('POST', `${p.pageId}/live_videos`, made('v1'), 1);
    await relay('/facebook/target').send({ token: c.token }).expect(200);

    await t.db
      .update(fbLives)
      .set({ checkedAt: ago(2 * 60_000) })
      .where(eq(fbLives.cameraId, c.id));
    fb.on('GET', 'v1', {
      body: { status: 'LIVE', secure_stream_url: 'rtmps://fb.test/v1b' },
    });
    await relay('/facebook/target')
      .send({ token: c.token })
      .expect(200, { url: 'rtmps://fb.test/v1b' });
    expect(fb.calls.at(-1)).toMatchObject({
      method: 'GET',
      path: 'v1',
      params: { fields: 'status,secure_stream_url' },
    });

    // Facebook ended it (the camera was away too long): a new video.
    await t.db
      .update(fbLives)
      .set({ checkedAt: ago(2 * 60_000) })
      .where(eq(fbLives.cameraId, c.id));
    fb.on('GET', 'v1', { body: { status: 'VOD' } });
    fb.on('POST', `${p.pageId}/live_videos`, made('v2'));
    await relay('/facebook/target')
      .send({ token: c.token })
      .expect(200, { url: 'rtmps://fb.test/v2' });
    expect(await live(c.id)).toMatchObject({ liveId: 'v2', endedAt: null });
  });

  it("notes Facebook's refusal on the camera and its place, records the check, and waits 30 s before asking again", async () => {
    const { club } = await proClub();
    const p = await connect(club.id);
    await t.db
      .update(liveDestinations)
      .set({ followers: 42 })
      .where(eq(liveDestinations.id, p.dest));
    const c = await camera(club.id, p.dest);
    fb.on('POST', `${p.pageId}/live_videos`, {
      status: 400,
      body: {
        error: {
          code: 100,
          error_subcode: 1363144,
          message: 'Your Page needs at least 100 followers to go live.',
        },
      },
    });

    await relay('/facebook/target')
      .send({ token: c.token })
      .expect(200, { url: null });
    const l = await live(c.id);
    expect(l?.error).toBe('Your Page needs at least 100 followers to go live.');
    expect(l?.errorAt).toBeInstanceOf(Date);
    const lives = (await cam(c.id)).lives as Record<string, any>;
    expect(lives[p.dest]).toMatchObject({
      state: 'failed',
      error: 'Your Page needs at least 100 followers to go live.',
      reason: 'followers',
    });
    const [d] = await t.db
      .select()
      .from(liveDestinations)
      .where(eq(liveDestinations.id, p.dest));
    expect(d!.liveCheck).toMatchObject({
      ok: false,
      reason: 'followers',
      n: 42,
    });

    // Asked a moment ago: no new call.
    await relay('/facebook/target').send({ token: c.token }).expect(200);
    expect(fb.calls).toHaveLength(1);
    // 30 s later it asks again.
    await t.db
      .update(fbLives)
      .set({ errorAt: ago(31_000) })
      .where(eq(fbLives.cameraId, c.id));
    await relay('/facebook/target').send({ token: c.token }).expect(200);
    expect(fb.calls).toHaveLength(2);
  });

  it("waits 2, 4, 8 then 15 minutes after Facebook's request limits, and says so to the scorer", async () => {
    const { club } = await proClub();
    const p = await connect(club.id);
    const c = await camera(club.id, p.dest);
    fb.on('POST', `${p.pageId}/live_videos`, {
      status: 400,
      body: {
        error: { code: 4, message: 'Application request limit reached' },
      },
    });

    await relay('/facebook/target')
      .send({ token: c.token })
      .expect(200, { url: null });
    expect(await live(c.id)).toMatchObject({
      error: '(#4) Application request limit reached',
      busyCount: 1,
    });
    const lives = (await cam(c.id)).lives as Record<string, any>;
    expect(lives[p.dest].error).toBe(
      'Facebook is busy (too many requests). Trying again in 2 min. Your website live keeps going.',
    );
    // Facebook said busy: the whole app holds back for 5 minutes.
    const [cfg] = await t.db.select().from(fbConfig);
    expect(cfg!.busyUntil!.getTime()).toBeGreaterThan(Date.now());

    await t.db
      .update(fbLives)
      .set({ errorAt: ago(90_000) })
      .where(eq(fbLives.cameraId, c.id));
    await relay('/facebook/target').send({ token: c.token }).expect(200);
    expect(fb.calls).toHaveLength(1);
    await t.db
      .update(fbLives)
      .set({ errorAt: ago(121_000) })
      .where(eq(fbLives.cameraId, c.id));
    await relay('/facebook/target').send({ token: c.token }).expect(200);
    expect(fb.calls).toHaveLength(2);
    expect((await live(c.id))?.busyCount).toBe(2);
    expect(
      ((await cam(c.id)).lives as Record<string, any>)[p.dest].error,
    ).toContain('Trying again in 4 min');
  });

  it("marks the place failed when the camera's page isn't connected any more", async () => {
    const { club } = await proClub();
    const p = await connect(club.id, { token: null });
    const c = await camera(club.id, p.dest);
    await relay('/facebook/target')
      .send({ token: c.token })
      .expect(200, { url: null });
    expect(fb.calls).toHaveLength(0);
    expect((await live(c.id))?.error).toBe(
      "The Facebook page isn't connected any more. Connect it again in More › Facebook live.",
    );
    expect(
      ((await cam(c.id)).lives as Record<string, any>)[p.dest],
    ).toMatchObject({ state: 'failed' });
  });

  it("sets a profile's privacy again after making its video, and keeps what Facebook made of Public", async () => {
    const { club } = await proClub();
    const p = await connect(club.id, { kind: 'profile', audience: 'public' });
    const c = await camera(club.id, p.dest);
    fb.on('POST', `${p.pageId}/live_videos`, made('pv1'));
    fb.on('GET', 'pv1', {
      body: { video: { privacy: { value: 'ALL_FRIENDS' } } },
    });

    await relay('/facebook/target')
      .send({ token: c.token })
      .expect(200, { url: 'rtmps://fb.test/pv1' });
    expect(fb.calls.map((x) => [x.method, x.path])).toEqual([
      ['POST', `${p.pageId}/live_videos`],
      ['POST', 'pv1'],
      ['GET', 'pv1'],
    ]);
    expect(fb.calls[0]!.params.privacy).toBe('{"value":"EVERYONE"}');
    expect(fb.calls[1]!.params).toMatchObject({
      privacy: '{"value":"EVERYONE"}',
    });
    expect(fb.calls[2]!.params).toMatchObject({ fields: 'video{privacy}' });
    const [d] = await t.db
      .select()
      .from(liveDestinations)
      .where(eq(liveDestinations.id, p.dest));
    expect(d!.cap).toBe('friends');
  });

  it('asks for an unpublished video on a page whose audience is only me', async () => {
    const { club } = await proClub();
    const p = await connect(club.id, { audience: 'only_me' });
    const c = await camera(club.id, p.dest, {
      title: '',
      post: { text: '  Watch us live  ' },
    });
    fb.on('POST', `${p.pageId}/live_videos`, made('u1'));
    await relay('/facebook/target').send({ token: c.token }).expect(200);
    expect(fb.calls[0]!.params).toMatchObject({
      status: 'UNPUBLISHED',
      title: 'Cricket live',
      description: 'Watch us live',
    });
  });

  it('sends stream-key destinations to their address (rtmp as given, else Facebook)', async () => {
    const { club } = await proClub();
    const k1 = await streamKeyDest(club.id, ' FB-123-abc ');
    const k2 = await streamKeyDest(club.id, 'rtmp://yt.test/live/key');
    const c1 = await camera(club.id, k1);
    const c2 = await camera(club.id, k2);
    const c3 = await camera(club.id, null);
    await relay('/facebook/target').send({ token: c1.token }).expect(200, {
      url: 'rtmps://live-api-s.facebook.com:443/rtmp/FB-123-abc',
    });
    await relay('/facebook/target')
      .send({ token: c2.token })
      .expect(200, { url: 'rtmp://yt.test/live/key' });
    await relay('/facebook/target')
      .send({ token: c3.token })
      .expect(200, { url: null });
    await relay('/facebook/targets')
      .send({ token: c2.token })
      .expect(200, [{ dest: k2, url: 'rtmp://yt.test/live/key', main: true }]);
    expect(fb.calls).toHaveLength(0);
  });

  it('gives nothing for a camera that is done, stopped, unknown, or whose club has no live streaming', async () => {
    const { club } = await proClub();
    const k = await streamKeyDest(club.id, 'rtmp://x/y');
    const ended = await camera(club.id, k, { state: 'ended' });
    const stopped = await camera(club.id, k, { stopRequested: true });
    const old = await camera(club.id, k, {
      createdAt: ago(2 * 86_400_000),
      cameraSeenAt: ago(25 * 3_600_000),
    });
    for (const c of [ended, stopped, old]) {
      await relay('/facebook/target')
        .send({ token: c.token })
        .expect(200, { url: null });
      await relay('/facebook/targets').send({ token: c.token }).expect(200, []);
    }
    await relay('/facebook/target')
      .send({ token: 'NOPE' })
      .expect(200, { url: null });

    const free = await proClub('free');
    const fk = await streamKeyDest(free.club.id, 'rtmp://x/free');
    const off = await camera(free.club.id, fk);
    await relay('/facebook/target')
      .send({ token: off.token })
      .expect(200, { url: null });
    // A live that started less than 6 hours ago keeps going after the plan ends.
    const going = await camera(free.club.id, fk, {
      liveSince: ago(3_600_000),
    });
    await relay('/facebook/target')
      .send({ token: going.token })
      .expect(200, { url: 'rtmp://x/free' });
  });

  // ---------------------------------------------------- relay_targets

  it("lists every place: the main one first, then the camera's other Facebook places in order (legacy relay_targets / extra_target)", async () => {
    const { club } = await proClub();
    const a = await connect(club.id);
    const b = await connect(club.id);
    const gone = await connect(club.id, { token: null });
    const key = await streamKeyDest(club.id, 'some-key');
    const c = await camera(club.id, a.dest, {
      extraDestinations: [b.dest, key],
    });
    fb.on('POST', `${a.pageId}/live_videos`, made('va'));
    fb.on('POST', `${b.pageId}/live_videos`, made('vb'));

    const res = await relay('/facebook/targets')
      .send({ token: c.token })
      .expect(200);
    expect(res.body).toEqual([
      { dest: a.dest, url: 'rtmps://fb.test/va', main: true },
      { dest: b.dest, url: 'rtmps://fb.test/vb', main: false },
    ]);
    const [e] = await t.db
      .select()
      .from(fbExtraLives)
      .where(eq(fbExtraLives.cameraId, c.id));
    expect(e).toMatchObject({
      pageId: b.pageId,
      destinationId: b.dest,
      liveId: 'vb',
      streamUrl: 'rtmps://fb.test/vb',
    });
    // Checked a moment ago: the same list without calls.
    const before = fb.calls.length;
    await relay('/facebook/targets').send({ token: c.token }).expect(200);
    expect(fb.calls.length).toBe(before);

    // An extra page that isn't connected any more is marked failed.
    await t.db
      .update(liveCameras)
      .set({ extraDestinations: [gone.dest] })
      .where(eq(liveCameras.id, c.id));
    await relay('/facebook/targets')
      .send({ token: c.token })
      .expect(200, [{ dest: a.dest, url: 'rtmps://fb.test/va', main: true }]);
    const lives = (await cam(c.id)).lives as Record<string, any>;
    expect(lives[gone.dest]).toMatchObject({
      state: 'failed',
      error:
        "This page isn't connected any more. Connect it again in More › Facebook live.",
    });
  });

  it("waits 10 minutes before asking again for an extra page that can't go live yet", async () => {
    const { club } = await proClub();
    const a = await connect(club.id);
    const b = await connect(club.id);
    const c = await camera(club.id, a.dest, { extraDestinations: [b.dest] });
    fb.on('POST', `${a.pageId}/live_videos`, made('ma'));
    fb.on('POST', `${b.pageId}/live_videos`, {
      status: 400,
      body: {
        error: {
          code: 100,
          message: 'The page must be at least 60 days old to go live',
        },
      },
    });
    await relay('/facebook/targets').send({ token: c.token }).expect(200);
    const [e] = await t.db
      .select()
      .from(fbExtraLives)
      .where(eq(fbExtraLives.cameraId, c.id));
    expect(e).toMatchObject({ errorKind: 'eligibility', liveId: null });
    expect(
      ((await cam(c.id)).lives as Record<string, any>)[b.dest],
    ).toMatchObject({ state: 'failed', reason: 'age' });

    await t.db
      .update(fbExtraLives)
      .set({ errorAt: ago(5 * 60_000) })
      .where(eq(fbExtraLives.cameraId, c.id));
    const before = fb.calls.length;
    await relay('/facebook/targets').send({ token: c.token }).expect(200);
    expect(
      fb.calls.slice(before).filter((x) => x.path.startsWith(b.pageId)),
    ).toHaveLength(0);
    await t.db
      .update(fbExtraLives)
      .set({ errorAt: ago(11 * 60_000) })
      .where(eq(fbExtraLives.cameraId, c.id));
    await relay('/facebook/targets').send({ token: c.token }).expect(200);
    expect(
      fb.calls.slice(before).filter((x) => x.path.startsWith(b.pageId)),
    ).toHaveLength(1);
  });

  // ----------------------------------------------------- relay_report

  it('report sending clears the error and puts the lives on air: their links and the first comment, once (legacy relay_report / on_air)', async () => {
    const { club } = await proClub();
    const p = await connect(club.id);
    const c = await camera(club.id, p.dest, {
      post: { comment: ' Welcome to the final! ' },
    });
    fb.on('POST', `${p.pageId}/live_videos`, made('air1'));
    await relay('/facebook/target').send({ token: c.token }).expect(200);
    await t.db
      .update(fbLives)
      .set({ error: 'old', errorAt: new Date() })
      .where(eq(fbLives.cameraId, c.id));
    fb.calls = [];
    fb.on('GET', 'air1', { body: { permalink_url: '/club/videos/123' } });
    fb.on('POST', 'air1/comments', { body: { id: 'cm1' } });

    await relay('/facebook/report')
      .send({ token: c.token, state: 'sending', note: 'ok' })
      .expect(204);
    expect(fb.calls.map((x) => [x.method, x.path, x.params])).toEqual([
      ['GET', 'air1', { fields: 'permalink_url', access_token: p.token }],
      [
        'POST',
        'air1/comments',
        { message: 'Welcome to the final!', access_token: p.token },
      ],
    ]);
    const after = await cam(c.id);
    expect(after.relay).toMatchObject({ state: 'sending', note: 'ok' });
    expect((after.lives as Record<string, any>)[p.dest].url).toBe(
      'https://www.facebook.com/club/videos/123',
    );
    expect(await live(c.id)).toMatchObject({
      error: null,
      errorAt: null,
      permalink: 'https://www.facebook.com/club/videos/123',
      commentId: 'cm1',
    });
    const [comment] = await t.db
      .select()
      .from(fbLiveComments)
      .where(eq(fbLiveComments.cameraId, c.id));
    expect(comment).toMatchObject({
      id: 'cm1',
      mine: true,
      name: club.name,
      message: 'Welcome to the final!',
    });

    await relay('/facebook/report')
      .send({ token: c.token, state: 'sending' })
      .expect(204);
    expect(fb.calls).toHaveLength(2);
  });

  it("report retrying shows Facebook's reason from the last 2 minutes; a bad state is refused; an unknown camera is ignored", async () => {
    const { club } = await proClub();
    const p = await connect(club.id);
    const c = await camera(club.id, p.dest);
    fb.on('POST', `${p.pageId}/live_videos`, {
      status: 400,
      body: { error: { code: 190, message: 'Session expired' } },
    });
    await relay('/facebook/target').send({ token: c.token }).expect(200);
    await relay('/facebook/report')
      .send({ token: c.token, state: 'retrying', note: 'rtmp failed' })
      .expect(204);
    expect((await cam(c.id)).relay).toMatchObject({
      state: 'retrying',
      note: 'The Facebook login has expired. Connect it again in More › Facebook live.',
    });
    const res = await relay('/facebook/report')
      .send({ token: c.token, state: 'bogus' })
      .expect(400);
    expect(res.body.code).toBe('BAD_STATE');
    await relay('/facebook/report')
      .send({ token: 'NOPE', state: 'idle' })
      .expect(204);
  });

  it('report idle ends the Facebook lives of a camera that is done, and leaves a usable one alone', async () => {
    const { club } = await proClub();
    const a = await connect(club.id);
    const b = await connect(club.id);
    const c = await camera(club.id, a.dest, { extraDestinations: [b.dest] });
    fb.on('POST', `${a.pageId}/live_videos`, made('ia'));
    fb.on('POST', `${b.pageId}/live_videos`, made('ib'));
    await relay('/facebook/targets').send({ token: c.token }).expect(200);
    fb.calls = [];

    await relay('/facebook/report')
      .send({ token: c.token, state: 'idle' })
      .expect(204);
    expect(fb.calls).toHaveLength(0);

    await t.db
      .update(liveCameras)
      .set({ state: 'ended' })
      .where(eq(liveCameras.id, c.id));
    await relay('/facebook/report')
      .send({ token: c.token, state: 'idle' })
      .expect(204);
    expect(
      fb.calls.map((x) => [x.method, x.path, x.params.end_live_video]),
    ).toEqual([
      ['POST', 'ib', 'true'],
      ['POST', 'ia', 'true'],
    ]);
    expect((await live(c.id))?.endedAt).toBeInstanceOf(Date);
    const lives = (await cam(c.id)).lives as Record<string, any>;
    expect(lives[a.dest].ended).toBeTruthy();
    expect(lives[b.dest].ended).toBeTruthy();
  });

  // ------------------------------------- the accounts service's queue

  it('queues the calls while the accounts service runs, once per key, and finishes them with its answers (legacy call, accounts_claim, accounts_done, finish)', async () => {
    const { club } = await proClub();
    const p = await connect(club.id);
    const c = await camera(club.id, p.dest);
    await t.db
      .update(relayConfig)
      .set({ accountsSeenAt: new Date() })
      .where(eq(relayConfig.id, 1));

    await relay('/facebook/target')
      .send({ token: c.token })
      .expect(200, { url: null });
    await relay('/facebook/target')
      .send({ token: c.token })
      .expect(200, { url: null });
    expect(fb.calls).toHaveLength(0);
    const jobs = await t.db
      .select()
      .from(fbJobs)
      .where(eq(fbJobs.key, `make:${c.id}`));
    expect(jobs).toHaveLength(1);
    expect(jobs[0]).toMatchObject({
      state: 'queued',
      method: 'POST',
      path: `${p.pageId}/live_videos`,
      after: 'live_made',
      clubId: club.id,
      pageId: p.pageId,
    });
    expect(jobs[0]!.params).not.toHaveProperty('access_token');

    const claim = await relay('/accounts/claim').send({ max: 50 }).expect(200);
    expect(claim.body.graph).toBe('https://graph.facebook.com/v26.0');
    const job = claim.body.jobs.find(
      (j: { id: number }) => j.id === Number(jobs[0]!.id),
    );
    expect(job).toMatchObject({
      method: 'POST',
      path: `${p.pageId}/live_videos`,
      params: { status: 'LIVE_NOW', access_token: p.token },
    });
    const [running] = await t.db
      .select()
      .from(fbJobs)
      .where(eq(fbJobs.id, jobs[0]!.id));
    expect(running).toMatchObject({ state: 'running', attempts: 1 });
    expect(
      (await t.db.select().from(relayConfig))[0]!.accountsSeenAt,
    ).toBeInstanceOf(Date);

    await relay(`/accounts/jobs/${job.id}/done`)
      .send({
        status: 200,
        body: { id: 'q1', secure_stream_url: 'rtmps://fb.test/q1' },
        usage: { app: { call_count: 30, total_time: 12 } },
      })
      .expect(204);
    const [done] = await t.db
      .select()
      .from(fbJobs)
      .where(eq(fbJobs.id, jobs[0]!.id));
    expect(done).toMatchObject({ state: 'done', status: 200 });
    expect(await live(c.id)).toMatchObject({
      liveId: 'q1',
      streamUrl: 'rtmps://fb.test/q1',
    });
    const [cfg] = await t.db.select().from(fbConfig);
    expect(cfg!.usage).toMatchObject({ app: { call_count: 30 } });
    expect(cfg!.usageAt).toBeInstanceOf(Date);

    // The answer is stored once: a second report changes nothing.
    await relay(`/accounts/jobs/${job.id}/done`)
      .send({ status: 500, body: {} })
      .expect(204);
    expect(
      (await t.db.select().from(fbJobs).where(eq(fbJobs.id, jobs[0]!.id)))[0]!
        .status,
    ).toBe(200);
    await relay('/facebook/target')
      .send({ token: c.token })
      .expect(200, { url: 'rtmps://fb.test/q1' });
  });

  it('finishes a queued call whose page token went as an expired login, gives up after three tries, and notes a step that fails', async () => {
    const { club } = await proClub();
    const p = await connect(club.id);
    const c = await camera(club.id, p.dest);
    await t.db
      .update(relayConfig)
      .set({ accountsSeenAt: new Date() })
      .where(eq(relayConfig.id, 1));
    await relay('/facebook/target').send({ token: c.token }).expect(200);
    await t.db
      .delete(fbPages)
      .where(and(eq(fbPages.clubId, club.id), eq(fbPages.pageId, p.pageId)));

    const [stuck] = await t.db
      .insert(fbJobs)
      .values({
        clubId: club.id,
        pageId: p.pageId,
        method: 'GET',
        path: 'x',
        after: 'live_status',
        ctx: { camera: c.id, live_id: 'none', main: true },
        state: 'running',
        attempts: 3,
        claimedAt: ago(2 * 60_000),
      })
      .returning();
    const [old] = await t.db
      .insert(fbJobs)
      .values({
        clubId: club.id,
        pageId: p.pageId,
        method: 'GET',
        path: 'old',
        state: 'done',
        doneAt: ago(2 * 86_400_000),
      })
      .returning();

    const claim = await relay('/accounts/claim').send({}).expect(200);
    expect(
      claim.body.jobs.filter((j: { path: string }) =>
        [`${p.pageId}/live_videos`, 'x'].includes(j.path),
      ),
    ).toEqual([]);
    const [made] = await t.db
      .select()
      .from(fbJobs)
      .where(eq(fbJobs.key, `make:${c.id}`));
    expect(made).toMatchObject({ state: 'done', status: 400 });
    expect((await live(c.id))?.error).toBe(
      'The Facebook login has expired. Connect it again in More › Facebook live.',
    );
    const [gaveUp] = await t.db
      .select()
      .from(fbJobs)
      .where(eq(fbJobs.id, stuck!.id));
    expect(gaveUp).toMatchObject({
      state: 'done',
      status: 0,
      body: { error: { message: "Facebook didn't answer" } },
    });
    expect(
      await t.db.select().from(fbJobs).where(eq(fbJobs.id, old!.id)),
    ).toHaveLength(0);

    // A step that fails is noted on the job and never undoes the answer.
    const [bad] = await t.db
      .insert(fbJobs)
      .values({
        clubId: club.id,
        pageId: p.pageId,
        method: 'GET',
        path: 'y',
        after: 'nope',
        state: 'running',
        attempts: 1,
        claimedAt: new Date(),
      })
      .returning();
    await relay(`/accounts/jobs/${bad!.id}/done`)
      .send({ status: 200, body: { ok: true } })
      .expect(204);
    const [noted] = await t.db
      .select()
      .from(fbJobs)
      .where(eq(fbJobs.id, bad!.id));
    expect(noted).toMatchObject({
      state: 'done',
      status: 200,
      note: 'bad handler nope',
    });
  });

  it("doesn't end the video on a busy answer to the queued status check: the relay carries on and the app waits; a service unheard for 30 s counts as down", async () => {
    const { club } = await proClub();
    const p = await connect(club.id);
    const c = await camera(club.id, p.dest);
    fb.on('POST', `${p.pageId}/live_videos`, made('bz1'));
    await relay('/facebook/target').send({ token: c.token }).expect(200);
    await t.db
      .update(fbLives)
      .set({ checkedAt: ago(2 * 60_000) })
      .where(eq(fbLives.cameraId, c.id));
    await t.db
      .update(relayConfig)
      .set({ accountsSeenAt: new Date() })
      .where(eq(relayConfig.id, 1));

    // The check is queued; meanwhile the relay keeps sending where it was.
    await relay('/facebook/target')
      .send({ token: c.token })
      .expect(200, { url: 'rtmps://fb.test/bz1' });
    const claim = await relay('/accounts/claim').send({ max: 50 }).expect(200);
    const job = claim.body.jobs.find((j: { path: string }) => j.path === 'bz1');
    expect(job.params).toEqual({
      fields: 'status,secure_stream_url',
      access_token: p.token,
    });
    await relay(`/accounts/jobs/${job.id}/done`)
      .send({ status: 400, body: { error: { code: 4, message: 'busy' } } })
      .expect(204);
    const l = await live(c.id);
    expect(l?.endedAt).toBeNull();
    expect(l!.checkedAt!.getTime()).toBeGreaterThan(Date.now() - 5_000);
    await relay('/facebook/target')
      .send({ token: c.token })
      .expect(200, { url: 'rtmps://fb.test/bz1' });
    const [cfg] = await t.db.select().from(fbConfig);
    expect(cfg!.busyUntil!.getTime()).toBeGreaterThan(Date.now());

    // Not heard from for a minute: calls are made straight away again.
    await t.db
      .update(fbConfig)
      .set({ busyUntil: null })
      .where(eq(fbConfig.id, 1));
    await t.db
      .update(relayConfig)
      .set({ accountsSeenAt: ago(60_000) })
      .where(eq(relayConfig.id, 1));
    await t.db
      .update(fbLives)
      .set({ checkedAt: ago(2 * 60_000) })
      .where(eq(fbLives.cameraId, c.id));
    fb.on('GET', 'bz1', { body: { status: 'LIVE' } });
    const before = fb.calls.length;
    await relay('/facebook/target')
      .send({ token: c.token })
      .expect(200, { url: 'rtmps://fb.test/bz1' });
    expect(fb.calls.slice(before).map((x) => [x.method, x.path])).toEqual([
      ['GET', 'bz1'],
    ]);
  });

  it("keeps Facebook's usage and holds back past three quarters (legacy note_usage / usage_pct)", async () => {
    const { club } = await proClub();
    const p = await connect(club.id);
    const c = await camera(club.id, p.dest);
    fb.on('POST', `${p.pageId}/live_videos`, {
      ...made('us1'),
      usage: {
        app: { call_count: 10 },
        buc: { [p.pageId]: [{ call_count: 80, total_time: 5 }] },
      },
    });
    await relay('/facebook/target').send({ token: c.token }).expect(200);
    const [cfg] = await t.db.select().from(fbConfig);
    expect(cfg!.usage).toMatchObject({
      app: { call_count: 10 },
      buc: { [p.pageId]: [{ call_count: 80 }] },
    });
    // fb_check_live answers what it knew (the made video said ok) while the
    // app is over 75%, without asking Facebook.
    const res = await t.http
      .post(`/v1/facebook/destinations/${p.dest}/check`)
      .set((await ownerOf(club.id)).auth)
      .send({})
      .expect(200);
    expect(res.body).toEqual({ ok: true, at: expect.any(String) });
    expect(fb.calls).toHaveLength(1);
  });

  // keeps a handle on each club's owner for the one HTTP call above
  const owners = new Map<string, Awaited<ReturnType<typeof createUser>>>();
  async function ownerOf(clubId: string) {
    let u = owners.get(clubId);
    if (!u) {
      u = await createUser(t);
      await addMember(t, clubId, 'admin', u);
      owners.set(clubId, u);
    }
    return u;
  }

  // ---------------------------------------------------------- the jobs

  it('the sweep ends the Facebook lives of cameras that are done, and phone lives nothing was sent to (legacy sweep_lives)', async () => {
    const { owner, club } = await proClub();
    const p = await connect(club.id);
    const done = await camera(club.id, p.dest);
    const going = await camera(club.id, p.dest);
    await t.db.insert(fbLives).values([
      { cameraId: done.id, pageId: p.pageId, liveId: 'sw1' },
      { cameraId: going.id, pageId: p.pageId, liveId: 'sw2' },
    ]);
    await t.db
      .update(liveCameras)
      .set({ stopRequested: true })
      .where(eq(liveCameras.id, done.id));
    await t.db.insert(fbPhoneLives).values([
      {
        liveId: `ph-quiet-${uniq()}`,
        clubId: club.id,
        pageId: p.pageId,
        userId: owner.id,
        createdAt: ago(6 * 60_000),
      },
      {
        liveId: `ph-gone-${uniq()}`,
        clubId: club.id,
        pageId: p.pageId,
        userId: owner.id,
        seenAt: ago(31 * 60_000),
      },
      {
        liveId: `ph-fine-${uniq()}`,
        clubId: club.id,
        pageId: p.pageId,
        userId: owner.id,
        seenAt: ago(60_000),
      },
    ]);

    const ended = await t.get(FbJobs).sweepLives();
    expect(ended).toBeGreaterThanOrEqual(3);
    expect(fb.calls.filter((x) => x.path === 'sw1')).toHaveLength(1);
    expect(fb.calls.filter((x) => x.path === 'sw2')).toHaveLength(0);
    expect((await live(done.id))?.endedAt).toBeInstanceOf(Date);
    expect((await live(going.id))?.endedAt).toBeNull();
    const phones = await t.db
      .select()
      .from(fbPhoneLives)
      .where(eq(fbPhoneLives.clubId, club.id));
    for (const ph of phones) {
      if (ph.liveId.startsWith('ph-fine')) expect(ph.endedAt).toBeNull();
      else
        expect(ph).toMatchObject({
          note: 'Nothing was sent to it for a while',
          endedAt: expect.any(Date),
        });
    }
    expect(
      fb.calls.filter((x) => x.path.startsWith('ph-')).map((x) => x.params),
    ).toEqual([
      { end_live_video: 'true', access_token: p.token },
      { end_live_video: 'true', access_token: p.token },
    ]);
    // Nothing left to end.
    fb.calls = [];
    await t.get(FbJobs).sweepLives();
    expect(
      fb.calls.filter((x) => ['sw1', 'sw2'].includes(x.path)),
    ).toHaveLength(0);
  });

  it("the login watch tells owners and admins 7 days and 1 day before a profile's login runs out, and once when it has (legacy login_watch)", async () => {
    const { owner, club } = await proClub();
    const admin = await createUser(t);
    await addMember(t, club.id, 'admin', admin);
    const scorer = await createUser(t);
    await addMember(t, club.id, 'scorer', scorer);
    const now = new Date();
    const at = (days: number) => new Date(now.getTime() + days * 86_400_000);
    await t.db.insert(fbPages).values([
      {
        clubId: club.id,
        pageId: `w7-${uniq()}`,
        token: 't',
        kind: 'profile',
        expiresAt: at(7),
      },
      {
        clubId: club.id,
        pageId: `w1-${uniq()}`,
        token: 't',
        kind: 'profile',
        expiresAt: at(1),
      },
      {
        clubId: club.id,
        pageId: `wx-${uniq()}`,
        token: 't',
        kind: 'profile',
        expiresAt: at(-1),
      },
      {
        clubId: club.id,
        pageId: `w3-${uniq()}`,
        token: 't',
        kind: 'profile',
        expiresAt: at(3),
      },
      {
        clubId: club.id,
        pageId: `wo-${uniq()}`,
        token: 't',
        kind: 'profile',
        expiresAt: at(-5),
      },
      // A page's token doesn't run out.
      {
        clubId: club.id,
        pageId: `wp-${uniq()}`,
        token: 't',
        kind: 'page',
        expiresAt: at(7),
      },
      // No expiry: 60 days after it was connected.
      {
        clubId: club.id,
        pageId: `wc-${uniq()}`,
        token: 't',
        kind: 'profile',
        connectedAt: at(-53),
      },
    ]);

    const jobs = t.get(FbJobs);
    expect(await jobs.loginWatch(now)).toBe(8);
    const titles = async (userId: string) =>
      (
        await t.db
          .select()
          .from(notifications)
          .where(
            and(
              eq(notifications.userId, userId),
              eq(notifications.kind, 'fb_login'),
            ),
          )
      )
        .map((x) => x.title)
        .sort();
    const want = [
      'Facebook login ran out',
      'Facebook login runs out in 7 days',
      'Facebook login runs out in 7 days',
      'Facebook login runs out tomorrow',
    ];
    expect(await titles(owner.id)).toEqual(want);
    expect(await titles(admin.id)).toEqual(want);
    expect(await titles(scorer.id)).toEqual([]);
    const [one] = await t.db
      .select()
      .from(notifications)
      .where(eq(notifications.userId, owner.id));
    expect(one).toMatchObject({ clubId: club.id, link: '' });

    // Once per login.
    expect(await jobs.loginWatch(now)).toBe(0);
  });

  // ------------------------------------------------------ the listeners

  it("forgets a deleted destination's page token, unless the page was connected again (trigger t_forget_fb_page)", async () => {
    const { club } = await proClub();
    const p = await connect(club.id);
    await t.db.delete(liveDestinations).where(eq(liveDestinations.id, p.dest));
    t.get(DomainEvents).emit('live.destination.deleted', {
      destinationId: p.dest,
      clubId: club.id,
      fbPageId: p.pageId,
    });
    await t.settle();
    expect(
      await t.db
        .select()
        .from(fbPages)
        .where(and(eq(fbPages.clubId, club.id), eq(fbPages.pageId, p.pageId))),
    ).toHaveLength(0);

    // Still a destination: the token stays.
    const q = await connect(club.id);
    t.get(DomainEvents).emit('live.destination.deleted', {
      destinationId: randomUUID(),
      clubId: club.id,
      fbPageId: q.pageId,
    });
    t.get(DomainEvents).emit('live.destination.deleted', {
      destinationId: randomUUID(),
      clubId: club.id,
      fbPageId: null,
    });
    await t.settle();
    expect(
      await t.db
        .select()
        .from(fbPages)
        .where(and(eq(fbPages.clubId, club.id), eq(fbPages.pageId, q.pageId))),
    ).toHaveLength(1);
  });

  it("ends a stopped camera's Facebook lives right away (live.camera.stopped)", async () => {
    const { club } = await proClub();
    const p = await connect(club.id);
    const c = await camera(club.id, p.dest);
    fb.on('POST', `${p.pageId}/live_videos`, made('st1'));
    await relay('/facebook/target').send({ token: c.token }).expect(200);
    fb.calls = [];

    // Still usable: nothing ends.
    t.get(DomainEvents).emit('live.camera.stopped', {
      cameraId: c.id,
      clubId: club.id,
      reason: 'test',
    });
    await t.settle();
    expect(fb.calls).toHaveLength(0);

    await t.db
      .update(liveCameras)
      .set({ stopRequested: true })
      .where(eq(liveCameras.id, c.id));
    t.get(DomainEvents).emit('live.camera.stopped', {
      cameraId: c.id,
      clubId: club.id,
      reason: 'stopped',
    });
    await t.settle();
    expect(fb.calls.map((x) => [x.method, x.path, x.params])).toEqual([
      ['POST', 'st1', { end_live_video: 'true', access_token: p.token }],
    ]);
    expect((await live(c.id))?.endedAt).toBeInstanceOf(Date);
  });

  it('ends only the places the scorer took off during the live; the others and the website go on (live.camera.places.removed)', async () => {
    const { club } = await proClub();
    const a = await connect(club.id);
    const b = await connect(club.id);
    const c = await connect(club.id);
    const cm = await camera(club.id, a.dest, {
      extraDestinations: [b.dest, c.dest],
      onAirAt: new Date(),
    });
    fb.on('POST', `${a.pageId}/live_videos`, made('pa'));
    fb.on('POST', `${b.pageId}/live_videos`, made('pb'));
    fb.on('POST', `${c.pageId}/live_videos`, made('pc'));
    await relay('/facebook/targets').send({ token: cm.token }).expect(200);
    fb.calls = [];
    const cams = t.get(CamerasService);
    const ends = () =>
      fb.calls
        .filter((x) => x.params.end_live_video === 'true')
        .map((x) => x.path);

    // Off one extra page: only its video ends.
    await cams.update(club.id, cm.id, { extraDestinations: [c.dest] });
    await t.settle();
    expect(ends()).toEqual(['pb']);
    expect((await live(cm.id))?.endedAt).toBeNull();
    const places = (await cam(cm.id)).lives as Record<string, any>;
    expect(places[b.dest]?.ended).toEqual(expect.any(String));
    expect(places[c.dest]?.ended).toBeUndefined();

    // Facebook off altogether (website only): the rest end.
    fb.calls = [];
    await cams.update(club.id, cm.id, {
      destinationId: null,
      extraDestinations: [],
    });
    await t.settle();
    expect(ends().sort()).toEqual(['pa', 'pc']);
    expect((await live(cm.id))?.endedAt).toBeInstanceOf(Date);
    // The link itself goes on: the website keeps the picture.
    expect((await cam(cm.id)).stopRequested).toBe(false);
  });

  it('a change of places before Go live ends nothing', async () => {
    const { club } = await proClub();
    const a = await connect(club.id);
    const b = await connect(club.id);
    const cm = await camera(club.id, a.dest, { extraDestinations: [b.dest] });
    fb.calls = [];
    await t.get(CamerasService).update(club.id, cm.id, {
      extraDestinations: [],
    });
    await t.settle();
    expect(fb.calls).toHaveLength(0);
  });

  it('ends the new video at once when the link ended while Facebook was making it', async () => {
    const { club } = await proClub();
    const p = await connect(club.id);
    const c = await camera(club.id, p.dest);
    await t.db
      .update(relayConfig)
      .set({ accountsSeenAt: new Date() })
      .where(eq(relayConfig.id, 1));
    await relay('/facebook/target').send({ token: c.token }).expect(200);
    // The scorer stops the link while Facebook is still making the video.
    await t.db
      .update(liveCameras)
      .set({ stopRequested: true })
      .where(eq(liveCameras.id, c.id));
    const claim = await relay('/accounts/claim').send({ max: 50 }).expect(200);
    const job = claim.body.jobs.find(
      (j: { path: string }) => j.path === `${p.pageId}/live_videos`,
    );
    await relay(`/accounts/jobs/${job.id}/done`)
      .send({
        status: 200,
        body: { id: 'late1', secure_stream_url: 'rtmps://fb.test/late1' },
      })
      .expect(204);
    // Queued (the accounts service is on): the end call waits in the queue.
    const [end] = await t.db
      .select()
      .from(fbJobs)
      .where(eq(fbJobs.key, 'end:late1'));
    expect(end).toMatchObject({
      method: 'POST',
      path: 'late1',
      params: { end_live_video: 'true' },
    });
    expect((await live(c.id))?.endedAt).toBeInstanceOf(Date);
  });
});
