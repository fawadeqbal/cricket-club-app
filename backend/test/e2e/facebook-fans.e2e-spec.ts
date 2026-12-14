import { randomUUID } from 'node:crypto';
import { and, eq } from 'drizzle-orm';
import {
  fbConfig,
  fbExtraLives,
  fbFanReads,
  fbLiveComments,
  fbLives,
  fbPages,
  liveCameras,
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

const FULL_FIELDS =
  'live_views,reactions.limit(0).summary(total_count),comments.filter(stream).order(reverse_chronological).limit(50).summary(total_count){id,message,created_time,like_count,parent{id},from{id,name}}';
const OLD_FIELDS =
  'live_views,reactions.limit(0).summary(total_count),comments.order(reverse_chronological).limit(50).summary(total_count){id,message,created_time,from{id,name}}';

const fbTime = (msAgo: number) =>
  new Date(Date.now() - msAgo).toISOString().replace('Z', '+0000');

describe('facebook fans and comments (camera_fans, studio fans/comments/source, fan_act, fan_live_url)', () => {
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
      .update(fbConfig)
      .set({ usage: null, usageAt: null, busyUntil: null })
      .where(eq(fbConfig.id, 1));
    await t.db
      .update(relayConfig)
      .set({ accountsSeenAt: null })
      .where(eq(relayConfig.id, 1));
  });

  /** A Pro club with a page, a live camera on it, and its live video. */
  async function onAir(
    opts: {
      kind?: 'page' | 'profile';
      live?: boolean;
      state?: 'live' | 'waiting';
    } = {},
  ) {
    const owner = await createUser(t);
    const club = await createClub(t, owner, {
      plan: 'pro',
      name: `Lions ${uniq()}`,
    });
    const pageId = `fp${uniq()}`;
    const token = `tok-${pageId}`;
    await t.db
      .insert(fbPages)
      .values({ clubId: club.id, pageId, token, kind: opts.kind ?? 'page' });
    const [d] = await t.db
      .insert(liveDestinations)
      .values({
        id: randomUUID(),
        clubId: club.id,
        name: 'Lions page',
        kind: opts.kind ?? 'page',
        streamKey: '',
        fbPageId: pageId,
      })
      .returning();
    const [c] = await t.db
      .insert(liveCameras)
      .values({
        clubId: club.id,
        matchId: `m${uniq()}`,
        destinationId: d!.id,
        state: opts.state ?? 'live',
      })
      .returning();
    const liveId = `lv${uniq()}`;
    if (opts.live !== false)
      await t.db
        .insert(fbLives)
        .values({ cameraId: c!.id, pageId, liveId, streamUrl: 'rtmps://x' });
    return { owner, club, pageId, token, dest: d!.id, camera: c!, liveId };
  }

  const fans = (token: string) =>
    t.http.get(`/v1/public/facebook/cameras/${encodeURIComponent(token)}/fans`);
  const relay = (path: string) =>
    t.http.post(`/v1/relay${path}`).set('x-relay-secret', TEST_RELAY_SECRET);
  const cam = async (id: string) =>
    (await t.db.select().from(liveCameras).where(eq(liveCameras.id, id)))[0]!;
  const comments = (cameraId: string) =>
    t.db
      .select()
      .from(fbLiveComments)
      .where(eq(fbLiveComments.cameraId, cameraId));

  // ------------------------------------------------------- camera_fans

  it("reads the camera's viewers, reactions and comments from Facebook, at most once a minute (legacy camera_fans / refresh_fans / after_fans_read / fans_compute)", async () => {
    const s = await onAir();
    fb.on('GET', s.liveId, {
      body: {
        live_views: 37,
        reactions: { summary: { total_count: 12 } },
        comments: {
          summary: { total_count: 3 },
          data: [
            {
              id: 'c3',
              message: 'Six!',
              created_time: fbTime(1000),
              from: { id: 'f1', name: 'Ahmed' },
              like_count: 2,
            },
            {
              id: 'c2',
              message: 'Great shot',
              created_time: fbTime(2000),
              from: { id: 'f2', name: 'Bina' },
              parent: { id: 'c1' },
            },
            {
              id: 'c1',
              message: 'Go Lions',
              created_time: fbTime(3000),
              from: { id: 'f1', name: 'Ahmed' },
            },
          ],
        },
      },
    });

    const res = await fans(s.camera.token.toLowerCase()).expect(200);
    expect(fb.calls).toEqual([
      {
        base: 'https://graph.facebook.com/v26.0',
        method: 'GET',
        path: s.liveId,
        params: { fields: FULL_FIELDS, access_token: s.token },
      },
    ]);
    expect(res.body.fans).toMatchObject({
      viewers: 37,
      peak: 37,
      reactions: 12,
      comments: 3,
      top: [
        { name: 'Ahmed', n: 2 },
        { name: 'Bina', n: 1 },
      ],
      at: expect.any(String),
    });
    expect(res.body.fans.latest.map((x: { id: string }) => x.id)).toEqual([
      'c3',
      'c2',
      'c1',
    ]);
    expect(res.body.fans.latest[0]).toMatchObject({
      id: 'c3',
      name: 'Ahmed',
      text: 'Six!',
      likes: 2,
    });
    expect(res.body.fans.latest[1]).toMatchObject({ parent: 'c1' });
    expect(res.body.fans).not.toHaveProperty('allViewers');
    const place = ((await cam(s.camera.id)).lives as Record<string, any>)[
      s.dest
    ];
    expect(place).toMatchObject({
      viewers: 37,
      peak: 37,
      reactions: 12,
      comments: 3,
    });
    expect(
      (await comments(s.camera.id))
        .map((x) => x.id)
        .sort((a, b) => a.localeCompare(b)),
    ).toEqual(['c1', 'c2', 'c3']);

    // Less than a minute later: the stored numbers, no call.
    const again = await fans(s.camera.token).expect(200);
    expect(fb.calls).toHaveLength(1);
    expect(again.body.fans).toMatchObject({ viewers: 37, comments: 3 });

    // A minute later, fewer viewers: the peak stays.
    await t.db
      .update(fbFanReads)
      .set({ at: new Date(Date.now() - 60_000) })
      .where(eq(fbFanReads.cameraId, s.camera.id));
    fb.on('GET', s.liveId, {
      body: {
        live_views: '20',
        reactions: { summary: { total_count: 15 } },
        comments: { summary: { total_count: 3 }, data: [] },
      },
    });
    const later = await fans(s.camera.token).expect(200);
    expect(later.body.fans).toMatchObject({
      viewers: 20,
      peak: 37,
      reactions: 15,
    });
    expect(fb.calls).toHaveLength(2);
  });

  it('gives the stored fans when the camera is not on air, null for an unknown token, and holds back past three quarters of the allowance', async () => {
    const s = await onAir({ state: 'waiting' });
    await t.db
      .update(liveCameras)
      .set({ fans: { viewers: 5, all_viewers: 9 } })
      .where(eq(liveCameras.id, s.camera.id));
    await fans(s.camera.token).expect(200, {
      fans: { viewers: 5, allViewers: 9 },
    });
    await fans('NO-SUCH').expect(200, { fans: null });
    expect(fb.calls).toHaveLength(0);

    const live = await onAir();
    await t.db
      .update(fbConfig)
      .set({ busyUntil: new Date(Date.now() + 60_000) })
      .where(eq(fbConfig.id, 1));
    await fans(live.camera.token).expect(200);
    expect(fb.calls).toHaveLength(0);
  });

  it("falls back to the old read when Facebook refuses the new fields, and shows Facebook's reason when it refuses that too", async () => {
    const s = await onAir();
    fb.on('GET', s.liveId, (c) =>
      c.params.fields === FULL_FIELDS
        ? {
            status: 400,
            body: { error: { code: 100, message: 'Unknown field filter' } },
          }
        : {
            status: 400,
            body: { error: { code: 10, message: 'Permission missing' } },
          },
    );
    await fans(s.camera.token).expect(200);
    expect(fb.calls.map((c) => c.params.fields)).toEqual([
      FULL_FIELDS,
      OLD_FIELDS,
    ]);
    expect((await cam(s.camera.id)).fans).toMatchObject({
      error: 'Permission missing',
    });
  });

  it("adds up the other places' viewers and counts the poll's votes from every place (one vote a person, replies and the club's own don't vote)", async () => {
    const s = await onAir();
    const [d2] = await t.db
      .insert(liveDestinations)
      .values({
        id: randomUUID(),
        clubId: s.club.id,
        name: '',
        streamKey: '',
        fbPageId: `x${uniq()}`,
      })
      .returning();
    await t.db
      .insert(fbPages)
      .values({ clubId: s.club.id, pageId: d2!.fbPageId!, token: 'tok-2' });
    const extraLive = `ex${uniq()}`;
    await t.db.insert(fbExtraLives).values({
      cameraId: s.camera.id,
      destinationId: d2!.id,
      pageId: d2!.fbPageId!,
      liveId: extraLive,
      createdAt: new Date(),
    });
    const since = Date.now() - 60_000;
    await t.db
      .update(liveCameras)
      .set({
        overlay: {
          poll: { options: ['Lions', 'Tigers', 'Draw'], since: String(since) },
        },
      })
      .where(eq(liveCameras.id, s.camera.id));
    fb.on('GET', s.liveId, {
      body: {
        live_views: 10,
        comments: {
          summary: { total_count: 4 },
          data: [
            {
              id: 'v1',
              message: '1',
              created_time: fbTime(30_000),
              from: { id: 'a', name: 'A' },
            },
            {
              id: 'v2',
              message: '2 for sure',
              created_time: fbTime(20_000),
              from: { id: 'b', name: 'B' },
            },
            {
              id: 'v3',
              message: '2',
              created_time: fbTime(10_000),
              from: { id: 'a', name: 'A' },
            },
            {
              id: 'v4',
              message: '1',
              created_time: fbTime(5_000),
              from: { id: 'c', name: 'C' },
              parent: { id: 'v1' },
            },
            {
              id: 'v5',
              message: '12 runs',
              created_time: fbTime(5_000),
              from: { id: 'd', name: 'D' },
            },
            {
              id: 'v6',
              message: '3',
              created_time: fbTime(120_000),
              from: { id: 'e', name: 'E' },
            },
          ],
        },
      },
    });
    fb.on('GET', extraLive, {
      body: {
        live_views: 7,
        comments: {
          summary: { total_count: 1 },
          data: [
            {
              id: 'w1',
              message: ' 3!',
              created_time: fbTime(1000),
              from: { id: 'f', name: 'F' },
            },
          ],
        },
      },
    });
    const first = await fans(s.camera.token).expect(200);
    expect(fb.calls.map((c) => c.path)).toEqual([s.liveId, extraLive]);
    expect(first.body.fans).toMatchObject({
      viewers: 10,
      allViewers: 17,
      poll: { counts: [1, 1, 1], votes: 3 },
    });
    const w1 = (first.body.fans.latest as { id: string; page?: string }[]).find(
      (x) => x.id === 'w1',
    );
    // A comment from another place says which place (the page's id when the destination has no name).
    expect(w1).toMatchObject({ page: d2!.fbPageId });
    expect(
      (await comments(s.camera.id)).find((x) => x.id === 'w1'),
    ).toMatchObject({ pageId: d2!.fbPageId });
  });

  it('reads the fans through the accounts service while it runs: the read is queued, refused, read again the old way, then finished (fans_read via accounts_claim / accounts_done)', async () => {
    const s = await onAir();
    await t.db
      .update(relayConfig)
      .set({ accountsSeenAt: new Date() })
      .where(eq(relayConfig.id, 1));
    await fans(s.camera.token).expect(200);
    expect(fb.calls).toHaveLength(0);

    const claim = async () =>
      (
        await relay('/accounts/claim').send({ max: 50 }).expect(200)
      ).body.jobs.filter((j: { path: string }) => j.path === s.liveId) as {
        id: number;
        params: Record<string, unknown>;
      }[];
    const [full] = await claim();
    expect(full!.params).toEqual({
      fields: FULL_FIELDS,
      access_token: s.token,
    });
    await relay(`/accounts/jobs/${full!.id}/done`)
      .send({
        status: 400,
        body: { error: { code: 100, message: 'Unknown field' } },
      })
      .expect(204);

    const [old] = await claim();
    expect(old!.params).toEqual({ fields: OLD_FIELDS, access_token: s.token });
    await relay(`/accounts/jobs/${old!.id}/done`)
      .send({
        status: 200,
        body: {
          live_views: 8,
          reactions: { summary: { total_count: 2 } },
          comments: {
            summary: { total_count: 1 },
            data: [
              {
                id: 'qc1',
                message: 'Queued hello',
                created_time: fbTime(1000),
                from: { id: 'z', name: 'Zara' },
              },
            ],
          },
        },
      })
      .expect(204);
    expect((await cam(s.camera.id)).fans).toMatchObject({
      viewers: 8,
      reactions: 2,
      comments: 1,
    });
    expect((await comments(s.camera.id)).map((c) => c.id)).toEqual(['qc1']);
  });

  it('puts the lives on air through the accounts service: link and first comment queued, then kept (permalink / first_comment via accounts_done)', async () => {
    const s = await onAir();
    await t.db
      .update(liveCameras)
      .set({ post: { comment: 'Hello from the club' } })
      .where(eq(liveCameras.id, s.camera.id));
    await t.db
      .update(relayConfig)
      .set({ accountsSeenAt: new Date() })
      .where(eq(relayConfig.id, 1));
    await relay('/facebook/report')
      .send({ token: s.camera.token, state: 'sending' })
      .expect(204);
    const jobs = (await relay('/accounts/claim').send({ max: 50 }).expect(200))
      .body.jobs as {
      id: number;
      method: string;
      path: string;
      params: Record<string, unknown>;
    }[];
    const link = jobs.find((j) => j.method === 'GET' && j.path === s.liveId)!;
    const first = jobs.find((j) => j.path === `${s.liveId}/comments`)!;
    expect(link.params).toEqual({
      fields: 'permalink_url',
      access_token: s.token,
    });
    expect(first.params).toEqual({
      message: 'Hello from the club',
      access_token: s.token,
    });
    // Asked again before the answers came: still one job each.
    await relay('/facebook/report')
      .send({ token: s.camera.token, state: 'sending' })
      .expect(204);
    expect(
      (
        await relay('/accounts/claim').send({ max: 50 }).expect(200)
      ).body.jobs.filter((j: { path: string }) => j.path.startsWith(s.liveId)),
    ).toEqual([]);

    await relay(`/accounts/jobs/${link.id}/done`)
      .send({
        status: 200,
        body: { permalink_url: 'https://www.facebook.com/v/1' },
      })
      .expect(204);
    await relay(`/accounts/jobs/${first.id}/done`)
      .send({
        status: 400,
        body: { error: { code: 200, message: 'No permission' } },
      })
      .expect(204);
    const [l] = await t.db
      .select()
      .from(fbLives)
      .where(eq(fbLives.cameraId, s.camera.id));
    // '-': tried, and Facebook didn't take it; not asked again.
    expect(l).toMatchObject({
      permalink: 'https://www.facebook.com/v/1',
      commentId: '-',
    });
    expect(
      ((await cam(s.camera.id)).lives as Record<string, any>)[s.dest],
    ).toMatchObject({
      url: 'https://www.facebook.com/v/1',
    });
    expect(await comments(s.camera.id)).toEqual([]);
  });

  // -------------------------------------------------- the relay's studio

  it('reads the fans for the studio whether or not the camera is on, and nothing for a link that is done (legacy studio_fans)', async () => {
    const s = await onAir({ state: 'waiting' });
    fb.on('GET', s.liveId, { body: { live_views: 3, comments: { data: [] } } });
    const res = await relay('/facebook/fans')
      .send({ token: s.camera.token })
      .expect(200);
    expect(res.body.fans).toMatchObject({ viewers: 3 });
    await t.db
      .update(liveCameras)
      .set({ state: 'ended' })
      .where(eq(liveCameras.id, s.camera.id));
    await relay('/facebook/fans')
      .send({ token: s.camera.token })
      .expect(200, { fans: null });
    await relay('/facebook/fans')
      .send({ token: 'NOPE' })
      .expect(200, { fans: null });
    await t.http
      .post('/v1/relay/facebook/fans')
      .send({ token: s.camera.token })
      .expect(401);
  });

  it('keeps the comments Facebook streams to the studio, at most 200 at a time (legacy studio_comments)', async () => {
    const s = await onAir();
    await relay('/facebook/comments')
      .send({
        token: s.camera.token,
        items: [
          {
            id: 's1',
            message: 'Hello',
            created_time: fbTime(1000),
            from: { id: 'u1', name: 'Umar' },
          },
          {
            id: 's1',
            message: 'Hello (edited)',
            created_time: fbTime(1000),
            from: { id: 'u1', name: 'Umar' },
          },
          { id: '', message: 'no id' },
          { id: 's2', message: 'x'.repeat(600) },
        ],
      })
      .expect(204);
    const rows = await comments(s.camera.id);
    expect(
      rows
        .map((r) => [r.id, r.name, r.fromId, r.message.length])
        .sort((a, b) => String(a[0]).localeCompare(String(b[0]))),
    ).toEqual([
      ['s1', 'Umar', 'u1', 14],
      ['s2', '', null, 500],
    ]);
    expect(rows.find((r) => r.id === 's1')!.message).toBe('Hello (edited)');
    expect(((await cam(s.camera.id)).fans as any).latest).toHaveLength(2);
    expect(((await cam(s.camera.id)).fans as any).comments).toBe(2);

    await relay('/facebook/comments')
      .send({
        token: s.camera.token,
        items: Array.from({ length: 201 }, (_, i) => ({ id: `b${i}` })),
      })
      .expect(204);
    await relay('/facebook/comments')
      .send({ token: s.camera.token, items: { id: 'x' } })
      .expect(204);
    await relay('/facebook/comments')
      .send({ token: 'NOPE', items: [{ id: 'z' }] })
      .expect(204);
    expect(await comments(s.camera.id)).toHaveLength(2);
  });

  it("gives the studio the live video and the page's token to follow comments, never a profile's (legacy studio_comment_source)", async () => {
    const s = await onAir();
    await relay('/facebook/comment-source')
      .send({ token: s.camera.token })
      .expect(200, { source: { liveId: s.liveId, accessToken: s.token } });
    const p = await onAir({ kind: 'profile' });
    await relay('/facebook/comment-source')
      .send({ token: p.camera.token })
      .expect(200, { source: null });
    const none = await onAir({ live: false });
    await relay('/facebook/comment-source')
      .send({ token: none.camera.token })
      .expect(200, { source: null });
    await t.db
      .update(fbLives)
      .set({ endedAt: new Date() })
      .where(eq(fbLives.cameraId, s.camera.id));
    await relay('/facebook/comment-source')
      .send({ token: s.camera.token })
      .expect(200, { source: null });
  });

  // ------------------------------------------------------------ fan_act

  async function withComment(
    s: Awaited<ReturnType<typeof onAir>>,
    id: string,
    extra: Partial<typeof fbLiveComments.$inferInsert> = {},
  ) {
    await t.db.insert(fbLiveComments).values({
      cameraId: s.camera.id,
      id,
      name: 'Fan',
      message: 'Nice',
      at: new Date(),
      ...extra,
    });
  }
  const act = (user: TestUser, cameraId: string, body: object) =>
    t.http
      .post(`/v1/cameras/${cameraId}/facebook/fan-actions`)
      .set(user.auth)
      .send(body);
  const comment = async (cameraId: string, id: string) =>
    (
      await t.db
        .select()
        .from(fbLiveComments)
        .where(
          and(eq(fbLiveComments.cameraId, cameraId), eq(fbLiveComments.id, id)),
        )
    )[0];

  it("likes, hides, answers and posts as the club, and edits or deletes the club's own comments (legacy fan_act)", async () => {
    const s = await onAir();
    await withComment(s, 'k1');

    await act(s.owner, s.camera.id, { action: 'like', comment: 'k1' }).expect(
      200,
      { ok: true, id: null },
    );
    expect(fb.calls.at(-1)).toMatchObject({
      method: 'POST',
      path: 'k1/likes',
      params: { access_token: s.token },
    });
    expect(await comment(s.camera.id, 'k1')).toMatchObject({ liked: true });

    await act(s.owner, s.camera.id, { action: 'unlike', comment: 'k1' }).expect(
      200,
    );
    expect(fb.calls.at(-1)).toMatchObject({
      path: 'k1/likes',
      params: { method: 'delete' },
    });
    expect(await comment(s.camera.id, 'k1')).toMatchObject({ liked: false });

    await act(s.owner, s.camera.id, { action: 'hide', comment: 'k1' }).expect(
      200,
    );
    expect(fb.calls.at(-1)).toMatchObject({
      path: 'k1',
      params: { is_hidden: 'true' },
    });
    expect(await comment(s.camera.id, 'k1')).toMatchObject({ hidden: true });
    await act(s.owner, s.camera.id, { action: 'unhide', comment: 'k1' }).expect(
      200,
    );
    expect(fb.calls.at(-1)).toMatchObject({
      path: 'k1',
      params: { is_hidden: 'false' },
    });
    expect(await comment(s.camera.id, 'k1')).toMatchObject({ hidden: false });

    fb.on('POST', 'k1/comments', { body: { id: 'r1' } });
    await act(s.owner, s.camera.id, {
      action: 'reply',
      comment: 'k1',
      message: '  Thanks!  ',
    }).expect(200, {
      ok: true,
      id: 'r1',
    });
    expect(fb.calls.at(-1)).toMatchObject({
      path: 'k1/comments',
      params: { message: 'Thanks!' },
    });
    expect(await comment(s.camera.id, 'r1')).toMatchObject({
      mine: true,
      parent: 'k1',
      name: s.club.name,
      message: 'Thanks!',
      pageId: null,
    });

    fb.on('POST', `${s.liveId}/comments`, { body: { id: 'p1' } });
    await act(s.owner, s.camera.id, {
      action: 'post',
      message: 'Welcome all',
    }).expect(200, { ok: true, id: 'p1' });
    expect(await comment(s.camera.id, 'p1')).toMatchObject({
      mine: true,
      parent: null,
    });
    expect(((await cam(s.camera.id)).fans as any).latest[0]).toMatchObject({
      mine: true,
    });

    await act(s.owner, s.camera.id, {
      action: 'edit',
      comment: 'p1',
      message: 'Welcome everyone',
    }).expect(200);
    expect(fb.calls.at(-1)).toMatchObject({
      path: 'p1',
      params: { message: 'Welcome everyone' },
    });
    expect(await comment(s.camera.id, 'p1')).toMatchObject({
      message: 'Welcome everyone',
    });
    await act(s.owner, s.camera.id, { action: 'delete', comment: 'p1' }).expect(
      200,
    );
    expect(fb.calls.at(-1)).toMatchObject({
      path: 'p1',
      params: { method: 'delete' },
    });
    expect(await comment(s.camera.id, 'p1')).toBeUndefined();
  });

  it("refuses unknown actions and comments, others' comments for edit and delete, empty messages; says when Facebook is busy or refuses", async () => {
    const s = await onAir();
    await withComment(s, 'q1');
    const r1 = await act(s.owner, s.camera.id, {
      action: 'poke',
      comment: 'q1',
    }).expect(400);
    expect(r1.body).toMatchObject({
      code: 'BAD_ACTION',
      message: 'bad action',
    });
    const r2 = await act(s.owner, s.camera.id, {
      action: 'like',
      comment: 'nope',
    }).expect(400);
    expect(r2.body).toMatchObject({
      code: 'NO_SUCH_COMMENT',
      message: 'no such comment',
    });
    await act(s.owner, s.camera.id, { action: 'like' }).expect(400);
    const r3 = await act(s.owner, s.camera.id, {
      action: 'edit',
      comment: 'q1',
      message: 'x',
    }).expect(403);
    expect(r3.body.message).toBe("not the club's comment");
    await act(s.owner, s.camera.id, { action: 'delete', comment: 'q1' }).expect(
      403,
    );
    const r4 = await act(s.owner, s.camera.id, {
      action: 'post',
      message: '   ',
    }).expect(400);
    expect(r4.body).toMatchObject({
      code: 'EMPTY_MESSAGE',
      message: 'empty message',
    });
    await act(s.owner, s.camera.id, { action: 'reply', comment: 'q1' }).expect(
      400,
    );
    expect(fb.calls).toHaveLength(0);

    await t.db
      .update(fbConfig)
      .set({ usage: { app: { call_count: 91 } }, usageAt: new Date() })
      .where(eq(fbConfig.id, 1));
    await act(s.owner, s.camera.id, { action: 'like', comment: 'q1' }).expect(
      200,
      {
        ok: false,
        error: 'Facebook is busy. Try again in a few minutes.',
      },
    );
    await t.db
      .update(fbConfig)
      .set({ usage: null, usageAt: null })
      .where(eq(fbConfig.id, 1));

    fb.on('POST', 'q1/likes', {
      status: 400,
      body: { error: { code: 190, message: 'expired' } },
    });
    await act(s.owner, s.camera.id, { action: 'like', comment: 'q1' }).expect(
      200,
      {
        ok: false,
        error:
          'The Facebook login has expired. Connect it again in More › Facebook live.',
      },
    );
    expect(await comment(s.camera.id, 'q1')).toMatchObject({ liked: false });

    const none = await onAir({ live: false });
    await act(none.owner, none.camera.id, {
      action: 'post',
      message: 'hi',
    }).expect(200, {
      ok: false,
      error: "This live isn't on a connected Facebook page.",
    });
  });

  it("acts on a comment from another place with that page's token", async () => {
    const s = await onAir();
    const otherPage = `op${uniq()}`;
    await t.db
      .insert(fbPages)
      .values({ clubId: s.club.id, pageId: otherPage, token: 'other-token' });
    await withComment(s, 'xc1', { pageId: otherPage });
    fb.on('POST', 'xc1/comments', { body: { id: 'xr1' } });
    await act(s.owner, s.camera.id, {
      action: 'reply',
      comment: 'xc1',
      message: 'Hi',
    }).expect(200);
    expect(fb.calls.at(-1)!.params.access_token).toBe('other-token');
    expect(await comment(s.camera.id, 'xr1')).toMatchObject({
      pageId: otherPage,
      parent: 'xc1',
    });
  });

  // ------------------------------------------------------- fan_live_url

  it("finds the live video's address on Facebook once and keeps it (legacy fan_live_url)", async () => {
    const s = await onAir();
    fb.on('GET', s.liveId, { body: { permalink_url: 'lions/videos/99' } });
    const url = (user = s.owner, id = s.camera.id) =>
      t.http.get(`/v1/cameras/${id}/facebook/live-url`).set(user.auth);
    await url().expect(200, {
      url: 'https://www.facebook.com/lions/videos/99',
    });
    expect(fb.calls).toEqual([
      {
        base: 'https://graph.facebook.com/v26.0',
        method: 'GET',
        path: s.liveId,
        params: { fields: 'permalink_url', access_token: s.token },
      },
    ]);
    await url().expect(200, {
      url: 'https://www.facebook.com/lions/videos/99',
    });
    expect(fb.calls).toHaveLength(1);
    expect(
      (
        await t.db
          .select()
          .from(fbLives)
          .where(eq(fbLives.cameraId, s.camera.id))
      )[0]!.permalink,
    ).toBe('https://www.facebook.com/lions/videos/99');

    const none = await onAir({ live: false });
    await url(none.owner, none.camera.id).expect(200, { url: null });
    const silent = await onAir();
    await url(silent.owner, silent.camera.id).expect(200, { url: null });
  });

  it('lets owners, admins and scorers act on comments; refuses members, other clubs and unknown cameras', async () => {
    const s = await onAir();
    await withComment(s, 'a1');
    const scorer = await createUser(t);
    await addMember(t, s.club.id, 'scorer', scorer);
    const member = await createUser(t);
    await addMember(t, s.club.id, 'member', member);
    const other = await onAir();

    await act(scorer, s.camera.id, { action: 'like', comment: 'a1' }).expect(
      200,
    );
    await act(member, s.camera.id, { action: 'like', comment: 'a1' }).expect(
      403,
    );
    await act(other.owner, s.camera.id, {
      action: 'like',
      comment: 'a1',
    }).expect(403);
    await act(s.owner, randomUUID(), { action: 'like', comment: 'a1' }).expect(
      404,
    );
    await t.http
      .get(`/v1/cameras/${s.camera.id}/facebook/live-url`)
      .set(member.auth)
      .expect(403);
    await t.http
      .get(`/v1/cameras/${s.camera.id}/facebook/live-url`)
      .set(scorer.auth)
      .expect(200);
    await t.http
      .get(`/v1/cameras/${randomUUID()}/facebook/live-url`)
      .set(s.owner.auth)
      .expect(404);
  });
});
