import { randomBytes, randomInt } from 'node:crypto';

const UPPER = '23456789ABCDEFGHJKMNPQRSTUVWXYZ';
const LOWER = 'abcdefghjkmnpqrstuvwxyz23456789';

/** Random string from `alphabet`, as the database's token functions made them. */
export function randomCode(length: number, alphabet = UPPER): string {
  const bytes = randomBytes(length);
  let out = '';
  for (let i = 0; i < length; i++) out += alphabet[bytes[i]! % alphabet.length];
  return out;
}

/** Ten characters, for a camera link (legacy camera_token()). */
export const cameraToken = () => randomCode(10, UPPER);
/** Twelve characters, for a club's always-on camera (legacy club_camera_token()). */
export const clubCameraToken = () => randomCode(12, UPPER);
/** Sixteen lower-case characters, a drone's stream key (legacy drone_key()). */
export const droneKey = () => randomCode(16, LOWER);
/** Eight characters, a club invite code. */
export const inviteCode = () => randomCode(8, UPPER);

/** A six-digit sign-in code, zero-padded. */
export const sixDigitCode = () =>
  String(randomInt(0, 1_000_000)).padStart(6, '0');

/** URL-safe random secret with `bytes` bytes of entropy. */
export const secretToken = (bytes = 32) =>
  randomBytes(bytes).toString('base64url');
