import { Injectable } from '@nestjs/common';
import { and, eq } from 'drizzle-orm';
import { Errors } from '../../common/errors/app.exception.js';
import { InjectDb } from '../../database/database.module.js';
import type { Db, DbOrTx } from '../../database/database.types.js';
import { clubMembers, clubs } from '../../database/schema/index.js';
import type { AuthUser, ClubAccess } from './auth-user.js';
import {
  CLUB_READ_PERMISSIONS,
  type ClubPermission,
  type ClubRole,
  clubRoleCan,
  type PlatformPermission,
  platformRoleCan,
} from './permissions.js';

export interface Membership {
  memberId: string;
  role: ClubRole;
  memberStatus: string;
  clubStatus: string;
}

/** Answers "may this person do this in this club?" for guards and services. */
@Injectable()
export class AccessService {
  constructor(@InjectDb() private readonly db: Db) {}

  /** The person's active membership in the club, with the club's status. */
  async membership(
    userId: string,
    clubId: string,
    db: DbOrTx = this.db,
  ): Promise<Membership | null> {
    const [row] = await db
      .select({
        memberId: clubMembers.id,
        role: clubMembers.role,
        memberStatus: clubMembers.status,
        clubStatus: clubs.status,
      })
      .from(clubMembers)
      .innerJoin(clubs, eq(clubs.id, clubMembers.clubId))
      .where(
        and(
          eq(clubMembers.clubId, clubId),
          eq(clubMembers.profileId, userId),
          eq(clubMembers.status, 'active'),
        ),
      )
      .limit(1);
    return row ? { ...row, role: row.role as ClubRole } : null;
  }

  async clubStatus(
    clubId: string,
    db: DbOrTx = this.db,
  ): Promise<string | null> {
    const [row] = await db
      .select({ status: clubs.status })
      .from(clubs)
      .where(eq(clubs.id, clubId))
      .limit(1);
    return row?.status ?? null;
  }

  platformCan(
    user: AuthUser | undefined,
    permission: PlatformPermission,
  ): boolean {
    return !!user && platformRoleCan(user.platformRole, permission);
  }

  /**
   * Decides a club permission. Members need a role with the permission, and
   * an active club for anything that writes. Platform admins with `platform`
   * get in without being members.
   */
  async decide(
    user: AuthUser,
    clubId: string,
    permission: ClubPermission,
    platform?: PlatformPermission,
  ): Promise<ClubAccess> {
    const m = await this.membership(user.id, clubId);
    if (m && clubRoleCan(m.role, permission)) {
      if (m.clubStatus !== 'active' && !CLUB_READ_PERMISSIONS.has(permission)) {
        throw Errors.forbidden(
          'This club is suspended, so it can only be viewed.',
          'CLUB_SUSPENDED',
        );
      }
      return {
        clubId,
        role: m.role,
        memberId: m.memberId,
        clubStatus: m.clubStatus,
        viaPlatform: false,
      };
    }
    if (platform && this.platformCan(user, platform)) {
      const status = await this.clubStatus(clubId);
      if (!status) throw Errors.notFound('Club not found', 'CLUB_NOT_FOUND');
      return {
        clubId,
        role: m?.role ?? null,
        memberId: m?.memberId ?? null,
        clubStatus: status,
        viaPlatform: true,
      };
    }
    if (!m)
      throw Errors.forbidden(
        'You are not a member of this club',
        'NOT_A_MEMBER',
      );
    throw Errors.forbidden(
      'Your role in this club does not allow this',
      'ROLE_NOT_ALLOWED',
    );
  }

  /** For checks inside services (e.g. "answer for yourself, or be an admin"). */
  async can(
    user: AuthUser,
    clubId: string,
    permission: ClubPermission,
  ): Promise<boolean> {
    const m = await this.membership(user.id, clubId);
    return (
      !!m &&
      clubRoleCan(m.role, permission) &&
      (m.clubStatus === 'active' || CLUB_READ_PERMISSIONS.has(permission))
    );
  }

  async assertCan(
    user: AuthUser,
    clubId: string,
    permission: ClubPermission,
  ): Promise<void> {
    await this.decide(user, clubId, permission);
  }
}
