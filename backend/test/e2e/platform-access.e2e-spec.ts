import { ModulesContainer } from '@nestjs/core';
import { METHOD_METADATA, PATH_METADATA } from '@nestjs/common/constants.js';
import { ACCESS_RULE } from '../../src/modules/access/access.decorators.js';
import { addMember, createClub, createUser } from '../support/factories.js';
import { createTestApp, type TestApp } from '../support/test-app.js';

describe('access rules', () => {
  let t: TestApp;
  beforeAll(async () => {
    t = await createTestApp();
  });
  afterAll(() => t.close());

  it('every route declares who may call it', () => {
    const missing: string[] = [];
    for (const mod of t.get(ModulesContainer).values()) {
      for (const wrapper of mod.controllers.values()) {
        const cls = wrapper.metatype as
          (new (...a: never[]) => unknown) | undefined;
        if (!cls?.prototype) continue;
        for (const key of Object.getOwnPropertyNames(cls.prototype)) {
          const handler = (cls.prototype as Record<string, unknown>)[key];
          if (key === 'constructor' || typeof handler !== 'function') continue;
          if (
            Reflect.getMetadata(PATH_METADATA, handler) === undefined ||
            Reflect.getMetadata(METHOD_METADATA, handler) === undefined
          )
            continue;
          if (
            !Reflect.getMetadata(ACCESS_RULE, handler) &&
            !Reflect.getMetadata(ACCESS_RULE, cls)
          )
            missing.push(`${cls.name}.${key}`);
        }
      }
    }
    expect(missing).toEqual([]);
  });

  it('admin routes need a platform admin with the right permission', async () => {
    const person = await createUser(t);
    const billing = await createUser(t, { platformRole: 'billing' });
    const support = await createUser(t, { platformRole: 'support' });
    await t.http
      .get(`/v1/admin/users/${person.id}/sessions`)
      .set(person.auth)
      .expect(403);
    await t.http
      .get(`/v1/admin/users/${person.id}/sessions`)
      .set(billing.auth)
      .expect(403);
    const res = await t.http
      .get(`/v1/admin/users/${person.id}/sessions`)
      .set(support.auth)
      .expect(200);
    expect(res.body.sessions).toHaveLength(1);
    await t.http
      .delete(`/v1/admin/users/${person.id}/sessions`)
      .set(support.auth)
      .expect(200, { ended: 1 });
    await t.http.get('/v1/me').set(person.auth).expect(401);
  });

  it("club permissions follow the member's role, and suspended clubs are read-only", async () => {
    const { AccessService } =
      await import('../../src/modules/access/access.service.js');
    const { ClubPermission } =
      await import('../../src/modules/access/permissions.js');
    const access = t.get(AccessService);
    const owner = await createUser(t);
    const scorer = await createUser(t);
    const outsider = await createUser(t);
    const club = await createClub(t, owner);
    await addMember(t, club.id, 'scorer', scorer);
    const asUser = (u: { id: string; sessionId: string }) => ({
      id: u.id,
      email: null,
      sessionId: u.sessionId,
      platformRole: null,
    });

    await expect(
      access.decide(asUser(scorer), club.id, ClubPermission.MatchesScore),
    ).resolves.toMatchObject({ role: 'scorer' });
    await expect(
      access.decide(asUser(scorer), club.id, ClubPermission.MoneyManage),
    ).rejects.toMatchObject({ code: 'ROLE_NOT_ALLOWED' });
    await expect(
      access.decide(asUser(outsider), club.id, ClubPermission.View),
    ).rejects.toMatchObject({ code: 'NOT_A_MEMBER' });

    const suspended = await createClub(t, owner, { status: 'suspended' });
    await expect(
      access.decide(asUser(owner), suspended.id, ClubPermission.View),
    ).resolves.toBeDefined();
    await expect(
      access.decide(asUser(owner), suspended.id, ClubPermission.Update),
    ).rejects.toMatchObject({ code: 'CLUB_SUSPENDED' });
  });

  it('health answers without sign-in', async () => {
    await t.http.get('/health').expect(200, { status: 'ok' });
    const ready = await t.http.get('/health/ready').expect(200);
    expect(ready.body.status).toBe('ok');
  });
});
