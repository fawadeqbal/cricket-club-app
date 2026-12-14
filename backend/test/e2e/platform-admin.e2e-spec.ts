import { randomBytes } from 'node:crypto';
import { asc, eq } from 'drizzle-orm';
import {
  adminActions,
  platformAdmins,
  users,
} from '../../src/database/schema/index.js';
import {
  PLATFORM_ROLE_PERMISSIONS,
  PlatformPermission,
} from '../../src/modules/access/permissions.js';
import { SessionService } from '../../src/modules/auth/session.service.js';
import {
  addMember,
  createClub,
  createUser,
  type TestUser,
} from '../support/factories.js';
import { createTestApp, type TestApp } from '../support/test-app.js';

const sorted = (xs: readonly string[]) =>
  [...xs].sort((a, b) => a.localeCompare(b));

/**
 * The admin panel's team, Users page and audit log. Cases ported from
 * supabase/tests/admin_panel_test.sql (reads, team, admin_log, deleting an admin).
 */
describe('platform: admin me, team, users and audit log', () => {
  let t: TestApp;
  let owner: TestUser;
  let billing: TestUser;
  let support: TestUser;
  let person: TestUser;

  const addAdmin = (as: TestUser, body: Record<string, unknown>) =>
    t.http.post('/v1/admin/admins').set(as.auth).send(body);

  /** Signs the person in on one more device. */
  const addDevice = (userId: string) =>
    t.db.transaction((tx) =>
      t.get(SessionService).start(tx, {
        userId,
        ip: '127.0.0.1',
        userAgent: 'vitest',
        device: {
          key: `dev-${randomBytes(4).toString('hex')}`,
          name: 'Second phone',
          platform: 'android',
          os: 'Android 14',
          appVersion: '1.0.0',
        },
        method: 'email',
      }),
    );

  beforeAll(async () => {
    t = await createTestApp();
    owner = await createUser(t, {
      platformRole: 'owner',
      email: 'owner@test.local',
      name: 'Olivia Owner',
    });
    billing = await createUser(t, {
      platformRole: 'billing',
      email: 'billing@test.local',
      name: 'Bilal Billing',
    });
    support = await createUser(t, {
      platformRole: 'support',
      email: 'support@test.local',
      name: 'Sana Support',
    });
    person = await createUser(t, { email: 'new@test.local', name: 'Nadia' });
  });
  afterAll(() => t.close());

  describe('GET /v1/admin/me', () => {
    it("returns the admin's role and what it lets them do", async () => {
      const b = await t.http.get('/v1/admin/me').set(billing.auth).expect(200);
      expect(b.body).toMatchObject({
        userId: billing.id,
        email: 'billing@test.local',
        name: 'Bilal Billing',
        role: 'billing',
      });
      expect(sorted(b.body.permissions)).toEqual(
        sorted([PlatformPermission.View, PlatformPermission.BillingManage]),
      );

      const o = await t.http.get('/v1/admin/me').set(owner.auth).expect(200);
      expect(o.body.role).toBe('owner');
      expect(sorted(o.body.permissions)).toEqual(
        sorted(Object.values(PlatformPermission)),
      );

      const s = await t.http.get('/v1/admin/me').set(support.auth).expect(200);
      expect(s.body.role).toBe('support');
      expect(sorted(s.body.permissions)).toEqual(
        sorted([...PLATFORM_ROLE_PERMISSIONS.support]),
      );
      expect(s.body.permissions).not.toContain(PlatformPermission.AdminsManage);
    });

    it('refuses people who are not admins, and nobody signed in', async () => {
      const res = await t.http.get('/v1/admin/me').set(person.auth).expect(403);
      expect(res.body.code).toBe('PLATFORM_PERMISSION_REQUIRED');
      await t.http.get('/v1/admin/me').expect(401);
    });
  });

  describe('admin team (admin_team, admin_add_admin, admin_remove_admin)', () => {
    it('every admin reads the team with e-mails; others cannot', async () => {
      const res = await t.http
        .get('/v1/admin/admins')
        .set(billing.auth)
        .expect(200);
      expect(res.body).toHaveLength(3);
      expect(
        res.body.find((a: { role: string }) => a.role === 'owner'),
      ).toMatchObject({
        userId: owner.id,
        email: 'owner@test.local',
        name: 'Olivia Owner',
      });
      const club = await t.http
        .get('/v1/admin/admins')
        .set(person.auth)
        .expect(403);
      expect(club.body.code).toBe('PLATFORM_PERMISSION_REQUIRED');
      await t.http.get('/v1/admin/admins').expect(401);
    });

    it('support and billing cannot add admins', async () => {
      await addAdmin(support, {
        email: 'new@test.local',
        role: 'support',
      }).expect(403);
      await addAdmin(billing, {
        email: 'new@test.local',
        role: 'support',
      }).expect(403);
    });

    it('explains an unknown e-mail and an unknown role', async () => {
      const nobody = await addAdmin(owner, {
        email: 'nobody@test.local',
        role: 'support',
      }).expect(404);
      expect(nobody.body).toMatchObject({
        code: 'ACCOUNT_NOT_FOUND',
        message: 'No account with this e-mail. Ask them to sign in once first.',
      });
      const role = await addAdmin(owner, {
        email: 'new@test.local',
        role: 'boss',
      }).expect(400);
      expect(role.body).toMatchObject({
        code: 'UNKNOWN_ROLE',
        message: 'Unknown role',
      });
      await addAdmin(owner, { email: 'new@test.local' }).expect(400);
    });

    it('owner adds an admin (any case, spaces trimmed) who gets in at once, and changes their role', async () => {
      const added = await addAdmin(owner, {
        email: 'NEW@test.local ',
        role: 'support',
      }).expect(201);
      expect(added.body).toMatchObject({
        userId: person.id,
        email: 'new@test.local',
        name: 'Nadia',
        role: 'support',
      });
      const me = await t.http.get('/v1/admin/me').set(person.auth).expect(200);
      expect(me.body.role).toBe('support');

      const changed = await addAdmin(owner, {
        email: 'new@test.local',
        role: 'billing',
      }).expect(201);
      expect(changed.body.role).toBe('billing');

      const logged = await t.db
        .select()
        .from(adminActions)
        .where(eq(adminActions.action, 'admin.add'))
        .orderBy(asc(adminActions.id));
      expect(
        logged.map(({ actor, targetType, targetId, targetName, summary }) => ({
          actor,
          targetType,
          targetId,
          targetName,
          summary,
        })),
      ).toEqual([
        {
          actor: owner.id,
          targetType: 'admin',
          targetId: person.id,
          targetName: 'NEW@test.local ',
          summary: 'Role: support',
        },
        {
          actor: owner.id,
          targetType: 'admin',
          targetId: person.id,
          targetName: 'new@test.local',
          summary: 'Role: billing',
        },
      ]);
    });

    it('the last owner cannot be demoted or removed', async () => {
      const demote = await addAdmin(owner, {
        email: 'owner@test.local',
        role: 'billing',
      }).expect(422);
      expect(demote.body).toMatchObject({
        code: 'LAST_OWNER',
        message: 'There must always be one owner.',
      });
      const remove = await t.http
        .delete(`/v1/admin/admins/${owner.id}`)
        .set(owner.auth)
        .expect(422);
      expect(remove.body).toMatchObject({
        code: 'LAST_OWNER',
        message: 'There must always be one owner.',
      });
    });

    it('with two owners one may step down, but nobody removes themselves', async () => {
      await addAdmin(owner, { email: 'new@test.local', role: 'owner' }).expect(
        201,
      );
      const self = await t.http
        .delete(`/v1/admin/admins/${owner.id}`)
        .set(owner.auth)
        .expect(422);
      expect(self.body).toMatchObject({
        code: 'CANNOT_REMOVE_SELF',
        message: "You can't remove yourself from the admin team.",
      });
      // The second owner moves themselves back to support.
      const down = await addAdmin(person, {
        email: 'new@test.local',
        role: 'support',
      }).expect(201);
      expect(down.body.role).toBe('support');
    });

    it('only an owner removes admins; the removed admin loses access at once; it is logged', async () => {
      await t.http
        .delete(`/v1/admin/admins/${person.id}`)
        .set(support.auth)
        .expect(403);
      await t.http
        .delete(`/v1/admin/admins/${person.id}`)
        .set(owner.auth)
        .expect(204);
      await t.http.get('/v1/admin/me').set(person.auth).expect(403);
      const team = await t.http
        .get('/v1/admin/admins')
        .set(owner.auth)
        .expect(200);
      expect(team.body.map((a: { userId: string }) => a.userId)).not.toContain(
        person.id,
      );
      const removed = await t.db
        .select()
        .from(adminActions)
        .where(eq(adminActions.action, 'admin.remove'));
      expect(removed).toHaveLength(1);
      expect(removed[0]).toMatchObject({
        actor: owner.id,
        targetType: 'admin',
        targetId: person.id,
        targetName: 'new@test.local',
        summary: 'Removed from the admin panel',
      });
      await t.http
        .delete('/v1/admin/admins/not-a-uuid')
        .set(owner.auth)
        .expect(400);
    });
  });

  describe('GET /v1/admin/users (admin_users)', () => {
    it('lists every account, with or without a club, its devices and sign-in methods', async () => {
      const clubOwner = await createUser(t, { name: 'Kamran' });
      await createClub(t, clubOwner, { name: 'Lahore Lions' });
      const kings = await createClub(t, clubOwner, { name: 'Karachi Kings' });
      await addDevice(clubOwner.id);
      // No name anywhere but the roster.
      const rostered = await createUser(t, { name: '' });
      await addMember(t, kings.id, 'scorer', rostered, 'Usman Tariq');
      // No name at all: the e-mail's first part.
      const fresh = await createUser(t, { name: '' });
      const googler = await createUser(t, { name: 'Gul' });
      await t.db
        .update(users)
        .set({
          rawAppMetaData: {
            provider: 'google',
            providers: ['google', 'email'],
          },
        })
        .where(eq(users.id, googler.id));

      const res = await t.http
        .get('/v1/admin/users?limit=200')
        .set(billing.auth)
        .expect(200);
      type Row = {
        id: string;
        clubs: { role: string; createdIt: boolean; clubName: string }[];
      } & Record<string, unknown>;
      const byId = new Map<string, Row>(
        res.body.items.map((u: Row) => [u.id, u]),
      );
      expect(byId.size).toBe(8);
      const o = byId.get(clubOwner.id)!;
      expect(o).toMatchObject({
        email: clubOwner.email,
        name: 'Kamran',
        devices: 2,
        isAdmin: false,
        providers: ['email'],
      });
      expect(o.clubs.map((c) => c.clubName)).toEqual([
        'Karachi Kings',
        'Lahore Lions',
      ]);
      expect(o.clubs.every((c) => c.role === 'owner' && c.createdIt)).toBe(
        true,
      );
      expect(byId.get(rostered.id)).toMatchObject({
        name: 'Usman Tariq',
        clubs: [
          expect.objectContaining({
            clubId: kings.id,
            clubName: 'Karachi Kings',
            role: 'scorer',
            createdIt: false,
          }),
        ],
      });
      expect(byId.get(fresh.id)).toMatchObject({
        name: fresh.email.split('@')[0],
        clubs: [],
        devices: 1,
      });
      expect(byId.get(owner.id)!.isAdmin).toBe(true);
      expect(byId.get(googler.id)!.providers).toEqual(['google', 'email']);
    });

    it('pages newest first and refuses a cursor it did not make', async () => {
      const all = await t.http
        .get('/v1/admin/users?limit=200')
        .set(support.auth)
        .expect(200);
      expect(all.body.nextCursor).toBeNull();
      const first = await t.http
        .get('/v1/admin/users?limit=3')
        .set(support.auth)
        .expect(200);
      expect(first.body.items).toHaveLength(3);
      expect(first.body.nextCursor).toEqual(expect.any(String));
      const second = await t.http
        .get('/v1/admin/users')
        .query({ limit: 3, cursor: first.body.nextCursor })
        .set(support.auth)
        .expect(200);
      const ids = [...first.body.items, ...second.body.items].map(
        (u: { id: string }) => u.id,
      );
      expect(ids).toEqual(
        all.body.items.slice(0, 6).map((u: { id: string }) => u.id),
      );
      const bad = await t.http
        .get('/v1/admin/users?cursor=nope')
        .set(support.auth)
        .expect(400);
      expect(bad.body.code).toBe('INVALID_CURSOR');
    });

    it('a club owner sees no users', async () => {
      const club = await createUser(t);
      await t.http.get('/v1/admin/users').set(club.auth).expect(403);
      await t.http.get('/v1/admin/users').expect(401);
    });
  });

  describe('audit log (admin_log, admin_actions)', () => {
    const record = (as: TestUser, body: Record<string, unknown>) =>
      t.http.post('/v1/admin/log').set(as.auth).send(body);

    it('records who did it and lists it newest first', async () => {
      const res = await record(support, {
        action: 'match.update',
        targetType: 'match',
        targetId: 'm-1',
        targetName: 'Lions XI v Kings XI',
        summary: 'Venue',
      }).expect(201);
      expect(res.body).toMatchObject({
        id: expect.any(String),
        actor: support.id,
        actorName: 'Sana Support',
        action: 'match.update',
        targetType: 'match',
        targetId: 'm-1',
        targetName: 'Lions XI v Kings XI',
        summary: 'Venue',
      });
      const list = await t.http
        .get('/v1/admin/log')
        .set(billing.auth)
        .expect(200);
      expect(list.body.items[0]).toEqual(res.body);
      // The team changes above are there too.
      expect(list.body.items.map((r: { action: string }) => r.action)).toEqual(
        expect.arrayContaining(['admin.add', 'admin.remove', 'match.update']),
      );
    });

    it('every admin may write it, nobody else; blanks are empty and the summary keeps 500 characters', async () => {
      const res = await record(billing, {
        action: 'settings.update',
        summary: 'é'.repeat(600),
        targetId: null,
      }).expect(201);
      expect(res.body).toMatchObject({
        actor: billing.id,
        targetType: '',
        targetId: '',
        targetName: '',
      });
      expect(res.body.summary).toBe('é'.repeat(500));
      const club = await createUser(t);
      const refused = await record(club, { action: 'club.update' }).expect(403);
      expect(refused.body.code).toBe('PLATFORM_PERMISSION_REQUIRED');
      const short = await record(support, { action: 'x' }).expect(400);
      expect(short.body.code).toBe('VALIDATION_FAILED');
      await record(support, { action: 'club.update', extra: 1 }).expect(400);
    });

    it("keeps an admin's rows when they leave the team or delete their account", async () => {
      const temp = await createUser(t, {
        platformRole: 'support',
        name: 'Temp Admin',
      });
      const row = await record(temp, { action: 'stream.stop' }).expect(201);
      const find = async () => {
        const list = await t.http
          .get('/v1/admin/log?limit=200')
          .set(owner.auth)
          .expect(200);
        return list.body.items.find(
          (r: { id: string }) => r.id === row.body.id,
        );
      };
      expect(await find()).toMatchObject({
        actor: temp.id,
        actorName: 'Temp Admin',
      });
      await t.db
        .delete(platformAdmins)
        .where(eq(platformAdmins.userId, temp.id));
      expect(await find()).toMatchObject({ actor: temp.id, actorName: null });
      await t.db.delete(users).where(eq(users.id, temp.id));
      expect(await find()).toMatchObject({
        actor: null,
        actorName: null,
        action: 'stream.stop',
      });
    });

    it('pages newest first', async () => {
      const all = await t.http
        .get('/v1/admin/log?limit=200')
        .set(owner.auth)
        .expect(200);
      expect(all.body.items.length).toBeGreaterThanOrEqual(5);
      const first = await t.http
        .get('/v1/admin/log?limit=2')
        .set(owner.auth)
        .expect(200);
      const second = await t.http
        .get('/v1/admin/log')
        .query({ limit: 2, cursor: first.body.nextCursor })
        .set(owner.auth)
        .expect(200);
      expect(
        [...first.body.items, ...second.body.items].map(
          (r: { id: string }) => r.id,
        ),
      ).toEqual(all.body.items.slice(0, 4).map((r: { id: string }) => r.id));
      const ids = all.body.items.map((r: { id: string }) => BigInt(r.id));
      expect(ids).toEqual([...ids].sort((a, b) => (a > b ? -1 : 1)));
    });
  });
});
