import { isIP } from 'node:net';

/** A client IP fit for an `inet` column: IPv4-mapped IPv6 unwrapped, junk dropped. */
export function normalizeIp(ip: string | null | undefined): string | null {
  if (!ip) return null;
  const v =
    ip.startsWith('::ffff:') && isIP(ip.slice(7)) === 4 ? ip.slice(7) : ip;
  return isIP(v) ? v : null;
}
