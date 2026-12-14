import {
  type ArgumentsHost,
  Catch,
  type ExceptionFilter,
  HttpException,
  Logger,
} from '@nestjs/common';
import type { Request, Response } from 'express';
import { PgCode, pgErrorOf } from '../../database/pg-errors.js';
import { AppException, type ErrorBody } from '../errors/app.exception.js';

const STATUS_CODES: Record<number, string> = {
  400: 'BAD_REQUEST',
  401: 'UNAUTHENTICATED',
  403: 'FORBIDDEN',
  404: 'NOT_FOUND',
  405: 'METHOD_NOT_ALLOWED',
  409: 'CONFLICT',
  413: 'PAYLOAD_TOO_LARGE',
  415: 'UNSUPPORTED_MEDIA_TYPE',
  422: 'RULE_VIOLATION',
  429: 'TOO_MANY_REQUESTS',
};

/** Turns every error into the one error shape, and logs the unexpected ones. */
@Catch()
export class AllExceptionsFilter implements ExceptionFilter {
  private readonly logger = new Logger('HTTP');

  catch(exception: unknown, host: ArgumentsHost): void {
    if (host.getType() !== 'http') throw exception;
    const http = host.switchToHttp();
    const req = http.getRequest<Request>();
    const res = http.getResponse<Response>();
    const { status, body } = toErrorResponse(exception);
    if (status >= 500) {
      this.logger.error(
        { err: exception, requestId: req.id, path: req.originalUrl },
        'Request failed',
      );
    }
    if (res.headersSent) return;
    res.status(status).json({ ...body, requestId: req.id });
  }
}

export function toErrorResponse(e: unknown): {
  status: number;
  body: ErrorBody;
} {
  if (e instanceof AppException)
    return { status: e.getStatus(), body: e.getResponse() as ErrorBody };

  if (e instanceof HttpException) {
    const status = e.getStatus();
    const r = e.getResponse();
    const raw =
      typeof r === 'string' ? r : (r as { message?: unknown }).message;
    if (status === 400 && Array.isArray(raw)) {
      return {
        status,
        body: {
          statusCode: 400,
          code: 'VALIDATION_FAILED',
          message: 'Some fields are not valid',
          details: raw,
        },
      };
    }
    if (status === 429) {
      return {
        status,
        body: {
          statusCode: 429,
          code: 'TOO_MANY_REQUESTS',
          message: 'Too many requests. Try again in a minute.',
        },
      };
    }
    const code =
      (typeof r === 'object' &&
        typeof (r as { code?: unknown }).code === 'string' &&
        (r as { code: string }).code) ||
      STATUS_CODES[status] ||
      (status >= 500 ? 'INTERNAL' : 'ERROR');
    return {
      status,
      body: {
        statusCode: status,
        code,
        message: typeof raw === 'string' ? raw : e.message,
      },
    };
  }

  const pg = pgErrorOf(e);
  if (pg) {
    switch (pg.code) {
      case PgCode.UniqueViolation:
        return {
          status: 409,
          body: {
            statusCode: 409,
            code: 'ALREADY_EXISTS',
            message: 'That already exists',
            details: { constraint: pg.constraint },
          },
        };
      case PgCode.ForeignKeyViolation:
        return {
          status: 409,
          body: {
            statusCode: 409,
            code: 'REFERENCE_CONFLICT',
            message: 'Something this refers to is missing or still in use',
            details: { constraint: pg.constraint },
          },
        };
      case PgCode.CheckViolation:
      case PgCode.NotNullViolation:
        return {
          status: 422,
          body: {
            statusCode: 422,
            code: 'CONSTRAINT_VIOLATION',
            message: 'Some values are not allowed',
            details: { constraint: pg.constraint },
          },
        };
      case PgCode.InvalidTextRepresentation:
        return {
          status: 400,
          body: {
            statusCode: 400,
            code: 'INVALID_INPUT',
            message: 'Some values are not valid',
          },
        };
    }
  }
  return {
    status: 500,
    body: {
      statusCode: 500,
      code: 'INTERNAL',
      message: 'Something went wrong. Please try again.',
    },
  };
}
