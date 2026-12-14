import { Injectable } from '@nestjs/common';
import { and, desc, eq, notInArray, sql } from 'drizzle-orm';
import type { DbOrTx } from '../../database/database.types.js';
import {
  adminActions,
  billingEvents,
  clubs,
} from '../../database/schema/index.js';
import type { TimeCursor } from './billing.util.js';

export type BillingEventRow = typeof billingEvents.$inferSelect;

export interface NewBillingEvent {
  clubId: string;
  kind: string;
  amountPkr?: number;
  note?: string;
  /** Who did it (legacy default auth.uid()). */
  actor: string | null;
}

/** The billing events a club sees in its own history (payments show from payment_requests). */
const NOT_IN_CLUB_HISTORY = ['payment', 'payment_rejected', 'payment_sent'];

/** billing_events, and the admin log rows they make (legacy trigger admin_actions_from_billing). */
@Injectable()
export class BillingEventsRepository {
  /**
   * Records a billing event. When a platform admin did it, also writes the
   * admin log row in the same transaction (legacy admin_actions_from_billing:
   * action 'billing.<kind>', the club as target, the note and amount as summary).
   */
  async record(
    db: DbOrTx,
    e: NewBillingEvent,
    byPlatformAdmin: boolean,
  ): Promise<BillingEventRow> {
    const [row] = await db
      .insert(billingEvents)
      .values({
        clubId: e.clubId,
        kind: e.kind,
        amountPkr: e.amountPkr ?? 0,
        note: e.note ?? '',
        actor: e.actor,
      })
      .returning();
    if (byPlatformAdmin && e.actor) {
      const [club] = await db
        .select({ name: clubs.name })
        .from(clubs)
        .where(eq(clubs.id, row!.clubId))
        .limit(1);
      const summary = (
        row!.note + (row!.amountPkr > 0 ? ` · PKR ${row!.amountPkr}` : '')
      ).replace(/^ +| +$/g, '');
      await db.insert(adminActions).values({
        actor: e.actor,
        action: `billing.${row!.kind}`,
        targetType: 'club',
        targetId: row!.clubId,
        targetName: club?.name ?? '',
        summary,
      });
    }
    return row!;
  }

  /** Legacy club_billing_history: the newest 100 plan events that aren't payments. */
  async clubHistory(db: DbOrTx, clubId: string) {
    return db
      .select({
        kind: billingEvents.kind,
        amountPkr: billingEvents.amountPkr,
        note: billingEvents.note,
        at: billingEvents.at,
      })
      .from(billingEvents)
      .where(
        and(
          eq(billingEvents.clubId, clubId),
          notInArray(billingEvents.kind, NOT_IN_CLUB_HISTORY),
        ),
      )
      .orderBy(desc(billingEvents.at))
      .limit(100);
  }

  /** Every club's billing events for the admin panel, newest first. */
  async listForAdmin(
    db: DbOrTx,
    filter: { clubId?: string; kind?: string },
    limit: number,
    cursor?: TimeCursor,
  ) {
    return db
      .select({
        id: billingEvents.id,
        clubId: billingEvents.clubId,
        clubName: clubs.name,
        kind: billingEvents.kind,
        amountPkr: billingEvents.amountPkr,
        note: billingEvents.note,
        actor: billingEvents.actor,
        at: billingEvents.at,
        cursorAt: sql<string>`${billingEvents.at}::text`,
      })
      .from(billingEvents)
      .innerJoin(clubs, eq(clubs.id, billingEvents.clubId))
      .where(
        and(
          filter.clubId ? eq(billingEvents.clubId, filter.clubId) : undefined,
          filter.kind ? eq(billingEvents.kind, filter.kind) : undefined,
          cursor
            ? sql`(${billingEvents.at}, ${billingEvents.id}) < (${cursor.at}::timestamptz, ${cursor.id}::uuid)`
            : undefined,
        ),
      )
      .orderBy(desc(billingEvents.at), desc(billingEvents.id))
      .limit(limit + 1);
  }
}
