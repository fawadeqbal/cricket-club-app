import { HttpException } from '@nestjs/common';

/** Every error answer has this shape (plus `requestId`, added by the exception filter). */
export interface ErrorBody {
  statusCode: number;
  /** Stable, machine-readable: clients branch on this, never on `message`. */
  code: string;
  /** Plain words a person can read; the apps show it as is. */
  message: string;
  details?: unknown;
}

/** An expected failure with a stable code. Throw it from services; the filter formats it. */
export class AppException extends HttpException {
  constructor(
    status: number,
    readonly code: string,
    message: string,
    readonly details?: unknown,
  ) {
    super(
      {
        statusCode: status,
        code,
        message,
        ...(details === undefined ? {} : { details }),
      } satisfies ErrorBody,
      status,
    );
  }
}

/**
 * The errors services throw. Keep the legacy wording where the apps showed the
 * database's message to people (e.g. "Invite code not found").
 */
export const Errors = {
  badRequest: (message: string, code = 'BAD_REQUEST', details?: unknown) =>
    new AppException(400, code, message, details),
  unauthorized: (message = 'Sign in first', code = 'UNAUTHENTICATED') =>
    new AppException(401, code, message),
  forbidden: (message = 'Not allowed', code = 'FORBIDDEN') =>
    new AppException(403, code, message),
  /** A plan feature or limit said no (Free plan). */
  planRequired: (message: string, code = 'PLAN_REQUIRED') =>
    new AppException(403, code, message),
  notFound: (message = 'Not found', code = 'NOT_FOUND') =>
    new AppException(404, code, message),
  conflict: (message: string, code = 'CONFLICT', details?: unknown) =>
    new AppException(409, code, message, details),
  /** A business rule said no (wrong state, limits, invalid combination). */
  rule: (message: string, code = 'RULE_VIOLATION', details?: unknown) =>
    new AppException(422, code, message, details),
  tooMany: (message: string, code = 'TOO_MANY_REQUESTS', details?: unknown) =>
    new AppException(429, code, message, details),
  unavailable: (message: string, code = 'UNAVAILABLE') =>
    new AppException(503, code, message),
};
