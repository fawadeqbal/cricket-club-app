import { generateKeyPairSync, type KeyObject, verify } from 'node:crypto';
import {
  createServer,
  type IncomingMessage,
  type Server,
  type ServerResponse,
} from 'node:http';
import type { AddressInfo } from 'node:net';
import { and, eq } from 'drizzle-orm';
import type { Transporter } from 'nodemailer';
import type SMTPTransport from 'nodemailer/lib/smtp-transport/index.js';
import {
  adminActions,
  integrationSettings,
} from '../../src/database/schema/index.js';
import {
  type MailMessage,
  MailService,
} from '../../src/infra/mail/mail.service.js';
import { FacebookConfig } from '../../src/modules/facebook/facebook.config.js';
import { IntegrationsService } from '../../src/modules/integrations/integrations.service.js';
import { SecretBox } from '../../src/modules/integrations/secret-box.js';
import { NotificationsConfig } from '../../src/modules/notifications/notifications.config.js';
import { createUser, type TestUser } from '../support/factories.js';
import { createTestApp, type TestApp } from '../support/test-app.js';

// ------------------------------------------ Google and Facebook, on localhost

interface OutsideCall {
  method: string;
  path: string;
  query: URLSearchParams;
  body: URLSearchParams;
}

/**
 * Google's token endpoint (checks the service account's signed assertion with
 * `googleKey`) and Facebook's app token (accepts `fbSecret` only).
 */
class FakeOutside {
  base = '';
  googleKey: KeyObject | null = null;
  fbSecret = 'fb-good-secret';
  calls: OutsideCall[] = [];
  private server!: Server;

  async start(): Promise<void> {
    this.server = createServer((req, res) => void this.handle(req, res));
    await new Promise<void>((done) => this.server.listen(0, '127.0.0.1', done));
    const { port } = this.server.address() as AddressInfo;
    this.base = `http://127.0.0.1:${port}`;
  }

  stop(): Promise<void> {
    return new Promise((done) => this.server.close(() => done()));
  }

  private async handle(req: IncomingMessage, res: ServerResponse) {
    let raw = '';
    for await (const chunk of req) raw += String(chunk);
    const url = new URL(req.url ?? '/', this.base);
    const call = {
      method: req.method ?? 'GET',
      path: url.pathname,
      query: url.searchParams,
      body: new URLSearchParams(raw),
    };
    this.calls.push(call);
    const send = (status: number, body: unknown) => {
      res.writeHead(status, { 'content-type': 'application/json' });
      res.end(JSON.stringify(body));
    };
    if (call.method === 'POST' && call.path === '/token') {
      const [head, claims, sig] = (call.body.get('assertion') ?? '').split('.');
      const signed =
        !!this.googleKey &&
        !!sig &&
        call.body.get('grant_type') ===
          'urn:ietf:params:oauth:grant-type:jwt-bearer' &&
        verify(
          'RSA-SHA256',
          Buffer.from(`${head}.${claims}`),
          this.googleKey,
          Buffer.from(sig, 'base64url'),
        );
      return signed
        ? send(200, { access_token: 'ya29.test', expires_in: 3600 })
        : send(400, {
            error: 'invalid_grant',
            error_description: 'Invalid JWT Signature.',
          });
    }
    if (call.method === 'GET' && call.path === '/v26.0/oauth/access_token') {
      return call.query.get('client_secret') === this.fbSecret
        ? send(200, { access_token: 'app|token', token_type: 'bearer' })
        : send(400, {
            error: { message: 'Error validating client secret.' },
          });
    }
    send(404, { error: 'not here' });
  }
}

/** A Firebase service account key file, as Firebase gives it. */
function serviceAccount(tokenUri: string) {
  const { privateKey, publicKey } = generateKeyPairSync('rsa', {
    modulusLength: 2048,
  });
  const key = privateKey.export({ type: 'pkcs8', format: 'pem' }) as string;
  return {
    publicKey,
    privateKey: key,
    json: JSON.stringify({
      type: 'service_account',
      project_id: 'cricket-push',
      private_key_id: 'k1',
      private_key: key,
      client_email: 'push@cricket-push.iam.gserviceaccount.com',
      client_id: '1',
      token_uri: tokenUri,
    }),
  };
}

// ----------------------------------------------------------------- SMTP

interface SentMail extends MailMessage {
  from?: string;
}

/** Every SMTP connection the API opens, and what went through it. */
class FakeSmtp {
  transports: {
    options: SMTPTransport.Options;
    sent: SentMail[];
    closed: boolean;
  }[] = [];
  failWith: Error | null = null;

  install(mail: MailService) {
    mail.createTransport = (options) => {
      const transport = {
        options,
        sent: [] as SentMail[],
        closed: false,
      };
      this.transports.push(transport);
      return {
        sendMail: (m: SentMail) => {
          if (this.failWith) return Promise.reject(this.failWith);
          transport.sent.push(m);
          return Promise.resolve({});
        },
        close: () => {
          transport.closed = true;
        },
      } as unknown as Transporter;
    };
  }

  /** The newest message to `to`, with the connection it went through. */
  lastTo(to: string) {
    for (const transport of [...this.transports].reverse()) {
      const m = [...transport.sent].reverse().find((s) => s.to === to);
      if (m) return { ...m, options: transport.options, transport };
    }
    return undefined;
  }
}

const SMTP = {
  host: 'smtp.example.com',
  port: 587,
  secure: false,
  user: 'mailer@example.com',
  password: 'smtp-pass-123',
  from: 'Cricket Club Manager <mailer@example.com>',
};

/**
 * The Integrations page (new with the API): the platform owner sets the keys
 * of email (SMTP), push notifications (Firebase) and the Facebook app in the
 * admin panel instead of the server's .env. Supabase kept them in its
 * dashboard and in its Edge Functions' secrets.
 */
describe('integrations: email, push and Facebook keys from the admin panel', () => {
  let t: TestApp;
  let owner: TestUser;
  let billing: TestUser;
  let support: TestUser;
  let person: TestUser;
  const outside = new FakeOutside();
  const smtp = new FakeSmtp();

  const view = () =>
    t.http.get('/v1/admin/integrations').set(owner.auth).expect(200);
  const save = (kind: string, body: Record<string, unknown>) =>
    t.http.put(`/v1/admin/integrations/${kind}`).set(owner.auth).send(body);
  const test = (kind: string, body: Record<string, unknown> = {}) =>
    t.http
      .post(`/v1/admin/integrations/${kind}/test`)
      .set(owner.auth)
      .send(body);
  const row = async (key: string) =>
    (
      await t.db
        .select()
        .from(integrationSettings)
        .where(eq(integrationSettings.key, key))
    )[0];
  const logged = (action: string, kind: string) =>
    t.db
      .select()
      .from(adminActions)
      .where(
        and(eq(adminActions.action, action), eq(adminActions.targetId, kind)),
      );
  const askCode = (email: string) =>
    t.http.post('/v1/auth/otp').send({ email }).expect(202);

  beforeAll(async () => {
    await outside.start();
    t = await createTestApp({
      env: { FB_OAUTH_GRAPH_URL: `${outside.base}/v26.0` },
    });
    smtp.install(t.get(MailService));
    owner = await createUser(t, { platformRole: 'owner' });
    billing = await createUser(t, { platformRole: 'billing' });
    support = await createUser(t, { platformRole: 'support' });
    person = await createUser(t);
  });
  afterAll(async () => {
    await t.close();
    await outside.stop();
  });

  it('only the owner sees or changes them', async () => {
    for (const as of [billing, support, person]) {
      await t.http.get('/v1/admin/integrations').set(as.auth).expect(403);
      await t.http
        .put('/v1/admin/integrations/email')
        .set(as.auth)
        .send(SMTP)
        .expect(403);
      await t.http
        .delete('/v1/admin/integrations/email')
        .set(as.auth)
        .expect(403);
      await t.http
        .post('/v1/admin/integrations/push/test')
        .set(as.auth)
        .expect(403);
    }
    await t.http.get('/v1/admin/integrations').expect(401);
    await t.http.put('/v1/admin/integrations/facebook').send({}).expect(401);
    await view();
  });

  it('starts with nothing set: no email, no push, Facebook connecting off', async () => {
    const res = await view();
    expect(res.body).toEqual({
      email: {
        source: 'none',
        host: '',
        port: 587,
        secure: false,
        user: '',
        from: '',
        passwordSet: false,
        updatedAt: null,
      },
      push: {
        source: 'none',
        projectId: '',
        clientEmail: '',
        updatedAt: null,
      },
      facebook: {
        source: 'none',
        appId: '1834097141073592',
        secretSet: false,
        redirectUrl: 'http://localhost:3000/v1/facebook/oauth',
        updatedAt: null,
      },
    });
    for (const kind of ['email', 'push', 'facebook']) {
      const r = await test(kind).expect(422);
      expect(r.body.code).toBe('NOT_SET_UP');
    }
  });

  it('refuses settings that cannot work', async () => {
    for (const body of [
      { ...SMTP, host: 'smtp example.com' },
      { ...SMTP, host: '' },
      { ...SMTP, port: 0 },
      { ...SMTP, port: '587' },
      { ...SMTP, secure: 'no' },
      { ...SMTP, from: 'Cricket Club' },
      { ...SMTP, extra: 1 },
    ]) {
      const r = await save('email', body).expect(400);
      expect(r.body.code).toBe('VALIDATION_FAILED');
    }
    const noPassword = await save('email', {
      ...SMTP,
      password: undefined,
    }).expect(422);
    expect(noPassword.body).toMatchObject({
      code: 'PASSWORD_REQUIRED',
      message: 'Give the email password.',
    });

    for (const serviceAccount of [
      'hello',
      JSON.stringify({ project_id: 'p' }),
      JSON.stringify({
        project_id: 'p',
        client_email: 'a@p.iam.gserviceaccount.com',
        private_key: 'not a key',
      }),
    ]) {
      const r = await save('push', { serviceAccount }).expect(400);
      expect(r.body.code).toBe('BAD_SERVICE_ACCOUNT');
    }
    await save('push', {}).expect(400);

    await save('facebook', { appId: 'my-app', appSecret: 's' }).expect(400);
    const noSecret = await save('facebook', { appId: '123456789' }).expect(422);
    expect(noSecret.body.code).toBe('SECRET_REQUIRED');

    // Nothing was saved.
    expect(await t.db.select().from(integrationSettings)).toEqual([]);
  });

  it('saves email sealed, never sends the password back, and sign-in codes go out through it', async () => {
    const res = await save('email', SMTP).expect(200);
    expect(res.body.email).toEqual({
      source: 'panel',
      host: 'smtp.example.com',
      port: 587,
      secure: false,
      user: 'mailer@example.com',
      from: 'Cricket Club Manager <mailer@example.com>',
      passwordSet: true,
      updatedAt: expect.any(String),
    });
    expect(JSON.stringify(res.body)).not.toContain(SMTP.password);
    expect(JSON.stringify((await view()).body)).not.toContain(SMTP.password);

    // Sealed in the database, with who saved it; the audit log says what changed.
    const saved = await row('email');
    expect(saved).toMatchObject({ updatedBy: owner.id });
    expect(saved!.value).toMatch(/^v1\./);
    expect(saved!.value).not.toContain(SMTP.password);
    expect(saved!.value).not.toContain('smtp.example.com');
    const [entry] = await logged('integrations.save', 'email');
    expect(entry).toMatchObject({
      actor: owner.id,
      targetType: 'integration',
      targetName: 'Email',
      summary:
        'smtp.example.com:587, signing in as mailer@example.com, sender Cricket Club Manager <mailer@example.com>',
    });
    expect(entry!.summary).not.toContain(SMTP.password);

    // Sign-in codes now go through that server, at once (no restart).
    await askCode('player@example.com');
    const code = smtp.lastTo('player@example.com');
    expect(code).toMatchObject({
      from: SMTP.from,
      text: expect.stringMatching(/\d{6}/),
    });
    expect(code!.options).toMatchObject({
      host: 'smtp.example.com',
      port: 587,
      secure: false,
      auth: { user: 'mailer@example.com', pass: SMTP.password },
    });
    expect(t.get(MailService).lastTo('player@example.com')).toBeUndefined();
  });

  it('keeps the saved password for the same account, and asks again for another one', async () => {
    const from = 'Cricket <mailer@example.com>';
    const kept = await save('email', {
      ...SMTP,
      password: '',
      from,
    }).expect(200);
    expect(kept.body.email).toMatchObject({ from, passwordSet: true });
    await askCode('kept@example.com');
    expect(smtp.lastTo('kept@example.com')).toMatchObject({
      from,
      options: { auth: { user: SMTP.user, pass: SMTP.password } },
    });

    // Another account or server: the old password doesn't go with it.
    for (const change of [
      { user: 'other@example.com' },
      { host: 'smtp.other.example.com' },
    ]) {
      const r = await save('email', {
        ...SMTP,
        ...change,
        password: undefined,
      }).expect(422);
      expect(r.body.code).toBe('PASSWORD_REQUIRED');
    }

    // A server that takes mail without signing in.
    const open = await save('email', {
      ...SMTP,
      user: '',
      password: '',
    }).expect(200);
    expect(open.body.email).toMatchObject({ user: '', passwordSet: false });
    await askCode('open@example.com');
    expect(smtp.lastTo('open@example.com')!.options.auth).toBeUndefined();

    await save('email', SMTP).expect(200);
  });

  it('sends a test email to the owner, or to the address given, and says why one failed', async () => {
    expect((await test('email').expect(200)).body).toEqual({ ok: true });
    const mine = smtp.lastTo(owner.email);
    expect(mine).toMatchObject({
      from: SMTP.from,
      subject: 'Test email from Cricket Club Manager',
    });
    expect(mine!.transport.closed).toBe(true);

    expect(
      (await test('email', { to: 'Someone@Example.com' }).expect(200)).body,
    ).toEqual({ ok: true });
    expect(smtp.lastTo('Someone@Example.com')).toBeDefined();
    await test('email', { to: 'nobody' }).expect(400);

    smtp.failWith = new Error(
      `Invalid login: 535 Authentication failed for ${SMTP.user} with ${SMTP.password}`,
    );
    try {
      const failed = await test('email').expect(200);
      expect(failed.body).toEqual({
        ok: false,
        error: `Invalid login: 535 Authentication failed for ${SMTP.user} with ***`,
      });
    } finally {
      smtp.failWith = null;
    }
  });

  it('saves the push key: phones are reached with it, and the test signs in to Google', async () => {
    const sa = serviceAccount(`${outside.base}/token`);
    outside.googleKey = sa.publicKey;
    const res = await save('push', { serviceAccount: sa.json }).expect(200);
    expect(res.body.push).toEqual({
      source: 'panel',
      projectId: 'cricket-push',
      clientEmail: 'push@cricket-push.iam.gserviceaccount.com',
      updatedAt: expect.any(String),
    });
    expect(JSON.stringify(res.body)).not.toContain('PRIVATE KEY');
    expect((await row('push'))!.value).not.toContain('PRIVATE KEY');
    expect(t.get(NotificationsConfig).fcmAccount).toEqual({
      project_id: 'cricket-push',
      client_email: 'push@cricket-push.iam.gserviceaccount.com',
      private_key: sa.privateKey,
      token_uri: `${outside.base}/token`,
    });

    // Google accepts the signed assertion.
    expect((await test('push').expect(200)).body).toEqual({ ok: true });
    expect(outside.calls.at(-1)).toMatchObject({
      method: 'POST',
      path: '/token',
    });

    // A key Google doesn't know.
    outside.googleKey = serviceAccount('x').publicKey;
    expect((await test('push').expect(200)).body).toEqual({
      ok: false,
      error: 'Google refused the key (400: Invalid JWT Signature.)',
    });
    outside.googleKey = sa.publicKey;

    // The file's text in base64 works too.
    await save('push', {
      serviceAccount: Buffer.from(sa.json).toString('base64'),
    }).expect(200);
    expect((await test('push').expect(200)).body).toEqual({ ok: true });
  });

  it('saves the Facebook app: logins use it, and the test asks Facebook for its token', async () => {
    const res = await save('facebook', {
      appId: '123456789',
      appSecret: 'fb-good-secret',
    }).expect(200);
    expect(res.body.facebook).toEqual({
      source: 'panel',
      appId: '123456789',
      secretSet: true,
      redirectUrl: 'http://localhost:3000/v1/facebook/oauth',
      updatedAt: expect.any(String),
    });
    expect(JSON.stringify(res.body)).not.toContain('fb-good-secret');
    const fb = t.get(FacebookConfig);
    expect([fb.appId, fb.appSecret]).toEqual(['123456789', 'fb-good-secret']);

    expect((await test('facebook').expect(200)).body).toEqual({ ok: true });
    const asked = outside.calls.at(-1)!;
    expect(asked.path).toBe('/v26.0/oauth/access_token');
    expect(Object.fromEntries(asked.query)).toEqual({
      client_id: '123456789',
      client_secret: 'fb-good-secret',
      grant_type: 'client_credentials',
    });

    // The same app keeps its secret; another app needs its own.
    await save('facebook', { appId: '123456789' }).expect(200);
    expect(fb.appSecret).toBe('fb-good-secret');
    const other = await save('facebook', { appId: '987654321' }).expect(422);
    expect(other.body.code).toBe('SECRET_REQUIRED');

    // A wrong secret: Facebook's reason, without the secret.
    await save('facebook', {
      appId: '123456789',
      appSecret: 'wrong-secret',
    }).expect(200);
    const failed = await test('facebook').expect(200);
    expect(failed.body).toEqual({
      ok: false,
      error: 'Facebook refused the app (400: Error validating client secret.)',
    });
    await save('facebook', {
      appId: '123456789',
      appSecret: 'fb-good-secret',
    }).expect(200);
  });

  it('loads the saved keys again at start, and skips one sealed with another key', async () => {
    const mail = t.get(MailService);
    const push = t.get(NotificationsConfig);
    const fb = t.get(FacebookConfig);
    // As after a restart: nothing handed out yet.
    mail.useSmtp(null);
    push.useFcmAccount(null);
    fb.useApp(null);
    await t.get(IntegrationsService).reload();
    expect(push.fcmAccount?.client_email).toBe(
      'push@cricket-push.iam.gserviceaccount.com',
    );
    expect(fb.appSecret).toBe('fb-good-secret');
    await askCode('restart@example.com');
    expect(smtp.lastTo('restart@example.com')).toBeDefined();

    // JWT_ACCESS_SECRET (or SETTINGS_KEY) changed since Facebook was saved.
    await t.db
      .update(integrationSettings)
      .set({
        value: new SecretBox('another-server-secret-0123456789abcdef').seal(
          JSON.stringify({ appId: '1', appSecret: 'x' }),
        ),
      })
      .where(eq(integrationSettings.key, 'facebook'));
    await t.get(IntegrationsService).reload();
    expect((await view()).body.facebook).toMatchObject({
      source: 'none',
      appId: '1834097141073592',
      secretSet: false,
    });
    expect(fb.appSecret).toBe('');
    // The others still work.
    expect(push.fcmAccount).not.toBeNull();
    expect((await view()).body.email.source).toBe('panel');

    await save('facebook', {
      appId: '123456789',
      appSecret: 'fb-good-secret',
    }).expect(200);
  });

  it("removing one goes back to the server's settings", async () => {
    await t.http
      .delete('/v1/admin/integrations/sms')
      .set(owner.auth)
      .expect(404);

    const del = (kind: string) =>
      t.http
        .delete(`/v1/admin/integrations/${kind}`)
        .set(owner.auth)
        .expect(200);
    expect((await del('email')).body.email).toMatchObject({
      source: 'none',
      passwordSet: false,
      updatedAt: null,
    });
    // Back to MAIL_DRIVER (memory in these tests).
    await askCode('after@example.com');
    expect(smtp.lastTo('after@example.com')).toBeUndefined();
    expect(t.get(MailService).lastTo('after@example.com')).toBeDefined();
    expect(await logged('integrations.clear', 'email')).toHaveLength(1);
    // Removing it again changes nothing and logs nothing.
    await del('email');
    expect(await logged('integrations.clear', 'email')).toHaveLength(1);

    expect((await del('push')).body.push.source).toBe('none');
    expect(t.get(NotificationsConfig).fcmAccount).toBeNull();
    const fb = (await del('facebook')).body.facebook;
    expect(fb).toMatchObject({ source: 'none', appId: '1834097141073592' });
    expect(t.get(FacebookConfig).appSecret).toBe('');
    expect(await t.db.select().from(integrationSettings)).toEqual([]);
  });
});
