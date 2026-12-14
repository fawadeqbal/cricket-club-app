import {
  createDecipheriv,
  createECDH,
  createHmac,
  createPublicKey,
  verify,
} from 'node:crypto';
import {
  encryptPushPayload,
  generateVapidPair,
  publicKeyOf,
  vapidAuthorization,
  vapidPrivateKey,
} from './web-push-crypto.js';

const b = (s: string) => Buffer.from(s, 'base64url');

// RFC 8291 section 5 ("Push Message Encryption Example").
const RFC = {
  plaintext: 'When I grow up, I want to be a watermelon',
  asPrivate: 'yfWPiYE-n46HLnH0KqZOF1fJJU3MYrct3AELtAQ-oRw',
  asPublic:
    'BP4z9KsN6nGRTbVYI_c7VJSPQTBtkgcy27mlmlMoZIIgDll6e3vCYLocInmYWAmS6TlzAC8wEqKK6PBru3jl7A8',
  uaPrivate: 'q1dXpw3UpT5VOmu_cf_v6ih07Aems3njxI-JWgLcM94',
  uaPublic:
    'BCVxsr7N_eNgVRqvHtD0zTZsEc6-VV-JvLexhqUzORcxaOzi6-AYWXvTBHm4bjyPjs7Vd8pZGH6SRpkNtoIAiw4',
  salt: 'DGv6ra1nlYgDCS1FRnbzlw',
  auth: 'BTBZMqHH6r4Tts7J_aSIgg',
  body: 'DGv6ra1nlYgDCS1FRnbzlwAAEABBBP4z9KsN6nGRTbVYI_c7VJSPQTBtkgcy27mlmlMoZIIgDll6e3vCYLocInmYWAmS6TlzAC8wEqKK6PBru3jl7A_yl95bQpu6cVPTpK4Mqgkf1CXztLVBSt2Ks3oZwbuwXPXLWyouBWLVWGNWQexSgSxsj_Qulcy4a-fN',
};

const hmac = (k: Buffer, d: Buffer) =>
  createHmac('sha256', k).update(d).digest();
const hkdf = (salt: Buffer, ikm: Buffer, info: string | Buffer, n: number) =>
  hmac(
    hmac(salt, ikm),
    Buffer.concat([Buffer.from(info), Buffer.from([1])]),
  ).subarray(0, n);

/** What a browser does with the body (RFC 8291 + 8188), to check round trips. */
function decrypt(body: Buffer, uaPrivate: Buffer, auth: Buffer): string {
  const salt = body.subarray(0, 16);
  const idlen = body.readUInt8(20);
  const asPublic = body.subarray(21, 21 + idlen);
  const ct = body.subarray(21 + idlen);
  const ecdh = createECDH('prime256v1');
  ecdh.setPrivateKey(uaPrivate);
  const secret = ecdh.computeSecret(asPublic);
  const keyInfo = Buffer.concat([
    Buffer.from('WebPush: info\0'),
    ecdh.getPublicKey(),
    asPublic,
  ]);
  const ikm = hkdf(auth, secret, keyInfo, 32);
  const cek = hkdf(salt, ikm, 'Content-Encoding: aes128gcm\0', 16);
  const nonce = hkdf(salt, ikm, 'Content-Encoding: nonce\0', 12);
  const d = createDecipheriv('aes-128-gcm', cek, nonce);
  d.setAuthTag(ct.subarray(ct.length - 16));
  const plain = Buffer.concat([
    d.update(ct.subarray(0, ct.length - 16)),
    d.final(),
  ]);
  const end = plain.lastIndexOf(2);
  return plain.subarray(0, end).toString();
}

describe('web push encryption (RFC 8291)', () => {
  it('matches the RFC 8291 test vector byte for byte', () => {
    const body = encryptPushPayload(RFC.plaintext, RFC.uaPublic, RFC.auth, {
      salt: b(RFC.salt),
      senderPrivateKey: b(RFC.asPrivate),
    });
    expect(body.toString('base64url')).toBe(RFC.body);
    // Header: salt, record size 4096, the sender's public key.
    expect(body.readUInt32BE(16)).toBe(4096);
    expect(body.subarray(21, 86).toString('base64url')).toBe(RFC.asPublic);
  });

  it('round-trips with a fresh sender key and salt', () => {
    const ua = createECDH('prime256v1');
    ua.generateKeys();
    const auth = Buffer.alloc(16, 7);
    const body = encryptPushPayload(
      JSON.stringify({ kind: 'wicket' }),
      ua.getPublicKey().toString('base64url'),
      auth.toString('base64url'),
    );
    expect(decrypt(body, ua.getPrivateKey(), auth)).toBe('{"kind":"wicket"}');
    expect(decrypt(b(RFC.body), b(RFC.uaPrivate), b(RFC.auth))).toBe(
      RFC.plaintext,
    );
  });

  it('refuses bad subscription keys and messages too long for one record', () => {
    expect(() => encryptPushPayload('x', 'AAAA', RFC.auth)).toThrow(/p256dh/);
    expect(() => encryptPushPayload('x', RFC.uaPublic, 'AAAA')).toThrow(/auth/);
    expect(() =>
      encryptPushPayload('x'.repeat(5000), RFC.uaPublic, RFC.auth),
    ).toThrow(/too long/);
  });
});

describe('VAPID (RFC 8292)', () => {
  it('makes a key pair in the stored format and signs an ES256 token the push service can check', () => {
    const pair = generateVapidPair();
    expect(b(pair.publicKey)).toHaveLength(65);
    expect(JSON.parse(pair.privateJwk)).toMatchObject({
      kty: 'EC',
      crv: 'P-256',
    });
    const key = vapidPrivateKey(pair.privateJwk);
    expect(publicKeyOf(key)).toBe(pair.publicKey);

    const header = vapidAuthorization(
      'https://fcm.googleapis.com/fcm/send/abc:xyz',
      key,
      pair.publicKey,
      'https://cricket.fawadiqbal.dev/',
      1_800_000_000,
    );
    const m = /^vapid t=([^.]+)\.([^.]+)\.([^,]+), k=(.+)$/.exec(header)!;
    expect(m[4]).toBe(pair.publicKey);
    expect(JSON.parse(b(m[1]!).toString())).toEqual({
      typ: 'JWT',
      alg: 'ES256',
    });
    expect(JSON.parse(b(m[2]!).toString())).toEqual({
      aud: 'https://fcm.googleapis.com',
      exp: 1_800_000_000 + 12 * 3600,
      sub: 'https://cricket.fawadiqbal.dev/',
    });
    const sig = b(m[3]!);
    expect(sig).toHaveLength(64);
    const pub = createPublicKey({
      key: { ...JSON.parse(pair.privateJwk), d: undefined },
      format: 'jwk',
    });
    expect(
      verify(
        'sha256',
        Buffer.from(`${m[1]}.${m[2]}`),
        { key: pub, dsaEncoding: 'ieee-p1363' },
        sig,
      ),
    ).toBe(true);
  });

  it('reads a key saved by the old push-send (WebCrypto JWK with ext and key_ops)', () => {
    const pair = generateVapidPair();
    const webCrypto = JSON.stringify({
      ...JSON.parse(pair.privateJwk),
      ext: true,
      key_ops: ['sign'],
    });
    expect(publicKeyOf(vapidPrivateKey(webCrypto))).toBe(pair.publicKey);
  });
});
