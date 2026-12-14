import { eq } from 'drizzle-orm';
import {
  accountEvents,
  accountSessions,
  profiles,
  users,
} from '../../src/database/schema/index.js';
import { MailService } from '../../src/infra/mail/mail.service.js';
import { createUser } from '../support/factories.js';
import { createTestApp, type TestApp } from '../support/test-app.js';

const codeFrom = (t: TestApp, email: string) =>
  /(\d{6})/.exec(t.get(MailService).lastTo(email)?.text ?? '')?.[1];

describe('auth', () => {
  let t: TestApp;
  beforeAll(async () => {
    t = await createTestApp();
  });
  afterAll(() => t.close());

  it('signs a new person in with an emailed code and makes their account and profile', async () => {
    const email = 'New.Player@Example.com';
    await t.http
      .post('/v1/auth/otp')
      .send({ email })
      .expect(202, { sent: true });
    const code = codeFrom(t, 'new.player@example.com');
    expect(code).toMatch(/^\d{6}$/);

    const res = await t.http
      .post('/v1/auth/otp/verify')
      .send({
        email,
        code,
        device: { key: 'k1', name: 'Pixel 8', platform: 'android' },
      })
      .expect(200);
    expect(res.body).toMatchObject({
      tokenType: 'Bearer',
      user: { email: 'new.player@example.com' },
    });

    const [u] = await t.db
      .select()
      .from(users)
      .where(eq(users.email, 'new.player@example.com'));
    expect(u?.emailConfirmedAt).toBeInstanceOf(Date);
    const [p] = await t.db
      .select()
      .from(profiles)
      .where(eq(profiles.id, u!.id));
    expect(p).toBeDefined();

    const me = await t.http
      .get('/v1/me')
      .set('Authorization', `Bearer ${res.body.accessToken}`)
      .expect(200);
    expect(me.body).toMatchObject({
      id: u!.id,
      email: 'new.player@example.com',
      platformRole: null,
    });
  });

  it('refuses a wrong code, counts it in the history, and gives up after five tries', async () => {
    const user = await createUser(t);
    await t.http.post('/v1/auth/otp').send({ email: user.email }).expect(202);
    const code = codeFrom(t, user.email)!;
    const wrong = code === '000000' ? '111111' : '000000';
    const res = await t.http
      .post('/v1/auth/otp/verify')
      .send({ email: user.email, code: wrong })
      .expect(400);
    expect(res.body).toMatchObject({ code: 'OTP_INVALID' });
    for (let i = 0; i < 4; i++)
      await t.http
        .post('/v1/auth/otp/verify')
        .send({ email: user.email, code: wrong })
        .expect(400);
    // The right code no longer works after five wrong ones.
    await t.http
      .post('/v1/auth/otp/verify')
      .send({ email: user.email, code })
      .expect(400);
    const events = await t.db
      .select()
      .from(accountEvents)
      .where(eq(accountEvents.userId, user.id));
    // Five wrong codes plus the locked right one: six wrong tries in one history row.
    expect(events.find((e) => e.kind === 'wrong_code')?.times).toBe(6);
  });

  it('does not send codes to unknown emails when createUser is false, but answers the same', async () => {
    await t.http
      .post('/v1/auth/otp')
      .send({ email: 'nobody@example.com', createUser: false })
      .expect(202, { sent: true });
    expect(t.get(MailService).lastTo('nobody@example.com')).toBeUndefined();
  });

  it('rejects requests without a valid token', async () => {
    const res = await t.http.get('/v1/me').expect(401);
    expect(res.body).toMatchObject({
      statusCode: 401,
      code: 'UNAUTHENTICATED',
    });
    expect(res.body.requestId).toBeTruthy();
    await t.http
      .get('/v1/me')
      .set('Authorization', 'Bearer nonsense')
      .expect(401);
  });

  it('rotates refresh tokens and ends the session when an old one is reused', async () => {
    const user = await createUser(t);
    const first = await t.http
      .post('/v1/auth/refresh')
      .send({ refreshToken: user.refreshToken })
      .expect(200);
    expect(first.body.refreshToken).not.toBe(user.refreshToken);
    // Reuse within the grace period (a client race) still works.
    await t.http
      .post('/v1/auth/refresh')
      .send({ refreshToken: user.refreshToken })
      .expect(200);
    // After the grace period, a reused token means theft: the session ends.
    const { refreshTokens } =
      await import('../../src/database/schema/index.js');
    await t.db
      .update(refreshTokens)
      .set({ usedAt: new Date(Date.now() - 60_000) })
      .where(eq(refreshTokens.sessionId, user.sessionId));
    const reused = await t.http
      .post('/v1/auth/refresh')
      .send({ refreshToken: user.refreshToken })
      .expect(401);
    expect(reused.body.code).toBe('REFRESH_TOKEN_REUSED');
    await t.http.get('/v1/me').set(user.auth).expect(401);
  });

  it('lists devices, flags a new device, and signs other devices out', async () => {
    const phone = await createUser(t, {
      device: { key: 'phone-1', name: 'Phone' },
    });
    const sessions = t.get(
      (await import('../../src/modules/auth/session.service.js'))
        .SessionService,
    );
    const { TokenService } =
      await import('../../src/modules/auth/token.service.js');
    const laptop = await t.db.transaction((tx) =>
      sessions.start(tx, {
        userId: phone.id,
        ip: '127.0.0.1',
        userAgent: 'vitest',
        device: {
          key: 'laptop-1',
          name: 'Laptop',
          platform: 'web',
          os: '',
          appVersion: '',
        },
        method: 'email',
      }),
    );
    const laptopToken = (
      await t.get(TokenService).signAccess(phone.id, laptop.sessionId)
    ).token;

    const list = await t.http
      .get('/v1/auth/sessions')
      .set(phone.auth)
      .expect(200);
    expect(list.body).toHaveLength(2);
    expect(list.body[0]).toMatchObject({ current: true, deviceName: 'Phone' });

    const touch = await t.http
      .post('/v1/auth/sessions/touch')
      .set(phone.auth)
      .send({})
      .expect(200);
    expect(
      touch.body.alerts.map((a: { deviceName: string }) => a.deviceName),
    ).toEqual(['Laptop']);

    await t.http
      .delete(`/v1/auth/sessions/${phone.sessionId}`)
      .set(phone.auth)
      .expect(400);
    const ended = await t.http
      .post('/v1/auth/sessions/end-others')
      .set(phone.auth)
      .expect(200);
    expect(ended.body).toEqual({ ended: 1 });
    await t.http
      .get('/v1/me')
      .set('Authorization', `Bearer ${laptopToken}`)
      .expect(401);
    const [row] = await t.db
      .select()
      .from(accountSessions)
      .where(eq(accountSessions.sessionId, laptop.sessionId));
    expect(row?.endedBy).toBe('other_device');
  });

  it('signs out this device', async () => {
    const user = await createUser(t);
    await t.http.post('/v1/auth/sign-out').set(user.auth).expect(204);
    await t.http.get('/v1/me').set(user.auth).expect(401);
  });

  it('updates the profile', async () => {
    const user = await createUser(t);
    const res = await t.http
      .patch('/v1/me')
      .set(user.auth)
      .send({ name: 'Babar', language: 'ur' })
      .expect(200);
    expect(res.body).toMatchObject({ name: 'Babar', language: 'ur' });
    await t.http
      .patch('/v1/me')
      .set(user.auth)
      .send({ language: 'fr' })
      .expect(400);
  });

  it('signs in with a password (and upgrades a bcrypt hash from Supabase)', async () => {
    const bcrypt = (await import('bcryptjs')).default;
    const user = await createUser(t);
    await t.db
      .update(users)
      .set({ passwordHash: await bcrypt.hash('123456', 4) })
      .where(eq(users.id, user.id));
    await t.http
      .post('/v1/auth/password')
      .send({ email: user.email, password: 'wrong' })
      .expect(400);
    await t.http
      .post('/v1/auth/password')
      .send({ email: user.email, password: '123456' })
      .expect(200);
    const [u] = await t.db.select().from(users).where(eq(users.id, user.id));
    expect(u?.passwordHash?.startsWith('$argon2id$')).toBe(true);
  });
  it('takes no Supabase sign-ins unless SUPABASE_URL is set', async () => {
    const res = await t.http
      .post('/v1/auth/exchange-supabase')
      .send({ accessToken: 'x'.repeat(40) })
      .expect(404);
    expect(res.body.code).toBe('SUPABASE_EXCHANGE_OFF');
  });

  it('a check-in fills in the platform a sign-in left out', async () => {
    const u = await createUser(t);
    await t.db
      .update(accountSessions)
      .set({ platform: '' })
      .where(eq(accountSessions.sessionId, u.sessionId));
    await t.http
      .post('/v1/auth/sessions/touch')
      .set(u.auth)
      .send({ device: { platform: 'ios', os: 'iOS 18' } })
      .expect(200);
    const list = await t.http.get('/v1/auth/sessions').set(u.auth).expect(200);
    expect(list.body[0]).toMatchObject({ platform: 'ios', os: 'iOS 18' });
    // Once known, a check-in doesn't change it.
    await t.http
      .post('/v1/auth/sessions/touch')
      .set(u.auth)
      .send({ device: { platform: 'web' } })
      .expect(200);
    const again = await t.http.get('/v1/auth/sessions').set(u.auth).expect(200);
    expect(again.body[0].platform).toBe('ios');
  });
});
