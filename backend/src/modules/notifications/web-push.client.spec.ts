import type { NotificationsConfig } from './notifications.config.js';
import type { VapidKeys } from './vapid-keys.service.js';
import { generateVapidPair, vapidPrivateKey } from './web-push-crypto.js';
import { WebPushClient } from './web-push.client.js';

const pair = generateVapidPair();
const vapid = {
  get: async () => ({
    publicKey: pair.publicKey,
    key: vapidPrivateKey(pair.privateJwk),
  }),
} as unknown as VapidKeys;
const config = {
  webPushSubject: 'https://cricket.fawadiqbal.dev/',
  timeoutMs: 1000,
} as NotificationsConfig;

describe('WebPushClient (ported from push-send)', () => {
  afterEach(() => vi.unstubAllGlobals());

  it('sends an empty, VAPID-signed push with the live score headers', async () => {
    const fetch = vi.fn(async () => new Response(null, { status: 201 }));
    vi.stubGlobal('fetch', fetch);
    const web = new WebPushClient(vapid, config);
    const endpoint = 'https://fcm.googleapis.com/fcm/send/abc123:xyz';
    expect(
      await web.send(endpoint, {
        ttl: 300,
        urgency: 'high',
        topic: 'livea1b2c3d4',
      }),
    ).toBe('ok');
    const [url, init] = fetch.mock.calls[0] as unknown as [string, RequestInit];
    expect(url).toBe(endpoint);
    const headers = init.headers as Record<string, string>;
    expect(headers).toMatchObject({
      TTL: '300',
      Urgency: 'high',
      Topic: 'livea1b2c3d4',
      'Content-Length': '0',
    });
    expect(headers.Authorization).toMatch(
      new RegExp(`^vapid t=[\\w-]+\\.[\\w-]+\\.[\\w-]+, k=${pair.publicKey}$`),
    );
    expect(init.body).toBeUndefined();
  });

  it('encrypts a payload when given the subscription keys', async () => {
    const fetch = vi.fn(async () => new Response(null, { status: 201 }));
    vi.stubGlobal('fetch', fetch);
    const web = new WebPushClient(vapid, config);
    await web.send('https://updates.push.services.mozilla.com/wpush/v2/x', {
      ttl: 60,
      payload: 'hello',
      keys: {
        p256dh:
          'BCVxsr7N_eNgVRqvHtD0zTZsEc6-VV-JvLexhqUzORcxaOzi6-AYWXvTBHm4bjyPjs7Vd8pZGH6SRpkNtoIAiw4',
        auth: 'BTBZMqHH6r4Tts7J_aSIgg',
      },
    });
    const init = (fetch.mock.calls[0] as unknown as [string, RequestInit])[1];
    expect(init.headers).toMatchObject({ 'Content-Encoding': 'aes128gcm' });
    // salt + record size + key length + key + data + delimiter + tag
    expect((init.body as Uint8Array).length).toBe(16 + 4 + 1 + 65 + 5 + 1 + 16);
  });

  it('drops subscriptions the push service says are gone, and never calls other hosts', async () => {
    const fetch = vi
      .fn()
      .mockResolvedValueOnce(new Response(null, { status: 410 }))
      .mockResolvedValueOnce(new Response(null, { status: 404 }))
      .mockResolvedValueOnce(new Response(null, { status: 500 }));
    vi.stubGlobal('fetch', fetch);
    const web = new WebPushClient(vapid, config);
    const ep = 'https://fcm.googleapis.com/fcm/send/abc';
    expect(await web.send(ep, { ttl: 1 })).toBe('gone');
    expect(await web.send(ep, { ttl: 1 })).toBe('gone');
    expect(await web.send(ep, { ttl: 1 })).toBe('error');
    expect(await web.send('https://evil.example/hook', { ttl: 1 })).toBe(
      'gone',
    );
    expect(fetch).toHaveBeenCalledTimes(3);
  });
});
