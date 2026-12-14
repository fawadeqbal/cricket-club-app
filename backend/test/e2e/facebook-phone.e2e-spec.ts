import { randomUUID } from 'node:crypto';
import { eq, sql } from 'drizzle-orm';
import {
  fbPages,
  fbPhoneLives,
  liveDestinations,
  relayConfig,
} from '../../src/database/schema/index.js';
import {
  type GraphAnswer,
  GraphClient,
} from '../../src/modules/facebook/graph.client.js';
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

describe('facebook phone lives (stream url, phone live, seen, mode, end, stand-ins)', () => {
  let t: TestApp;
  const fb = new FakeGraph();
  let n = 0;
  const uniq = () => `${Date.now()}${++n}`;

  beforeAll(async () => {
    t = await createTestApp({
      configure: (b) => b.overrideProvider(GraphClient).useValue(fb),
    });
  });
  afterAll(() => t.close());
  beforeEach(async () => {
    fb.reset();
    await t.db
      .update(relayConfig)
      .set({ studio: false, accountsSeenAt: null })
      .where(eq(relayConfig.id, 1));
  });

  async function setup(
    opts: {
      plan?: 'pro' | 'free';
      kind?: 'page' | 'profile';
      token?: boolean;
      audience?: 'public' | 'friends' | 'only_me';
    } = {},
  ) {
    const owner = await createUser(t);
    const club = await createClub(t, owner, { plan: opts.plan ?? 'pro' });
    const pageId = `pp${uniq()}`;
    if (opts.token !== false)
      await t.db.insert(fbPages).values({
        clubId: club.id,
        pageId,
        token: `tok-${pageId}`,
        kind: opts.kind ?? 'page',
      });
    const [d] = await t.db
      .insert(liveDestinations)
      .values({
        id: randomUUID(),
        clubId: club.id,
        name: 'Club page',
        kind: opts.kind ?? 'page',
        streamKey: '',
        fbPageId: pageId,
        audience: opts.audience ?? 'public',
      })
      .returning();
    return { owner, club, pageId, dest: d!.id, token: `tok-${pageId}` };
  }

  const phoneLive = (user: TestUser, dest: string, body: object) =>
    t.http
      .post(`/v1/facebook/destinations/${dest}/phone-lives`)
      .set(user.auth)
      .send(body);
  const row = async (liveId: string) =>
    (
      await t.db
        .select()
        .from(fbPhoneLives)
        .where(eq(fbPhoneLives.liveId, liveId))
    )[0]!;
  const ago = (ms: number) => new Date(Date.now() - ms);

  // -------------------------------------------------------- stream url

  it("gives a phone a new live video's stream address (legacy fb_stream_url / new_live)", async () => {
    const s = await setup();
    fb.on('POST', `${s.pageId}/live_videos`, {
      body: { id: 'sv1', secure_stream_url: 'rtmps://fb.test/sv1' },
    });
    await t.http
      .post(`/v1/facebook/destinations/${s.dest}/stream-url`)
      .set(s.owner.auth)
      .send({ title: 'Final', description: 'Live from the ground' })
      .expect(200, { url: 'rtmps://fb.test/sv1' });
    expect(fb.calls).toEqual([
      {
        base: 'https://graph.facebook.com/v26.0',
        method: 'POST',
        path: `${s.pageId}/live_videos`,
        params: {
          status: 'LIVE_NOW',
          title: 'Final',
          description: 'Live from the ground',
          access_token: s.token,
        },
      },
    ]);

    fb.on('POST', `${s.pageId}/live_videos`, {
      status: 400,
      body: {
        error: { code: 100, error_user_msg: 'You are going live too often.' },
      },
    });
    const res = await t.http
      .post(`/v1/facebook/destinations/${s.dest}/stream-url`)
      .set(s.owner.auth)
      .send({})
      .expect(422);
    expect(res.body).toMatchObject({
      code: 'FACEBOOK_REFUSED',
      message: 'Facebook said: You are going live too often.',
    });
    expect(fb.calls.at(-1)!.params).toMatchObject({
      title: 'Cricket live',
      description: '',
    });
  });

  it("sets a profile's privacy again right after making its video", async () => {
    const s = await setup({ kind: 'profile', audience: 'friends' });
    fb.on('POST', `${s.pageId}/live_videos`, {
      body: { id: 'pv', secure_stream_url: 'rtmps://fb.test/pv' },
    });
    await t.http
      .post(`/v1/facebook/destinations/${s.dest}/stream-url`)
      .set(s.owner.auth)
      .send({ title: 'x' })
      .expect(200);
    expect(fb.calls.map((c) => [c.path, c.params.privacy])).toEqual([
      [`${s.pageId}/live_videos`, '{"value":"ALL_FRIENDS"}'],
      ['pv', '{"value":"ALL_FRIENDS"}'],
    ]);
  });

  it('refuses a page that is not connected, a Free club, members, other clubs and unknown destinations', async () => {
    const s = await setup({ token: false });
    const r1 = await t.http
      .post(`/v1/facebook/destinations/${s.dest}/stream-url`)
      .set(s.owner.auth)
      .send({})
      .expect(422);
    expect(r1.body).toMatchObject({
      code: 'FB_NOT_CONNECTED',
      message:
        "The Facebook page isn't connected. Connect it in More › Facebook live.",
    });
    await phoneLive(s.owner, s.dest, {}).expect(422);

    const free = await setup({ plan: 'free' });
    const r2 = await phoneLive(free.owner, free.dest, {}).expect(403);
    expect(r2.body.code).toBe('PLAN_REQUIRED');

    const ok = await setup();
    const member = await createUser(t);
    await addMember(t, ok.club.id, 'member', member);
    await phoneLive(member, ok.dest, {}).expect(403);
    await phoneLive(s.owner, ok.dest, {}).expect(403);
    await phoneLive(ok.owner, randomUUID(), {}).expect(404);
    const scorer = await createUser(t);
    await addMember(t, ok.club.id, 'scorer', scorer);
    fb.on('POST', `${ok.pageId}/live_videos`, {
      body: { id: `sc${uniq()}`, secure_stream_url: 'rtmps://fb.test/sc' },
    });
    await phoneLive(scorer, ok.dest, {}).expect(200);
    expect(fb.calls).toHaveLength(1);
  });

  // -------------------------------------------------------- phone live

  it("makes the phone's live for a match, resumes it while Facebook takes it, and starts another once Facebook ended it (legacy fb_phone_live)", async () => {
    const s = await setup();
    const matchId = randomUUID();
    const v1 = `ph1-${uniq()}`;
    fb.on(
      'POST',
      `${s.pageId}/live_videos`,
      {
        body: { id: v1, secure_stream_url: `rtmps://fb.test/${v1}` },
      },
      1,
    );
    const first = await phoneLive(s.owner, s.dest, {
      matchId,
      title: 'T',
    }).expect(200);
    expect(first.body).toEqual({
      url: `rtmps://fb.test/${v1}`,
      liveId: v1,
      resumed: false,
      mode: 'auto',
      wait: false,
    });
    expect(await row(v1)).toMatchObject({
      clubId: s.club.id,
      destinationId: s.dest,
      pageId: s.pageId,
      matchId,
      userId: s.owner.id,
      streamUrl: `rtmps://fb.test/${v1}`,
      mode: 'auto',
      endedAt: null,
    });

    // The app comes back: the same video, with Facebook's newest address.
    fb.on(
      'GET',
      v1,
      {
        body: {
          status: 'LIVE_STOPPED',
          secure_stream_url: `rtmps://fb.test/${v1}-b`,
        },
      },
      1,
    );
    await t.db
      .update(fbPhoneLives)
      .set({ away: true })
      .where(eq(fbPhoneLives.liveId, v1));
    const again = await phoneLive(s.owner, s.dest, { matchId }).expect(200);
    expect(again.body).toEqual({
      url: `rtmps://fb.test/${v1}-b`,
      liveId: v1,
      resumed: true,
      mode: 'auto',
      wait: false,
    });
    expect(await row(v1)).toMatchObject({
      streamUrl: `rtmps://fb.test/${v1}-b`,
      away: false,
      seenAt: expect.any(Date),
    });

    // Facebook out of reach: the same address, and the relay was standing in.
    fb.on(
      'GET',
      v1,
      {
        status: 0,
        body: { error: { message: "Facebook didn't answer: timed out" } },
      },
      1,
    );
    await t.db
      .update(fbPhoneLives)
      .set({ standInState: 'sending', standInAt: new Date() })
      .where(eq(fbPhoneLives.liveId, v1));
    const offline = await phoneLive(s.owner, s.dest, { matchId }).expect(200);
    expect(offline.body).toEqual({
      url: `rtmps://fb.test/${v1}-b`,
      liveId: v1,
      resumed: true,
      mode: 'auto',
      wait: true,
    });

    // Facebook ended it: a new video.
    const v2 = `ph2-${uniq()}`;
    fb.on(
      'GET',
      v1,
      { status: 400, body: { error: { code: 100, message: 'gone' } } },
      1,
    );
    fb.on(
      'POST',
      `${s.pageId}/live_videos`,
      {
        body: { id: v2, secure_stream_url: `rtmps://fb.test/${v2}` },
      },
      1,
    );
    const fresh = await phoneLive(s.owner, s.dest, { matchId }).expect(200);
    expect(fresh.body).toMatchObject({ liveId: v2, resumed: false });
    expect(await row(v1)).toMatchObject({
      note: 'Facebook had ended it',
      endedAt: expect.any(Date),
    });

    // Without a match: always a new video.
    const v3 = `ph3-${uniq()}`;
    fb.on(
      'POST',
      `${s.pageId}/live_videos`,
      {
        body: { id: v3, secure_stream_url: `rtmps://fb.test/${v3}` },
      },
      1,
    );
    const calls = fb.calls.length;
    expect((await phoneLive(s.owner, s.dest, {}).expect(200)).body.liveId).toBe(
      v3,
    );
    expect(fb.calls.slice(calls).map((c) => c.method)).toEqual(['POST']);
    expect((await row(v3)).matchId).toBeNull();
  });

  // ------------------------------------------------------ seen and mode

  async function openLive(s: Awaited<ReturnType<typeof setup>>) {
    const id = `lv-${uniq()}`;
    await t.db.insert(fbPhoneLives).values({
      liveId: id,
      clubId: s.club.id,
      destinationId: s.dest,
      pageId: s.pageId,
      userId: s.owner.id,
      streamUrl: `rtmps://fb.test/${id}`,
    });
    return id;
  }

  it('notes that the app still wants the live, hands it over when the app says away, and says what the relay does (legacy fb_phone_seen)', async () => {
    const s = await setup();
    const id = await openLive(s);
    const seen = (body: object) =>
      t.http
        .post(`/v1/clubs/${s.club.id}/facebook/phone-lives/${id}/seen`)
        .set(s.owner.auth)
        .send(body);

    // Older apps: only the time.
    await seen({}).expect(200, { standIn: null, mode: 'auto' });
    expect(await row(id)).toMatchObject({
      seenAt: expect.any(Date),
      handsOver: false,
      away: false,
    });

    await seen({ away: true, overlay: { score: '120/3' } }).expect(200, {
      standIn: null,
      mode: 'auto',
    });
    expect(await row(id)).toMatchObject({
      away: true,
      handsOver: true,
      overlay: { score: '120/3' },
    });

    // The overlay stays when none is sent; away null keeps hands_over.
    await t.http
      .post(`/v1/relay/facebook/stand-ins/${id}/report`)
      .set('x-relay-secret', TEST_RELAY_SECRET)
      .send({ state: 'sending' })
      .expect(204);
    await seen({ away: null }).expect(200, {
      standIn: 'sending',
      mode: 'auto',
    });
    expect(await row(id)).toMatchObject({
      away: false,
      handsOver: true,
      overlay: { score: '120/3' },
    });

    await t.http
      .post(`/v1/relay/facebook/stand-ins/${id}/report`)
      .set('x-relay-secret', TEST_RELAY_SECRET)
      .send({ state: 'retrying', note: 'rtmp refused' })
      .expect(204);
    await seen({ away: false }).expect(200, {
      standIn: 'starting',
      mode: 'auto',
    });
    expect((await row(id)).note).toBe('Relay: rtmp refused');
    // Not heard from the relay for 30 s: nothing.
    await t.db
      .update(fbPhoneLives)
      .set({ standInAt: ago(31_000) })
      .where(eq(fbPhoneLives.liveId, id));
    await seen({ away: false }).expect(200, { standIn: null, mode: 'auto' });

    await t.db
      .update(fbPhoneLives)
      .set({ endedAt: new Date() })
      .where(eq(fbPhoneLives.liveId, id));
    await seen({ away: true }).expect(200, { ended: true });
  });

  it('switches between the camera and the score screen (legacy fb_phone_mode)', async () => {
    const s = await setup();
    const id = await openLive(s);
    const mode = (body: object, clubId = s.club.id, user = s.owner) =>
      t.http
        .post(`/v1/clubs/${clubId}/facebook/phone-lives/${id}/mode`)
        .set(user.auth)
        .send(body);

    await mode({ mode: 'score', overlay: { s: 1 } }).expect(200, {
      mode: 'score',
      standIn: null,
      wait: false,
    });
    expect(await row(id)).toMatchObject({
      mode: 'score',
      handsOver: true,
      away: false,
      overlay: { s: 1 },
      seenAt: expect.any(Date),
    });
    await t.db
      .update(fbPhoneLives)
      .set({ standInState: 'starting', standInAt: new Date() })
      .where(eq(fbPhoneLives.liveId, id));
    await mode({ mode: 'auto' }).expect(200, {
      mode: 'auto',
      standIn: 'starting',
      wait: true,
    });
    expect((await row(id)).overlay).toEqual({ s: 1 });

    const bad = await mode({ mode: 'drone' }).expect(400);
    expect(bad.body).toMatchObject({
      code: 'BAD_MODE',
      message: 'unknown mode drone',
    });

    // Another club's live is not found there: ended, as an unknown one.
    const other = await setup();
    await mode({ mode: 'score' }, other.club.id, other.owner).expect(200, {
      ended: true,
    });
    expect((await row(id)).mode).toBe('auto');

    await t.db
      .update(fbPhoneLives)
      .set({ endedAt: new Date() })
      .where(eq(fbPhoneLives.liveId, id));
    await mode({ mode: 'score' }).expect(200, { ended: true });
  });

  it('ends a phone live on Facebook once (legacy fb_phone_end / end_phone_live)', async () => {
    const s = await setup();
    const id = await openLive(s);
    const end = (clubId = s.club.id, user = s.owner) =>
      t.http
        .post(`/v1/clubs/${clubId}/facebook/phone-lives/${id}/end`)
        .set(user.auth)
        .send({});

    // Another club can't end it.
    const other = await setup();
    await end(other.club.id, other.owner).expect(204);
    expect((await row(id)).endedAt).toBeNull();
    expect(fb.calls).toHaveLength(0);

    await end().expect(204);
    expect(await row(id)).toMatchObject({
      note: 'Ended in the app',
      endedAt: expect.any(Date),
    });
    expect(fb.calls).toEqual([
      {
        base: 'https://graph.facebook.com/v26.0',
        method: 'POST',
        path: id,
        params: { end_live_video: 'true', access_token: s.token },
      },
    ]);
    await end().expect(204);
    expect(fb.calls).toHaveLength(1);
    await t.http
      .post(`/v1/clubs/${s.club.id}/facebook/phone-lives/nope/end`)
      .set(s.owner.auth)
      .send({})
      .expect(204);
  });

  it("answers 404 for another club's phone live and refuses members", async () => {
    const s = await setup();
    const id = await openLive(s);
    const other = await setup();
    const res = await t.http
      .post(`/v1/clubs/${other.club.id}/facebook/phone-lives/${id}/seen`)
      .set(other.owner.auth)
      .send({ away: true })
      .expect(404);
    expect(res.body.code).toBe('PHONE_LIVE_NOT_FOUND');
    expect((await row(id)).seenAt).toBeNull();
    const member = await createUser(t);
    await addMember(t, s.club.id, 'member', member);
    for (const path of ['seen', 'mode', 'end'])
      await t.http
        .post(`/v1/clubs/${s.club.id}/facebook/phone-lives/${id}/${path}`)
        .set(member.auth)
        .send({ mode: 'auto' })
        .expect(403);
  });

  // ---------------------------------------------------------- stand-ins

  it('lists the phone lives the relay stands in for: score screen, or a handed-over app that is away or quiet (legacy studio_stand_ins)', async () => {
    const s = await setup();
    const score = await openLive(s);
    const away = await openLive(s);
    const quiet = await openLive(s);
    const busy = await openLive(s);
    const old = await openLive(s);
    const notSeen = await openLive(s);
    const set = (
      id: string,
      patch: Partial<typeof fbPhoneLives.$inferInsert>,
    ) =>
      t.db.update(fbPhoneLives).set(patch).where(eq(fbPhoneLives.liveId, id));
    const now = new Date();
    await set(score, { seenAt: now, mode: 'score' });
    await set(away, {
      seenAt: now,
      handsOver: true,
      away: true,
      overlay: { o: 1 },
    });
    await set(quiet, { seenAt: ago(25_000), handsOver: true });
    await set(busy, { seenAt: now, handsOver: true });
    await set(old, {
      seenAt: now,
      mode: 'score',
      createdAt: ago(13 * 3_600_000),
    });
    await set(notSeen, { mode: 'score' });
    const free = await setup();
    const lapsed = await openLive(free);
    await set(lapsed, { seenAt: now, mode: 'score' });
    await t.db.execute(
      sql`update public.clubs set plan = 'free' where id = ${free.club.id}`,
    );

    const list = () =>
      t.http
        .get('/v1/relay/facebook/stand-ins')
        .set('x-relay-secret', TEST_RELAY_SECRET)
        .expect(200);
    expect((await list()).body).toEqual([]);

    await t.db
      .update(relayConfig)
      .set({ studio: true })
      .where(eq(relayConfig.id, 1));
    const res = await list();
    expect(res.body).toEqual([
      {
        id: score,
        url: `rtmps://fb.test/${score}`,
        overlay: null,
        mode: 'score',
      },
      {
        id: away,
        url: `rtmps://fb.test/${away}`,
        overlay: { o: 1 },
        mode: 'auto',
      },
      {
        id: quiet,
        url: `rtmps://fb.test/${quiet}`,
        overlay: null,
        mode: 'auto',
      },
    ]);

    await t.http.get('/v1/relay/facebook/stand-ins').expect(401);
    await t.http
      .post(`/v1/relay/facebook/stand-ins/${score}/report`)
      .set('x-relay-secret', 'wrong')
      .send({ state: 'sending' })
      .expect(401);
  });
});
