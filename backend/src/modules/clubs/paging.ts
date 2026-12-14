import { type SQL, sql } from 'drizzle-orm';
import type { PgColumn } from 'drizzle-orm/pg-core';
import {
  decodeCursor,
  encodeCursor,
  type Page,
} from '../../common/http/pagination.js';
import { Errors } from '../../common/errors/app.exception.js';

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const DAY = /^\d{4}-\d{2}-\d{2}$/;
const AT = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{6}Z$/;

const invalid = () =>
  Errors.badRequest('That cursor is not valid', 'INVALID_CURSOR');

/**
 * Keyset paging on (a timestamp, id), newest first. The timestamp travels in
 * the cursor with its microseconds (a JS Date would drop them and skip rows).
 */
export interface AtCursor {
  at: string;
  id: string;
}

/** The column as text with microseconds, to put in the cursor. */
export const cursorAt = (col: PgColumn) =>
  sql<string>`to_char(${col} at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"')`;

/** WHERE part for "older than the cursor" on (atCol desc, idCol desc). */
export function olderThan(
  atCol: PgColumn,
  idCol: PgColumn,
  cursor: string | undefined,
): SQL | undefined {
  if (!cursor) return undefined;
  const c = decodeCursor<{ at?: unknown; id?: unknown }>(cursor);
  if (
    !c ||
    typeof c.at !== 'string' ||
    !AT.test(c.at) ||
    typeof c.id !== 'string' ||
    !UUID.test(c.id)
  )
    throw invalid();
  return sql`(${atCol}, ${idCol}) < (${c.at}::timestamptz, ${c.id}::uuid)`;
}

/** A cursor for (date, id) keysets, as in the ledger. */
export function decodeDayCursor(
  cursor: string | undefined,
): { date: string; id: string } | undefined {
  if (!cursor) return undefined;
  const c = decodeCursor<{ date?: unknown; id?: unknown }>(cursor);
  if (
    !c ||
    typeof c.date !== 'string' ||
    !DAY.test(c.date) ||
    typeof c.id !== 'string' ||
    !UUID.test(c.id)
  )
    throw invalid();
  return { date: c.date, id: c.id };
}

/** A cursor for bigint id keysets, as in the audit log. */
export function decodeIdCursor(cursor: string | undefined): string | undefined {
  if (!cursor) return undefined;
  const c = decodeCursor<{ id?: unknown }>(cursor);
  if (!c || typeof c.id !== 'string' || !/^\d{1,18}$/.test(c.id))
    throw invalid();
  return c.id;
}

/**
 * Cuts the extra row fetched to know whether another page exists, and makes
 * the next cursor from the last row kept.
 */
export function toPage<R, T>(
  rows: R[],
  limit: number,
  cursorOf: (row: R) => unknown,
  view: (row: R) => T,
): Page<T> {
  const more = rows.length > limit;
  const kept = more ? rows.slice(0, limit) : rows;
  const last = kept[kept.length - 1];
  return {
    items: kept.map(view),
    nextCursor: more && last ? encodeCursor(cursorOf(last)) : null,
  };
}

/** The row without the `cursorAt` column the admin lists select for paging. */
export function withoutCursorAt<R extends { cursorAt: string }>(
  row: R,
): Omit<R, 'cursorAt'> {
  const view: Partial<R> = { ...row };
  delete view.cursorAt;
  return view as Omit<R, 'cursorAt'>;
}
