/**
 * Small pure helpers ported from fb_private (error_text, is_busy, busy_wait,
 * busy_text, live_verdict, profile_privacy, fans_fields) and the Postgres
 * text functions the legacy relied on (left, trim, jsonb ->>).
 */

/** A Graph answer as the legacy passed it around: `{status, body}`. */
export interface GraphResult {
  status: number;
  body: any;
}

/** What a Graph answer says about a page or profile going live (legacy live_verdict). */
export interface LiveVerdict {
  ok: boolean | null;
  reason?: string;
  n?: number;
  message?: string;
  at: string;
  [key: string]: unknown;
}

export const SECOND = 1000;
export const MINUTE = 60 * SECOND;
export const HOUR = 60 * MINUTE;
export const DAY = 24 * HOUR;

export const nowIso = (): string => new Date().toISOString();

/** Postgres left(text, n): the first n characters. */
export function left(s: string, n: number): string {
  const chars = Array.from(s);
  return chars.length <= n ? s : chars.slice(0, n).join('');
}

/** Postgres trim(text): spaces only. */
export const trimSpaces = (s: string): string => s.replace(/^ +| +$/g, '');

/** A camera token as the legacy looked it up: upper(trim(p_token)). */
export const normToken = (token: string): string =>
  trimSpaces(token).toUpperCase();

/** jsonb ->> : a JSON value as text (null when missing or JSON null). */
export function txt(v: unknown): string | null {
  if (v === undefined || v === null) return null;
  if (typeof v === 'string') return v;
  if (typeof v === 'number' || typeof v === 'boolean') return String(v);
  return JSON.stringify(v);
}

/** `(x)::int` for numbers Facebook sends as JSON numbers or digit strings; null otherwise. */
export function int(v: unknown): number | null {
  const s = txt(v);
  if (s === null || !/^\s*-?[0-9]+\s*$/.test(s)) return null;
  return Number(s);
}

/** `x ~ '^[0-9]+$'` then `::int`, as the fans readers did. */
export function digits(v: unknown): number | null {
  const s = txt(v);
  return s !== null && /^[0-9]+$/.test(s) ? Number(s) : null;
}

/** `coalesce((ctx->>'main')::boolean, fallback)`. */
export function bool(v: unknown, fallback: boolean): boolean {
  const s = txt(v);
  if (s === null) return fallback;
  if (['true', 't', 'yes', 'y', 'on', '1'].includes(s.toLowerCase()))
    return true;
  if (['false', 'f', 'no', 'n', 'off', '0'].includes(s.toLowerCase()))
    return false;
  return fallback;
}

export const isObject = (v: unknown): v is Record<string, unknown> =>
  v !== null && typeof v === 'object' && !Array.isArray(v);

/** Facebook's request limits: (#4) app, (#17) user, (#32) page, (#613) calls, (#80001) page. */
const BUSY_CODES = ['4', '17', '32', '613', '80001'];

/** fb_private.is_busy: whether a Graph answer is one of Facebook's request limits. */
export const isBusy = (r: { body?: any } | null | undefined): boolean =>
  BUSY_CODES.includes(txt(r?.body?.error?.code) ?? '');

/** An error text saved after a busy answer starts with its code: `(#4) ...`. */
export const BUSY_ERROR = /^\(#(4|17|32|613|80001)\)/;

/** fb_private.busy_wait: 2, 4, 8, then 15 minutes after [n] busy answers in a row. */
export const busyWait = (n: number | null | undefined): number =>
  Math.min(15, 2 * 2 ** (Math.max(n ?? 1, 1) - 1)) * MINUTE;

/** fb_private.busy_text: what the scorer sees for a place Facebook said busy to. */
export const busyText = (n: number): string =>
  `Facebook is busy (too many requests). Trying again in ${busyWait(n) / MINUTE} min. Your website live keeps going.`;

/** fb_private.error_text: Facebook's own words for a failed call. */
export function errorText(r: GraphResult): string {
  const err = r?.body?.error;
  if (txt(err?.code) === '190')
    return 'The Facebook login has expired. Connect it again in More › Facebook live.';
  return (
    txt(err?.error_user_msg) ??
    txt(err?.message) ??
    `Facebook answered ${txt(r?.status) ?? '?'}`
  );
}

/**
 * fb_private.live_verdict: ok, or the rule the page or profile doesn't meet
 * yet (100 followers, 60 days old, a login that expired). Null when the
 * answer says neither.
 */
export function liveVerdict(r: GraphResult): LiveVerdict | null {
  const at = nowIso();
  const err = r?.body?.error;
  const words = `${txt(err?.message) ?? ''} ${txt(err?.error_user_msg) ?? ''}`;
  if ((int(r?.status) ?? 0) === 200 && txt(r?.body?.id) !== null)
    return { ok: true, at };
  if (txt(err?.error_subcode) === '1363144' || /100 followers/i.test(words))
    return { ok: false, reason: 'followers', at };
  if (txt(err?.error_subcode) === '1363120' || /60 days/i.test(words))
    return { ok: false, reason: 'age', at };
  if (txt(err?.code) === '190') return { ok: false, reason: 'expired', at };
  return null;
}

/** fb_private.profile_privacy: the privacy a profile's video is posted with (a JSON string). */
export function profilePrivacy(audience: string | null | undefined): string {
  switch (audience) {
    case 'friends':
      return '{"value":"ALL_FRIENDS"}';
    case 'only_me':
      return '{"value":"SELF"}';
    default:
      return '{"value":"EVERYONE"}';
  }
}

/** What Facebook made of a profile video's "Public" (after_cap, read_cap): '' = public, null = unknown. */
export function capOf(privacy: string | null): string | null {
  switch (privacy) {
    case 'ALL_FRIENDS':
    case 'FRIENDS_OF_FRIENDS':
      return 'friends';
    case 'SELF':
      return 'only_me';
    case 'EVERYONE':
      return '';
    default:
      return null;
  }
}

/** fb_private.fans_fields: one read of viewers, reactions and the newest comments. */
export function fansFields(full: boolean): string {
  return full
    ? 'live_views,reactions.limit(0).summary(total_count),' +
        'comments.filter(stream).order(reverse_chronological).limit(50).summary(total_count)' +
        '{id,message,created_time,like_count,parent{id},from{id,name}}'
    : 'live_views,reactions.limit(0).summary(total_count),' +
        'comments.order(reverse_chronological).limit(50).summary(total_count)' +
        '{id,message,created_time,from{id,name}}';
}

/** A permalink Facebook gave as a path made absolute (after_permalink, fan_live_url). */
export function absoluteLink(url: string): string {
  if (url.startsWith('https://')) return url;
  return `https://www.facebook.com${url.startsWith('/') ? '' : '/'}${url}`;
}

/** An error's message, for notes ("Couldn't reach Facebook (...)"). */
export const messageOf = (err: unknown): string =>
  err instanceof Error ? err.message : String(err);

/** snake_case keys to camelCase, deep (documents this area builds, like fans). */
export function camelKeys<T = unknown>(v: unknown): T {
  if (Array.isArray(v)) return v.map((x) => camelKeys(x)) as T;
  if (!isObject(v)) return v as T;
  const out: Record<string, unknown> = {};
  for (const [k, x] of Object.entries(v))
    out[k.replace(/_([a-z0-9])/g, (_, c: string) => c.toUpperCase())] =
      camelKeys(x);
  return out as T;
}
