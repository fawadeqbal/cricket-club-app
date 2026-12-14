/**
 * Text helpers for alerts, ported one for one from notify_private so the
 * words people see stay the same (rs, pk_time, day, code_of, web_push_ok).
 */

const PK_TZ = 'Asia/Karachi';
const MONTHS = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

const pkFormat = new Intl.DateTimeFormat('en-US', {
  timeZone: PK_TZ,
  year: 'numeric',
  month: 'numeric',
  day: 'numeric',
  hour: 'numeric',
  minute: 'numeric',
  hourCycle: 'h23',
});

/** The calendar date and clock time in Pakistan (the app is used there). */
export function pkParts(t: Date): {
  year: number;
  month: number;
  day: number;
  hour: number;
  minute: number;
} {
  const out: Record<string, number> = {};
  for (const p of pkFormat.formatToParts(t))
    if (p.type !== 'literal') out[p.type] = Number(p.value);
  return {
    year: out.year!,
    month: out.month!,
    day: out.day!,
    hour: out.hour! % 24,
    minute: out.minute!,
  };
}

/** "Rs 1,000" (legacy notify_private.rs). */
export function rs(n: number): string {
  const sign = n < 0 ? '-' : '';
  const digits = String(Math.abs(Math.trunc(n)));
  return `Rs ${sign}${digits.replace(/\B(?=(\d{3})+(?!\d))/g, ',')}`;
}

/**
 * "3:00 PM" in Pakistan time, marked left-to-right so it reads the same
 * inside Urdu text (legacy notify_private.pk_time).
 */
export function pkTime(t: Date): string {
  const { hour, minute } = pkParts(t);
  const h12 = hour % 12 === 0 ? 12 : hour % 12;
  const mm = String(minute).padStart(2, '0');
  return `‎${h12}:${mm} ${hour < 12 ? 'AM' : 'PM'}‎`;
}

/** "8 Jan 2027" in Pakistan (legacy notify_private.day). */
export function day(t: Date): string {
  const { year, month, day: d } = pkParts(t);
  return `${d} ${MONTHS[month - 1]} ${year}`;
}

/** A match's short code as people type it: "a1b2-c3d4" → "a1b2c3d4" (legacy code_of). */
export function codeOf(p: string | null | undefined): string {
  return (p ?? '').replace(/-/g, '').slice(0, 8).toLowerCase();
}

/** The short code of a match id (matches.short_id). */
export function shortIdOf(matchId: string): string {
  return matchId.replace(/-/g, '').slice(0, 8);
}

/**
 * Browsers' push services only, so nobody can make the server call anywhere
 * else (legacy notify_private.web_push_ok, and the same check in push-send).
 */
export const WEB_PUSH_ENDPOINT =
  /^https:\/\/(fcm\.googleapis\.com|updates\.push\.services\.mozilla\.com|[a-z0-9.-]+\.push\.apple\.com|[a-z0-9.-]+\.notify\.windows\.com)\//;

export function webPushOk(p: string | null | undefined): boolean {
  const v = p ?? '';
  // SQL length(): characters, a surrogate pair counting once.
  const chars = v.replace(/[\uD800-\uDBFF][\uDC00-\uDFFF]/g, '_').length;
  return WEB_PUSH_ENDPOINT.test(v) && chars <= 1000;
}

/** A phone's Firebase token, as follow_match accepted it. */
export function androidTokenOk(tok: string): boolean {
  return /^[A-Za-z0-9_:.-]{20,}$/.test(tok) && tok.length <= 4096;
}

/** SQL trim(): spaces only, not other whitespace. */
export function sqlTrim(s: string | null | undefined): string {
  return (s ?? '').replace(/^ +| +$/g, '');
}
