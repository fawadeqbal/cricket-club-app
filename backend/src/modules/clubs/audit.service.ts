import { Injectable } from '@nestjs/common';
import { InjectDb } from '../../database/database.module.js';
import type { Db, DbOrTx } from '../../database/database.types.js';
import type { Page } from '../../common/http/pagination.js';
import {
  AuditRepository,
  type AuditedTable,
  type RowSnapshot,
} from './audit.repository.js';
import { type AuditEntryView, toAuditEntryView } from './clubs.views.js';
import { decodeIdCursor, toPage } from './paging.js';

/**
 * The club's change log (legacy audit() trigger on club_members and
 * transactions, and the audit_log read policies). Services call it inside
 * their own transaction, right after each write, so a change and its log
 * entry commit together.
 */
@Injectable()
export class AuditService {
  constructor(
    @InjectDb() private readonly db: Db,
    private readonly repo: AuditRepository,
  ) {}

  /** The row as it is now, to keep as `before` of the change that follows. */
  snapshot(
    db: DbOrTx,
    table: AuditedTable,
    id: string,
  ): Promise<RowSnapshot | null> {
    return this.repo.snapshot(db, table, id);
  }

  inserted(
    db: DbOrTx,
    table: AuditedTable,
    id: string,
    actor: string | null,
  ): Promise<void> {
    return this.repo.recordChange(db, table, 'INSERT', id, null, actor);
  }

  updated(
    db: DbOrTx,
    table: AuditedTable,
    before: RowSnapshot,
    actor: string | null,
  ): Promise<void> {
    return this.repo.recordChange(
      db,
      table,
      'UPDATE',
      before.id,
      before,
      actor,
    );
  }

  deleted(
    db: DbOrTx,
    table: AuditedTable,
    before: RowSnapshot,
    actor: string | null,
  ): Promise<void> {
    return this.repo.recordDelete(db, table, before, actor);
  }

  /** Newest first (legacy: owner, admin and treasurer read it; platform admins too). */
  async list(
    clubId: string,
    q: { limit: number; cursor?: string; table?: string; rowId?: string },
  ): Promise<Page<AuditEntryView>> {
    const rows = await this.repo.list(this.db, clubId, {
      limit: q.limit,
      beforeId: decodeIdCursor(q.cursor),
      table: q.table,
      rowId: q.rowId,
    });
    return toPage(
      rows,
      q.limit,
      (r) => ({ id: r.id.toString() }),
      toAuditEntryView,
    );
  }
}
