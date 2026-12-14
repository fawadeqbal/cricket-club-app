import {
  applyDecorators,
  Injectable,
  type PipeTransform,
} from '@nestjs/common';
import { IsISO8601, IsUUID, Matches, ValidateIf } from 'class-validator';
import { Errors } from '../../../common/errors/app.exception.js';

/** Largest whole number a Postgres integer column holds. */
export const MAX_INT = 2_147_483_647;

/** Optional, but not null (IsOptional would let null through). */
export const NotNull = () => ValidateIf((_, v) => v !== undefined);

/** Any uuid Postgres accepts (the app makes v4 and v5 ids on the phone). */
export const IsId = () => IsUUID('loose');

/** A calendar date, YYYY-MM-DD. */
export const IsDay = () =>
  applyDecorators(
    Matches(/^\d{4}-\d{2}-\d{2}$/, {
      message: '$property must be a date (YYYY-MM-DD)',
    }),
    IsISO8601({ strict: true }),
  );

const LOOSE_UUID =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/** A route id that must be a uuid (ids made on the phone, for PUT). */
@Injectable()
export class IdParamPipe implements PipeTransform<string, string> {
  transform(value: string): string {
    if (typeof value !== 'string' || !LOOSE_UUID.test(value))
      throw Errors.badRequest('That id is not valid', 'INVALID_ID');
    return value.toLowerCase();
  }
}
