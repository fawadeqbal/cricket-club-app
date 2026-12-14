import {
  type CanActivate,
  type ExecutionContext,
  Injectable,
  Logger,
} from '@nestjs/common';
import { Reflector } from '@nestjs/core';
import type { Request } from 'express';
import { Errors } from '../../common/errors/app.exception.js';
import { safeEqual } from '../../common/utils/crypto.js';
import { AppConfig } from '../../config/app-config.js';
import { ACCESS_RULE, type AccessRule } from './access.decorators.js';
import { AccessService } from './access.service.js';
import { ClubResolver } from './club-resolver.js';

/**
 * Global guard 2 of 2: applies the route's access rule. Deny by default: a
 * route that declares no rule answers 403 for everyone.
 */
@Injectable()
export class AccessGuard implements CanActivate {
  private readonly logger = new Logger(AccessGuard.name);

  constructor(
    private readonly reflector: Reflector,
    private readonly access: AccessService,
    private readonly resolver: ClubResolver,
    private readonly config: AppConfig,
  ) {}

  async canActivate(ctx: ExecutionContext): Promise<boolean> {
    if (ctx.getType() !== 'http') return true;
    const req = ctx.switchToHttp().getRequest<Request>();
    const rule = this.reflector.getAllAndOverride<AccessRule | undefined>(
      ACCESS_RULE,
      [ctx.getHandler(), ctx.getClass()],
    );
    if (!rule) {
      this.logger.error(
        `No access rule on ${ctx.getClass().name}.${ctx.getHandler().name}: denied`,
      );
      throw Errors.forbidden('Not allowed', 'ACCESS_RULE_MISSING');
    }
    switch (rule.kind) {
      case 'public':
        return true;
      case 'authenticated':
        if (!req.user) throw Errors.unauthorized();
        return true;
      case 'platform':
        if (!req.user) throw Errors.unauthorized();
        if (!this.access.platformCan(req.user, rule.permission)) {
          throw Errors.forbidden(
            'Only platform admins with this permission can do this',
            'PLATFORM_PERMISSION_REQUIRED',
          );
        }
        return true;
      case 'service': {
        const secret = this.config.get('RELAY_SECRET');
        const given = req.headers['x-relay-secret'];
        if (!secret || typeof given !== 'string' || !safeEqual(given, secret)) {
          throw Errors.unauthorized(
            'Invalid service secret',
            'SERVICE_UNAUTHORIZED',
          );
        }
        return true;
      }
      case 'club': {
        if (!req.user) throw Errors.unauthorized();
        const param = rule.source.param ?? 'clubId';
        const raw = req.params[param];
        if (typeof raw !== 'string')
          throw new Error(`@RequireClub needs route param :${param}`);
        const clubId = await this.resolver.resolve(
          rule.source.via ?? 'club',
          raw,
        );
        if (!clubId) throw Errors.notFound();
        req.clubAccess = await this.access.decide(
          req.user,
          clubId,
          rule.permission,
          rule.platform,
        );
        return true;
      }
    }
  }
}
