import {
  applyDecorators,
  createParamDecorator,
  type ExecutionContext,
  SetMetadata,
} from '@nestjs/common';
import {
  ApiBearerAuth,
  ApiForbiddenResponse,
  ApiHeader,
  ApiUnauthorizedResponse,
} from '@nestjs/swagger';
import type { Request } from 'express';
import { Errors } from '../../common/errors/app.exception.js';
import type { AuthUser, ClubAccess } from './auth-user.js';
import type { ClubPermission, PlatformPermission } from './permissions.js';

export const ACCESS_RULE = 'access:rule';

/** How a route finds the club it works on. */
export interface ClubSource {
  /** Route param holding the id (default `clubId`). */
  param?: string;
  /**
   * What that id is, when it isn't a club id: AccessGuard looks up the club
   * through ClubResolver (match, tournament, fixture, team, player, camera, ...).
   */
  via?: string;
}

export type AccessRule =
  | { kind: 'public' }
  | { kind: 'authenticated' }
  | { kind: 'platform'; permission: PlatformPermission }
  | {
      kind: 'club';
      permission: ClubPermission;
      source: ClubSource;
      platform?: PlatformPermission;
    }
  | { kind: 'service'; service: 'relay' };

/**
 * Every route must say who may call it. A route without one of these gets 403
 * (deny by default), and the e2e test `access-rules` fails for it.
 */
export const Public = () =>
  SetMetadata(ACCESS_RULE, { kind: 'public' } satisfies AccessRule);

/** Any signed-in person (their own profile, sessions, clubs list). */
export const Authenticated = () =>
  applyDecorators(
    SetMetadata(ACCESS_RULE, { kind: 'authenticated' } satisfies AccessRule),
    ApiBearerAuth(),
    ApiUnauthorizedResponse({ description: 'Not signed in' }),
  );

/** Platform admins with this permission (the admin panel). */
export const RequirePlatform = (permission: PlatformPermission) =>
  applyDecorators(
    SetMetadata(ACCESS_RULE, {
      kind: 'platform',
      permission,
    } satisfies AccessRule),
    ApiBearerAuth(),
    ApiUnauthorizedResponse({ description: 'Not signed in' }),
    ApiForbiddenResponse({
      description: 'Not a platform admin with this permission',
    }),
  );

/**
 * Members of the route's club whose role has `permission`. Write permissions
 * also need the club to be active (not suspended).
 *
 *   @RequireClub(ClubPermission.MoneyManage)                         // :clubId
 *   @RequireClub(ClubPermission.MatchesScore, { param: 'matchId', via: 'match' })
 *   @RequireClub(ClubPermission.View, {}, PlatformPermission.View)   // admins may read too
 */
export const RequireClub = (
  permission: ClubPermission,
  source: ClubSource = {},
  platform?: PlatformPermission,
) =>
  applyDecorators(
    SetMetadata(ACCESS_RULE, {
      kind: 'club',
      permission,
      source,
      platform,
    } satisfies AccessRule),
    ApiBearerAuth(),
    ApiUnauthorizedResponse({ description: 'Not signed in' }),
    ApiForbiddenResponse({
      description: 'Not a member of this club with this permission',
    }),
  );

/** Calls from our own services (the camera relay) with the shared secret in `x-relay-secret`. */
export const ServiceOnly = (service: 'relay' = 'relay') =>
  applyDecorators(
    SetMetadata(ACCESS_RULE, { kind: 'service', service } satisfies AccessRule),
    ApiHeader({ name: 'x-relay-secret', required: true }),
  );

/** The signed-in caller. Throws 401 on routes where sign-in is optional and nobody is. */
export const CurrentUser = createParamDecorator(
  (_: unknown, ctx: ExecutionContext): AuthUser => {
    const user = ctx.switchToHttp().getRequest<Request>().user;
    if (!user) throw Errors.unauthorized();
    return user;
  },
);

/** The caller if signed in, else undefined (for public routes that show more to members). */
export const OptionalUser = createParamDecorator(
  (_: unknown, ctx: ExecutionContext): AuthUser | undefined =>
    ctx.switchToHttp().getRequest<Request>().user,
);

/** The caller's standing in the route's club, from @RequireClub. */
export const CurrentClub = createParamDecorator(
  (_: unknown, ctx: ExecutionContext): ClubAccess => {
    const access = ctx.switchToHttp().getRequest<Request>().clubAccess;
    if (!access)
      throw new Error('CurrentClub used on a route without @RequireClub');
    return access;
  },
);
