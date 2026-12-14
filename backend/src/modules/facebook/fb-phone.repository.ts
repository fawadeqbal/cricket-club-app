import { Injectable } from '@nestjs/common';
import { and, asc, desc, eq, isNull, sql } from 'drizzle-orm';
import { InjectDb } from '../../database/database.module.js';
import type { Db } from '../../database/database.types.js';
import { fbPhoneLives } from '../../database/schema/index.js';

export type PhoneLiveRow = typeof fbPhoneLives.$inferSelect;

/** The live videos phones stream straight to Facebook (fb_private.phone_lives). */
@Injectable()
export class FbPhoneRepository {
  constructor(@InjectDb() private readonly db: Db) {}

  async find(liveId: string, clubId?: string): Promise<PhoneLiveRow | null> {
    const [row] = await this.db
      .select()
      .from(fbPhoneLives)
      .where(
        and(
          eq(fbPhoneLives.liveId, liveId),
          clubId ? eq(fbPhoneLives.clubId, clubId) : undefined,
        ),
      )
      .limit(1);
    return row ?? null;
  }

  /** The phone's open video for this match on this page or profile, newest first. */
  async openForMatch(
    clubId: string,
    matchId: string,
    pageId: string,
  ): Promise<PhoneLiveRow | null> {
    const [row] = await this.db
      .select()
      .from(fbPhoneLives)
      .where(
        and(
          eq(fbPhoneLives.clubId, clubId),
          eq(fbPhoneLives.matchId, matchId),
          eq(fbPhoneLives.pageId, pageId),
          isNull(fbPhoneLives.endedAt),
        ),
      )
      .orderBy(desc(fbPhoneLives.createdAt))
      .limit(1);
    return row ?? null;
  }

  async insert(row: {
    liveId: string;
    clubId: string;
    destinationId: string;
    pageId: string;
    matchId: string | null;
    userId: string;
    streamUrl: string;
  }): Promise<void> {
    await this.db.insert(fbPhoneLives).values(row).onConflictDoNothing();
  }

  /** The phone carries on the same video: a new address if Facebook gave one. */
  async resume(liveId: string, streamUrl: string | null): Promise<void> {
    await this.db
      .update(fbPhoneLives)
      .set({
        streamUrl: sql`coalesce(${streamUrl}::text, stream_url)`,
        seenAt: sql`now()`,
        away: false,
      })
      .where(eq(fbPhoneLives.liveId, liveId));
  }

  /** Ended here (by the phone, Facebook or the sweep); the open row only, unless `any`. */
  async end(
    liveId: string,
    note: string,
    any = false,
  ): Promise<PhoneLiveRow | null> {
    const [row] = await this.db
      .update(fbPhoneLives)
      .set({ endedAt: sql`now()`, note })
      .where(
        and(
          eq(fbPhoneLives.liveId, liveId),
          any ? undefined : isNull(fbPhoneLives.endedAt),
        ),
      )
      .returning();
    return row ?? null;
  }

  /** fb_phone_seen (the older one): only notes the time. */
  async seen(liveId: string): Promise<PhoneLiveRow | null> {
    const [row] = await this.db
      .update(fbPhoneLives)
      .set({ seenAt: sql`now()` })
      .where(and(eq(fbPhoneLives.liveId, liveId), isNull(fbPhoneLives.endedAt)))
      .returning();
    return row ?? null;
  }

  /** fb_phone_seen with away: an app that says away (true or false) hands the live over when it goes quiet. */
  async seenAway(
    liveId: string,
    away: boolean | null,
    overlay: unknown,
  ): Promise<PhoneLiveRow | null> {
    const [row] = await this.db
      .update(fbPhoneLives)
      .set({
        seenAt: sql`now()`,
        away: away ?? false,
        handsOver: away === null ? sql`hands_over` : true,
        overlay:
          overlay === undefined || overlay === null
            ? sql`overlay`
            : sql`${JSON.stringify(overlay)}::jsonb`,
      })
      .where(and(eq(fbPhoneLives.liveId, liveId), isNull(fbPhoneLives.endedAt)))
      .returning();
    return row ?? null;
  }

  /** fb_phone_mode: the scorer's choice (auto | score). */
  async setMode(
    liveId: string,
    mode: string,
    overlay: unknown,
  ): Promise<PhoneLiveRow | null> {
    const [row] = await this.db
      .update(fbPhoneLives)
      .set({
        mode,
        seenAt: sql`now()`,
        away: false,
        handsOver: true,
        overlay:
          overlay === undefined || overlay === null
            ? sql`overlay`
            : sql`${JSON.stringify(overlay)}::jsonb`,
      })
      .where(and(eq(fbPhoneLives.liveId, liveId), isNull(fbPhoneLives.endedAt)))
      .returning();
    return row ?? null;
  }

  /**
   * The phone lives the relay sends the score screen to now: while the
   * scorer has the camera off, or (for apps that hand over) while the app is
   * away or quiet for 20 s. Made in the last 12 hours, oldest first.
   */
  async standInCandidates(): Promise<PhoneLiveRow[]> {
    return this.db
      .select()
      .from(fbPhoneLives)
      .where(
        and(
          isNull(fbPhoneLives.endedAt),
          sql`${fbPhoneLives.streamUrl} is not null`,
          sql`${fbPhoneLives.createdAt} > now() - interval '12 hours'`,
          sql`${fbPhoneLives.seenAt} is not null`,
          sql`(${fbPhoneLives.mode} = 'score' or (${fbPhoneLives.handsOver}
               and (${fbPhoneLives.away} or ${fbPhoneLives.seenAt} < now() - interval '20 seconds')))`,
        ),
      )
      .orderBy(asc(fbPhoneLives.createdAt));
  }

  /** studio_stand_in_report: what the relay is doing for a phone live. */
  async standInReport(
    liveId: string,
    state: string,
    note: string | null,
  ): Promise<void> {
    await this.db
      .update(fbPhoneLives)
      .set({
        standInState: state,
        standInAt: sql`now()`,
        note:
          state === 'retrying' && note
            ? sql`left(${'Relay: ' + note}::text, 200)`
            : sql`note`,
      })
      .where(eq(fbPhoneLives.liveId, liveId));
  }

  /** Phone videos nothing was sent to for a while: 5 minutes when never seen, else 30 (sweep_lives). */
  async stale(limit: number): Promise<string[]> {
    const rows = await this.db
      .select({ liveId: fbPhoneLives.liveId })
      .from(fbPhoneLives)
      .where(
        and(
          isNull(fbPhoneLives.endedAt),
          sql`((${fbPhoneLives.seenAt} is null and ${fbPhoneLives.createdAt} < now() - interval '5 minutes')
               or ${fbPhoneLives.seenAt} < now() - interval '30 minutes')`,
        ),
      )
      .orderBy(asc(fbPhoneLives.createdAt))
      .limit(limit);
    return rows.map((r) => r.liveId);
  }
}
