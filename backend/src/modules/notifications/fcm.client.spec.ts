import { generateKeyPairSync, verify } from 'node:crypto';
import {
  FcmClient,
  FcmUnavailableError,
  googleAssertion,
} from './fcm.client.js';
import type { NotificationsConfig } from './notifications.config.js';

const { privateKey, publicKey } = generateKeyPairSync('rsa', {
  modulusLength: 2048,
});
const account = {
  project_id: 'cricket-test',
  client_email: 'push@cricket-test.iam.gserviceaccount.com',
  private_key: privateKey.export({ type: 'pkcs8', format: 'pem' }).toString(),
};
const config = (fcmAccount: typeof account | null) =>
  ({ fcmAccount, timeoutMs: 1000 }) as unknown as NotificationsConfig;

const json = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { 'content-type': 'application/json' },
  });

describe('FcmClient (FCM HTTP v1, ported from push-send)', () => {
  afterEach(() => vi.unstubAllGlobals());

  it('signs the Google token request with RS256', () => {
    const jwt = googleAssertion(account, 1_800_000_000);
    const [h, c, s] = jwt.split('.');
    expect(JSON.parse(Buffer.from(h!, 'base64url').toString())).toEqual({
      alg: 'RS256',
      typ: 'JWT',
    });
    expect(JSON.parse(Buffer.from(c!, 'base64url').toString())).toEqual({
      iss: account.client_email,
      scope: 'https://www.googleapis.com/auth/firebase.messaging',
      aud: 'https://oauth2.googleapis.com/token',
      iat: 1_800_000_000,
      exp: 1_800_003_600,
    });
    expect(
      verify(
        'sha256',
        Buffer.from(`${h}.${c}`),
        publicKey,
        Buffer.from(s!, 'base64url'),
      ),
    ).toBe(true);
  });

  it('gets a token once, sends, and says which devices are gone', async () => {
    const calls: { url: string; init: RequestInit }[] = [];
    const answers = [
      json(200, { access_token: 'ya29.token', expires_in: 3600 }),
      json(200, { name: 'projects/cricket-test/messages/1' }),
      json(404, { error: { status: 'NOT_FOUND' } }),
      json(400, {
        error: { details: [{ errorCode: 'UNREGISTERED' }] },
      }),
      json(500, { error: 'boom' }),
    ];
    vi.stubGlobal(
      'fetch',
      vi.fn(async (url: string, init: RequestInit) => {
        calls.push({ url, init });
        return answers.shift()!;
      }),
    );
    const fcm = new FcmClient(config(account));
    expect(fcm.configured).toBe(true);
    const msg = { token: 't1', data: { type: 'notice' } };
    expect(await fcm.send(msg)).toBe('ok');
    expect(await fcm.send({ ...msg, token: 't2' })).toBe('gone');
    expect(await fcm.send({ ...msg, token: 't3' })).toBe('gone');
    expect(await fcm.send({ ...msg, token: 't4' })).toBe('error');

    expect(calls[0]!.url).toBe('https://oauth2.googleapis.com/token');
    expect((calls[0]!.init.body as URLSearchParams).toString()).toContain(
      'grant_type=urn%3Aietf%3Aparams%3Aoauth%3Agrant-type%3Ajwt-bearer',
    );
    expect(calls).toHaveLength(5);
    expect(calls[1]!.url).toBe(
      'https://fcm.googleapis.com/v1/projects/cricket-test/messages:send',
    );
    expect(calls[1]!.init.headers).toMatchObject({
      Authorization: 'Bearer ya29.token',
    });
    expect(JSON.parse(calls[1]!.init.body as string)).toEqual({ message: msg });
  });

  it('is not configured without a service account, and refuses when Google says no', async () => {
    expect(new FcmClient(config(null)).configured).toBe(false);
    await expect(
      new FcmClient(config(null)).send({ token: 'x' }),
    ).rejects.toBeInstanceOf(FcmUnavailableError);
    vi.stubGlobal(
      'fetch',
      vi.fn(async () => json(400, { error: 'invalid_grant' })),
    );
    await expect(
      new FcmClient(config(account)).send({ token: 'x' }),
    ).rejects.toBeInstanceOf(FcmUnavailableError);
  });
});
