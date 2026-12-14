import { randomUUID } from 'node:crypto';
import { eq, sql } from 'drizzle-orm';
import {
  matches,
  notifyConfig,
  notifyLiveSent,
  notifyMatchFollows,
} from '../../src/database/schema/index.js';
import type { DomainEventMap } from '../../src/infra/events/domain-events.js';
import { DomainEvents } from '../../src/infra/events/domain-events.service.js';
import {
  FcmClient,
  type FcmMessage,
  type PushOutcome,
} from '../../src/modules/notifications/fcm.client.js';
import { LiveFollowService } from '../../src/modules/notifications/live-follow.service.js';
import { NotificationsJobs } from '../../src/modules/notifications/notifications.jobs.js';
import {
  WebPushClient,
  type WebPushOptions,
} from '../../src/modules/notifications/web-push.client.js';
import { createClub, createUser, makeLive } from '../support/factories.js';
import { createTestApp, type TestApp } from '../support/test-app.js';

/** Stands in for Firebase: records messages, answers per token. */
class FakeFcm {
  configured = true;
  sent: FcmMessage[] = [];
  outcomes = new Map<string, PushOutcome>();
  send = vi.fn(async (m: FcmMessage): Promise<PushOutcome> => {
    this.sent.push(m);
    return this.outcomes.get(m.token) ?? 'ok';
  });
}

/** Stands in for the browsers' push services. */
class FakeWebPush {
  sent: { endpoint: string; opts: WebPushOptions }[] = [];
  outcomes = new Map<string, PushOutcome>();
  send = vi.fn(
    async (endpoint: string, opts: WebPushOptions): Promise<PushOutcome> => {
      this.sent.push({ endpoint, opts });
      return this.outcomes.get(endpoint) ?? 'ok';
    },
  );
}

const PHONE = 'fcmTokenAAAAAAAAAAAAAAAAAAAAAAAAAAA:APA91b-x_y';
const PHONE2 = 'fcmTokenBBBBBBBBBBBBBBBBBBBBBBBBBBB:APA91b-x_y';
const WEB = 'https://fcm.googleapis.com/fcm/send/abc123:xyz';

// The cards of supabase/tests/live_follow_test.sql (t.card, t.inn, t.ball).
type J = Record<string, unknown>;
const card = (
  status: string,
  innings: unknown[],
  commentary: unknown[] = [],
  live: J | null = null,
  extra: J = {},
): J => ({
  v: 1,
  code: 'a1b2c3d4',
  status,
  bpo: 6,
  summary: {
    a: { name: 'Lions', score: '168/6', overs: '20' },
    b: { name: 'Tigers', score: '145/10', overs: '19.3' },
  },
  innings,
  commentary,
  live,
  ...extra,
});
const inn = (
  team: string,
  score: number,
  wkts: number,
  overs: string,
  balls: number,
) => ({
  team,
  score,
  wkts,
  overs,
  balls,
  max_overs: 20,
});
const ball = (
  over: string,
  label: string,
  kind: string,
  text: string,
  extra: J = {},
) => ({
  inn: 1,
  over,
  label,
  kind,
  text,
  ...extra,
});

/**
 * Following a public match's live score from a phone or a browser, ported
 * from supabase/tests/live_follow_test.sql: follow_match, unfollow_match,
 * match_following, web_push_key, the on_match_card trigger (now the
 * match.card.changed listener), live_flush (catch-up job), live_drop_tokens
 * and the 3-day cleanup.
 */
describe('notifications: following a live match', () => {
  let t: TestApp;
  let clubId: string;
  const fcm = new FakeFcm();
  const web = new FakeWebPush();

  beforeAll(async () => {
    t = await createTestApp({
      configure: (b) =>
        b
          .overrideProvider(FcmClient)
          .useValue(fcm)
          .overrideProvider(WebPushClient)
          .useValue(web),
    });
    const owner = await createUser(t);
    clubId = (await createClub(t, owner, { name: 'Lahore Lions' })).id;
  });
  afterAll(() => t.close());
  beforeEach(() => {
    fcm.sent = [];
    fcm.outcomes.clear();
    web.sent = [];
    web.outcomes.clear();
  });

  /** A match whose short code is the first 8 hex digits of `hex`. */
  async function match(
    hex: string,
    over: Partial<typeof matches.$inferInsert> = {},
  ) {
    const id = `${hex.padEnd(8, '0')}-0000-4000-8000-${randomUUID().slice(-12)}`;
    const [m] = await t.db
      .insert(matches)
      .values({
        id,
        clubId,
        teamA: 'Lions',
        teamB: 'Tigers',
        status: 'upcoming',
        ...over,
      })
      .returning();
    return m!;
  }

  const follow = (
    code: string,
    token: string,
    platform?: string | null,
    auth?: Record<string, string>,
  ) => {
    const r = t.http.post('/v1/public/live-follows');
    if (auth) void r.set(auth);
    return r.send(
      platform === undefined ? { code, token } : { code, token, platform },
    );
  };
  const following = async (token: string): Promise<string[]> =>
    (
      await t.http
        .post('/v1/public/live-follows/following')
        .send({ token })
        .expect(200)
    ).body.codes;
  const followsOf = (token: string) =>
    t.db
      .select()
      .from(notifyMatchFollows)
      .where(eq(notifyMatchFollows.token, token));

  /** The scorer saved: the public card changed from `previous` to `next`. */
  async function scored(
    m: { id: string; shortId: string | null; isPublic?: boolean },
    next: J,
    previous: J | null,
  ) {
    await t.db
      .update(matches)
      .set({ publicCard: next })
      .where(eq(matches.id, m.id));
    const e: DomainEventMap['match.card.changed'] = {
      matchId: m.id,
      clubId,
      shortId: m.shortId,
      isPublic: m.isPublic ?? true,
      card: next,
      previousCard: previous,
    };
    t.get(DomainEvents).emit('match.card.changed', e);
    await t.settle();
  }
  const live = () => fcm.sent.filter((m) => m.data?.type === 'live');
  /** As if the last send was `seconds` ago. */
  const sentAgo = (matchId: string, seconds: number) =>
    t.db
      .update(notifyLiveSent)
      .set({ at: sql`now() - make_interval(secs => ${seconds})` })
      .where(eq(notifyLiveSent.matchId, matchId));
  const sentRow = async (matchId: string) =>
    (
      await t.db
        .select()
        .from(notifyLiveSent)
        .where(eq(notifyLiveSent.matchId, matchId))
    )[0];

  describe('follow (follow_match, match_following, unfollow_match)', () => {
    it('anyone with the link follows from the app or a browser; bad tokens, platforms and matches are refused', async () => {
      const m = await match('a1b2c3d4');
      await match('b1b2c3d4', { status: 'completed' });
      await match('c1b2c3d4', { isPublic: false });

      const ok = await follow('a1b2c3d4', PHONE, 'android').expect(200);
      expect(ok.body).toEqual({
        matchId: m.id,
        code: 'a1b2c3d4',
        status: 'upcoming',
      });
      await follow('a1b2-c3d4', WEB, 'web').expect(200);

      const short = await follow('a1b2c3d4', 'short', 'android').expect(400);
      expect(short.body).toMatchObject({
        code: 'PUSH_TOKEN_INVALID',
        message: "This phone or browser can't get alerts",
        details: { why: 'token' },
      });
      const evil = await follow(
        'a1b2c3d4',
        'https://evil.example/hook',
        'web',
      ).expect(400);
      expect(evil.body.details).toEqual({ why: 'token' });
      const email = await follow('a1b2c3d4', PHONE, 'email').expect(400);
      expect(email.body).toMatchObject({
        code: 'FOLLOW_PLATFORM_INVALID',
        details: { why: 'platform' },
      });
      await follow('a1b2c3d4', PHONE, null).expect(400);
      const priv = await follow('c1b2c3d4', PHONE, 'android').expect(404);
      expect(priv.body).toMatchObject({
        code: 'MATCH_NOT_FOUND',
        details: { why: 'missing' },
      });
      const ended = await follow('b1b2c3d4', PHONE, 'android').expect(422);
      expect(ended.body).toMatchObject({
        code: 'MATCH_ENDED',
        message: 'This match has ended',
        details: { why: 'ended' },
      });
      const unknown = await follow('ffffffff', PHONE, 'android').expect(404);
      expect(unknown.body.details).toEqual({ why: 'missing' });
      await t.http
        .post('/v1/public/live-follows')
        .send({ code: 'a1b2c3d4' })
        .expect(400);

      expect(await following(PHONE)).toEqual(['a1b2c3d4']);
      expect(await following(`  ${PHONE}  `)).toEqual(['a1b2c3d4']);
      const rows = await t.db
        .select()
        .from(notifyMatchFollows)
        .where(eq(notifyMatchFollows.matchId, m.id));
      expect(rows).toHaveLength(2);
      expect(rows.find((r) => r.token === WEB)!.platform).toBe('web');
      expect(rows.find((r) => r.token === PHONE)!.platform).toBe('android');

      // The app is the default platform.
      await follow('a1b2c3d4', PHONE2).expect(200);
      expect((await followsOf(PHONE2))[0]!.platform).toBe('android');
    });

    it('a signed-in follower is remembered, also when they follow again signed out', async () => {
      await match('a2b2c3d4');
      const u = await createUser(t);
      const token = 'fcmTokenSIGNEDINAAAAAAAAAAAAAAAA:APA91b';
      await follow('a2b2c3d4', token, 'android', u.auth).expect(200);
      await follow('a2b2c3d4', token, 'android').expect(200);
      const rows = await followsOf(token);
      expect(rows).toHaveLength(1);
      expect(rows[0]!.userId).toBe(u.id);
    });

    it('following again keeps one row; at most 10 matches per phone, the oldest goes; unfollow removes it', async () => {
      const token = 'fcmTokenTENMATCHESAAAAAAAAAAAAAA:APA91b';
      await match('a3b2c3d4');
      await follow('a3b2c3d4', token).expect(200);
      await follow('a3b2c3d4', token).expect(200);
      expect(await followsOf(token)).toHaveLength(1);
      for (let g = 1; g <= 11; g++) {
        const code = `d${String(g).padStart(7, '0')}`;
        await match(code);
        await follow(code, token).expect(200);
      }
      const codes = await following(token);
      expect(codes).toHaveLength(10);
      expect(codes).not.toContain('a3b2c3d4');
      expect(codes).not.toContain('d0000001');
      expect(codes[0]).toBe('d0000011');

      await t.http
        .post('/v1/public/live-follows/unfollow')
        .send({ code: 'd0000011', token })
        .expect(200, { removed: 1 });
      await t.http
        .post('/v1/public/live-follows/unfollow')
        .send({ code: 'd0000011', token })
        .expect(200, { removed: 0 });
      expect(await followsOf(token)).toHaveLength(9);
      await t.http
        .post('/v1/public/live-follows/unfollow')
        .send({ code: 'd0000010' })
        .expect(400);
    });
  });

  describe('web push key (web_push_key)', () => {
    it('the page gets the public half, made once and kept', async () => {
      const first = await t.http.get('/v1/public/web-push-key').expect(200);
      expect(first.body).toEqual({
        publicKey: expect.stringMatching(/^[A-Za-z0-9_-]{87}$/),
      });
      const again = await t.http.get('/v1/public/web-push-key').expect(200);
      expect(again.body.publicKey).toBe(first.body.publicKey);
      const [cfg] = await t.db.select().from(notifyConfig);
      expect(cfg!.vapidPublic).toBe(first.body.publicKey);
      expect(cfg!.vapidPrivate).not.toBe('');
      expect(JSON.stringify(first.body)).not.toContain(cfg!.vapidPrivate);
    });
  });

  describe('live updates (the match.card.changed listener)', () => {
    it('start, quiet balls held to one per 3 seconds, wickets at once, the result last and the follows dropped', async () => {
      const m = await match('e1b2c3d4');
      await follow('e1b2c3d4', PHONE, 'android').expect(200);
      await follow('e1b2c3d4', WEB, 'web').expect(200);

      const upcoming = card('upcoming', []);
      const started = card('live', [], [], null, {
        toss: 'Lions won the toss',
      });
      await t.db
        .update(matches)
        .set({ status: 'live' })
        .where(eq(matches.id, m.id));
      await scored(m, started, upcoming);
      expect(live()).toHaveLength(1);
      expect(live()[0]).toMatchObject({
        token: PHONE,
        data: {
          type: 'live',
          kind: 'start',
          code: 'e1b2c3d4',
          match: m.id,
          big: '1',
          final: '0',
          title: 'Lions vs Tigers has started',
          body: 'Lions won the toss',
        },
        android: {
          priority: 'HIGH',
          ttl: '600s',
          collapse_key: 'live-e1b2c3d4',
        },
      });
      expect(web.sent).toEqual([
        {
          endpoint: WEB,
          opts: { ttl: 300, urgency: 'high', topic: 'livee1b2c3d4' },
        },
      ]);

      // A quiet ball right after another send waits.
      const one = card(
        'live',
        [inn('Lions', 1, 0, '0.1', 1)],
        [ball('0.1', '1', 'run', 'x')],
      );
      await scored(m, one, started);
      expect(live()).toHaveLength(1);
      expect((await sentRow(m.id))!.pending).toBe(true);

      // After the gap the next ball goes.
      await sentAgo(m.id, 6);
      const two = card(
        'live',
        [inn('Lions', 2, 0, '0.2', 2)],
        [ball('0.2', '1', 'run', 'y')],
      );
      await scored(m, two, one);
      expect(live()).toHaveLength(2);
      expect(live()[1]!.data).toMatchObject({
        kind: 'ball',
        big: '0',
        title: 'Lions 2/0 (0.2 ov)',
      });
      expect(live()[1]!.android).toMatchObject({ ttl: '120s' });

      // A wicket goes at once, however soon.
      const out = card(
        'live',
        [inn('Lions', 2, 1, '0.3', 3)],
        [ball('0.3', 'W', 'wicket', 'z', { dis: 'Bilal b Hamza 1 (2b)' })],
      );
      await scored(m, out, two);
      expect(live()).toHaveLength(3);
      expect(live()[2]!.data).toMatchObject({
        kind: 'wicket',
        big: '1',
        title: 'Wicket! Bilal b Hamza 1 (2b)',
      });
      const seqs = live().map((x) => Number(x.data!.seq));
      expect(seqs).toEqual([...seqs].sort((a, b) => a - b));

      // The same card again says nothing.
      await scored(m, out, out);
      expect(live()).toHaveLength(3);

      // The result goes as the last one, and the follows are dropped.
      const done = card('completed', [inn('Lions', 2, 1, '0.3', 3)], [], null, {
        result: 'No result',
      });
      await scored(m, done, out);
      expect(live()).toHaveLength(4);
      expect(live()[3]!.data).toMatchObject({
        kind: 'result',
        final: '1',
        title: 'No result',
      });
      expect(live()[3]!.android).toMatchObject({ ttl: '3600s' });
      expect(web.sent.at(-1)!.opts.ttl).toBe(3600);
      expect(
        await t.db
          .select()
          .from(notifyMatchFollows)
          .where(eq(notifyMatchFollows.matchId, m.id)),
      ).toHaveLength(0);
      expect(await sentRow(m.id)).toBeUndefined();
    });

    it('a match nobody follows, or a private one, sends nothing', async () => {
      const lonely = await match('f1b2c3d4');
      await scored(
        lonely,
        card('live', [inn('Lions', 2, 1, '0.3', 3)]),
        card('upcoming', []),
      );
      const hidden = await match('f2b2c3d4');
      await follow('f2b2c3d4', PHONE, 'android').expect(200);
      await t.db
        .update(matches)
        .set({ isPublic: false })
        .where(eq(matches.id, hidden.id));
      await scored(
        { ...hidden, isPublic: false },
        card('live', [inn('Lions', 2, 1, '0.3', 3)]),
        card('upcoming', []),
      );
      expect(live()).toHaveLength(0);
      expect(web.sent).toHaveLength(0);
    });

    it('phones and browsers that are gone stop being followers', async () => {
      const m = await match('f3b2c3d4');
      const deadPhone = 'fcmTokenDEADAAAAAAAAAAAAAAAAAAAAAAA:APA91b';
      const deadWeb = 'https://updates.push.services.mozilla.com/wpush/v2/dead';
      await follow('f3b2c3d4', deadPhone, 'android').expect(200);
      await follow('f3b2c3d4', deadWeb, 'web').expect(200);
      await follow('f3b2c3d4', PHONE2, 'android').expect(200);
      fcm.outcomes.set(deadPhone, 'gone');
      web.outcomes.set(deadWeb, 'gone');
      await scored(
        m,
        card('live', [], [], null, { toss: 'x' }),
        card('upcoming', []),
      );
      expect(
        live()
          .map((x) => x.token)
          .sort(),
      ).toEqual([deadPhone, PHONE2].sort());
      expect(await followsOf(deadPhone)).toHaveLength(0);
      expect(await followsOf(deadWeb)).toHaveLength(0);
      expect(await following(PHONE2)).toContain('f3b2c3d4');
    });
  });

  describe('catch-up (live_flush, every 5 seconds)', () => {
    it('a held ball goes a few seconds later as the latest score, once; then nothing when nobody follows', async () => {
      const follows = t.get(LiveFollowService);
      const m = await match('e5b2c3d4');
      await follow('e5b2c3d4', PHONE, 'android').expect(200);
      const started = card('live', [], [], null, {
        toss: 'Lions won the toss',
      });
      await scored(m, started, card('upcoming', []));
      const one = card(
        'live',
        [inn('Lions', 1, 0, '0.1', 1)],
        [ball('0.1', '1', 'run', 'x')],
      );
      await scored(m, one, started);
      const two = card(
        'live',
        [inn('Lions', 5, 0, '0.2', 2)],
        [ball('0.2', '4', 'four', 'y'), ball('0.1', '1', 'run', 'x')],
      );
      await scored(m, two, one);
      expect(live()).toHaveLength(1); // two quick balls after the start are held
      expect((await sentRow(m.id))!.pending).toBe(true);

      expect(await follows.flush()).toBe(0); // the catch-up waits out the gap too
      expect(live()).toHaveLength(1);

      await sentAgo(m.id, 4);
      expect(await follows.flush()).toBe(1);
      const caught = live().find((x) => x.data!.kind === 'ball')!;
      expect(caught.data!.title).toBe('Lions 5/0 (0.2 ov)'); // both balls in one
      expect(caught.data!.lines!.split('\n')[0]).toBe('0.2  4 · y'); // newest ball first
      const row = await sentRow(m.id);
      expect(row!.pending).toBe(false);
      expect(
        (row!.card as { innings: { score: number }[] }).innings[0]!.score,
      ).toBe(5);
      expect(await follows.flush()).toBe(0);
      expect(live()).toHaveLength(2);

      // Worked out against what followers saw: a fan comment alone sends nothing.
      await sentAgo(m.id, 4);
      const fan = card(
        'live',
        [inn('Lions', 5, 0, '0.2', 2)],
        [
          { kind: 'fan', name: 'Ali', text: 'come on' },
          ball('0.2', '4', 'four', 'y'),
          ball('0.1', '1', 'run', 'x'),
        ],
      );
      await scored(m, fan, two);
      expect(live()).toHaveLength(2);

      // A ball after the gap goes at once; the one right after it is held.
      const three = card(
        'live',
        [inn('Lions', 6, 0, '0.3', 3)],
        [ball('0.3', '1', 'run', 'z')],
      );
      await scored(m, three, fan);
      const four = card(
        'live',
        [inn('Lions', 7, 0, '0.4', 4)],
        [ball('0.4', '1', 'run', 'w')],
      );
      await scored(m, four, three);
      expect(live()).toHaveLength(3);
      expect((await sentRow(m.id))!.pending).toBe(true);

      // Held, then everyone unfollows: nothing goes, and it is no longer owed.
      await t.http
        .post('/v1/public/live-follows/unfollow')
        .send({ code: 'e5b2c3d4', token: PHONE })
        .expect(200, { removed: 1 });
      await sentAgo(m.id, 4);
      await makeLive(t);
      await expect(t.get(NotificationsJobs).liveCatchUp()).resolves.toBe(true);
      expect(live()).toHaveLength(3);
      expect((await sentRow(m.id))!.pending).toBe(false);
    });
  });

  describe('cleanup (daily)', () => {
    it('follows older than three days go', async () => {
      await match('e6b2c3d4');
      const old = 'fcmTokenOLDFOLLOWAAAAAAAAAAAAAAAAA:APA91b';
      const fresh = 'fcmTokenFRESHFOLLOWAAAAAAAAAAAAAAA:APA91b';
      await follow('e6b2c3d4', old).expect(200);
      await follow('e6b2c3d4', fresh).expect(200);
      await t.db
        .update(notifyMatchFollows)
        .set({ createdAt: sql`now() - interval '3 days 1 minute'` })
        .where(eq(notifyMatchFollows.token, old));
      await expect(t.get(NotificationsJobs).liveFollowCleanup()).resolves.toBe(
        true,
      );
      expect(await followsOf(old)).toHaveLength(0);
      expect(await followsOf(fresh)).toHaveLength(1);
    });
  });
});
