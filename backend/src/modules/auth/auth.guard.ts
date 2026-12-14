import {
  type CanActivate,
  type ExecutionContext,
  Injectable,
} from '@nestjs/common';
import { Reflector } from '@nestjs/core';
import type { Request } from 'express';
import { Errors } from '../../common/errors/app.exception.js';
import { ACCESS_RULE, type AccessRule } from '../access/access.decorators.js';
import { SessionService } from './session.service.js';
import { TokenService } from './token.service.js';

/**
 * Global guard 1 of 2: reads the bearer token and loads the caller (user,
 * session, platform role) from the database, so a signed-out device or a
 * removed admin loses access at once. AccessGuard then applies the route's rule.
 */
@Injectable()
export class AuthGuard implements CanActivate {
  constructor(
    private readonly reflector: Reflector,
    private readonly tokens: TokenService,
    private readonly sessions: SessionService,
  ) {}

  async canActivate(ctx: ExecutionContext): Promise<boolean> {
    if (ctx.getType() !== 'http') return true;
    const req = ctx.switchToHttp().getRequest<Request>();
    const rule = this.reflector.getAllAndOverride<AccessRule | undefined>(
      ACCESS_RULE,
      [ctx.getHandler(), ctx.getClass()],
    );
    const required =
      rule?.kind === 'authenticated' ||
      rule?.kind === 'platform' ||
      rule?.kind === 'club';

    const header = req.headers.authorization;
    const token = header?.startsWith('Bearer ')
      ? header.slice(7).trim()
      : undefined;
    if (!token) {
      if (required)
        throw Errors.unauthorized('Sign in first', 'UNAUTHENTICATED');
      return true;
    }
    const claims = await this.tokens.verifyAccess(token);
    if (!claims.ok) {
      if (!required) return true;
      throw claims.expired
        ? Errors.unauthorized(
            'Your sign-in has expired. Refresh it.',
            'TOKEN_EXPIRED',
          )
        : Errors.unauthorized('Sign in again', 'TOKEN_INVALID');
    }
    const user = await this.sessions.loadAuthUser(
      claims.userId,
      claims.sessionId,
    );
    if (!user) {
      if (!required) return true;
      throw Errors.unauthorized(
        'This device was signed out. Sign in again.',
        'SESSION_ENDED',
      );
    }
    req.user = user;
    return true;
  }
}
