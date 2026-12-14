import { Injectable } from '@nestjs/common';
import type { Page, PageQuery } from '../../common/http/pagination.js';
import { InjectDb } from '../../database/database.module.js';
import type { Db } from '../../database/database.types.js';
import type { AuthUser } from '../access/auth-user.js';
import {
  type AdminActionRow,
  AdminLogRepository,
} from './admin-log.repository.js';
import type { LogActionDto } from './dto/admin-log.dto.js';
import { BIGINT_ID, readKeyset, toPage } from './paging.js';

/** One row of the panel's Audit log. */
export interface AdminActionView {
  id: string;
  /** The admin's user id; null once that account was deleted. */
  actor: string | null;
  /** Their name while they are on the admin team; null shows as "Former admin". */
  actorName: string | null;
  action: string;
  targetType: string;
  targetId: string;
  targetName: string;
  summary: string;
  at: Date;
}

const view = (r: AdminActionRow): AdminActionView => ({
  id: String(r.id),
  actor: r.actor,
  actorName: r.actorName,
  action: r.action,
  targetType: r.targetType,
  targetId: r.targetId,
  targetName: r.targetName,
  summary: r.summary,
  at: r.at,
});

/**
 * Who did what in the admin panel. Ports admin_log() and the
 * "admins read admin actions" policy (supabase/migrations/20261231000000_admin_panel.sql).
 */
@Injectable()
export class AdminLogService {
  constructor(
    @InjectDb() private readonly db: Db,
    private readonly log: AdminLogRepository,
  ) {}

  /** Newest first (legacy: `admin_actions` ordered by `at desc`). */
  async list(q: PageQuery): Promise<Page<AdminActionView>> {
    const after = readKeyset(q.cursor, BIGINT_ID);
    const rows = await this.log.list(this.db, q.limit + 1, after);
    return toPage(
      rows,
      q.limit,
      (r) => ({ at: r.cursorAt, id: String(r.id) }),
      view,
    );
  }

  /** legacy admin_log(): the panel records its direct edits here, as the signed-in admin. */
  async record(user: AuthUser, dto: LogActionDto): Promise<AdminActionView> {
    const id = await this.log.insert(this.db, {
      actor: user.id,
      action: dto.action,
      targetType: dto.targetType ?? '',
      targetId: dto.targetId ?? '',
      targetName: dto.targetName ?? '',
      summary: dto.summary ?? '',
    });
    return view((await this.log.byId(this.db, id))!);
  }
}
