import { Injectable } from '@nestjs/common';
import { desc, eq, type SQL, sql } from 'drizzle-orm';
import type { DbOrTx } from '../../database/database.types.js';
import {
  adminActions,
  platformAdmins,
  profiles,
  users,
} from '../../database/schema/index.js';
import type { Keyset } from './paging.js';

export interface NewAdminAction {
  /** Who did it (legacy: the column default auth.uid()). */
  actor: string | null;
  action: string;
  targetType?: string;
  targetId?: string;
  targetName?: string;
  summary?: string;
}

export interface AdminActionRow {
  id: bigint;
  actor: string | null;
  actorName: string | null;
  action: string;
  targetType: string;
  targetId: string;
  targetName: string;
  summary: string;
  at: Date;
  cursorAt: string;
}

/** The admin panel's audit trail (public.admin_actions). */
@Injectable()
export class AdminLogRepository {
  /** Writes one row; returns its id. */
  async insert(db: DbOrTx, a: NewAdminAction): Promise<bigint> {
    const [row] = await db
      .insert(adminActions)
      .values({
        actor: a.actor,
        action: a.action,
        targetType: a.targetType ?? '',
        targetId: a.targetId ?? '',
        targetName: a.targetName ?? '',
        // legacy admin_log: left(coalesce(p_summary, ''), 500), in characters
        summary: [...(a.summary ?? '')].slice(0, 500).join(''),
      })
      .returning({ id: adminActions.id });
    return row!.id;
  }

  /** Newest first, `limit` rows after the cursor. */
  list(db: DbOrTx, limit: number, after?: Keyset): Promise<AdminActionRow[]> {
    return this.select(
      db,
      after
        ? sql`(${adminActions.at}, ${adminActions.id}) < (${after.at}::timestamptz, ${after.id}::bigint)`
        : undefined,
    )
      .orderBy(desc(adminActions.at), desc(adminActions.id))
      .limit(limit);
  }

  async byId(db: DbOrTx, id: bigint): Promise<AdminActionRow | undefined> {
    const [row] = await this.select(db, eq(adminActions.id, id)).limit(1);
    return row;
  }

  /**
   * The actor's name comes from the current admin team, as the panel showed
   * it (someone no longer on the team is a "Former admin").
   */
  private select(db: DbOrTx, where: SQL | undefined) {
    return db
      .select({
        id: adminActions.id,
        actor: adminActions.actor,
        actorName: sql<
          string | null
        >`case when ${platformAdmins.userId} is not null then coalesce(nullif(${profiles.name}, ''), split_part(${users.email}::text, '@', 1)) end`,
        action: adminActions.action,
        targetType: adminActions.targetType,
        targetId: adminActions.targetId,
        targetName: adminActions.targetName,
        summary: adminActions.summary,
        at: adminActions.at,
        cursorAt: sql<string>`${adminActions.at}::text`,
      })
      .from(adminActions)
      .leftJoin(platformAdmins, eq(platformAdmins.userId, adminActions.actor))
      .leftJoin(users, eq(users.id, platformAdmins.userId))
      .leftJoin(profiles, eq(profiles.id, platformAdmins.userId))
      .where(where);
  }
}
