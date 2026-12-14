import { and, eq, inArray } from 'drizzle-orm';
import {
  announcements,
  clubMembers,
  clubs,
  notifications,
} from '../../src/database/schema/index.js';
import { DomainEvents } from '../../src/infra/events/domain-events.service.js';
import { FcmClient } from '../../src/modules/notifications/fcm.client.js';
import {
  addMember,
  createClub,
  createUser,
  type TestUser,
} from '../support/factories.js';
import { createTestApp, type TestApp } from '../support/test-app.js';

const DAY = 24 * 60 * 60_000;

/**
 * Announcements and offers from the admin panel reaching inboxes: who one
 * reaches, a test to yourself, and sending it when published. Ported from
 * supabase/tests/admin_alerts_test.sql ("offers", "test send") and
 * notifications_test.sql (an announcement reaches each person once).
 *
 * Only this file's world exists in its database: the Lions (paying Pro:
 * Kamran owner, Usman treasurer, Ali member), the Kings (Free, Kamran owns it
 * too), the Falcons (on a trial, Nadia), and a paused club that hears nothing.
 * Tests below add platform admins but no club members.
 */
describe('notifications: announcements reach, test send, and publishing', () => {
  let t: TestApp;
  let kamran: TestUser;
  let usman: TestUser;
  let ali: TestUser;
  let nadia: TestUser;
  let zara: TestUser;
  let owner: TestUser;
  let billing: TestUser;
  let support: TestUser;
  let plain: TestUser;

  beforeAll(async () => {
    t = await createTestApp({
      configure: (b) =>
        b
          .overrideProvider(FcmClient)
          .useValue({ configured: false, send: vi.fn() }),
    });
    kamran = await createUser(t, { name: 'Kamran' });
    usman = await createUser(t, { name: 'Usman' });
    ali = await createUser(t, { name: 'Ali' });
    nadia = await createUser(t, { name: 'Nadia' });
    zara = await createUser(t, { name: 'Zara' });
    const lions = await createClub(t, kamran, {
      name: 'Lahore Lions',
      plan: 'pro',
    });
    await t.db
      .update(clubs)
      .set({ planExpiresAt: new Date(Date.now() + 30 * DAY) })
      .where(eq(clubs.id, lions.id));
    await addMember(t, lions.id, 'treasurer', usman, 'Usman Tariq');
    await addMember(t, lions.id, 'member', ali, 'Ali Khan');
    await addMember(t, lions.id, 'member', undefined, 'No account');
    const gone = await createUser(t);
    const left = await addMember(t, lions.id, 'member', gone, 'Left');
    await t.db
      .update(clubMembers)
      .set({ status: 'inactive' })
      .where(eq(clubMembers.id, left.id));
    await createClub(t, kamran, { name: 'Karachi Kings' });
    const falcons = await createClub(t, nadia, {
      name: 'Faisalabad Falcons',
      trialEndsAt: new Date(Date.now() + 10 * DAY),
    });
    await t.db
      .update(clubs)
      .set({ trialStartedAt: new Date() })
      .where(eq(clubs.id, falcons.id));
    await createClub(t, zara, { name: 'Paused', status: 'suspended' });

    owner = await createUser(t, { platformRole: 'owner' });
    billing = await createUser(t, { platformRole: 'billing' });
    support = await createUser(t, { platformRole: 'support' });
    plain = await createUser(t);
  });
  afterAll(() => t.close());

  const reach = (who: TestUser, id: string, query: string) =>
    t.http.get(`/v1/admin/announcements/${id}/reach?${query}`).set(who.auth);

  async function inboxOf(users: TestUser[], kind: string) {
    return t.db
      .select()
      .from(notifications)
      .where(
        and(
          inArray(
            notifications.userId,
            users.map((u) => u.id),
          ),
          eq(notifications.kind, kind),
        ),
      );
  }

  describe('reach (admin_announcement_reach)', () => {
    it('counts the people each audience reaches, before saving', async () => {
      const n = async (q: string) =>
        (await reach(owner, 'new', q).expect(200)).body.reach;
      expect(await n('audience=pro')).toBe(3); // the Lions' three people
      expect(await n('audience=free')).toBe(1); // the Kings' owner
      expect(await n('audience=trial')).toBe(1); // the Falcons' owner
      expect(await n('audience=all&ownersOnly=true')).toBe(3); // two owners and the treasurer
      expect(await n('audience=all')).toBe(4);
      expect(await n('audience=all&ownersOnly=false')).toBe(4);
    });

    it('a saved announcement counts with its own audience, unless the form says otherwise', async () => {
      const [a] = await t.db
        .insert(announcements)
        .values({
          title: 'Draft',
          body: 'x',
          audience: 'all',
          ownersOnly: true,
        })
        .returning();
      await reach(owner, a!.id, '').expect(200, { reach: 3 });
      await reach(owner, a!.id, 'ownersOnly=false').expect(200, { reach: 4 });
      await reach(owner, a!.id, 'audience=trial').expect(200, { reach: 1 });
    });

    it('every admin may count; club people may not', async () => {
      await reach(billing, 'new', 'audience=all').expect(200);
      await reach(support, 'new', 'audience=all').expect(200);
      await reach(plain, 'new', 'audience=all').expect(403);
      await reach(kamran, 'new', 'audience=all').expect(403);
      await t.http
        .get('/v1/admin/announcements/new/reach?audience=all')
        .expect(401);
    });

    it('needs an audience, a known one, and an announcement that exists', async () => {
      const none = await reach(owner, 'new', '').expect(400);
      expect(none.body.code).toBe('ANNOUNCEMENT_AUDIENCE_REQUIRED');
      const bad = await reach(owner, 'new', 'audience=everyone').expect(400);
      expect(bad.body.code).toBe('VALIDATION_FAILED');
      await reach(owner, 'new', 'audience=all&ownersOnly=maybe').expect(400);
      const missing = await reach(
        owner,
        '00000000-0000-4000-8000-000000000000',
        'audience=all',
      ).expect(404);
      expect(missing.body.code).toBe('ANNOUNCEMENT_NOT_FOUND');
      await reach(owner, 'not-an-id', 'audience=all').expect(404);
    });
  });

  describe('test send (admin_test_announcement)', () => {
    const test = (who: TestUser, body: object, id = 'new') =>
      t.http
        .post(`/v1/admin/announcements/${id}/test`)
        .set(who.auth)
        .send(body);
    const mine = (who: TestUser) =>
      t.db.select().from(notifications).where(eq(notifications.userId, who.id));

    it('an admin sends one to themselves, marked as a test, opening the page', async () => {
      const before = (await t.db.select().from(notifications)).length;
      await test(owner, {
        title: 'Big final on Friday',
        body: 'Watch it live.',
        kind: 'news',
        action: 'url',
        url: 'https://cricket.fawadiqbal.dev/',
        promoCode: '',
      }).expect(200, { sent: true });
      const got = await mine(owner);
      expect(got.map((n) => `${n.title} | ${n.link}`)).toEqual([
        '[Test] Big final on Friday | url:https://cricket.fawadiqbal.dev/',
      ]);
      expect(got[0]).toMatchObject({
        kind: 'announcement',
        body: 'Watch it live.',
        clubId: null,
        data: {},
      });
      // nobody else gets the test
      expect((await t.db.select().from(notifications)).length).toBe(before + 1);
    });

    it('owner and support admins may send a test; billing admins and club people may not', async () => {
      await test(support, { title: 'Hello' }).expect(200, { sent: true });
      const refused = await test(billing, { title: 'Hello' }).expect(403);
      expect(refused.body.code).toEqual(expect.any(String));
      await test(kamran, { title: 'Hello' }).expect(403);
      await t.http
        .post('/v1/admin/announcements/new/test')
        .send({ title: 'x' })
        .expect(401);
      expect(await mine(billing)).toHaveLength(0);
    });

    it('needs a title', async () => {
      const r = await test(support, { body: 'No title' }).expect(422);
      expect(r.body).toMatchObject({
        code: 'ANNOUNCEMENT_TITLE_REQUIRED',
        message: 'Write a title first',
      });
      await test(support, { title: '   ' }).expect(422);
      await test(support, { title: 5 }).expect(400);
    });

    it('an offer shows its code; a bad button or code is dropped; a test is never "once only"', async () => {
      const u = await createUser(t, { platformRole: 'support' });
      await test(u, {
        title: '  Eid offer  ',
        body: 'Pay for a year.',
        kind: 'offer',
        action: 'pro',
        promoCode: 'eid20',
      }).expect(200);
      await test(u, {
        title: 'Bad button',
        action: 'url',
        url: 'javascript:alert(1)',
        promoCode: 'a code with spaces',
        kind: 'weird',
      }).expect(200);
      await test(u, { title: 'Bad button' }).expect(200);
      const got = await mine(u);
      const offer = got.find((n) => n.kind === 'offer')!;
      expect(offer).toMatchObject({
        title: '[Test] Eid offer',
        body: 'Pay for a year.\nCode: EID20',
        link: 'pro',
        data: { code: 'EID20' },
      });
      const bad = got.filter((n) => n.title === '[Test] Bad button');
      expect(bad).toHaveLength(2);
      expect(bad[0]).toMatchObject({
        kind: 'announcement',
        link: 'news:',
        data: {},
        body: '',
      });
    });

    it('a saved announcement is tested with its own fields, the form overriding them', async () => {
      const u = await createUser(t, { platformRole: 'owner' });
      const [a] = await t.db
        .insert(announcements)
        .values({
          title: 'Saved offer',
          body: 'Saved body',
          kind: 'offer',
          action: 'invite',
          promoCode: 'SAVE10',
        })
        .returning();
      await test(u, {}, a!.id).expect(200);
      await test(u, { title: 'Edited title', action: '' }, a!.id).expect(200);
      const got = await mine(u);
      expect(
        got
          .map((n) => [n.title, n.body, n.link, n.kind])
          .sort((x, y) => x.join('|').localeCompare(y.join('|'))),
      ).toEqual([
        ['[Test] Edited title', 'Saved body\nCode: SAVE10', 'news:', 'offer'],
        ['[Test] Saved offer', 'Saved body\nCode: SAVE10', 'invite', 'offer'],
      ]);
      await test(u, {}, '00000000-0000-4000-8000-000000000000').expect(404);
    });
  });

  describe('publishing (the on_announcement trigger)', () => {
    async function publish(values: Partial<typeof announcements.$inferInsert>) {
      const [a] = await t.db
        .insert(announcements)
        .values({ title: 'x', body: 'y', published: true, ...values })
        .returning();
      t.get(DomainEvents).emit('platform.announcement.published', {
        announcementId: a!.id,
      });
      await t.settle();
      return a!;
    }
    const sentCount = async (id: string) =>
      (
        await t.db.select().from(announcements).where(eq(announcements.id, id))
      )[0]!;

    it('an offer reaches the owners and the treasurer once, with its code, and the panel sees how many', async () => {
      const a = await publish({
        title: 'Eid offer: 20% off Pro',
        body: 'Pay for a year before Eid.',
        kind: 'offer',
        action: 'pro',
        promoCode: 'eid20',
        audience: 'all',
        ownersOnly: true,
      });
      const offers = await inboxOf([kamran, usman, ali, nadia, zara], 'offer');
      expect(offers.map((n) => n.userId).sort()).toEqual(
        [kamran.id, usman.id, nadia.id].sort(),
      );
      expect(offers[0]).toMatchObject({
        title: 'Eid offer: 20% off Pro',
        body: 'Pay for a year before Eid.\nCode: EID20',
        link: 'pro',
        clubId: null,
        data: { code: 'EID20' },
      });
      const row = await sentCount(a.id);
      expect(row.sentCount).toBe(3);
      expect(row.sentAt).toBeInstanceOf(Date);

      // Unpublished and published again: nothing twice, and the count stays.
      await t.db
        .update(announcements)
        .set({ published: false })
        .where(eq(announcements.id, a.id));
      await t.db
        .update(announcements)
        .set({ published: true })
        .where(eq(announcements.id, a.id));
      t.get(DomainEvents).emit('platform.announcement.published', {
        announcementId: a.id,
      });
      await t.settle();
      expect(
        await inboxOf([kamran, usman, ali, nadia, zara], 'offer'),
      ).toHaveLength(3);
      expect((await sentCount(a.id)).sentCount).toBe(3);
    });

    it('news for everyone reaches each person once and opens News; an unpublished one goes nowhere', async () => {
      const a = await publish({
        title: 'New: wagon wheel',
        body: 'In scorecards.',
        audience: 'all',
      });
      const news = await inboxOf(
        [kamran, usman, ali, nadia, zara],
        'announcement',
      );
      expect(
        news
          .filter((n) => n.title === 'New: wagon wheel')
          .map((n) => n.userId)
          .sort(),
      ).toEqual([kamran.id, usman.id, ali.id, nadia.id].sort());
      expect(news[0]).toMatchObject({
        body: 'In scorecards.',
        link: `news:${a.id}`,
        data: {},
      });
      expect((await sentCount(a.id)).sentCount).toBe(4);

      const draft = await publish({ title: 'Draft', published: false });
      expect(
        (
          await t.db
            .select()
            .from(notifications)
            .where(eq(notifications.title, 'Draft'))
        ).length,
      ).toBe(0);
      expect((await sentCount(draft.id)).sentCount).toBeNull();
    });

    it('a Free-club audience with a link button', async () => {
      const a = await publish({
        title: 'Try Pro free',
        audience: 'free',
        action: 'url',
        url: 'https://cricket.fawadiqbal.dev/pro',
      });
      const got = await t.db
        .select()
        .from(notifications)
        .where(eq(notifications.title, 'Try Pro free'));
      expect(got.map((n) => [n.userId, n.link])).toEqual([
        [kamran.id, 'url:https://cricket.fawadiqbal.dev/pro'],
      ]);
      expect((await sentCount(a.id)).sentCount).toBe(1);
    });
  });
});
