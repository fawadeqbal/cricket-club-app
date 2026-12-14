import { asc, eq, like, sql } from 'drizzle-orm';
import pg from 'pg';
import { PG_POOL } from '../../src/database/database.module.js';
import { siteEvents, siteVisits } from '../../src/database/schema/index.js';
import { createClub, createUser, type TestUser } from '../support/factories.js';
import { createTestApp, type TestApp } from '../support/test-app.js';

/**
 * close() drops the test database while the pools' last connections may still
 * be closing; the server's goodbye then reaches a pool with no error listener
 * and fails the run. Ignore it.
 */
async function closeQuietly(t: TestApp): Promise<void> {
  const ignore = () => undefined;
  t.get<pg.Pool>(PG_POOL).on('error', ignore);
  (t.db as unknown as { $client: pg.Pool }).$client.on('error', ignore);
  await t.close();
}

// Ports supabase/tests/site_analytics_test.sql: what the website sends, how a
// visit is counted and classified, what is dropped, and what admin → Marketing
// site reads. (Classifying sources and devices: site-classify.spec.ts.)

const ANDROID =
  'Mozilla/5.0 (Linux; Android 14; SM-A145F) AppleWebKit/537.36 Chrome/131.0 Mobile Safari/537.36';
const IPHONE =
  'Mozilla/5.0 (iPhone; CPU iPhone OS 18_1 like Mac OS X) AppleWebKit/605.1.15 Version/18.1 Mobile/15E148 Safari/604.1';
const GOOGLEBOT =
  'Mozilla/5.0 (compatible; Googlebot/2.1; +http://www.google.com/bot.html)';
const WINDOWS = 'Mozilla/5.0 (Windows NT 10.0) Chrome/131.0 Safari/537.36';

describe('site analytics', () => {
  let t: TestApp;
  let owner: TestUser; // platform owner
  let billing: TestUser; // platform billing admin
  let clubOwner: TestUser;

  /** A browser in Lahore by default, as the CDN in front passes it on. */
  const track = (
    p: unknown,
    ua: string,
    place: { country?: string; city?: string; region?: string } = {},
  ) =>
    t.http
      .post('/v1/public/site/track')
      .set('User-Agent', ua)
      .set('cf-ipcountry', place.country ?? 'PK')
      .set('cf-ipcity', place.city ?? 'Lahore')
      .set('cf-region', place.region ?? 'Punjab')
      .send({ p })
      .expect(204);
  const visit = async (id: string) =>
    (await t.db.select().from(siteVisits).where(eq(siteVisits.id, id)))[0];

  beforeAll(async () => {
    t = await createTestApp();
    owner = await createUser(t, { platformRole: 'owner' });
    billing = await createUser(t, { platformRole: 'billing' });
    clubOwner = await createUser(t);
    await createClub(t, clubOwner);

    const v1 = { v: 'v_visit0000001', u: 'u_person000001' };
    await track(
      {
        k: 'view',
        ...v1,
        p: '/?utm_source=whatsapp&utm_campaign=eid-cup',
        r: '',
        l: 'en-PK',
        h: 'cricket.fawadiqbal.dev',
      },
      ANDROID,
    );
    await track({ k: 'view', ...v1, p: '/pricing/' }, ANDROID);
    await track(
      { k: 'click', ...v1, p: '/pricing/', b: 'pricing_free', t: 'download' },
      ANDROID,
    );
    await track({ k: 'view', ...v1, p: '/download/' }, ANDROID);
    await track(
      { k: 'click', ...v1, p: '/download/', b: 'download_auto', t: 'apk' },
      ANDROID,
    );
    await track({ k: 'leave', ...v1, s: 95 }, ANDROID);
    // someone else's visit id: ignored
    await track(
      { k: 'view', v: 'v_visit0000001', u: 'u_intruder0001', p: '/help/' },
      ANDROID,
    );
    // an iPhone reading one page
    await track(
      {
        k: 'view',
        v: 'v_visit0000002',
        u: 'u_person000002',
        p: '/ur/',
        r: 'https://www.google.com/',
        l: 'ur',
      },
      IPHONE,
      { country: 'AE', city: 'Dubai' },
    );
    // dropped: a bot, a bad id, a bad event, junk
    await track(
      { k: 'view', v: 'v_bot000000001', u: 'u_bot000000001', p: '/' },
      GOOGLEBOT,
    );
    await track({ k: 'view', v: 'nope', u: 'u_person000003', p: '/' }, WINDOWS);
    await track(
      { k: 'drop table', v: 'v_visit0000003', u: 'u_person000003', p: '/' },
      WINDOWS,
    );
    await track('just a string', WINDOWS);
    await t.http
      .post('/v1/public/site/track')
      .set('User-Agent', WINDOWS)
      .send([1, 2])
      .expect(204);
  });
  afterAll(() => closeQuietly(t));

  // ================================================================ tracking

  it('two visits counted, bots and junk dropped', async () => {
    expect(await t.db.$count(siteVisits)).toBe(2);
  });

  it('visit 1: 3 pages, 2 button presses, 1 download, 95 seconds', async () => {
    expect(await visit('v_visit0000001')).toMatchObject({
      pages: 3,
      clicks: 2,
      downloads: 1,
      seconds: 95,
    });
  });

  it('visit 1 came from the WhatsApp campaign and landed on the home page, in Lahore on a phone', async () => {
    expect(await visit('v_visit0000001')).toMatchObject({
      source: 'whatsapp',
      medium: 'social',
      campaign: 'eid-cup',
      landingPath: '/',
      country: 'PK',
      region: 'Punjab',
      city: 'Lahore',
      device: 'phone',
      os: 'Android',
      browser: 'Chrome',
      lang: 'en',
      lastButton: 'download_auto',
      visitorId: 'u_person000001',
    });
  });

  it('visit 2: Google, UAE, iPhone, Urdu', async () => {
    expect(await visit('v_visit0000002')).toMatchObject({
      source: 'google',
      medium: 'search',
      country: 'AE',
      city: 'Dubai',
      os: 'iOS',
      lang: 'ur',
      pages: 1,
    });
  });

  it('every view and press is kept, paths without the query', async () => {
    const events = await t.db
      .select()
      .from(siteEvents)
      .where(eq(siteEvents.visitId, 'v_visit0000001'))
      .orderBy(asc(siteEvents.id));
    expect(events.map((e) => [e.kind, e.path, e.button, e.target])).toEqual([
      ['view', '/', null, null],
      ['view', '/pricing/', null, null],
      ['click', '/pricing/', 'pricing_free', 'download'],
      ['view', '/download/', null, null],
      ['click', '/download/', 'download_auto', 'apk'],
    ]);
    expect(await t.db.$count(siteEvents, like(siteEvents.path, '%utm%'))).toBe(
      0,
    );
  });

  it('the country comes from the time zone when the network does not say', async () => {
    await t.http
      .post('/v1/public/site/track')
      .set('User-Agent', WINDOWS)
      .set('cf-ipcountry', 'XX')
      .send({ k: 'view', v: 'v_visit0000009', u: 'u_person000009', c: 'GB' })
      .expect(204);
    expect(await visit('v_visit0000009')).toMatchObject({
      country: 'GB',
      region: null,
      city: null,
      device: 'computer',
      landingPath: '/',
    });
    await t.db.delete(siteVisits).where(eq(siteVisits.id, 'v_visit0000009'));
  });

  // ================================================================ access

  it('the website, signed-out callers and club owners cannot read the report or the visits', async () => {
    await t.http.get('/v1/admin/site/report').expect(401);
    await t.http.get('/v1/admin/site/visits').expect(401);
    await t.http
      .get('/v1/admin/site/report?days=7')
      .set(clubOwner.auth)
      .expect(403);
    await t.http.get('/v1/admin/site/visits').set(clubOwner.auth).expect(403);
  });

  it('any platform admin reads them, billing included', async () => {
    await t.http.get('/v1/admin/site/report').set(billing.auth).expect(200);
    await t.http.get('/v1/admin/site/visits').set(billing.auth).expect(200);
  });

  // ================================================================ report

  it('report: totals, days, channels, campaigns, buttons, places and who is on now', async () => {
    const { body } = await t.http
      .get('/v1/admin/site/report?days=7')
      .set(owner.auth)
      .expect(200);
    expect(body.totals).toMatchObject({
      visits: 2,
      visitors: 2,
      engagedVisits: 1,
      clickedVisits: 1,
      downloadedVisits: 1,
      pageViews: 4,
    });
    expect(body.daily.length).toBeGreaterThanOrEqual(7);
    expect(body.daily.length).toBeLessThanOrEqual(8);
    expect(['whatsapp', 'google']).toContain(body.sources[0].source);
    expect(body.campaigns[0].campaign).toBe('eid-cup');
    expect(body.buttons).toHaveLength(2);
    const pk = body.countries.find(
      (c: { country: string }) => c.country === 'PK',
    );
    expect(pk.regions[0].name).toBe('Punjab');
    expect(body.live.now).toBe(2);
    expect(['downloaded', 'reading']).toContain(body.live.recent[0].did);
  });

  it('report: the number of days is kept between 1 and 365', async () => {
    const one = await t.http
      .get('/v1/admin/site/report?days=0')
      .set(owner.auth)
      .expect(200);
    expect(one.body.days).toBe(1);
    const year = await t.http
      .get('/v1/admin/site/report?days=5000')
      .set(owner.auth)
      .expect(200);
    expect(year.body.days).toBe(365);
    await t.http
      .get('/v1/admin/site/report?days=soon')
      .set(owner.auth)
      .expect(400);
  });

  it('visits: filter by what they did, search by place, counts per outcome', async () => {
    const downloaded = await t.http
      .get('/v1/admin/site/visits?days=7&page=1&pageSize=20&did=downloaded')
      .set(owner.auth)
      .expect(200);
    expect(downloaded.body.total).toBe(1);
    expect(downloaded.body.items[0]).toMatchObject({
      did: 'downloaded',
      city: 'Lahore',
      campaign: 'eid-cup',
      pages: 3,
      seconds: 95,
      button: 'download_auto',
    });
    const dubai = await t.http
      .get('/v1/admin/site/visits?q=%20DUBAI%20')
      .set(owner.auth)
      .expect(200);
    expect(dubai.body.items).toHaveLength(1);
    expect(dubai.body.items[0].city).toBe('Dubai');
    const all = await t.http
      .get('/v1/admin/site/visits')
      .set(owner.auth)
      .expect(200);
    expect(all.body.counts.all).toBe(2);
    expect(all.body.total).toBe(2);
    const google = await t.http
      .get('/v1/admin/site/visits?source=google')
      .set(owner.auth)
      .expect(200);
    expect(google.body.total).toBe(1);
  });

  it('a busy visitor id starts at most 40 visits a day, and a visit counts at most 300 events', async () => {
    await t.db.insert(siteVisits).values(
      Array.from({ length: 40 }, (_, i) => ({
        id: `v_busy${String(i).padStart(8, '0')}`,
        visitorId: 'u_busybusy0001',
        landingPath: '/',
      })),
    );
    await track(
      { k: 'view', v: 'v_busy99999999', u: 'u_busybusy0001' },
      WINDOWS,
    );
    expect(await visit('v_busy99999999')).toBeUndefined();

    await t.db
      .update(siteVisits)
      .set({ pages: 300 })
      .where(eq(siteVisits.id, 'v_busy00000000'));
    await track(
      { k: 'view', v: 'v_busy00000000', u: 'u_busybusy0001' },
      WINDOWS,
    );
    expect((await visit('v_busy00000000'))!.pages).toBe(300);
    await t.db
      .delete(siteVisits)
      .where(sql`${siteVisits.visitorId} = 'u_busybusy0001'`);
  });
});
