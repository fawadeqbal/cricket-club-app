import { randomBytes } from 'node:crypto';
import { eq } from 'drizzle-orm';
import {
  appSettings,
  clubMembers,
  clubs,
  platformAdmins,
  profiles,
  users,
} from '../../src/database/schema/index.js';
import type {
  ClubRole,
  PlatformRole,
} from '../../src/modules/access/permissions.js';
import { SessionService } from '../../src/modules/auth/session.service.js';
import { TokenService } from '../../src/modules/auth/token.service.js';
import type { TestApp } from './test-app.js';

export interface TestUser {
  id: string;
  email: string;
  sessionId: string;
  accessToken: string;
  refreshToken: string;
  /** `{ Authorization: 'Bearer …' }` for supertest's .set() */
  auth: { Authorization: string };
}

const uniq = () => randomBytes(4).toString('hex');

/**
 * What the switch does last: this database becomes the live backend, so the
 * scheduled jobs (JobRunner.exclusive) run here instead of waiting.
 */
export async function makeLive(t: Pick<TestApp, 'db'>): Promise<void> {
  await t.db
    .update(appSettings)
    .set({ backend: 'api' })
    .where(eq(appSettings.id, 1));
}

/** A signed-in person (straight into the database, no emailed code). */
export async function createUser(
  t: TestApp,
  opts: {
    email?: string;
    name?: string;
    platformRole?: PlatformRole;
    device?: { key?: string; name?: string };
  } = {},
): Promise<TestUser> {
  const email = (opts.email ?? `user-${uniq()}@example.com`).toLowerCase();
  const [u] = await t.db
    .insert(users)
    .values({ email, emailConfirmedAt: new Date() })
    .returning();
  await t.db
    .insert(profiles)
    .values({ id: u!.id, name: opts.name ?? 'Test Person' });
  if (opts.platformRole)
    await t.db
      .insert(platformAdmins)
      .values({ userId: u!.id, role: opts.platformRole });
  const sessions = t.get(SessionService);
  const { sessionId, refreshToken } = await t.db.transaction((tx) =>
    sessions.start(tx, {
      userId: u!.id,
      ip: '127.0.0.1',
      userAgent: 'vitest',
      device: {
        key: opts.device?.key ?? `dev-${uniq()}`,
        name: opts.device?.name ?? 'Test phone',
        platform: 'android',
        os: 'Android 14',
        appVersion: '1.0.0',
      },
      method: 'email',
    }),
  );
  const { token } = await t.get(TokenService).signAccess(u!.id, sessionId);
  return {
    id: u!.id,
    email,
    sessionId,
    accessToken: token,
    refreshToken,
    auth: { Authorization: `Bearer ${token}` },
  };
}

/** A club with `owner` as its owner member. */
export async function createClub(
  t: TestApp,
  owner: TestUser,
  opts: {
    name?: string;
    plan?: 'free' | 'pro';
    status?: 'active' | 'suspended';
    trialEndsAt?: Date | null;
  } = {},
) {
  const [club] = await t.db
    .insert(clubs)
    .values({
      name: opts.name ?? `Club ${uniq()}`,
      createdBy: owner.id,
      plan: opts.plan ?? 'free',
      status: opts.status ?? 'active',
      trialEndsAt: opts.trialEndsAt === undefined ? null : opts.trialEndsAt,
    })
    .returning();
  await t.db.insert(clubMembers).values({
    clubId: club!.id,
    profileId: owner.id,
    name: 'Owner',
    role: 'owner',
  });
  return club!;
}

/** Adds a member (linked to `user` if given) with `role`. */
export async function addMember(
  t: TestApp,
  clubId: string,
  role: ClubRole,
  user?: TestUser,
  name = 'Member',
) {
  const [m] = await t.db
    .insert(clubMembers)
    .values({ clubId, profileId: user?.id ?? null, name, role })
    .returning();
  return m!;
}
