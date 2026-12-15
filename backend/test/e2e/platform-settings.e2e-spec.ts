import { EventEmitter2 } from '@nestjs/event-emitter';
import { eq } from 'drizzle-orm';
import {
  announcements,
  appSettings,
  plans,
} from '../../src/database/schema/index.js';
import type { DomainEventMap } from '../../src/infra/events/domain-events.js';
import { createUser, type TestUser } from '../support/factories.js';
import { createTestApp, type TestApp } from '../support/test-app.js';

/**
 * App settings, the website's config and announcements. Cases ported from
 * supabase/tests/admin_panel_test.sql ("billing cannot change the download
 * link", "owner changes payment accounts", "support writes an announcement",
 * "billing cannot write announcements") and admin_alerts_test.sql (button
 * links, promo codes, publishing once).
 */
describe('platform: app settings, site config and announcements', () => {
  let t: TestApp;
  let owner: TestUser;
  let billing: TestUser;
  let support: TestUser;
  let person: TestUser;
  const published: string[] = [];

  beforeAll(async () => {
    t = await createTestApp();
    owner = await createUser(t, { platformRole: 'owner' });
    billing = await createUser(t, { platformRole: 'billing' });
    support = await createUser(t, { platformRole: 'support' });
    person = await createUser(t);
    t.get(EventEmitter2).on(
      'platform.announcement.published',
      (e: DomainEventMap['platform.announcement.published']) => {
        published.push(e.announcementId);
      },
    );
  });
  afterAll(() => t.close());

  describe('app settings', () => {
    const patch = (as: TestUser, body: Record<string, unknown>) =>
      t.http.patch('/v1/admin/settings').set(as.auth).send(body);
    // Other suites expect website video on.
    afterAll(async () => {
      await t.db.update(appSettings).set({ websiteVideoOn: true });
    });

    it('anyone reads what the app needs, without who changed it', async () => {
      const res = await t.http.get('/v1/settings').expect(200);
      expect(res.body).toEqual({
        apkUrl: expect.stringMatching(/^https:\/\//),
        playUrl: '',
        appVersion: '',
        apkSize: '',
        payMethods: [],
        payNote: '',
        payWhatsapp: '',
        referralsOn: true,
        referralRewardDays: 30,
        referralDiscountPct: 10,
        referralMaxPerYear: 12,
        websiteVideoOn: true,
        // The one switch every client reads: Supabase until the move.
        backend: 'supabase',
        apiUrl: '',
        updatedAt: expect.any(String),
      });
    });

    it('every admin reads them in the panel; club users cannot', async () => {
      const res = await t.http
        .get('/v1/admin/settings')
        .set(billing.auth)
        .expect(200);
      expect(res.body).toMatchObject({ updatedBy: null, referralsOn: true });
      await t.http.get('/v1/admin/settings').set(person.auth).expect(403);
      await t.http.get('/v1/admin/settings').expect(401);
    });

    it('the owner changes payment accounts, links and invite rewards', async () => {
      const before = await t.http.get('/v1/settings').expect(200);
      const res = await patch(owner, {
        payNote: 'Use your club name',
        payWhatsapp: '+923001234567',
        payMethods: [
          {
            kind: 'easypaisa',
            title: 'Easypaisa',
            accountName: 'Fawad Iqbal',
            accountNumber: '03001234567',
          },
          { kind: 'bank', title: 'Meezan Bank', accountNumber: 'PK00MEZN' },
        ],
        apkUrl: ' https://example.com/app.apk ',
        playUrl: '',
        appVersion: '1.4.0',
        apkSize: '24 MB',
        referralsOn: false,
        referralRewardDays: 60,
        referralDiscountPct: 20,
        referralMaxPerYear: 6,
        websiteVideoOn: false,
      }).expect(200);
      expect(res.body).toMatchObject({
        payNote: 'Use your club name',
        payWhatsapp: '+923001234567',
        payMethods: [
          {
            kind: 'easypaisa',
            title: 'Easypaisa',
            accountName: 'Fawad Iqbal',
            accountNumber: '03001234567',
          },
          {
            kind: 'bank',
            title: 'Meezan Bank',
            accountName: '',
            accountNumber: 'PK00MEZN',
          },
        ],
        apkUrl: 'https://example.com/app.apk',
        appVersion: '1.4.0',
        apkSize: '24 MB',
        referralsOn: false,
        referralRewardDays: 60,
        referralDiscountPct: 20,
        referralMaxPerYear: 6,
        websiteVideoOn: false,
        updatedBy: owner.id,
      });
      expect(new Date(res.body.updatedAt).getTime()).toBeGreaterThanOrEqual(
        new Date(before.body.updatedAt).getTime(),
      );
      // Stored with the app's snake_case keys, as on Supabase.
      const [row] = await t.db
        .select()
        .from(appSettings)
        .where(eq(appSettings.id, 1));
      expect(row!.payMethods).toEqual([
        {
          kind: 'easypaisa',
          title: 'Easypaisa',
          account_name: 'Fawad Iqbal',
          account_number: '03001234567',
        },
        {
          kind: 'bank',
          title: 'Meezan Bank',
          account_name: '',
          account_number: 'PK00MEZN',
        },
      ]);
      // The app sees it at once.
      const app = await t.http.get('/v1/settings').expect(200);
      expect(app.body.payNote).toBe('Use your club name');
      expect(app.body).not.toHaveProperty('updatedBy');
      // Only what is sent changes.
      const one = await patch(owner, { payNote: 'Send the receipt' }).expect(
        200,
      );
      expect(one.body).toMatchObject({
        payNote: 'Send the receipt',
        appVersion: '1.4.0',
        referralRewardDays: 60,
      });
    });

    it('billing and support cannot change them', async () => {
      const b = await patch(billing, { apkUrl: 'https://x.example' }).expect(
        403,
      );
      expect(b.body.code).toBe('PLATFORM_PERMISSION_REQUIRED');
      const pay = await patch(support, { payNote: 'Nope' }).expect(403);
      expect(pay.body).toMatchObject({
        code: 'PLATFORM_PERMISSION_REQUIRED',
        message: 'Only an owner can change payment accounts.',
      });
      const site = await patch(support, { apkUrl: 'https://x.example' }).expect(
        403,
      );
      expect(site.body.message).toBe(
        'Only an owner can change the website settings.',
      );
      const rewards = await patch(support, { referralsOn: true }).expect(403);
      expect(rewards.body.message).toBe(
        'Only an owner can change invite rewards.',
      );
      const live = await patch(support, { websiteVideoOn: true }).expect(403);
      expect(live.body.message).toBe(
        'Only an owner can change the website live video.',
      );
      await patch(person, { payNote: 'Nope' }).expect(403);
      const app = await t.http.get('/v1/settings').expect(200);
      expect(app.body.payNote).toBe('Send the receipt');
    });

    it('checks links, numbers and fields', async () => {
      const link = await patch(owner, { apkUrl: 'http://x.example' }).expect(
        400,
      );
      expect(link.body.code).toBe('VALIDATION_FAILED');
      await patch(owner, { playUrl: 'ftp://x' }).expect(400);
      await patch(owner, { apkUrl: null }).expect(400);
      await patch(owner, { referralRewardDays: 366 }).expect(400);
      await patch(owner, { referralDiscountPct: 91 }).expect(400);
      await patch(owner, { referralMaxPerYear: -1 }).expect(400);
      await patch(owner, {
        payMethods: [{ kind: 'bank', title: 'No number' }],
      }).expect(400);
      await patch(owner, { updatedBy: person.id }).expect(400);
      // A blank Play link is fine.
      await patch(owner, { playUrl: '' }).expect(200);
    });
  });

  describe('GET /v1/public/site-config (public_site_config)', () => {
    it('gives anyone the download details and the plan catalogue', async () => {
      await t.db
        .update(plans)
        .set({ priceMonthPkr: 1099 })
        .where(eq(plans.id, 'pro'));
      const res = await t.http.get('/v1/public/site-config').expect(200);
      expect(res.body).toMatchObject({
        apkUrl: 'https://example.com/app.apk',
        playUrl: '',
        version: '1.4.0',
        apkSize: '24 MB',
        updatedAt: expect.any(String),
      });
      expect(Object.keys(res.body.plans).sort()).toEqual(['free', 'pro']);
      expect(res.body.plans.pro).toMatchObject({
        priceMonthPkr: 1099,
        priceYearPkr: 9999,
        maxMembers: null,
        liveStream: true,
        autoReminders: true,
      });
      expect(res.body.plans.free).toMatchObject({
        priceMonthPkr: 0,
        maxMembers: 25,
        maxMatchesMonth: 4,
        liveStream: false,
      });
    });
  });

  describe('announcements', () => {
    const create = (as: TestUser, body: Record<string, unknown>) =>
      t.http.post('/v1/admin/announcements').set(as.auth).send(body);
    const update = (as: TestUser, id: string, body: Record<string, unknown>) =>
      t.http.patch(`/v1/admin/announcements/${id}`).set(as.auth).send(body);

    it('support writes a draft; nothing is sent', async () => {
      published.length = 0;
      const res = await create(support, {
        title: 'Draft',
        body: 'Soon',
        audience: 'pro',
      }).expect(201);
      expect(res.body).toMatchObject({
        id: expect.any(String),
        title: 'Draft',
        body: 'Soon',
        kind: 'news',
        audience: 'pro',
        ownersOnly: false,
        action: '',
        url: '',
        promoCode: '',
        published: false,
        sentCount: null,
        sentAt: null,
      });
      await t.settle();
      expect(published).toEqual([]);
    });

    it('billing and club users cannot write announcements', async () => {
      const res = await create(billing, { title: 'x', body: 'y' }).expect(403);
      expect(res.body.code).toBe('PLATFORM_PERMISSION_REQUIRED');
      await create(person, { title: 'x', body: 'y' }).expect(403);
    });

    it('a button only opens https pages, and a promo code is letters and numbers', async () => {
      const js = await create(owner, {
        title: 'x',
        body: 'y',
        action: 'url',
        url: 'javascript:alert(1)',
      }).expect(400);
      expect(js.body).toMatchObject({
        code: 'INVALID_URL',
        message: 'Use a full https:// link',
      });
      await create(owner, { title: 'x', body: 'y', action: 'url' }).expect(400);
      const promo = await create(owner, {
        title: 'x',
        body: 'y',
        promoCode: 'a code with spaces',
      }).expect(400);
      expect(promo.body.code).toBe('VALIDATION_FAILED');
      await create(owner, { title: 'x'.repeat(81), body: 'y' }).expect(400);
      await create(owner, { title: 'x', body: 'y'.repeat(401) }).expect(400);
      await create(owner, { title: ' ', body: 'y' }).expect(400);
      await create(owner, { title: 'x', body: 'y', kind: 'promo' }).expect(400);
      await create(owner, { title: 'x', body: 'y', audience: 'vip' }).expect(
        400,
      );
      expect(
        await t.db
          .select()
          .from(announcements)
          .where(eq(announcements.title, 'x')),
      ).toHaveLength(0);
    });

    it('a published offer is sent once; its code is kept in capitals', async () => {
      published.length = 0;
      const res = await create(owner, {
        title: 'Eid offer: 20% off Pro',
        body: 'Pay for a year before Eid.',
        kind: 'offer',
        action: 'pro',
        url: 'https://ignored.example',
        promoCode: 'eid20',
        audience: 'all',
        ownersOnly: true,
        published: true,
      }).expect(201);
      expect(res.body).toMatchObject({
        kind: 'offer',
        action: 'pro',
        url: '',
        promoCode: 'EID20',
        ownersOnly: true,
        published: true,
      });
      await t.settle();
      expect(published).toEqual([res.body.id]);
    });

    it('publishing a draft sends it; editing a published one does not send it again', async () => {
      const draft = await create(support, {
        title: 'Big final on Friday',
        body: 'Watch it live.',
        action: 'url',
        url: 'https://cricket.example/final',
      }).expect(201);
      expect(draft.body.url).toBe('https://cricket.example/final');
      published.length = 0;
      const live = await update(support, draft.body.id, {
        published: true,
      }).expect(200);
      expect(live.body).toMatchObject({
        published: true,
        url: 'https://cricket.example/final',
      });
      await update(support, draft.body.id, {
        title: 'Big final on Sunday',
      }).expect(200);
      await update(support, draft.body.id, { published: true }).expect(200);
      await t.settle();
      expect(published).toEqual([draft.body.id]);

      // Unpublishing and publishing again hands it to the sender again,
      // which sends each person an announcement only once.
      await update(owner, draft.body.id, { published: false }).expect(200);
      await update(owner, draft.body.id, { published: true }).expect(200);
      await t.settle();
      expect(published).toEqual([draft.body.id, draft.body.id]);
    });

    it('edits keep the link rules: no button clears the link, a web page button needs one', async () => {
      const a = await create(owner, {
        title: 'Link',
        body: 'Body',
        action: 'url',
        url: 'https://cricket.example/',
      }).expect(201);
      const none = await update(owner, a.body.id, { action: '' }).expect(200);
      expect(none.body).toMatchObject({ action: '', url: '' });
      const bad = await update(owner, a.body.id, { action: 'url' }).expect(400);
      expect(bad.body.code).toBe('INVALID_URL');
      const ok = await update(owner, a.body.id, {
        action: 'url',
        url: 'https://cricket.example/x',
        promoCode: 'ramzan-25',
      }).expect(200);
      expect(ok.body).toMatchObject({
        action: 'url',
        url: 'https://cricket.example/x',
        promoCode: 'RAMZAN-25',
      });
      await update(owner, a.body.id, { title: '' }).expect(400);
      await update(owner, a.body.id, { published: null }).expect(400);
      await update(billing, a.body.id, { title: 'Nope' }).expect(403);
      const missing = await update(
        owner,
        '00000000-0000-0000-0000-000000000000',
        { title: 'x' },
      ).expect(404);
      expect(missing.body).toMatchObject({
        code: 'ANNOUNCEMENT_NOT_FOUND',
        message: 'Announcement not found',
      });
    });

    it('every admin lists them newest first; club users cannot', async () => {
      const res = await t.http
        .get('/v1/admin/announcements')
        .set(billing.auth)
        .expect(200);
      expect(res.body.length).toBe(4);
      const times = res.body.map((a: { createdAt: string }) =>
        new Date(a.createdAt).getTime(),
      );
      expect(times).toEqual([...times].sort((x, y) => y - x));
      expect(res.body[0].title).toBe('Link');
      await t.http.get('/v1/admin/announcements').set(person.auth).expect(403);
    });

    it('owner and support delete them; billing cannot', async () => {
      const a = await create(owner, { title: 'Old', body: 'Gone' }).expect(201);
      await t.http
        .delete(`/v1/admin/announcements/${a.body.id}`)
        .set(billing.auth)
        .expect(403);
      await t.http
        .delete(`/v1/admin/announcements/${a.body.id}`)
        .set(support.auth)
        .expect(204);
      await t.http
        .delete(`/v1/admin/announcements/${a.body.id}`)
        .set(owner.auth)
        .expect(404);
      await t.http
        .delete('/v1/admin/announcements/nope')
        .set(owner.auth)
        .expect(400);
    });
  });
});
