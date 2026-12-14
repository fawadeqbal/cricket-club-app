import { randomInt } from 'node:crypto';
import { sha256 } from '../../common/utils/crypto.js';
import { randomCode } from '../../common/utils/random.js';
import type { liveCameras } from '../../database/schema/index.js';

/**
 * Pure rules of the live area: what the legacy SQL helpers computed without
 * reading anything (camera_usable's time checks, output_state, the relay
 * host, key and token handling).
 */

export type CameraRow = typeof liveCameras.$inferSelect;

export const DAY_MS = 86_400_000;
export const HOUR_MS = 3_600_000;

/** Postgres trim(): spaces only, both ends. */
export const pgTrim = (s: string): string => s.replace(/^ +| +$/g, '');

/** A camera link or club camera token as the database compared it: upper(trim(token)). */
export const normToken = (s: string): string => pgTrim(s).toUpperCase();

/** A drone key as drone_check compared it: lower(trim(key)). */
export const normDroneKey = (s: string): string => pgTrim(s).toLowerCase();

/** A camera page's device key: 32 to 128 characters (legacy relay_private.camera_device). */
export const keyOk = (key: string | null | undefined): key is string =>
  typeof key === 'string' && key.length >= 32 && key.length <= 128;

/** What camera_devices.key_hash keeps: the SHA-256 (hex) of the device key. */
export const keyHash = (key: string): string => sha256(key);

/** A device's four-digit code, shown on the camera page while it waits. */
export const deviceCode = (): string =>
  String(randomInt(0, 10_000)).padStart(4, '0');

/** Pairing QR codes: 8 characters from 32 (camera_pair_code's alphabet, with L). */
export const PAIR_ALPHABET = '23456789ABCDEFGHJKLMNPQRSTUVWXYZ';
export const pairCode = (): string => randomCode(8, PAIR_ALPHABET);
export const PAIR_MS = 2 * 60_000;

/** Device names are kept to 60 characters: left(trim(coalesce(p_device, '')), 60). */
export const deviceName = (s: string | null | undefined): string =>
  pgTrim(s ?? '').slice(0, 60);

/**
 * The relay's host name from its address in relay_private.config.url
 * (legacy drone_address / camera_self): scheme, path and port dropped.
 */
export function relayHost(url: string | null | undefined): string {
  if (!url) return '';
  const rest = url.replace(/^[a-z]+:\/\//, '');
  return (rest.split('/')[0] ?? '').split(':')[0] ?? '';
}

/** A link nobody was heard from for this long stops (legacy camera_usable, end_stale_streams). */
export const QUIET_LINK_MS = 2 * HOUR_MS;

/**
 * The last time a camera or the scorer's phone was heard from on a link: made,
 * went live, a camera report, a check-in from the scoring screen (every 20 s).
 * The studio's own reports don't count: it would send the score screen to
 * nobody for ever.
 */
export function lastHeard(
  c: Pick<
    CameraRow,
    'createdAt' | 'liveSince' | 'cameraSeenAt' | 'directorSeenAt'
  >,
): number {
  return Math.max(
    c.createdAt.getTime(),
    c.liveSince?.getTime() ?? 0,
    c.cameraSeenAt?.getTime() ?? 0,
    c.directorSeenAt?.getTime() ?? 0,
  );
}

/**
 * camera_usable without the plan: not ended or stopped, before its end time,
 * made or used within a day, and a camera or the scorer's phone heard from in
 * the last 2 hours. `liveRecently` says whether a stream that went live in the
 * last 6 hours keeps it usable when the plan has no Live.
 */
export function usableBasics(
  c: Pick<
    CameraRow,
    | 'state'
    | 'stopRequested'
    | 'endAt'
    | 'createdAt'
    | 'cameraSeenAt'
    | 'liveSince'
    | 'directorSeenAt'
  >,
  now = Date.now(),
): boolean {
  if (c.state === 'ended' || c.stopRequested) return false;
  if (c.endAt && c.endAt.getTime() <= now) return false;
  const seen = Math.max(
    c.createdAt.getTime(),
    (c.cameraSeenAt ?? c.createdAt).getTime(),
  );
  if (seen <= now - DAY_MS) return false;
  return lastHeard(c) > now - QUIET_LINK_MS;
}

/** A stream already on air is never cut when the plan ends mid-match: it may finish (6 hours). */
export const liveRecently = (
  c: Pick<CameraRow, 'liveSince'>,
  now = Date.now(),
): boolean => !!c.liveSince && c.liveSince.getTime() > now - 6 * HOUR_MS;

/** Length of a JSON value as Postgres prints jsonb (legacy `length(p_camera::text)`). */
export function jsonbTextLength(v: unknown): number {
  if (v === null || v === undefined) return 4;
  if (Array.isArray(v)) {
    if (!v.length) return 2;
    return (
      2 +
      v.reduce<number>((n, x) => n + jsonbTextLength(x), 0) +
      (v.length - 1) * 2
    );
  }
  if (typeof v === 'object') {
    const entries = Object.entries(v as Record<string, unknown>).filter(
      ([, x]) => x !== undefined,
    );
    if (!entries.length) return 2;
    return (
      2 +
      entries.reduce<number>(
        (n, [k, x]) => n + JSON.stringify(k).length + 2 + jsonbTextLength(x),
        0,
      ) +
      (entries.length - 1) * 2
    );
  }
  return JSON.stringify(v)?.length ?? 4;
}

/** camera info longer than this is refused (legacy camera_report / club_camera_report). */
export const CAMERA_INFO_MAX = 2000;

/** The value of `key` in a jsonb object, as `->>` would see it (null when not an object). */
export function jsonField(obj: unknown, key: string): unknown {
  if (!obj || typeof obj !== 'object' || Array.isArray(obj)) return undefined;
  return (obj as Record<string, unknown>)[key];
}

/** `->>` : the field as text (null when missing or JSON null). */
export function jsonText(obj: unknown, key: string): string | null {
  const v = jsonField(obj, key);
  if (v === undefined || v === null) return null;
  return typeof v === 'string' ? v : JSON.stringify(v);
}

export type PlaceState = 'ended' | 'failed' | 'live' | 'made' | 'waiting';

/**
 * One Facebook place's state (legacy output_state, "as the app works it out",
 * CameraLink.place): ended, failed, live (the studio sends it), made
 * (Facebook made the video) or waiting.
 */
export function outputState(
  c: Pick<
    CameraRow,
    'lives' | 'studio' | 'relay' | 'destinationId' | 'state' | 'endedAt'
  >,
  dest: string,
): PlaceState {
  const p = jsonField(c.lives, dest);
  const place =
    p && typeof p === 'object' && !Array.isArray(p)
      ? (p as Record<string, unknown>)
      : {};
  const target = jsonText(jsonField(c.studio, 'targets'), dest);
  const main = dest === c.destinationId;
  const gone = c.state === 'ended' || c.endedAt !== null;
  const sending =
    target === 'sending' ||
    (main &&
      target === null &&
      (jsonText(c.relay, 'state') === 'sending' ||
        jsonText(c.studio, 'output') === 'sending'));
  const placeState = jsonText(place, 'state');
  if ('ended' in place || gone) return 'ended';
  if (target === 'failed' || (placeState === 'failed' && !sending))
    return 'failed';
  if (sending && (placeState === 'made' || main)) return 'live';
  if (placeState === 'made') return 'made';
  return 'waiting';
}

/** The places a link goes live on: its main destination, then the extra ones, once each. */
export function placeIds(
  c: Pick<CameraRow, 'destinationId' | 'extraDestinations'>,
): string[] {
  const out: string[] = [];
  for (const id of [c.destinationId, ...(c.extraDestinations ?? [])])
    if (id && !out.includes(id)) out.push(id);
  return out;
}

/** Deep equality for jsonb values (key order doesn't matter), for "is distinct from". */
export function sameJson(a: unknown, b: unknown): boolean {
  if (a === b) return true;
  if (a === null || b === null || a === undefined || b === undefined)
    return (a ?? null) === (b ?? null);
  if (typeof a !== typeof b) return false;
  if (Array.isArray(a) || Array.isArray(b)) {
    if (!Array.isArray(a) || !Array.isArray(b) || a.length !== b.length)
      return false;
    return a.every((x, i) => sameJson(x, b[i]));
  }
  if (typeof a === 'object') {
    const x = a as Record<string, unknown>;
    const y = b as Record<string, unknown>;
    const kx = Object.keys(x);
    if (kx.length !== Object.keys(y).length) return false;
    return kx.every((k) => k in y && sameJson(x[k], y[k]));
  }
  return false;
}
