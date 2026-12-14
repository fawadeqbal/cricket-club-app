import { Injectable } from '@nestjs/common';
import { asc, eq, type SQL, sql } from 'drizzle-orm';
import type { DbOrTx } from '../../database/database.types.js';
import {
  platformAdmins,
  profiles,
  users,
} from '../../database/schema/index.js';

export interface AdminRow {
  userId: string;
  email: string | null;
  name: string | null;
  role: string;
  createdAt: Date;
  lastSignInAt: Date | null;
}

/** platform_admins: the people who can open the admin panel. */
@Injectable()
export class AdminTeamRepository {
  /** legacy admin_team(): oldest first, named by profile or by the e-mail's first part. */
  list(db: DbOrTx): Promise<AdminRow[]> {
    return this.select(db).orderBy(
      asc(platformAdmins.createdAt),
      asc(platformAdmins.userId),
    );
  }

  async byUser(db: DbOrTx, userId: string): Promise<AdminRow | undefined> {
    const [row] = await this.select(db, eq(platformAdmins.userId, userId));
    return row;
  }

  /** The account with this e-mail, any case, spaces trimmed. */
  async userByEmail(
    db: DbOrTx,
    email: string,
  ): Promise<{ id: string } | undefined> {
    const [row] = await db
      .select({ id: users.id })
      .from(users)
      .where(sql`lower(${users.email}) = lower(trim(${email}))`)
      .limit(1);
    return row;
  }

  async emailOf(db: DbOrTx, userId: string): Promise<string | null> {
    const [row] = await db
      .select({ email: users.email })
      .from(users)
      .where(eq(users.id, userId))
      .limit(1);
    return row?.email ?? null;
  }

  /**
   * Every owner row, locked until the transaction ends, so two owners can't
   * demote or remove each other at the same moment and leave none.
   */
  async lockOwners(db: DbOrTx): Promise<string[]> {
    const rows = await db
      .select({ userId: platformAdmins.userId })
      .from(platformAdmins)
      .where(eq(platformAdmins.role, 'owner'))
      .for('update');
    return rows.map((r) => r.userId);
  }

  async upsert(db: DbOrTx, userId: string, role: string): Promise<void> {
    await db
      .insert(platformAdmins)
      .values({ userId, role })
      .onConflictDoUpdate({ target: platformAdmins.userId, set: { role } });
  }

  async remove(db: DbOrTx, userId: string): Promise<void> {
    await db.delete(platformAdmins).where(eq(platformAdmins.userId, userId));
  }

  private select(db: DbOrTx, where?: SQL) {
    return db
      .select({
        userId: platformAdmins.userId,
        email: users.email,
        name: sql<
          string | null
        >`coalesce(nullif(${profiles.name}, ''), split_part(${users.email}::text, '@', 1))`,
        role: platformAdmins.role,
        createdAt: platformAdmins.createdAt,
        lastSignInAt: users.lastSignInAt,
      })
      .from(platformAdmins)
      .innerJoin(users, eq(users.id, platformAdmins.userId))
      .leftJoin(profiles, eq(profiles.id, platformAdmins.userId))
      .where(where)
      .$dynamic();
  }
}
