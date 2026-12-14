import { Errors } from '../../common/errors/app.exception.js';
import {
  decodeCursor,
  encodeCursor,
  type Page,
} from '../../common/http/pagination.js';

/**
 * Keyset cursor for lists ordered newest first by a timestamp, then by id.
 * `at` is the timestamp as PostgreSQL printed it (`col::text`), so the
 * microseconds survive the round trip (a JS Date would cut them to
 * milliseconds and could skip rows that share one).
 */
export interface Keyset {
  at: string;
  id: string;
}

const TIMESTAMP =
  /^\d{4}-\d{2}-\d{2}[ T]\d{2}:\d{2}:\d{2}(\.\d{1,6})?([+-]\d{2}(:?\d{2})?|Z)?$/;

/** Reads `?cursor=`; undefined for the first page, 400 for a cursor we didn't make. */
export function readKeyset(
  cursor: string | undefined,
  id: RegExp,
): Keyset | undefined {
  if (!cursor) return undefined;
  const k = decodeCursor<Partial<Keyset>>(cursor);
  if (
    !k ||
    typeof k.at !== 'string' ||
    typeof k.id !== 'string' ||
    !TIMESTAMP.test(k.at) ||
    !id.test(k.id)
  )
    throw Errors.badRequest('This list cursor is not valid', 'INVALID_CURSOR');
  return { at: k.at, id: k.id };
}

/** Rows fetched with `limit + 1`: the extra row only says there is a next page. */
export function toPage<R, T>(
  rows: R[],
  limit: number,
  keyOf: (row: R) => Keyset,
  view: (row: R) => T,
): Page<T> {
  const more = rows.length > limit;
  const kept = more ? rows.slice(0, limit) : rows;
  return {
    items: kept.map(view),
    nextCursor: more ? encodeCursor(keyOf(kept[kept.length - 1]!)) : null,
  };
}

export const UUID_ID =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
export const BIGINT_ID = /^\d{1,19}$/;
