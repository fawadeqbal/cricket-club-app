import { Injectable } from '@nestjs/common';
import { eq, sql } from 'drizzle-orm';
import type { DbOrTx } from '../../database/database.types.js';
import { integrationSettings } from '../../database/schema/index.js';

export type IntegrationKind = 'email' | 'push' | 'facebook';
export const INTEGRATION_KINDS: readonly IntegrationKind[] = [
  'email',
  'push',
  'facebook',
];

export interface IntegrationRow {
  key: string;
  /** Sealed (secret-box.ts). */
  value: string;
  updatedAt: Date;
}

/** integrations_private.settings: one sealed row per service the owner set. */
@Injectable()
export class IntegrationsRepository {
  all(db: DbOrTx): Promise<IntegrationRow[]> {
    return db
      .select({
        key: integrationSettings.key,
        value: integrationSettings.value,
        updatedAt: integrationSettings.updatedAt,
      })
      .from(integrationSettings);
  }

  async put(
    db: DbOrTx,
    kind: IntegrationKind,
    value: string,
    by: string,
  ): Promise<void> {
    await db
      .insert(integrationSettings)
      .values({ key: kind, value, updatedBy: by })
      .onConflictDoUpdate({
        target: integrationSettings.key,
        set: { value, updatedBy: by, updatedAt: sql`now()` },
      });
  }

  /** True when there was a row. */
  async remove(db: DbOrTx, kind: IntegrationKind): Promise<boolean> {
    const gone = await db
      .delete(integrationSettings)
      .where(eq(integrationSettings.key, kind))
      .returning({ key: integrationSettings.key });
    return gone.length > 0;
  }
}
