import { ValidateIf } from 'class-validator';

/** Optional, but null is not allowed (the column is NOT NULL). */
export const NotNull = () =>
  ValidateIf((_: unknown, v: unknown) => v !== undefined);

/** PostgreSQL integer and smallint ranges, so a huge number is a 400, not a database error. */
export const INT4 = { min: -2147483648, max: 2147483647 } as const;
export const INT2 = { min: -32768, max: 32767 } as const;

/** Ids are stored lower-case; compare them that way. */
export const lowerId = ({ value }: { value: unknown }): unknown =>
  typeof value === 'string' ? value.toLowerCase() : value;

/** The app sends '' for "no team yet": store null, as it did. */
export const emptyToNullId = ({ value }: { value: unknown }): unknown =>
  value === '' ? null : lowerId({ value });

export const TOURNAMENT_FORMATS = [
  'league',
  'double_league',
  'groups_knockout',
  'knockout',
  'double_knockout',
  'ipl',
  'super',
  'custom',
] as const;

export const FIXTURE_STAGES = [
  'group',
  'super',
  'r32',
  'r16',
  'quarter',
  'semi',
  'final',
  'ko',
] as const;

export const FIXTURE_STATUSES = ['scheduled', 'live', 'done'] as const;
