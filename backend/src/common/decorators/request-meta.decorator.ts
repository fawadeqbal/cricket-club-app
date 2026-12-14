import { createParamDecorator, type ExecutionContext } from '@nestjs/common';
import type { Request } from 'express';
import { normalizeIp } from '../utils/ip.js';

/** Who is calling from where: for sessions, history and audit rows. */
export interface RequestMeta {
  ip: string | null;
  userAgent: string;
  requestId: string;
}

export function requestMetaOf(req: Request): RequestMeta {
  return {
    ip: normalizeIp(req.ip),
    userAgent: String(req.headers['user-agent'] ?? '').slice(0, 400),
    requestId:
      typeof req.id === 'string' || typeof req.id === 'number'
        ? String(req.id)
        : '',
  };
}

export const ReqMeta = createParamDecorator(
  (_: unknown, ctx: ExecutionContext): RequestMeta =>
    requestMetaOf(ctx.switchToHttp().getRequest<Request>()),
);
