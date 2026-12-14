/**
 * What changed on a followed match's public score card, and what its pinned
 * alert should say. A line-for-line port of notify_private.live_event
 * (supabase/migrations live_follow), keeping the SQL's handling of missing
 * values: `undefined` stands for SQL NULL, `null` for a JSON null.
 *
 *   kind   start, ball, wicket, milestone, innings, result
 *   big    buzz the phone (otherwise the alert updates quietly)
 *   final  the match is over: the alert can be swiped away now
 *   title, body, lines (the last three balls, newest first), teams,
 *   progress / max (runs of the target in a chase, else balls of the innings)
 *
 * Returns null when there is nothing new to show. Throws (like the SQL casts)
 * when a number in the card is not a whole number; callers treat that as
 * "nothing to send".
 */

export type LiveKind =
  | 'start'
  | 'ball'
  | 'wicket'
  | 'milestone'
  | 'innings'
  | 'result';

export interface LiveEvent {
  kind: LiveKind;
  big: boolean;
  final: boolean;
  title: string | null;
  body: string;
  teams: string;
  lines: string[];
  progress: number;
  max: number;
}

type Json = unknown;

const isObject = (v: Json): v is Record<string, Json> =>
  typeof v === 'object' && v !== null && !Array.isArray(v);

/** `->`: a member of an object or an element of an array (SQL NULL otherwise). */
function get(v: Json, key: string | number): Json {
  if (typeof key === 'number') return Array.isArray(v) ? v[key] : undefined;
  return isObject(v) && Object.hasOwn(v, key) ? v[key] : undefined;
}

const path = (v: Json, ...keys: string[]): Json =>
  keys.reduce<Json>((acc, k) => get(acc, k), v);

/** `->>`: the member as text (SQL NULL when missing or JSON null). */
function txt(v: Json): string | null {
  if (v === undefined || v === null) return null;
  if (typeof v === 'string') return v;
  if (typeof v === 'number' || typeof v === 'boolean') return String(v);
  return JSON.stringify(v);
}

/** `(text)::int`: whole numbers only, like Postgres. */
function int(s: string | null): number | null {
  if (s === null) return null;
  const t = s.trim();
  if (!/^[+-]?\d+$/.test(t)) throw new Error(`not a whole number: ${s}`);
  return Number(t);
}

const nullif = (s: string | null, v: string): string | null =>
  s === v ? null : s;

const coalesce = <T>(...values: (T | null)[]): T | null => {
  for (const v of values) if (v !== null) return v;
  return null;
};

/** `a || b || c`: NULL when any part is NULL. */
function cat(...parts: (string | null)[]): string | null {
  return parts.some((p) => p === null) ? null : parts.join('');
}

/** `concat_ws(sep, ...)`: skips NULLs. */
const concatWs = (sep: string, ...parts: (string | null)[]): string =>
  parts.filter((p): p is string => p !== null).join(sep);

/** `jsonb ? key`. */
function hasKey(v: Json, key: string): boolean {
  if (isObject(v)) return Object.hasOwn(v, key);
  if (Array.isArray(v)) return v.some((x) => x === key);
  return typeof v === 'string' && v === key;
}

/** jsonb equality (keys in any order, numbers by value). */
export function jsonEq(a: Json, b: Json): boolean {
  if (a === b) return true;
  if (a === undefined || b === undefined || a === null || b === null)
    return false;
  if (Array.isArray(a) || Array.isArray(b)) {
    if (!Array.isArray(a) || !Array.isArray(b) || a.length !== b.length)
      return false;
    return a.every((x, i) => jsonEq(x, b[i]));
  }
  if (isObject(a) && isObject(b)) {
    const ka = Object.keys(a);
    if (ka.length !== Object.keys(b).length) return false;
    return ka.every((k) => Object.hasOwn(b, k) && jsonEq(a[k], b[k]));
  }
  return false;
}

/** `a is distinct from b` for SQL values (undefined = NULL). */
const distinctJson = (a: Json, b: Json): boolean =>
  a === undefined || b === undefined ? a !== b : !jsonEq(a, b);

const arrayOf = (v: Json): Json[] => (Array.isArray(v) ? v : []);

/** `split_part(s, sep, 1)`. */
const firstPart = (s: string | null, sep: string): string | null =>
  s === null ? null : (s.split(sep)[0] ?? '');

function sumOf(inns: Json[], key: string): number {
  let n = 0;
  for (const i of inns) n += int(txt(get(i, key))) ?? 0;
  return n;
}

const notFan = (e: Json): boolean => (txt(get(e, 'kind')) ?? '') !== 'fan';

export function liveEvent(c: Json, o: Json): LiveEvent | null {
  if (c === undefined || c === null) return null;
  const st = txt(get(c, 'status')) ?? '';
  const was = txt(get(o, 'status')) ?? '';
  if (st !== 'live' && st !== 'completed') return null;

  const inns = arrayOf(get(c, 'innings'));
  const oinns = arrayOf(get(o, 'innings'));
  const com = arrayOf(get(c, 'commentary'));
  const ocom = arrayOf(get(o, 'commentary'));
  const n = inns.length;
  const cur: Json = n > 0 ? inns[n - 1] : undefined;
  const prev: Json = n > 1 ? inns[n - 2] : undefined;
  const side = (s: 'a' | 'b', t: 'A' | 'B', fallback: string) =>
    coalesce(
      nullif(txt(path(c, 'summary', s, 'name')), ''),
      nullif(txt(path(c, 'teams', t, 'name')), ''),
      fallback,
    )!;
  const teams = `${side('a', 'A', 'Team A')} vs ${side('b', 'B', 'Team B')}`;
  const wk = sumOf(inns, 'wkts');
  const balls = sumOf(inns, 'balls');
  const owk = sumOf(oinns, 'wkts');
  const oballs = sumOf(oinns, 'balls');
  const top: Json = com.find(notFan);
  const otop: Json = ocom.find(notFan);

  const inningsScore = (i: Json) =>
    cat(
      txt(get(i, 'team')),
      ' ',
      txt(get(i, 'score')),
      '/',
      txt(get(i, 'wkts')),
      ' (',
      txt(get(i, 'overs')),
      ' ov)',
    );
  const score: string | null = cur !== undefined ? inningsScore(cur) : '';
  const crr = txt(path(c, 'live', 'crr'));
  const need = coalesce(
    nullif(txt(path(c, 'live', 'need')), ''),
    crr !== null ? `Run rate ${crr}` : null,
    '',
  )!;
  let lines: string[] = com
    .filter((e) => notFan(e) && hasKey(e, 'over'))
    .slice(0, 3)
    .map(
      (e) =>
        `${concatWs('  ', txt(get(e, 'over')), nullif(txt(get(e, 'label')), ''))} · ${
          coalesce(txt(get(e, 'dis')), txt(get(e, 'text'))) ?? ''
        }`,
    );
  let prog = 0;
  let mx = 0;
  const target = txt(path(c, 'live', 'target'));
  if (cur !== undefined && target !== null) {
    prog = int(txt(get(cur, 'score'))) ?? 0;
    mx = int(target)!;
  } else if (cur !== undefined && (int(txt(get(cur, 'max_overs'))) ?? 0) > 0) {
    prog = int(txt(get(cur, 'balls'))) ?? 0;
    const bpo = int(txt(get(c, 'bpo')));
    mx = int(txt(get(cur, 'max_overs')))! * (bpo === null || bpo === 0 ? 6 : bpo);
  }

  let kind: LiveKind;
  let title: string | null;
  let body: string | null;
  const scoreAndNeed = () =>
    concatWs(' · ', nullif(score, ''), nullif(need, ''));

  if (st === 'completed') {
    if (was === 'completed') return null;
    kind = 'result';
    title = coalesce(nullif(txt(get(c, 'result')), ''), 'Match over');
    const sideScore = (s: 'a' | 'b') => {
      const sc = nullif(txt(path(c, 'summary', s, 'score')), '');
      if (sc === null) return null;
      return cat(
        txt(path(c, 'summary', s, 'name')),
        ' ',
        sc,
        coalesce(
          cat(' (', nullif(txt(path(c, 'summary', s, 'overs')), ''), ')'),
          '',
        ),
      );
    };
    body = concatWs(' · ', sideScore('a'), sideScore('b'));
    const pom = txt(path(c, 'pom', 'name'));
    lines = pom !== null ? [`Player of the match: ${pom}`] : [];
    prog = 0;
    mx = 0;
  } else if (was !== 'live') {
    kind = 'start';
    title = `${teams} has started`;
    body = coalesce(
      nullif(txt(get(c, 'toss')), ''),
      nullif(score, ''),
      'Tap to follow the score',
    );
  } else if (n > oinns.length && prev !== undefined) {
    kind = 'innings';
    title = 'Innings break';
    body = concatWs(' · ', inningsScore(prev), nullif(need, ''));
  } else if (wk > owk) {
    kind = 'wicket';
    title = cat(
      'Wicket! ',
      coalesce(
        txt(get(top, 'dis')),
        nullif(firstPart(txt(path(c, 'live', 'last_wicket')), ','), ''),
        score,
      ),
    );
    body = scoreAndNeed();
  } else if (
    top !== undefined &&
    Array.isArray(get(top, 'ms')) &&
    (get(top, 'ms') as Json[]).length > 0 &&
    distinctJson(top, otop)
  ) {
    kind = 'milestone';
    title = txt(get(get(top, 'ms'), 0));
    body = scoreAndNeed();
  } else if (
    balls !== oballs ||
    wk !== owk ||
    distinctJson(top, otop) ||
    txt(get(cur, 'score')) !==
      (oinns.length > 0 ? txt(get(oinns[oinns.length - 1], 'score')) : null)
  ) {
    kind = 'ball';
    title = coalesce(nullif(score, ''), teams);
    body = need;
  } else {
    return null;
  }

  return {
    kind,
    big: kind !== 'ball',
    final: kind === 'result',
    title,
    body: body ?? '',
    teams,
    lines,
    progress: prog,
    max: mx,
  };
}
