import { Injectable } from '@nestjs/common';
import { Errors } from '../../common/errors/app.exception.js';
import { InjectDb } from '../../database/database.module.js';
import type { Db } from '../../database/database.types.js';
import type { AuthUser } from '../access/auth-user.js';
import {
  PLATFORM_ROLE_PERMISSIONS,
  PLATFORM_ROLES,
  type PlatformPermission,
  type PlatformRole,
} from '../access/permissions.js';
import { AdminLogRepository } from './admin-log.repository.js';
import { type AdminRow, AdminTeamRepository } from './admin-team.repository.js';
import type { AddAdminDto } from './dto/admin-team.dto.js';

/** One person on the admin team (legacy admin_team() row). */
export interface AdminView {
  userId: string;
  email: string | null;
  name: string | null;
  role: PlatformRole;
  createdAt: Date;
  lastSignInAt: Date | null;
}

/** The signed-in admin: who they are and what their role lets them do in the panel. */
export interface AdminMeView extends AdminView {
  permissions: PlatformPermission[];
}

const view = (r: AdminRow): AdminView => ({
  userId: r.userId,
  email: r.email,
  name: r.name,
  role: r.role as PlatformRole,
  createdAt: r.createdAt,
  lastSignInAt: r.lastSignInAt,
});

const isRole = (role: string): role is PlatformRole =>
  (PLATFORM_ROLES as readonly string[]).includes(role);

/**
 * The admin team. Ports admin_team(), admin_add_admin(), admin_remove_admin()
 * and the platform_admins policies (supabase/migrations/20261231000000_admin_panel.sql,
 * 20261208010000_platform_admin.sql).
 */
@Injectable()
export class AdminTeamService {
  constructor(
    @InjectDb() private readonly db: Db,
    private readonly team: AdminTeamRepository,
    private readonly log: AdminLogRepository,
  ) {}

  async list(): Promise<AdminView[]> {
    return (await this.team.list(this.db)).map(view);
  }

  /** The panel's own platform_admins row (admin_web/src/lib/auth.ts). */
  async me(user: AuthUser): Promise<AdminMeView> {
    const row = await this.team.byUser(this.db, user.id);
    if (!row || !isRole(row.role))
      throw Errors.forbidden(
        'Only platform admins with this permission can do this',
        'PLATFORM_PERMISSION_REQUIRED',
      );
    return {
      ...view(row),
      permissions: [...PLATFORM_ROLE_PERMISSIONS[row.role]],
    };
  }

  /**
   * Adds an admin, or gives an admin another role. The person must have signed
   * in once; the last owner can't be made something else.
   */
  async add(user: AuthUser, dto: AddAdminDto): Promise<AdminView> {
    const role = dto.role;
    if (!isRole(role)) throw Errors.badRequest('Unknown role', 'UNKNOWN_ROLE');
    const userId = await this.db.transaction(async (tx) => {
      const target = await this.team.userByEmail(tx, dto.email);
      if (!target)
        throw Errors.notFound(
          'No account with this e-mail. Ask them to sign in once first.',
          'ACCOUNT_NOT_FOUND',
        );
      const owners = await this.team.lockOwners(tx);
      if (role !== 'owner' && owners.includes(target.id) && owners.length <= 1)
        throw Errors.rule('There must always be one owner.', 'LAST_OWNER');
      await this.team.upsert(tx, target.id, role);
      await this.log.insert(tx, {
        actor: user.id,
        action: 'admin.add',
        targetType: 'admin',
        targetId: target.id,
        targetName: dto.email,
        summary: `Role: ${role}`,
      });
      return target.id;
    });
    return view((await this.team.byUser(this.db, userId))!);
  }

  /**
   * Takes someone off the admin team (their app account stays). The last owner
   * stays; nobody removes themselves (the panel never offered it).
   */
  async remove(user: AuthUser, userId: string): Promise<void> {
    await this.db.transaction(async (tx) => {
      const owners = await this.team.lockOwners(tx);
      if (owners.includes(userId) && owners.length <= 1)
        throw Errors.rule('There must always be one owner.', 'LAST_OWNER');
      if (userId === user.id)
        throw Errors.rule(
          "You can't remove yourself from the admin team.",
          'CANNOT_REMOVE_SELF',
        );
      const email = await this.team.emailOf(tx, userId);
      await this.team.remove(tx, userId);
      await this.log.insert(tx, {
        actor: user.id,
        action: 'admin.remove',
        targetType: 'admin',
        targetId: userId,
        targetName: email ?? '',
        summary: 'Removed from the admin panel',
      });
    });
  }
}
