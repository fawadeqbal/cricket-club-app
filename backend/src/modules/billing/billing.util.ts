import { sql, type SQL } from 'drizzle-orm';
import {
  decodeCursor,
  encodeCursor,
  type Page,
} from '../../common/http/pagination.js';
import type { DomainEventMap } from '../../infra/events/domain-events.js';
import type { DomainEvents } from '../../infra/events/domain-events.service.js';

/** Postgres trim(): spaces only, at both ends. */
export const pgTrim = (s: string | null | undefined): string =>
  (s ?? '').replace(/^ +| +$/g, '');

/** Postgres left(s, n): the first n characters. */
export const leftChars = (s: string, n: number): string =>
  Array.from(s).slice(0, n).join('');

/** Postgres concat_ws(sep, ...): skips null parts (empty strings stay). */
export const concatWs = (
  sep: string,
  ...parts: (string | null | undefined)[]
): string => parts.filter((p): p is string => p != null).join(sep);

/** Postgres nullif(s, ''). */
export const nullIfEmpty = (s: string | null | undefined): string | null =>
  s ? s : null;

/** A typed code as the database compared it: upper(regexp_replace(code, '\s', '', 'g')). */
export const normalizeCode = (code: string | null | undefined): string =>
  (code ?? '').replace(/\s/g, '').toUpperCase();

/** The digits of a phone number. */
export const digitsOf = (s: string | null | undefined): string =>
  (s ?? '').replace(/\D/g, '');

/** Integer percentage as Postgres computes `list * pct / 100` on integers. */
export const percentOf = (amount: number, pct: number): number =>
  Math.trunc((amount * pct) / 100);

/**
 * `expr + interval` worked out in UTC, as Supabase did (its sessions run in
 * UTC): a month is a calendar month, a day is 24 hours.
 */
export const plusUtc = (expr: SQL, interval: SQL): SQL =>
  sql`(((${expr}) at time zone 'UTC') + ${interval}) at time zone 'UTC'`;

export const daysInterval = (days: number): SQL =>
  sql`make_interval(days => ${days}::int)`;

export const periodInterval = (period: string): SQL =>
  period === 'year' ? sql`interval '1 year'` : sql`interval '1 month'`;

/**
 * Domain events to fire once the transaction has committed (never inside it:
 * a listener must not act on a change that then rolls back).
 */
export class AfterCommit {
  private readonly queued: (() => void)[] = [];

  constructor(private readonly events: DomainEvents) {}

  emit<K extends keyof DomainEventMap>(
    name: K,
    payload: DomainEventMap[K],
  ): void {
    this.queued.push(() => this.events.emit(name, payload));
  }

  flush(): void {
    for (const fire of this.queued.splice(0)) fire();
  }
}

/** Keyset cursor for lists ordered by a timestamp (kept as text, to the microsecond) and an id. */
export interface TimeCursor {
  at: string;
  id: string;
}

export const readTimeCursor = (cursor: string | undefined) => {
  const c = decodeCursor<TimeCursor>(cursor);
  return c && typeof c.at === 'string' && typeof c.id === 'string'
    ? c
    : undefined;
};

/** Cuts `rows` (fetched with limit + 1) to a page, with the cursor of its last row. */
export function toPage<T extends { cursorAt: string; id: string }, V>(
  rows: T[],
  limit: number,
  view: (row: T) => V,
): Page<V> {
  const more = rows.length > limit;
  const items = more ? rows.slice(0, limit) : rows;
  const last = items[items.length - 1];
  return {
    items: items.map(view),
    nextCursor:
      more && last ? encodeCursor({ at: last.cursorAt, id: last.id }) : null,
  };
}
