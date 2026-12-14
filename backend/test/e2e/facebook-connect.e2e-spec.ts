import { randomUUID } from 'node:crypto';
import { and, eq, sql } from 'drizzle-orm';
import {
  clubLive,
  fbChoices,
  fbConfig,
  fbOauthStates,
  fbPages,
  liveDestinations,
} from '../../src/database/schema/index.js';
import { DomainEvents } from '../../src/infra/events/domain-events.service.js';
import { FacebookConfig } from '../../src/modules/facebook/facebook.config.js';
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
import { createTestApp, type TestApp } from '../support/test-app.js';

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

const SIXTY_DAYS = 60 * 86_400;

describe('facebook connect (start, OAuth callback, offer, options, choose, save, result, accounts, checks)', () => {
  let t: TestApp;
  const fb = new FakeGraph();
  let n = 0;
  const uniq = () => `${Date.now()}${++n}`;

  beforeAll(async () => {
    t = await createTestApp({
      env: { FB_APP_SECRET: 'app-secret', FB_APP_ID: '42' },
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
  });

  async function proClub(plan: 'pro' | 'free' = 'pro') {
    const owner = await createUser(t, { name: 'Owner' });
    const club = await createClub(t, owner, { plan });
    return { owner, club };
  }

  /** A person who allowed everything, with a profile and pages. */
  function facebookLogin(
    opts: {
      granted?: string[];
      pages?: {
        id: string;
        name?: string;
        category?: string;
        access_token?: string;
      }[];
      me?: { id: string; name: string };
    } = {},
  ) {
    const granted = opts.granted ?? [
      'publish_video',
      'pages_manage_posts',
      'pages_show_list',
    ];
    fb.on('GET', 'oauth/access_token', (c) =>
      c.params.code
        ? { body: { access_token: 'short-token' } }
        : { body: { access_token: 'long-token', expires_in: SIXTY_DAYS } },
    );
    fb.on('GET', 'me/permissions', {
      body: {
        data: [
          ...granted.map((permission) => ({ permission, status: 'granted' })),
          { permission: 'pages_read_engagement', status: 'declined' },
        ],
      },
    });
    fb.on('GET', 'me', { body: opts.me ?? { id: 'u-1', name: 'Ali Khan' } });
    fb.on('GET', 'me/accounts', {
      body: {
        data: opts.pages ?? [
          {
            id: 'pg-1',
            name: 'Lions CC',
            category: 'Sports',
            access_token: 'ptok-1',
          },
          { id: 'pg-2', name: 'Alpha Fans', access_token: 'ptok-2' },
          { id: 'pg-3', name: 'No token' },
        ],
      },
    });
  }

  async function start(user: TestUser, clubId: string, kind?: string) {
    const res = await t.http
      .post(`/v1/clubs/${clubId}/facebook/connect`)
      .set(user.auth)
      .send(kind === undefined ? {} : { kind })
      .expect(201);
    return res.body as { state: string; url: string; elsewhereUrl: string };
  }

  const oauth = (query: Record<string, string>) =>
    t.http.get(`/v1/facebook/oauth?${new URLSearchParams(query)}`);

  const destinations = (clubId: string) =>
    t.db
      .select()
      .from(liveDestinations)
      .where(eq(liveDestinations.clubId, clubId));
  const pages = (clubId: string) =>
    t.db.select().from(fbPages).where(eq(fbPages.clubId, clubId));

  // -------------------------------------------------------------- start

  it('starts a login for owners and admins of a Pro club: a one-time code and the login links (legacy fb_connect_start)', async () => {
    const { owner, club } = await proClub();
    const s = await start(owner, club.id, 'all');
    expect(s.state).toMatch(/^[0-9a-f]{48}$/);
    expect(s.url).toBe(
      `http://localhost:3000/v1/facebook/oauth?state=${s.state}.x`,
    );
    expect(s.elsewhereUrl).toBe(
      `http://localhost:3000/v1/facebook/oauth?state=${s.state}.r`,
    );
    const [st] = await t.db
      .select()
      .from(fbOauthStates)
      .where(eq(fbOauthStates.state, s.state));
    expect(st).toMatchObject({
      clubId: club.id,
      userId: owner.id,
      kind: 'all',
    });

    const admin = await createUser(t);
    await addMember(t, club.id, 'admin', admin);
    const p = await start(admin, club.id);
    expect(p.url).toBe(
      `http://localhost:3000/v1/facebook/oauth?state=${p.state}`,
    );
    const u = await start(admin, club.id, 'profile');
    expect(u.url.endsWith(`${u.state}.u`)).toBe(true);

    // Codes older than an hour go when a new one is made.
    await t.db
      .update(fbOauthStates)
      .set({ createdAt: sql`now() - interval '2 hours'` })
      .where(eq(fbOauthStates.state, s.state));
    await start(owner, club.id);
    expect(
      await t.db
        .select()
        .from(fbOauthStates)
        .where(eq(fbOauthStates.state, s.state)),
    ).toHaveLength(0);
  });

  it('refuses scorers, members, Free clubs and unknown kinds', async () => {
    const { owner, club } = await proClub();
    const scorer = await createUser(t);
    await addMember(t, club.id, 'scorer', scorer);
    const member = await createUser(t);
    await addMember(t, club.id, 'member', member);

    const r1 = await t.http
      .post(`/v1/clubs/${club.id}/facebook/connect`)
      .set(scorer.auth)
      .send({ kind: 'all' })
      .expect(403);
    expect(r1.body.message).toBe(
      'Only the club owner or an admin can connect Facebook.',
    );
    await t.http
      .post(`/v1/clubs/${club.id}/facebook/connect`)
      .set(member.auth)
      .send({})
      .expect(403);
    const r2 = await t.http
      .post(`/v1/clubs/${club.id}/facebook/connect`)
      .set(owner.auth)
      .send({ kind: 'group' })
      .expect(400);
    expect(r2.body.code).toBe('BAD_KIND');

    const free = await proClub('free');
    const r3 = await t.http
      .post(`/v1/clubs/${free.club.id}/facebook/connect`)
      .set(free.owner.auth)
      .send({ kind: 'all' })
      .expect(403);
    expect(r3.body).toMatchObject({
      code: 'PLAN_REQUIRED',
      message:
        'Live streaming is a Pro feature. Start the free trial or upgrade to Pro.',
    });
    await t.http
      .post(`/v1/clubs/${club.id}/facebook/connect`)
      .send({})
      .expect(401);
  });

  // ----------------------------------------- one login for everything

  it('one login for everything: Facebook Login, the choice kept aside, the pick saved as destinations (fb-oauth, fb_connect_offer/result/options/choose)', async () => {
    const { owner, club } = await proClub();
    const s = await start(owner, club.id, 'all');

    // The app opens the link: on to Facebook Login.
    const go = await oauth({ state: `${s.state}.x` }).expect(302);
    const dialog = new URL(go.headers.location!);
    expect(`${dialog.origin}${dialog.pathname}`).toBe(
      'https://www.facebook.com/v26.0/dialog/oauth',
    );
    expect(Object.fromEntries(dialog.searchParams)).toEqual({
      client_id: '42',
      redirect_uri: 'http://localhost:3000/v1/facebook/oauth',
      state: `${s.state}.x`,
      scope:
        'pages_show_list,pages_read_engagement,pages_read_user_content,pages_manage_posts,pages_manage_engagement,publish_video',
      response_type: 'code',
      auth_type: 'rerequest',
    });
    expect(go.headers['cache-control']).toBe('no-store');

    // Still waiting for the login.
    await t.http
      .get(`/v1/clubs/${club.id}/facebook/connect/states/${s.state}`)
      .set(owner.auth)
      .expect(200, { state: 'waiting' });

    // Facebook sends the browser back with a code.
    facebookLogin();
    const back = await oauth({ state: `${s.state}.x`, code: 'fb-code' }).expect(
      302,
    );
    const ret = new URL(
      back.headers.location!.replace('com.cricketclubmanager.app:', 'http:'),
    );
    expect(
      back.headers.location!.startsWith(
        'com.cricketclubmanager.app://facebook?choice=',
      ),
    ).toBe(true);
    const choice = ret.searchParams.get('choice')!;
    expect(choice).toMatch(/^[0-9a-f]{48}$/);
    expect(fb.calls[0]).toMatchObject({
      base: 'https://graph.facebook.com/v26.0',
      method: 'GET',
      path: 'oauth/access_token',
      params: {
        client_id: '42',
        client_secret: 'app-secret',
        redirect_uri: 'http://localhost:3000/v1/facebook/oauth',
        code: 'fb-code',
      },
    });
    expect(fb.calls[1]!.params).toMatchObject({
      grant_type: 'fb_exchange_token',
      fb_exchange_token: 'short-token',
    });
    // The code is used up.
    expect(
      await t.db
        .select()
        .from(fbOauthStates)
        .where(eq(fbOauthStates.state, s.state)),
    ).toHaveLength(0);

    await t.http
      .get(`/v1/clubs/${club.id}/facebook/connect/states/${s.state}`)
      .set(owner.auth)
      .expect(200, { state: 'ok', choice });

    const opts = await t.http
      .get(`/v1/clubs/${club.id}/facebook/connect/choices/${choice}`)
      .set(owner.auth)
      .expect(200);
    expect(opts.body).toEqual({
      state: 'ok',
      account: { id: 'u-1', name: 'Ali Khan' },
      items: [
        {
          id: 'u-1',
          name: 'Ali Khan',
          kind: 'profile',
          category: '',
          on: false,
        },
        {
          id: 'pg-2',
          name: 'Alpha Fans',
          kind: 'page',
          category: '',
          on: false,
        },
        {
          id: 'pg-1',
          name: 'Lions CC',
          kind: 'page',
          category: 'Sports',
          on: false,
        },
      ],
    });
    // Tokens never leave the server.
    expect(JSON.stringify(opts.body)).not.toContain('tok');

    const picked = await t.http
      .post(`/v1/clubs/${club.id}/facebook/connect/choices/${choice}`)
      .set(owner.auth)
      .send({ ids: ['pg-1', 'u-1'] })
      .expect(200);
    expect(picked.body).toEqual({
      state: 'ok',
      names: ['Ali Khan', 'Lions CC'],
    });

    const ds = await destinations(club.id);
    expect(
      ds
        .map((d) => ({
          name: d.name,
          kind: d.kind,
          fbPageId: d.fbPageId,
          fbAccountId: d.fbAccountId,
          fbAccountName: d.fbAccountName,
          createdBy: d.createdBy,
          streamKey: d.streamKey,
        }))
        .sort((a, b) => a.name.localeCompare(b.name)),
    ).toEqual([
      {
        name: 'Ali Khan',
        kind: 'profile',
        fbPageId: 'u-1',
        fbAccountId: 'u-1',
        fbAccountName: 'Ali Khan',
        createdBy: owner.id,
        streamKey: '',
      },
      {
        name: 'Lions CC',
        kind: 'page',
        fbPageId: 'pg-1',
        fbAccountId: 'u-1',
        fbAccountName: 'Ali Khan',
        createdBy: owner.id,
        streamKey: '',
      },
    ]);
    const ps = await pages(club.id);
    const profile = ps.find((p) => p.pageId === 'u-1')!;
    expect(profile).toMatchObject({
      token: 'long-token',
      kind: 'profile',
      connectedBy: 'Ali Khan',
    });
    expect(
      Math.abs(profile.expiresAt!.getTime() - (Date.now() + SIXTY_DAYS * 1000)),
    ).toBeLessThan(60_000);
    expect(ps.find((p) => p.pageId === 'pg-1')).toMatchObject({
      token: 'ptok-1',
      kind: 'page',
      expiresAt: null,
    });
    expect(ps.find((p) => p.pageId === 'pg-2')).toBeUndefined();
    // The first picked becomes the club's default.
    const [cl] = await t.db
      .select()
      .from(clubLive)
      .where(eq(clubLive.clubId, club.id));
    expect(cl!.destinationId).toBe(ds.find((d) => d.fbPageId === 'u-1')!.id);

    // A choice is used once.
    await t.http
      .get(`/v1/clubs/${club.id}/facebook/connect/choices/${choice}`)
      .set(owner.auth)
      .expect(200, { state: 'expired' });

    // The accounts the club streams to (legacy live_accounts).
    const acc = await t.http
      .get(`/v1/clubs/${club.id}/facebook/accounts`)
      .set(owner.auth)
      .expect(200);
    expect(acc.body).toEqual([
      {
        provider: 'facebook',
        accountId: 'u-1',
        name: 'Ali Khan',
        places: 2,
        loginEnds: profile.expiresAt!.toISOString(),
      },
    ]);

    // Logging in again and picking only another page: the others stop
    // being destinations and their tokens go; the default moves.
    const s2 = await start(owner, club.id, 'all');
    fb.reset();
    facebookLogin();
    const back2 = await oauth({ state: `${s2.state}.x`, code: 'c2' }).expect(
      302,
    );
    const choice2 = new URL(
      back2.headers.location!.replace('com.cricketclubmanager.app:', 'http:'),
    ).searchParams.get('choice')!;
    const again = await t.http
      .get(`/v1/clubs/${club.id}/facebook/connect/choices/${choice2}`)
      .set(owner.auth)
      .expect(200);
    expect(
      again.body.items.map((i: { id: string; on: boolean }) => [i.id, i.on]),
    ).toEqual([
      ['u-1', true],
      ['pg-2', false],
      ['pg-1', true],
    ]);
    await t.http
      .post(`/v1/clubs/${club.id}/facebook/connect/choices/${choice2}`)
      .set(owner.auth)
      .send({ ids: ['pg-2'] })
      .expect(200, { state: 'ok', names: ['Alpha Fans'] });
    await t.settle();
    const ds2 = await destinations(club.id);
    expect(ds2.map((d) => d.fbPageId)).toEqual(['pg-2']);
    expect((await pages(club.id)).map((p) => p.pageId)).toEqual(['pg-2']);
    const [cl2] = await t.db
      .select()
      .from(clubLive)
      .where(eq(clubLive.clubId, club.id));
    expect(cl2!.destinationId).toBe(ds2[0]!.id);
  });

  it('keeps a connected default, renames a destination on a new login, and replaces a stream-key default', async () => {
    const { owner, club } = await proClub();
    const [key] = await t.db
      .insert(liveDestinations)
      .values({
        id: randomUUID(),
        clubId: club.id,
        name: 'YouTube',
        streamKey: 'yt-key',
      })
      .returning();
    await t.db
      .insert(clubLive)
      .values({ clubId: club.id, destinationId: key!.id });

    const s = await start(owner, club.id, 'all');
    facebookLogin({
      pages: [{ id: 'pg-9', name: 'Old name', access_token: 't9' }],
    });
    const back = await oauth({ state: `${s.state}.x`, code: 'c' }).expect(302);
    const choice = new URL(
      back.headers.location!.replace('com.cricketclubmanager.app:', 'http:'),
    ).searchParams.get('choice')!;
    await t.http
      .post(`/v1/clubs/${club.id}/facebook/connect/choices/${choice}`)
      .set(owner.auth)
      .send({ ids: ['pg-9'] })
      .expect(200);
    const fbDest = (await destinations(club.id)).find(
      (d) => d.fbPageId === 'pg-9',
    )!;
    let [cl] = await t.db
      .select()
      .from(clubLive)
      .where(eq(clubLive.clubId, club.id));
    // A stream key isn't a connected place: the page becomes the default.
    expect(cl!.destinationId).toBe(fbDest.id);
    // The stream-key destination wasn't in the login: it stays.
    expect((await destinations(club.id)).map((d) => d.name).sort()).toEqual([
      'Old name',
      'YouTube',
    ]);

    // Now the default is a connected page: a second page doesn't replace it.
    const s2 = await start(owner, club.id, 'all');
    fb.reset();
    facebookLogin({
      pages: [
        { id: 'pg-9', name: 'New name', access_token: 't9b' },
        { id: 'pg-10', name: 'Second', access_token: 't10' },
      ],
    });
    const back2 = await oauth({ state: `${s2.state}.x`, code: 'c' }).expect(
      302,
    );
    const choice2 = new URL(
      back2.headers.location!.replace('com.cricketclubmanager.app:', 'http:'),
    ).searchParams.get('choice')!;
    await t.http
      .post(`/v1/clubs/${club.id}/facebook/connect/choices/${choice2}`)
      .set(owner.auth)
      .send({ ids: ['pg-10', 'pg-9', 'not-offered'] })
      .expect(200, { state: 'ok', names: ['New name', 'Second'] });
    [cl] = await t.db
      .select()
      .from(clubLive)
      .where(eq(clubLive.clubId, club.id));
    expect(cl!.destinationId).toBe(fbDest.id);
    const renamed = (await destinations(club.id)).find(
      (d) => d.id === fbDest.id,
    )!;
    expect(renamed.name).toBe('New name');
    expect((await pages(club.id)).find((p) => p.pageId === 'pg-9')!.token).toBe(
      't9b',
    );
  });

  it("answers expired for another club's login and choice, refuses scorers, and refuses picking for a club without live streaming", async () => {
    const { owner, club } = await proClub();
    const other = await proClub();
    const s = await start(owner, club.id, 'all');
    facebookLogin();
    const back = await oauth({ state: `${s.state}.x`, code: 'c' }).expect(302);
    const choice = new URL(
      back.headers.location!.replace('com.cricketclubmanager.app:', 'http:'),
    ).searchParams.get('choice')!;

    // Another club's owner: their club has no such login.
    await t.http
      .get(`/v1/clubs/${other.club.id}/facebook/connect/states/${s.state}`)
      .set(other.owner.auth)
      .expect(200, { state: 'expired' });
    await t.http
      .get(`/v1/clubs/${other.club.id}/facebook/connect/choices/${choice}`)
      .set(other.owner.auth)
      .expect(200, { state: 'expired' });
    await t.http
      .post(`/v1/clubs/${other.club.id}/facebook/connect/choices/${choice}`)
      .set(other.owner.auth)
      .send({ ids: ['pg-1'] })
      .expect(200, { state: 'expired' });
    // Not a member of the club in the path.
    await t.http
      .get(`/v1/clubs/${club.id}/facebook/connect/choices/${choice}`)
      .set(other.owner.auth)
      .expect(403);

    const scorer = await createUser(t);
    await addMember(t, club.id, 'scorer', scorer);
    await t.http
      .get(`/v1/clubs/${club.id}/facebook/connect/states/${s.state}`)
      .set(scorer.auth)
      .expect(403);
    await t.http
      .get(`/v1/clubs/${club.id}/facebook/connect/choices/${choice}`)
      .set(scorer.auth)
      .expect(403);
    await t.http
      .post(`/v1/clubs/${club.id}/facebook/connect/choices/${choice}`)
      .set(scorer.auth)
      .send({ ids: ['pg-1'] })
      .expect(403);
    await t.http
      .get(`/v1/clubs/${club.id}/facebook/connect/states/${'0'.repeat(48)}`)
      .set(scorer.auth)
      .expect(200, { state: 'expired' });

    // The plan ran out between the login and the pick.
    await t.db.execute(
      sql`update public.clubs set plan = 'free' where id = ${club.id}`,
    );
    const res = await t.http
      .post(`/v1/clubs/${club.id}/facebook/connect/choices/${choice}`)
      .set(owner.auth)
      .send({ ids: ['pg-1'] })
      .expect(403);
    expect(res.body.code).toBe('PLAN_REQUIRED');
    expect(await destinations(club.id)).toHaveLength(0);
    // Still there to pick from once the plan is back.
    await t.db.execute(
      sql`update public.clubs set plan = 'pro' where id = ${club.id}`,
    );
    await t.http
      .get(`/v1/clubs/${club.id}/facebook/connect/choices/${choice}`)
      .set(owner.auth)
      .expect(200);

    // Choices last 30 minutes.
    await t.db
      .update(fbChoices)
      .set({ createdAt: sql`now() - interval '31 minutes'` })
      .where(eq(fbChoices.id, choice));
    await t.http
      .get(`/v1/clubs/${club.id}/facebook/connect/choices/${choice}`)
      .set(owner.auth)
      .expect(200, { state: 'expired' });
    await t.http
      .get(`/v1/clubs/${club.id}/facebook/connect/states/${s.state}`)
      .set(owner.auth)
      .expect(200, { state: 'expired' });
  });

  it('a login on another device ends on a page, and the app picks the choice up (".r")', async () => {
    const { owner, club } = await proClub();
    const s = await start(owner, club.id, 'all');
    const go = await oauth({ state: `${s.state}.r` }).expect(302);
    expect(new URL(go.headers.location!).searchParams.get('state')).toBe(
      `${s.state}.r`,
    );
    facebookLogin();
    const res = await oauth({ state: `${s.state}.r`, code: 'c' }).expect(200);
    expect(res.headers['content-type']).toContain('text/html');
    expect(res.text).toContain('Facebook connected');
    const r = await t.http
      .get(`/v1/clubs/${club.id}/facebook/connect/states/${s.state}`)
      .set(owner.auth)
      .expect(200);
    expect(r.body).toMatchObject({ state: 'ok', choice: expect.any(String) });

    // Cancelled on another device.
    const s2 = await start(owner, club.id, 'all');
    const c = await oauth({
      state: `${s2.state}.r`,
      error: 'access_denied',
    }).expect(200);
    expect(c.text).toContain('The Facebook login was cancelled.');
  });

  it("sends the app the reason when a login for everything doesn't work out", async () => {
    const { owner, club } = await proClub();
    const toApp = (res: { headers: Record<string, string> }) =>
      new URL(
        res.headers.location!.replace('com.cricketclubmanager.app:', 'http:'),
      ).searchParams.get('error');

    const s1 = await start(owner, club.id, 'all');
    expect(
      toApp(
        await oauth({ state: `${s1.state}.x`, error: 'access_denied' }).expect(
          302,
        ),
      ),
    ).toBe('cancelled');
    expect(
      toApp(
        await oauth({
          state: `${s1.state}.x`,
          error: 'server_error',
          error_description: 'Try later',
        }).expect(302),
      ),
    ).toBe('Try later');

    // Nothing allowed.
    facebookLogin({ granted: [] });
    expect(
      toApp(await oauth({ state: `${s1.state}.x`, code: 'c' }).expect(302)),
    ).toBe(
      "Facebook didn't allow going live on your profile or any page. Try again and allow everything Facebook asks.",
    );
    // The code was already used (or is older than 30 minutes).
    fb.reset();
    facebookLogin();
    const s2 = await start(owner, club.id, 'all');
    await oauth({ state: `${s2.state}.x`, code: 'c' }).expect(302);
    expect(
      toApp(await oauth({ state: `${s2.state}.x`, code: 'c' }).expect(302)),
    ).toBe('The login took too long. Try again.');
    // Facebook refused the code.
    fb.reset();
    fb.on('GET', 'oauth/access_token', {
      status: 400,
      body: { error: { message: 'Invalid verification code' } },
    });
    const s3 = await start(owner, club.id, 'all');
    expect(
      toApp(await oauth({ state: `${s3.state}.x`, code: 'bad' }).expect(302)),
    ).toBe('Facebook said: Invalid verification code');
    // No server-side secret.
    const cfg = t.get(FacebookConfig);
    Object.assign(cfg, { appSecret: '' });
    try {
      expect(toApp(await oauth({ state: `${s3.state}.x` }).expect(302))).toBe(
        "Facebook isn't set up on the server yet.",
      );
      const page = await oauth({ state: s3.state }).expect(500);
      expect(page.text).toContain('Facebook isn&#39;t set up yet');
    } finally {
      Object.assign(cfg, { appSecret: 'app-secret' });
    }
  });

  // ---------------------------------------- older apps' pages-only and profile-only logins

  it('connects the pages a pages-only login found and makes one the default (legacy fb_connect_save)', async () => {
    const { owner, club } = await proClub();
    const s = await start(owner, club.id, 'page');
    const go = await oauth({ state: s.state }).expect(302);
    expect(new URL(go.headers.location!).searchParams.get('scope')).toBe(
      'pages_show_list,pages_read_engagement,pages_read_user_content,pages_manage_posts,pages_manage_engagement',
    );
    facebookLogin({ me: { id: 'u-7', name: 'Sara' } });
    const res = await oauth({ state: s.state, code: 'c' }).expect(200);
    expect(res.text).toContain('Facebook page connected');
    expect(res.text).toContain('<b>Lions CC, Alpha Fans</b>');
    const ds = await destinations(club.id);
    expect(
      ds
        .map((d) => [d.fbPageId, d.kind, d.fbAccountId, d.fbAccountName])
        .sort((a, b) => String(a[0]).localeCompare(String(b[0]))),
    ).toEqual([
      ['pg-1', 'page', null, 'Sara'],
      ['pg-2', 'page', null, 'Sara'],
    ]);
    expect((await pages(club.id)).map((p) => p.connectedBy)).toEqual([
      'Sara',
      'Sara',
    ]);
    const [cl] = await t.db
      .select()
      .from(clubLive)
      .where(eq(clubLive.clubId, club.id));
    expect(cl!.destinationId).toBe(ds.find((d) => d.fbPageId === 'pg-1')!.id);

    // The same link again: expired.
    const again = await oauth({ state: s.state, code: 'c' }).expect(400);
    expect(again.text).toContain('This link has expired');
    // No state at all, or a made-up one.
    await oauth({}).expect(400);
    await oauth({ state: 'abc' }).expect(400);
  });

  it("connects a profile with a profile-only login, or says what Facebook didn't allow", async () => {
    const { owner, club } = await proClub();
    const s = await start(owner, club.id, 'profile');
    const go = await oauth({ state: `${s.state}.u` }).expect(302);
    expect(new URL(go.headers.location!).searchParams.get('scope')).toBe(
      'publish_video',
    );

    facebookLogin({ granted: ['pages_show_list'] });
    const no = await oauth({ state: `${s.state}.u`, code: 'c' }).expect(200);
    expect(no.text).toContain('Live videos weren&#39;t allowed');

    fb.reset();
    facebookLogin({
      granted: ['publish_video'],
      me: { id: 'u-5', name: 'Bilal' },
    });
    const ok = await oauth({ state: `${s.state}.u`, code: 'c' }).expect(200);
    expect(ok.text).toContain('Facebook profile connected');
    expect(ok.text).toContain('<b>Bilal</b>');
    const [d] = await destinations(club.id);
    expect(d).toMatchObject({
      kind: 'profile',
      fbPageId: 'u-5',
      fbAccountId: 'u-5',
      fbAccountName: 'Bilal',
    });
    const [p] = await pages(club.id);
    expect(p).toMatchObject({ kind: 'profile', token: 'long-token' });
    expect(p!.expiresAt).toBeInstanceOf(Date);

    // A pages-only login that found no page, or wasn't allowed to post.
    const s2 = await start(owner, club.id, 'page');
    fb.reset();
    facebookLogin({ granted: ['pages_show_list'] });
    expect(
      (await oauth({ state: s2.state, code: 'c' }).expect(200)).text,
    ).toContain('Posting wasn&#39;t allowed');
    fb.reset();
    facebookLogin({ pages: [] });
    expect(
      (await oauth({ state: s2.state, code: 'c' }).expect(200)).text,
    ).toContain('No Facebook page found');
    fb.reset();
    fb.on('GET', 'oauth/access_token', {
      status: 400,
      body: { error: { message: 'Code <expired>' } },
    });
    const bad = await oauth({ state: s2.state, code: 'c' }).expect(502);
    expect(bad.text).toContain('Facebook said: Code &lt;expired&gt;');
    const cancelled = await oauth({
      state: s2.state,
      error: 'access_denied',
      error_reason: 'user_denied',
    }).expect(200);
    expect(cancelled.text).toContain('Facebook said: user_denied.');
  });

  // ------------------------------------------------------------ checks

  /** A connected page or profile destination. */
  async function place(
    clubId: string,
    kind: 'page' | 'profile' = 'page',
    token: string | null = 'tok',
  ) {
    const pageId = `cp${uniq()}`;
    if (token)
      await t.db.insert(fbPages).values({ clubId, pageId, token, kind });
    const [d] = await t.db
      .insert(liveDestinations)
      .values({
        id: randomUUID(),
        clubId,
        name: pageId,
        kind,
        streamKey: '',
        fbPageId: pageId,
      })
      .returning();
    return { pageId, dest: d!.id };
  }
  const check = (user: TestUser, dest: string, body: object = {}) =>
    t.http
      .post(`/v1/facebook/destinations/${dest}/check`)
      .set(user.auth)
      .send(body);

  it("checks a page's followers (100 needed) and keeps an age refusal until a live works (legacy fb_check_live)", async () => {
    const { owner, club } = await proClub();
    const p = await place(club.id);
    fb.on('GET', p.pageId, { body: { followers_count: 57 } });
    const r1 = await check(owner, p.dest).expect(200);
    expect(r1.body).toMatchObject({ ok: false, reason: 'followers', n: 57 });
    expect(fb.calls[0]).toMatchObject({
      method: 'GET',
      path: p.pageId,
      params: { fields: 'followers_count', access_token: 'tok' },
    });
    let [d] = await t.db
      .select()
      .from(liveDestinations)
      .where(eq(liveDestinations.id, p.dest));
    expect(d).toMatchObject({
      followers: 57,
      liveCheck: { ok: false, reason: 'followers', n: 57 },
    });

    fb.on('GET', p.pageId, { body: { followers_count: 250 } });
    expect((await check(owner, p.dest).expect(200)).body).toMatchObject({
      ok: true,
      n: 250,
    });

    await t.db
      .update(liveDestinations)
      .set({
        liveCheck: { ok: false, reason: 'age', at: new Date().toISOString() },
      })
      .where(eq(liveDestinations.id, p.dest));
    expect((await check(owner, p.dest).expect(200)).body).toMatchObject({
      ok: false,
      reason: 'age',
      n: 250,
    });

    // An expired login is kept; another error answers what was known.
    fb.on('GET', p.pageId, {
      status: 400,
      body: { error: { code: 190, message: 'expired' } },
    });
    expect((await check(owner, p.dest).expect(200)).body).toMatchObject({
      ok: false,
      reason: 'expired',
    });
    fb.on('GET', p.pageId, {
      status: 500,
      body: { error: { code: 2, message: 'oops' } },
    });
    expect((await check(owner, p.dest).expect(200)).body).toMatchObject({
      ok: false,
      reason: 'expired',
    });
    [d] = await t.db
      .select()
      .from(liveDestinations)
      .where(eq(liveDestinations.id, p.dest));
    expect(d!.liveCheck).toMatchObject({ reason: 'expired' });

    // No token: expired, without asking Facebook.
    const gone = await place(club.id, 'page', null);
    const before = fb.calls.length;
    expect((await check(owner, gone.dest).expect(200)).body).toEqual({
      ok: false,
      reason: 'expired',
    });
    expect(fb.calls.length).toBe(before);
  });

  it('checks a profile with an unpublished test video (made, read, deleted), only when asked again or never checked', async () => {
    const { owner, club } = await proClub();
    const p = await place(club.id, 'profile');
    fb.on('POST', `${p.pageId}/live_videos`, { body: { id: 'test-v' } });
    fb.on('GET', 'test-v', { body: { video: { privacy: { value: 'SELF' } } } });
    const r = await check(owner, p.dest).expect(200);
    expect(r.body).toMatchObject({ ok: true, cap: 'only_me' });
    expect(fb.calls.map((c) => [c.method, c.path, c.params])).toEqual([
      [
        'POST',
        `${p.pageId}/live_videos`,
        {
          status: 'UNPUBLISHED',
          title: 'Test',
          privacy: '{"value":"EVERYONE"}',
          access_token: 'tok',
        },
      ],
      ['GET', 'test-v', { fields: 'video{privacy}', access_token: 'tok' }],
      ['POST', 'test-v', { method: 'delete', access_token: 'tok' }],
    ]);
    let [d] = await t.db
      .select()
      .from(liveDestinations)
      .where(eq(liveDestinations.id, p.dest));
    expect(d).toMatchObject({ cap: 'only_me', liveCheck: { ok: true } });

    // Checked before: the stored answer, unless forced.
    fb.calls = [];
    expect((await check(owner, p.dest).expect(200)).body).toMatchObject({
      ok: true,
    });
    expect(fb.calls).toHaveLength(0);

    fb.on('POST', `${p.pageId}/live_videos`, {
      status: 400,
      body: { error: { code: 100, message: 'Something odd' } },
    });
    const forced = await check(owner, p.dest, { force: true }).expect(200);
    expect(forced.body).toMatchObject({
      ok: null,
      reason: 'unknown',
      message: 'Something odd',
    });
    [d] = await t.db
      .select()
      .from(liveDestinations)
      .where(eq(liveDestinations.id, p.dest));
    expect(d!.liveCheck).toMatchObject({ reason: 'unknown' });
  });

  it("checks up to 6 of the club's pages not checked in 12 hours, not while Facebook's limits are half used (legacy fb_check_lives)", async () => {
    const { owner, club } = await proClub();
    for (let i = 0; i < 7; i++) await place(club.id);
    await place(club.id, 'profile');
    const fresh = await place(club.id);
    await t.db
      .update(liveDestinations)
      .set({ liveCheck: { ok: true, at: new Date().toISOString() } })
      .where(eq(liveDestinations.id, fresh.dest));
    fb.on('GET', /^cp/, { body: { followers_count: 120 } });

    await t.db
      .update(fbConfig)
      .set({ usage: { app: { call_count: 55 } }, usageAt: new Date() })
      .where(eq(fbConfig.id, 1));
    await t.http
      .post(`/v1/clubs/${club.id}/facebook/check-lives`)
      .set(owner.auth)
      .expect(200, { checked: 0 });
    expect(fb.calls).toHaveLength(0);

    await t.db
      .update(fbConfig)
      .set({ usage: null, usageAt: null })
      .where(eq(fbConfig.id, 1));
    await t.http
      .post(`/v1/clubs/${club.id}/facebook/check-lives`)
      .set(owner.auth)
      .expect(200, { checked: 6 });
    expect(fb.calls).toHaveLength(6);
    expect(fb.calls.every((c) => c.params.fields === 'followers_count')).toBe(
      true,
    );
    await t.http
      .post(`/v1/clubs/${club.id}/facebook/check-lives`)
      .set(owner.auth)
      .expect(200, { checked: 1 });
  });

  it('lets owners, admins and scorers see accounts and check places; refuses members and other clubs', async () => {
    const { owner, club } = await proClub();
    const scorer = await createUser(t);
    await addMember(t, club.id, 'scorer', scorer);
    const member = await createUser(t);
    await addMember(t, club.id, 'member', member);
    const p = await place(club.id);
    fb.on('GET', p.pageId, { body: { followers_count: 300 } });

    await t.http
      .get(`/v1/clubs/${club.id}/facebook/accounts`)
      .set(scorer.auth)
      .expect(200);
    await t.http
      .get(`/v1/clubs/${club.id}/facebook/accounts`)
      .set(member.auth)
      .expect(403);
    await check(scorer, p.dest).expect(200);
    await check(member, p.dest).expect(403);
    await t.http
      .post(`/v1/clubs/${club.id}/facebook/check-lives`)
      .set(scorer.auth)
      .expect(200);
    await t.http
      .post(`/v1/clubs/${club.id}/facebook/check-lives`)
      .set(member.auth)
      .expect(403);

    const other = await proClub();
    await check(other.owner, p.dest).expect(403);
    await check(owner, randomUUID()).expect(404);
    const accounts = await t.http
      .get(`/v1/clubs/${other.club.id}/facebook/accounts`)
      .set(other.owner.auth)
      .expect(200);
    expect(accounts.body).toEqual([]);
    // A stream-key destination is listed under its own id.
    const [key] = await t.db
      .insert(liveDestinations)
      .values({
        id: randomUUID(),
        clubId: other.club.id,
        name: 'Key place',
        streamKey: 'k',
      })
      .returning();
    expect(
      (
        await t.http
          .get(`/v1/clubs/${other.club.id}/facebook/accounts`)
          .set(other.owner.auth)
          .expect(200)
      ).body,
    ).toEqual([
      {
        provider: 'facebook',
        accountId: key!.id,
        name: 'Key place',
        places: 1,
        loginEnds: null,
      },
    ]);
  });

  it("forgets a deleted person's pending logins, choices and profile tokens (delete_my_account's Facebook part)", async () => {
    const { owner, club } = await proClub();
    const admin = await createUser(t);
    await addMember(t, club.id, 'admin', admin);
    const s = await start(admin, club.id, 'all');
    const s2 = await start(admin, club.id, 'all');
    facebookLogin();
    await oauth({ state: `${s2.state}.x`, code: 'c' }).expect(302);
    const prof = await place(club.id, 'profile');
    await t.db
      .update(liveDestinations)
      .set({ createdBy: admin.id })
      .where(eq(liveDestinations.id, prof.dest));
    const pagePlace = await place(club.id, 'page');
    await t.db
      .update(liveDestinations)
      .set({ createdBy: admin.id })
      .where(eq(liveDestinations.id, pagePlace.dest));
    const ownersLogin = await start(owner, club.id, 'all');

    t.get(DomainEvents).emit('auth.user.deleted', { userId: admin.id });
    await t.settle();
    const states = (
      await t.db
        .select()
        .from(fbOauthStates)
        .where(eq(fbOauthStates.clubId, club.id))
    ).map((x) => x.state);
    expect(states).not.toContain(s.state);
    expect(states).toContain(ownersLogin.state);
    expect(
      await t.db.select().from(fbChoices).where(eq(fbChoices.userId, admin.id)),
    ).toHaveLength(0);
    const left = (await pages(club.id)).map((p) => p.pageId);
    expect(left).not.toContain(prof.pageId);
    expect(left).toContain(pagePlace.pageId);
    expect(
      await t.db
        .select()
        .from(fbPages)
        .where(
          and(eq(fbPages.clubId, club.id), eq(fbPages.pageId, prof.pageId)),
        ),
    ).toHaveLength(0);
  });
});
