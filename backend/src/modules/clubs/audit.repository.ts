import { Injectable } from '@nestjs/common';
import { and, desc, eq, lt } from 'drizzle-orm';
import { sql } from 'drizzle-orm';
import type { DbOrTx } from '../../database/database.types.js';
import { auditLog } from '../../database/schema/index.js';
import type { AuditRow } from './clubs.views.js';

/** The tables whose changes the legacy audit() trigger recorded. */
export type AuditedTable = 'club_members' | 'transactions';

/** A row as the database's to_jsonb(row) gives it (snake_case keys). */
export type RowSnapshot = Record<string, unknown> & {
  id: string;
  club_id: string;
};

@Injectable()
export class AuditRepository {
  /** The row as to_jsonb(row), the shape the legacy trigger stored. */
  async snapshot(
    db: DbOrTx,
    table: AuditedTable,
    id: string,
  ): Promise<RowSnapshot | null> {
    const r = await db.execute<{ row: RowSnapshot }>(
      sql`select to_jsonb(t) as row from ${sql.identifier(table)} as t where t.id = ${id}`,
    );
    return r.rows[0]?.row ?? null;
  }

  /** Snapshots of several rows, locked for the update that follows. */
  async snapshotsWhere(
    db: DbOrTx,
    table: AuditedTable,
    column: 'member_id' | 'supporter_id' | 'fund_goal_id',
    value: string,
  ): Promise<RowSnapshot[]> {
    const r = await db.execute<{ row: RowSnapshot }>(
      sql`select to_jsonb(t) as row from ${sql.identifier(table)} as t
          where ${sql.identifier(column)} = ${value} order by t.id for update`,
    );
    return r.rows.map((x) => x.row);
  }

  /**
   * An INSERT or UPDATE entry, taking `after` from the row as it is now
   * (legacy audit(): before = old row on UPDATE, after = new row).
   */
  async recordChange(
    db: DbOrTx,
    table: AuditedTable,
    action: 'INSERT' | 'UPDATE',
    id: string,
    before: RowSnapshot | null,
    actor: string | null,
  ): Promise<void> {
    await db.execute(
      sql`insert into audit_log (club_id, table_name, row_id, action, before, after, actor)
          select t.club_id, ${table}, t.id, ${action},
                 ${before === null ? null : JSON.stringify(before)}::jsonb, to_jsonb(t), ${actor}::uuid
            from ${sql.identifier(table)} as t where t.id = ${id}`,
    );
  }

  /** A DELETE entry with the row as it was. */
  async recordDelete(
    db: DbOrTx,
    table: AuditedTable,
    before: RowSnapshot,
    actor: string | null,
  ): Promise<void> {
    await db.insert(auditLog).values({
      clubId: before.club_id,
      tableName: table,
      rowId: before.id,
      action: 'DELETE',
      before,
      after: null,
      actor,
    });
  }

  /** The club's entries, newest first. */
  async list(
    db: DbOrTx,
    clubId: string,
    opts: {
      limit: number;
      beforeId?: string;
      table?: string;
      rowId?: string;
    },
  ): Promise<AuditRow[]> {
    return db
      .select()
      .from(auditLog)
      .where(
        and(
          eq(auditLog.clubId, clubId),
          opts.beforeId ? lt(auditLog.id, BigInt(opts.beforeId)) : undefined,
          opts.table ? eq(auditLog.tableName, opts.table) : undefined,
          opts.rowId ? eq(auditLog.rowId, opts.rowId) : undefined,
        ),
      )
      .orderBy(desc(auditLog.id))
      .limit(opts.limit + 1);
  }
}
