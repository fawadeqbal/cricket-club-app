import {
  createHmac,
  generateKeyPairSync,
  randomUUID,
  sign as signData,
} from 'node:crypto';
import { eq } from 'drizzle-orm';
import { afterAll, beforeAll, describe, expect, it, vi } from 'vitest';
import { accountSessions, users } from '../../src/database/schema/index.js';
import { SupabaseKeysClient } from '../../src/modules/auth/supabase-exchange.service.js';
import { createUser, type TestUser } from '../support/factories.js';
import { createTestApp, type TestApp } from '../support/test-app.js';

/**
 * POST /v1/auth/exchange-supabase: a phone moving from Supabase swaps its
 * Supabase access token for a sign-in here, on the same account (the data
 * copy keeps the ids), so nobody has to sign in again.
 */
const SUPABASE = 'https://abcd.supabase.co';
const SECRET = 'legacy-supabase-jwt-secret-for-tests-0123456789';
const ec = generateKeyPairSync('ec', { namedCurve: 'P-256' });
const jwk = {
  ...ec.publicKey.export({ format: 'jwk' }),
  kid: 'key-1',
  alg: 'ES256',
  use: 'sig',
};

const b64 = (o: object) => Buffer.from(JSON.stringify(o)).toString('base64url');
const now = () => Math.floor(Date.now() / 1000);

function supabaseToken(
  claims: Record<string, unknown>,
  how: { alg?: string; kid?: string; secret?: string } = {},
): string {
  const alg = how.alg ?? 'HS256';
  const data = `${b64({ alg, typ: 'JWT', ...(how.kid ? { kid: how.kid } : {}) })}.${b64(claims)}`;
  if (alg === 'HS256')
    return `${data}.${createHmac('sha256', how.secret ?? SECRET)
      .update(data)
      .digest('base64url')}`;
  if (alg === 'ES256')
    return `${data}.${signData('sha256', Buffer.from(data), {
      key: ec.privateKey,
      dsaEncoding: 'ieee-p1363',
    }).toString('base64url')}`;
  return `${data}.`;
}

const claims = (sub: string, over: Record<string, unknown> = {}) => ({
  sub,
  aud: 'authenticated',
  role: 'authenticated',
  iss: `${SUPABASE}/auth/v1`,
  iat: now(),
  exp: now() + 3600,
  is_anonymous: false,
  ...over,
});

describe('signing in with a Supabase account', () => {
  let t: TestApp;
  let person: TestUser;
  const keys = {
    fetchKeys: vi.fn(async (url: string) => {
      expect(url).toBe(`${SUPABASE}/auth/v1/.well-known/jwks.json`);
      return [jwk];
    }),
  };

  beforeAll(async () => {
    t = await createTestApp({
      env: { SUPABASE_URL: `${SUPABASE}/`, SUPABASE_JWT_SECRET: SECRET },
      configure: (b) => b.overrideProvider(SupabaseKeysClient).useValue(keys),
    });
    person = await createUser(t);
  });
  afterAll(async () => {
    await t?.close();
  });

  // Sign-ins allow 10 a minute from one address: each test call comes from its own.
  let caller = 0;
  const from = () => ({ 'X-Forwarded-For': `10.0.0.${++caller}` });
  const exchange = (accessToken: string, device?: object) =>
    t.http
      .post('/v1/auth/exchange-supabase')
      .set(from())
      .send({ accessToken, device });

  it('swaps a token signed with the legacy secret for a sign-in on the same account', async () => {
    const res = await exchange(supabaseToken(claims(person.id)), {
      key: 'phone-1',
      name: 'Pixel 8',
      platform: 'android',
    }).expect(200);
    expect(res.body).toMatchObject({
      tokenType: 'Bearer',
      user: { id: person.id, email: person.email },
    });
    const me = await t.http
      .get('/v1/me')
      .set({ Authorization: `Bearer ${res.body.accessToken}` })
      .expect(200);
    expect(me.body.id).toBe(person.id);
    const [s] = await t.db
      .select({
        method: accountSessions.method,
        device: accountSessions.deviceName,
      })
      .from(accountSessions)
      .where(eq(accountSessions.sessionId, res.body.sessionId));
    expect(s).toEqual({ method: 'supabase', device: 'Pixel 8' });
  });

  it('takes tokens signed with the project signing keys (ES256)', async () => {
    const res = await exchange(
      supabaseToken(claims(person.id), { alg: 'ES256', kid: 'key-1' }),
    ).expect(200);
    expect(res.body.user.id).toBe(person.id);
    expect(keys.fetchKeys).toHaveBeenCalledTimes(1);
    await exchange(
      supabaseToken(claims(person.id), { alg: 'ES256', kid: 'key-1' }),
    ).expect(200);
    expect(keys.fetchKeys).toHaveBeenCalledTimes(1);
  });

  it.each([
    [
      'another secret',
      () => supabaseToken(claims(randomUUID()), { secret: 'x'.repeat(40) }),
    ],
    [
      'an unknown signing key',
      () => supabaseToken(claims(randomUUID()), { alg: 'ES256', kid: 'other' }),
    ],
    [
      'no signature',
      () => supabaseToken(claims(randomUUID()), { alg: 'none' }),
    ],
    [
      'an expired token',
      () => supabaseToken(claims(randomUUID(), { exp: now() - 120 })),
    ],
    [
      'the anon key',
      () => supabaseToken(claims(randomUUID(), { role: 'anon', aud: 'anon' })),
    ],
    [
      'an anonymous user',
      () => supabaseToken(claims(randomUUID(), { is_anonymous: true })),
    ],
    [
      'another project',
      () =>
        supabaseToken(
          claims(randomUUID(), { iss: 'https://other.supabase.co/auth/v1' }),
        ),
    ],
  ])('refuses %s', async (_what, make) => {
    const res = await exchange(make()).expect(401);
    expect(res.body.code).toBe('SUPABASE_TOKEN_INVALID');
  });

  it('refuses a valid token for an account that was not copied', async () => {
    const res = await exchange(supabaseToken(claims(randomUUID()))).expect(401);
    expect(res.body.code).toBe('SUPABASE_TOKEN_INVALID');
  });

  it('refuses a blocked account', async () => {
    const blocked = await createUser(t);
    await t.db
      .update(users)
      .set({ bannedUntil: new Date(Date.now() + 86_400_000) })
      .where(eq(users.id, blocked.id));
    const res = await exchange(supabaseToken(claims(blocked.id))).expect(403);
    expect(res.body.code).toBe('USER_BANNED');
  });

  it('checks what it is sent', async () => {
    await t.http
      .post('/v1/auth/exchange-supabase')
      .set(from())
      .send({})
      .expect(400);
    await exchange('short').expect(400);
  });
});
