import { EventEmitter2 } from '@nestjs/event-emitter';
import { eq } from 'drizzle-orm';
import { notifications, profiles } from '../../src/database/schema/index.js';
import type { DomainEventMap } from '../../src/infra/events/domain-events.js';
import { NotifyService } from '../../src/infra/notify/notify.service.js';
import { addMember, createClub, createUser } from '../support/factories.js';
import { createTestApp, type TestApp } from '../support/test-app.js';

describe('NotifyService (legacy notify_private.send / club)', () => {
  let t: TestApp;
  let notify: NotifyService;
  const seen: string[] = [];

  beforeAll(async () => {
    t = await createTestApp();
    notify = t.get(NotifyService);
    // A slow listener, like the notifications area's push sender.
    t.get(EventEmitter2).on(
      'notifications.created',
      async (e: DomainEventMap['notifications.created']) => {
        await new Promise((r) => setTimeout(r, 20));
        seen.push(...e.notificationIds);
      },
    );
  });
  afterAll(() => t.close());

  it('writes one notification, in Urdu when the person reads Urdu, and fires notifications.created', async () => {
    const u = await createUser(t);
    await t.db
      .update(profiles)
      .set({ language: 'ur' })
      .where(eq(profiles.id, u.id));
    const id = await notify.send({
      userId: u.id,
      kind: 'test',
      title: 'Hello',
      body: 'Body',
      titleUr: 'سلام',
      link: '/x',
    });
    expect(id).toBeTruthy();
    await t.settle();
    expect(seen).toContain(id);
    const [row] = await t.db
      .select()
      .from(notifications)
      .where(eq(notifications.id, id!));
    expect(row).toMatchObject({
      title: 'سلام',
      body: 'Body',
      link: '/x',
      kind: 'test',
    });
  });

  it('sends a keyed notification once per person', async () => {
    const u = await createUser(t);
    expect(
      await notify.send({ userId: u.id, kind: 'k', title: 'a', key: 'once:1' }),
    ).toBeTruthy();
    expect(
      await notify.send({ userId: u.id, kind: 'k', title: 'a', key: 'once:1' }),
    ).toBeNull();
  });

  it('reaches active signed-in club members by role, leaving out one person', async () => {
    const owner = await createUser(t);
    const club = await createClub(t, owner);
    const treasurer = await createUser(t);
    await addMember(t, club.id, 'treasurer', treasurer);
    const member = await createUser(t);
    await addMember(t, club.id, 'member', member);
    await addMember(t, club.id, 'member'); // no sign-in

    expect(await notify.toClub(club.id, { kind: 'k', title: 'all' })).toBe(3);
    expect(
      await notify.toClub(
        club.id,
        { kind: 'k', title: 'managers' },
        {
          roles: ['owner', 'treasurer'],
          except: owner.id,
        },
      ),
    ).toBe(1);
    const rows = await t.db
      .select()
      .from(notifications)
      .where(eq(notifications.title, 'managers'));
    expect(rows.map((r) => r.userId)).toEqual([treasurer.id]);
    expect(rows[0]!.clubId).toBe(club.id);
  });

  it('reaches platform admins by role', async () => {
    await createUser(t, { platformRole: 'support' });
    await createUser(t, { platformRole: 'billing' });
    expect(
      await notify.toPlatformAdmins({ kind: 'k', title: 'support only' }, [
        'support',
      ]),
    ).toBe(1);
  });
});
