import { type PipeTransform, Injectable } from '@nestjs/common';
import { Matches, ValidateIf } from 'class-validator';
import { Errors } from '../../../common/errors/app.exception.js';

/** Any Postgres uuid (ids made by the app or imported from Supabase). */
export const UUID_RE =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export const IsPgUuid = (each = false) =>
  Matches(UUID_RE, { each, message: '$property must be a UUID' });

/** Optional, but not null: for NOT NULL columns. */
export const NotNullIfPresent = () => ValidateIf((_, v) => v !== undefined);

/** Route ids: any uuid, else 400. */
@Injectable()
export class PgUuidPipe implements PipeTransform<string, string> {
  transform(value: string): string {
    if (typeof value !== 'string' || !UUID_RE.test(value))
      throw Errors.badRequest('Invalid id', 'INVALID_ID');
    return value.toLowerCase();
  }
}
