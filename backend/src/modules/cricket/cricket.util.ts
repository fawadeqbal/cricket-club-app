import { Injectable, type PipeTransform } from '@nestjs/common';
import { type SQL, sql } from 'drizzle-orm';
import type { AnyPgColumn } from 'drizzle-orm/pg-core';
import { Errors } from '../../common/errors/app.exception.js';
import {
  decodeCursor,
  encodeCursor,
  type Page,
} from '../../common/http/pagination.js';
import type { ClubAccess } from '../access/auth-user.js';

/** Any uuid PostgreSQL accepts (ids made by the apps are v4/v5, imported ones may be anything). */
export const LOOSE_UUID =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/** Route param pipe for ids: 400 INVALID_ID unless the value is a uuid. */
@Injectable()
export class ParseIdPipe implements PipeTransform<unknown, string> {
  transform(value: unknown): string {
    if (typeof value !== 'string' || !LOOSE_UUID.test(value))
      throw Errors.badRequest('That id is not valid', 'INVALID_ID');
    return value.toLowerCase();
  }
}

/**
 * The route's club with its id as the database prints it: `/clubs/:clubId`
 * routes take the id from the URL as typed, and services compare it with
 * stored ids.
 */
export const inClub = (club: ClubAccess): ClubAccess => ({
  ...club,
  clubId: club.clubId.toLowerCase(),
});

/**
 * A timestamp sent by a client. The app sends local ISO strings without an
 * offset (Dart's toIso8601String); Supabase read those as UTC (its session
 * time zone), so we do the same whatever the server's own time zone is.
 */
export function toTimestamp(value: string): Date {
  const s = value.trim();
  const withZone = /(?:[zZ]|[+-]\d{2}(?::?\d{2})?)$/.test(s) ? s : `${s}Z`;
  const d = new Date(withZone);
  if (Number.isNaN(d.getTime()))
    throw Errors.badRequest('A date is not valid', 'INVALID_DATE');
  return d;
}

/**
 * Fields a new row needs (the columns that are NOT NULL without a default),
 * answered like a validation error: 400 VALIDATION_FAILED.
 */
export function requireFields<T extends object, K extends keyof T & string>(
  dto: T,
  keys: K[],
): asserts dto is T & { [P in K]-?: NonNullable<T[P]> } {
  const missing = keys.filter((k) => dto[k] === undefined || dto[k] === null);
  if (missing.length)
    throw Errors.badRequest(
      'Some fields are not valid',
      'VALIDATION_FAILED',
      missing.map((k) => `${k} should not be empty`),
    );
}

/** Copies the fields that were sent (undefined = keep the stored value). */
export function sentFields<T extends object, K extends keyof T>(
  dto: T,
  keys: readonly K[],
): Partial<Pick<T, K>> {
  const out: Partial<Pick<T, K>> = {};
  for (const k of keys) if (dto[k] !== undefined) out[k] = dto[k];
  return out;
}

/** Deep equality for JSON values (jsonb `is not distinct from`: key order doesn't matter). */
export function jsonEqual(a: unknown, b: unknown): boolean {
  if (a === b) return true;
  if (a === null || b === null || a === undefined || b === undefined)
    return (a ?? null) === (b ?? null);
  if (typeof a !== typeof b) return false;
  if (Array.isArray(a)) {
    if (!Array.isArray(b) || a.length !== b.length) return false;
    return a.every((x, i) => jsonEqual(x, b[i]));
  }
  if (typeof a === 'object') {
    if (Array.isArray(b)) return false;
    const ao = a as Record<string, unknown>;
    const bo = b as Record<string, unknown>;
    const ak = Object.keys(ao).filter((k) => ao[k] !== undefined);
    const bk = Object.keys(bo).filter((k) => bo[k] !== undefined);
    if (ak.length !== bk.length) return false;
    return ak.every((k) => Object.hasOwn(bo, k) && jsonEqual(ao[k], bo[k]));
  }
  return false;
}

// ----------------------------------------------------------- keyset paging

/** Where the previous page stopped: the sort timestamp (as PostgreSQL printed it) and the id. */
export interface Keyset {
  k: string;
  id: string;
}

const PG_TIMESTAMP =
  /^\d{4}-\d{2}-\d{2}[ T]\d{2}:\d{2}:\d{2}(?:\.\d{1,6})?(?:[zZ]|[+-]\d{2}(?::?\d{2}){0,2})?$/;

/** Reads `?cursor=`; 400 INVALID_CURSOR when it isn't one of ours. */
export function readCursor(cursor: string | undefined): Keyset | undefined {
  if (!cursor) return undefined;
  const c = decodeCursor<Partial<Keyset>>(cursor);
  if (
    !c ||
    typeof c.k !== 'string' ||
    typeof c.id !== 'string' ||
    !PG_TIMESTAMP.test(c.k) ||
    !LOOSE_UUID.test(c.id)
  )
    throw Errors.badRequest('That page cursor is not valid', 'INVALID_CURSOR');
  return { k: c.k, id: c.id };
}

/** `(ts, id)` after the cursor, in the list's order. */
export function afterKeyset(
  ts: AnyPgColumn,
  id: AnyPgColumn,
  after: Keyset | undefined,
  dir: 'asc' | 'desc',
): SQL | undefined {
  if (!after) return undefined;
  return dir === 'asc'
    ? sql`(${ts}, ${id}) > (${after.k}::timestamptz, ${after.id}::uuid)`
    : sql`(${ts}, ${id}) < (${after.k}::timestamptz, ${after.id}::uuid)`;
}

/** Rows fetched with `limit + 1` (each with `cursorKey`, the sort timestamp as text) into a page. */
export function toPage<R extends { id: string; cursorKey: string }, V>(
  rows: R[],
  limit: number,
  view: (row: Omit<R, 'cursorKey'>) => V,
): Page<V> {
  const more = rows.length > limit;
  const shown = more ? rows.slice(0, limit) : rows;
  const last = shown[shown.length - 1];
  return {
    items: shown.map(({ cursorKey: _k, ...row }) => view(row)),
    nextCursor:
      more && last ? encodeCursor({ k: last.cursorKey, id: last.id }) : null,
  };
}
