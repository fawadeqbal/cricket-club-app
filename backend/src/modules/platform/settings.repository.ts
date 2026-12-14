import { Injectable } from '@nestjs/common';
import { asc, eq, sql } from 'drizzle-orm';
import type { DbOrTx } from '../../database/database.types.js';
import { appSettings, plans } from '../../database/schema/index.js';

export type AppSettingsRow = typeof appSettings.$inferSelect;
export type AppSettingsChange = Partial<
  Omit<typeof appSettings.$inferInsert, 'id' | 'updatedAt' | 'updatedBy'>
>;

/** app_settings: one row (id 1) the panel edits and the app and websites read. */
@Injectable()
export class SettingsRepository {
  /** The row; made with its defaults if a fresh database lacks it. */
  async get(db: DbOrTx): Promise<AppSettingsRow> {
    const [row] = await db
      .select()
      .from(appSettings)
      .where(eq(appSettings.id, 1))
      .limit(1);
    if (row) return row;
    await db.insert(appSettings).values({ id: 1 }).onConflictDoNothing();
    const [made] = await db
      .select()
      .from(appSettings)
      .where(eq(appSettings.id, 1));
    return made!;
  }

  /** Changes what is given and stamps who and when (legacy trigger app_settings_touch). */
  async update(
    db: DbOrTx,
    change: AppSettingsChange,
    by: string,
  ): Promise<AppSettingsRow> {
    const set = { ...change, updatedBy: by, updatedAt: sql`now()` };
    const [row] = await db
      .insert(appSettings)
      .values({ id: 1, ...set })
      .onConflictDoUpdate({ target: appSettings.id, set })
      .returning();
    return row!;
  }

  /** The plan catalogue (billing area's table), cheapest first. */
  plans(db: DbOrTx) {
    return db
      .select()
      .from(plans)
      .orderBy(asc(plans.priceMonthPkr), asc(plans.id));
  }
}
