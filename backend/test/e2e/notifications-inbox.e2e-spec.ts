import { eq, inArray } from 'drizzle-orm';
import {
  notificationPrefs,
  notifications,
  pushTokens,
} from '../../src/database/schema/index.js';
import { DomainEvents } from '../../src/infra/events/domain-events.service.js';
import { NotifyService } from '../../src/infra/notify/notify.service.js';
import { RealtimeService } from '../../src/infra/realtime/realtime.service.js';
import {
  FcmClient,
  type FcmMessage,
  type PushOutcome,
} from '../../src/modules/notifications/fcm.client.js';
import { PushService } from '../../src/modules/notifications/push.service.js';
import { createUser, type TestUser } from '../support/factories.js';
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

const PHONE = 'fcmTokenAAAAAAAAAAAAAAAAAAAAAAAAAAA:APA91b-x_y';

describe('notifications: inbox, settings, phones, push (legacy notifications migration)', () => {
  let t: TestApp;
  const fcm = new FakeFcm();

  beforeAll(async () => {
    t = await createTestApp({
      configure: (b) => b.overrideProvider(FcmClient).useValue(fcm),
    });
  });
  afterAll(() => t.close());
  beforeEach(() => {
    fcm.sent = [];
    fcm.outcomes.clear();
    fcm.configured = true;
  });

  /** A row straight into the table, without the event (no push run). */
  async function row(
    user: TestUser,
    over: Partial<typeof notifications.$inferInsert> = {},
  ) {
    const [r] = await t.db
      .insert(notifications)
      .values({
        userId: user.id,
        kind: 'payment',
        title: 'Ali paid Rs 1,000',
        ...over,
      })
      .returning();
    return r!;
  }

  describe('inbox', () => {
    it('needs a sign-in', async () => {
      await t.http.get('/v1/notifications').expect(401);
      await t.http.get('/v1/notifications/unread-count').expect(401);
      await t.http.post('/v1/notifications/read').send({}).expect(401);
      await t.http.get('/v1/notification-prefs').expect(401);
      await t.http.post('/v1/push-tokens').send({ token: PHONE }).expect(401);
    });

    it('a person sees only their own alerts, newest first, page by page', async () => {
      const ali = await createUser(t);
      const other = await createUser(t);
      for (let i = 0; i < 5; i++)
        await row(ali, { title: `n${i}`, link: `entry:${i}` });
      await row(other, { title: 'not yours' });

      const first = await t.http
        .get('/v1/notifications?limit=3')
        .set(ali.auth)
        .expect(200);
      expect(first.body.items.map((n: { title: string }) => n.title)).toEqual([
        'n4',
        'n3',
        'n2',
      ]);
      expect(first.body.items[0]).toMatchObject({
        kind: 'payment',
        body: '',
        link: 'entry:4',
        clubId: null,
        readAt: null,
        data: {},
      });
      expect(first.body.items[0]).not.toHaveProperty('userId');
      expect(first.body.nextCursor).toEqual(expect.any(String));
      const second = await t.http
        .get(`/v1/notifications?limit=3&cursor=${first.body.nextCursor}`)
        .set(ali.auth)
        .expect(200);
      expect(second.body.items.map((n: { title: string }) => n.title)).toEqual([
        'n1',
        'n0',
      ]);
      expect(second.body.nextCursor).toBeNull();
      await t.http
        .get('/v1/notifications?cursor=not-a-cursor')
        .set(ali.auth)
        .expect(400);
    });

    it('new alerts are unread; mark some, then all, read; and unread again', async () => {
      const u = await createUser(t);
      const other = await createUser(t);
      const a = await row(u);
      const b = await row(u);
      await row(u);
      const theirs = await row(other);
      await t.http
        .get('/v1/notifications/unread-count')
        .set(u.auth)
        .expect(200, { unread: 3 });

      await t.http
        .post('/v1/notifications/read')
        .set(u.auth)
        .send({ ids: [a.id, theirs.id] })
        .expect(200, { marked: 1 });
      await t.http
        .get('/v1/notifications/unread-count')
        .set(u.auth)
        .expect(200, { unread: 2 });
      await t.http
        .post('/v1/notifications/read')
        .set(u.auth)
        .send({})
        .expect(200, { marked: 2 });
      await t.http
        .post('/v1/notifications/read')
        .set(u.auth)
        .send({ ids: [] })
        .expect(200, { marked: 0 });
      await t.http
        .get('/v1/notifications/unread-count')
        .set(u.auth)
        .expect(200, { unread: 0 });
      const [theirRow] = await t.db
        .select()
        .from(notifications)
        .where(eq(notifications.id, theirs.id));
      expect(theirRow!.readAt).toBeNull();

      await t.http
        .post('/v1/notifications/unread')
        .set(u.auth)
        .send({ ids: [b.id, theirs.id] })
        .expect(200, { marked: 1 });
      const list = await t.http
        .get('/v1/notifications')
        .set(u.auth)
        .expect(200);
      const unread = list.body.items.filter(
        (n: { readAt: unknown }) => !n.readAt,
      );
      expect(unread.map((n: { id: string }) => n.id)).toEqual([b.id]);

      await t.http
        .post('/v1/notifications/read')
        .set(u.auth)
        .send({ ids: ['nope'] })
        .expect(400);
    });

    it('deletes only your own alert', async () => {
      const u = await createUser(t);
      const other = await createUser(t);
      const mine = await row(u);
      const theirs = await row(other);
      await t.http
        .delete(`/v1/notifications/${theirs.id}`)
        .set(u.auth)
        .expect(404);
      await t.http
        .delete(`/v1/notifications/${mine.id}`)
        .set(u.auth)
        .expect(204);
      await t.http
        .delete(`/v1/notifications/${mine.id}`)
        .set(u.auth)
        .expect(404);
      const left = await t.db
        .select()
        .from(notifications)
        .where(inArray(notifications.id, [mine.id, theirs.id]));
      expect(left.map((r) => r.id)).toEqual([theirs.id]);
    });
  });

  describe('settings', () => {
    it('defaults until saved; a person mutes a kind; fields left out keep their value', async () => {
      const u = await createUser(t);
      const other = await createUser(t);
      await t.http.get('/v1/notification-prefs').set(u.auth).expect(200, {
        muted: [],
        quiet: true,
        quietFrom: 23,
        quietTo: 7,
        updatedAt: null,
      });
      const saved = await t.http
        .put('/v1/notification-prefs')
        .set(u.auth)
        .send({ muted: ['news'], quiet: false, quietFrom: 22, quietTo: 6 })
        .expect(200);
      expect(saved.body).toMatchObject({
        muted: ['news'],
        quiet: false,
        quietFrom: 22,
        quietTo: 6,
        updatedAt: expect.any(String),
      });
      await t.http
        .put('/v1/notification-prefs')
        .set(u.auth)
        .send({ muted: ['news', 'money'] })
        .expect(200);
      const now = await t.http
        .get('/v1/notification-prefs')
        .set(u.auth)
        .expect(200);
      expect(now.body).toMatchObject({
        muted: ['news', 'money'],
        quiet: false,
        quietFrom: 22,
      });
      // Nobody sees another person's settings.
      await t.http
        .get('/v1/notification-prefs')
        .set(other.auth)
        .expect(200)
        .expect((r) => expect(r.body.updatedAt).toBeNull());
    });

    it('refuses hours outside 0-23 and unknown fields', async () => {
      const u = await createUser(t);
      await t.http
        .put('/v1/notification-prefs')
        .set(u.auth)
        .send({ quietFrom: 24 })
        .expect(400);
      await t.http
        .put('/v1/notification-prefs')
        .set(u.auth)
        .send({ quiet: null })
        .expect(400);
      await t.http
        .put('/v1/notification-prefs')
        .set(u.auth)
        .send({ userId: u.id })
        .expect(400);
    });
  });

  describe('phones', () => {
    it('registers a phone; the token moves to whoever signed in last on it', async () => {
      const ali = await createUser(t);
      const owner = await createUser(t);
      const res = await t.http
        .post('/v1/push-tokens')
        .set(ali.auth)
        .send({ token: 'tok-1-xyz', device: 'Pixel 7' })
        .expect(200);
      expect(res.body).toMatchObject({
        token: 'tok-1-xyz',
        platform: 'android',
        device: 'Pixel 7',
      });
      await t.http
        .get('/v1/push-tokens')
        .set(ali.auth)
        .expect(200)
        .expect((r) => expect(r.body).toHaveLength(1));
      await t.http
        .post('/v1/push-tokens')
        .set(owner.auth)
        .send({ token: 'tok-1-xyz', device: 'x'.repeat(120) })
        .expect(200);
      const [tok] = await t.db
        .select()
        .from(pushTokens)
        .where(eq(pushTokens.token, 'tok-1-xyz'));
      expect(tok).toMatchObject({ userId: owner.id, device: 'x'.repeat(80) });
      await t.http
        .get('/v1/push-tokens')
        .set(ali.auth)
        .expect(200)
        .expect((r) => expect(r.body).toEqual([]));
    });

    it('unregisters only your own token (sign-out), and refuses an empty token', async () => {
      const a = await createUser(t);
      const b = await createUser(t);
      await t.http
        .post('/v1/push-tokens')
        .set(a.auth)
        .send({ token: 'tok-2-xyz' })
        .expect(200);
      await t.http
        .post('/v1/push-tokens/unregister')
        .set(b.auth)
        .send({ token: 'tok-2-xyz' })
        .expect(200, { removed: false });
      await t.http
        .post('/v1/push-tokens/unregister')
        .set(a.auth)
        .send({ token: 'tok-2-xyz' })
        .expect(200, { removed: true });
      await t.http
        .post('/v1/push-tokens')
        .set(a.auth)
        .send({ token: '' })
        .expect(400);
    });
  });

  describe('delivery (legacy after_insert + push-send)', () => {
    async function phone(u: TestUser, token: string, device = 'Android rich') {
      await t.db.insert(pushTokens).values({ token, userId: u.id, device });
    }

    it('a new alert goes live to the open app with the unread count, and to every phone of the person', async () => {
      const u = await createUser(t);
      await t.db
        .insert(notificationPrefs)
        .values({ userId: u.id, quiet: false });
      await phone(u, `${u.id}-rich`);
      await phone(u, `${u.id}-old`, 'Pixel 4');
      await row(u, { title: 'older unread' });
      const publish = vi.spyOn(t.get(RealtimeService), 'publish');

      const id = await t.get(NotifyService).send({
        userId: u.id,
        kind: 'match_live',
        title: 'Lions vs Tigers is live',
        body: 'Follow it ball by ball.',
        link: 'match:abc',
      });
      await t.settle();

      expect(publish).toHaveBeenCalledWith(
        `user:${u.id}`,
        'notification.created',
        expect.objectContaining({
          unread: 2,
          notification: expect.objectContaining({
            id,
            kind: 'match_live',
            title: 'Lions vs Tigers is live',
            link: 'match:abc',
            readAt: null,
          }),
        }),
      );
      const rich = fcm.sent.find((m) => m.token === `${u.id}-rich`)!;
      expect(rich).toEqual({
        token: `${u.id}-rich`,
        data: {
          type: 'notice',
          id: id!,
          kind: 'match_live',
          group: 'live',
          channel: 'live',
          title: 'Lions vs Tigers is live',
          body: 'Follow it ball by ball.',
          link: 'match:abc',
          club: '',
          unread: '2',
        },
        android: { priority: 'HIGH', ttl: '86400s' },
      });
      const old = fcm.sent.find((m) => m.token === `${u.id}-old`)!;
      expect(old).toMatchObject({
        notification: {
          title: 'Lions vs Tigers is live',
          body: 'Follow it ball by ball.',
        },
        data: {
          id,
          kind: 'match_live',
          link: 'match:abc',
          club: '',
          group: 'live',
        },
        android: {
          priority: 'HIGH',
          collapse_key: 'match:abc',
          notification: {
            channel_id: 'live',
            tag: 'match:abc',
            icon: 'ic_stat_notify',
            color: '#0F5C46',
            notification_count: 2,
          },
        },
      });
      const [r] = await t.db
        .select()
        .from(notifications)
        .where(eq(notifications.id, id!));
      expect(r!.pushedAt).not.toBeNull();
      publish.mockRestore();
    });

    it('skips muted groups (still in the inbox), and drops phones Firebase says are gone', async () => {
      const u = await createUser(t);
      await t.db
        .insert(notificationPrefs)
        .values({ userId: u.id, muted: ['news'], quiet: false });
      await phone(u, `${u.id}-a`);
      await phone(u, `${u.id}-b`);
      fcm.outcomes.set(`${u.id}-b`, 'gone');
      const notify = t.get(NotifyService);
      const news = await notify.send({
        userId: u.id,
        kind: 'announcement',
        title: 'News',
      });
      const money = await notify.send({
        userId: u.id,
        kind: 'payment',
        title: 'Paid',
      });
      await t.settle();
      expect(fcm.sent.filter((m) => m.data?.id === news)).toHaveLength(0);
      expect(
        fcm.sent
          .filter((m) => m.data?.id === money)
          .map((m) => m.token)
          .sort(),
      ).toEqual([`${u.id}-a`, `${u.id}-b`]);
      const left = await t.db
        .select()
        .from(pushTokens)
        .where(eq(pushTokens.userId, u.id));
      expect(left.map((x) => x.token)).toEqual([`${u.id}-a`]);
      const rows = await t.db
        .select()
        .from(notifications)
        .where(inArray(notifications.id, [news!, money!]));
      expect(rows.every((x) => x.pushedAt !== null)).toBe(true);
    });

    it('rings the silent channel in quiet hours (Pakistan time), and pushes each row once', async () => {
      const u = await createUser(t);
      await phone(u, `${u.id}-q`);
      const n = await row(u, { kind: 'payment' });
      const push = t.get(PushService);
      // 01:00 in Pakistan, default quiet hours 23:00-07:00.
      await push.pushNotifications([n.id], new Date('2027-01-08T20:00:00Z'));
      expect(fcm.sent.at(-1)!.data).toMatchObject({
        channel: 'quiet',
        group: 'money',
      });
      await push.pushNotifications([n.id], new Date('2027-01-08T20:00:00Z'));
      expect(fcm.sent).toHaveLength(1);

      const m = await row(u, { kind: 'member_joined' });
      // 15:00 in Pakistan.
      await push.pushNotifications([m.id], new Date('2027-01-08T10:00:00Z'));
      expect(fcm.sent.at(-1)!.data).toMatchObject({
        channel: 'club',
        group: 'club',
      });
    });

    it('without Firebase set up nothing is pushed and the row stays unpushed, but the app still hears', async () => {
      fcm.configured = false;
      const u = await createUser(t);
      await phone(u, `${u.id}-x`);
      const publish = vi.spyOn(t.get(RealtimeService), 'publish');
      t.get(DomainEvents).emit('notifications.created', {
        notificationIds: [(await row(u)).id],
      });
      await t.settle();
      expect(fcm.send).not.toHaveBeenCalledWith(
        expect.objectContaining({ token: `${u.id}-x` }),
      );
      expect(publish).toHaveBeenCalledWith(
        `user:${u.id}`,
        'notification.created',
        expect.anything(),
      );
      const [r] = await t.db
        .select()
        .from(notifications)
        .where(eq(notifications.userId, u.id));
      expect(r!.pushedAt).toBeNull();
      publish.mockRestore();
    });
  });
});
