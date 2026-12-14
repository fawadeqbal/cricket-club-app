import { Injectable } from '@nestjs/common';
import type { DbOrTx } from '../../database/database.types.js';
import { adminActions } from '../../database/schema/index.js';

/**
 * The admin panel's audit trail (platform's admin_actions table). Written
 * here because legacy admin_stop_stream wrote it in the same call.
 */
@Injectable()
export class AdminActionsRepository {
  async log(
    db: DbOrTx,
    entry: {
      actor: string;
      action: string;
      targetType: string;
      targetId: string;
      targetName: string;
      summary: string;
    },
  ): Promise<void> {
    await db.insert(adminActions).values({
      ...entry,
      summary: entry.summary.slice(0, 500),
    });
  }
}
