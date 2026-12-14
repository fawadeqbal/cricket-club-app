/** PostgreSQL error codes the API maps to HTTP answers. */
export const PgCode = {
  UniqueViolation: '23505',
  ForeignKeyViolation: '23503',
  CheckViolation: '23514',
  NotNullViolation: '23502',
  InvalidTextRepresentation: '22P02',
  SerializationFailure: '40001',
} as const;

export interface PgError {
  code: string;
  message: string;
  constraint?: string;
  detail?: string;
  table?: string;
}

/** The driver's error behind `err` (Drizzle wraps it in `cause`), if it is one. */
export function pgErrorOf(err: unknown): PgError | undefined {
  let e: unknown = err;
  for (let i = 0; i < 5 && e && typeof e === 'object'; i++) {
    const c = (e as { code?: unknown }).code;
    if (typeof c === 'string' && /^[0-9A-Z]{5}$/.test(c) && 'severity' in e)
      return e as unknown as PgError;
    e = (e as { cause?: unknown }).cause;
  }
  return undefined;
}

export function isUniqueViolation(err: unknown, constraint?: string): boolean {
  const pg = pgErrorOf(err);
  return (
    !!pg &&
    pg.code === PgCode.UniqueViolation &&
    (!constraint || pg.constraint === constraint)
  );
}

export function isForeignKeyViolation(err: unknown): boolean {
  return pgErrorOf(err)?.code === PgCode.ForeignKeyViolation;
}
