import {
  createCipheriv,
  createECDH,
  createHmac,
  createPrivateKey,
  createPublicKey,
  generateKeyPairSync,
  type KeyObject,
  randomBytes,
  sign,
} from 'node:crypto';

/**
 * Web Push without a library: the VAPID token (RFC 8292, ES256 JWT) and the
 * message encryption (RFC 8291 on top of RFC 8188 "aes128gcm"), with
 * node:crypto. Ported from supabase/functions/push-send, which used WebCrypto.
 */

const b64url = (data: Buffer | string): string =>
  (typeof data === 'string' ? Buffer.from(data) : data).toString('base64url');

const hmac = (key: Buffer, data: Buffer): Buffer =>
  createHmac('sha256', key).update(data).digest();

/** HKDF-SHA-256 for one block of output (all Web Push needs). */
function hkdf(salt: Buffer, ikm: Buffer, info: Buffer, length: number): Buffer {
  const prk = hmac(salt, ikm);
  return hmac(prk, Buffer.concat([info, Buffer.from([1])])).subarray(
    0,
    length,
  );
}

/** A VAPID key pair as the database keeps it (notify_private.config). */
export interface VapidPair {
  /** Uncompressed P-256 point, base64url: the browser's applicationServerKey. */
  publicKey: string;
  /** The private key as a JSON Web Key (what push-send saved). */
  privateJwk: string;
}

/** Makes a new P-256 key pair in the stored format. */
export function generateVapidPair(): VapidPair {
  const { privateKey } = generateKeyPairSync('ec', { namedCurve: 'P-256' });
  const jwk = privateKey.export({ format: 'jwk' });
  return { publicKey: rawPublicKey(jwk), privateJwk: JSON.stringify(jwk) };
}

function rawPublicKey(jwk: { x?: string; y?: string }): string {
  return b64url(
    Buffer.concat([
      Buffer.from([4]),
      Buffer.from(jwk.x ?? '', 'base64url'),
      Buffer.from(jwk.y ?? '', 'base64url'),
    ]),
  );
}

/** The signing key from the stored JWK (extra WebCrypto fields are ignored). */
export function vapidPrivateKey(privateJwk: string): KeyObject {
  const j = JSON.parse(privateJwk) as Record<string, string>;
  return createPrivateKey({
    key: { kty: j.kty!, crv: j.crv!, x: j.x!, y: j.y!, d: j.d! },
    format: 'jwk',
  });
}

/** The public key (uncompressed point, base64url) of a signing key. */
export function publicKeyOf(key: KeyObject): string {
  return rawPublicKey(createPublicKey(key).export({ format: 'jwk' }));
}

/**
 * The `Authorization` header for one push: `vapid t=<ES256 JWT>, k=<public key>`.
 * The token is for the push service's origin and lasts 12 hours (as push-send).
 */
export function vapidAuthorization(
  endpoint: string,
  key: KeyObject,
  publicKey: string,
  subject: string,
  nowSeconds = Math.floor(Date.now() / 1000),
): string {
  const head = b64url(JSON.stringify({ typ: 'JWT', alg: 'ES256' }));
  const claim = b64url(
    JSON.stringify({
      aud: new URL(endpoint).origin,
      exp: nowSeconds + 12 * 3600,
      sub: subject,
    }),
  );
  const sig = sign('sha256', Buffer.from(`${head}.${claim}`), {
    key,
    dsaEncoding: 'ieee-p1363',
  });
  return `vapid t=${head}.${claim}.${b64url(sig)}, k=${publicKey}`;
}

export interface EncryptOptions {
  /** Fixed salt (16 bytes), for the RFC test vector; random otherwise. */
  salt?: Buffer;
  /** Fixed sender key pair (raw P-256 private key), for the test vector. */
  senderPrivateKey?: Buffer;
  /** Record size written in the header (default 4096). */
  recordSize?: number;
}

/**
 * Encrypts a push message for one browser subscription (RFC 8291): the body
 * to POST with `Content-Encoding: aes128gcm`. `p256dh` and `auth` are the
 * subscription's keys (base64url).
 */
export function encryptPushPayload(
  plaintext: Buffer | string,
  p256dh: string,
  auth: string,
  opts: EncryptOptions = {},
): Buffer {
  const data = typeof plaintext === 'string' ? Buffer.from(plaintext) : plaintext;
  const uaPublic = Buffer.from(p256dh, 'base64url');
  const authSecret = Buffer.from(auth, 'base64url');
  const salt = opts.salt ?? randomBytes(16);
  const rs = opts.recordSize ?? 4096;
  if (uaPublic.length !== 65 || uaPublic[0] !== 4)
    throw new Error('p256dh must be an uncompressed P-256 point');
  if (authSecret.length !== 16) throw new Error('auth must be 16 bytes');
  if (salt.length !== 16) throw new Error('salt must be 16 bytes');
  // One record: the data, the last-record delimiter, and the 16-byte tag.
  if (data.length + 1 + 16 > rs) throw new Error('Push message is too long');

  const ecdh = createECDH('prime256v1');
  if (opts.senderPrivateKey) ecdh.setPrivateKey(opts.senderPrivateKey);
  else ecdh.generateKeys();
  const asPublic = ecdh.getPublicKey();
  const ecdhSecret = ecdh.computeSecret(uaPublic);

  // RFC 8291 section 3.4: the input key from the shared secret and auth secret.
  const keyInfo = Buffer.concat([
    Buffer.from('WebPush: info\0'),
    uaPublic,
    asPublic,
  ]);
  const ikm = hkdf(authSecret, ecdhSecret, keyInfo, 32);
  // RFC 8188: content key and nonce.
  const cek = hkdf(
    salt,
    ikm,
    Buffer.from('Content-Encoding: aes128gcm\0'),
    16,
  );
  const nonce = hkdf(salt, ikm, Buffer.from('Content-Encoding: nonce\0'), 12);

  const cipher = createCipheriv('aes-128-gcm', cek, nonce);
  const ciphertext = Buffer.concat([
    cipher.update(Buffer.concat([data, Buffer.from([2])])),
    cipher.final(),
    cipher.getAuthTag(),
  ]);
  const header = Buffer.alloc(21);
  salt.copy(header, 0);
  header.writeUInt32BE(rs, 16);
  header.writeUInt8(asPublic.length, 20);
  return Buffer.concat([header, asPublic, ciphertext]);
}
