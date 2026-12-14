import { Injectable } from '@nestjs/common';
import { and, asc, desc, eq, inArray, ne, notInArray, sql } from 'drizzle-orm';
import { InjectDb } from '../../database/database.module.js';
import type { Db } from '../../database/database.types.js';
import {
  matches,
  notifyLiveSent,
  notifyMatchFollows,
} from '../../database/schema/index.js';

/** A JSON value as jsonb, or SQL NULL for none. */
const jsonb = (v: unknown) =>
  v === null || v === undefined ? sql`null` : sql`${JSON.stringify(v)}::jsonb`;

export interface Follower {
  token: string;
  platform: string;
}

/**
 * Queries for live match follows (notify_private.match_follows) and what each
 * followed match last sent (notify_private.live_sent).
 */
@Injectable()
export class LiveFollowRepository {
  constructor(@InjectDb() private readonly db: Db) {}

  /** The match with this short code (the oldest, if two ever share one). */
  async matchByCode(code: string) {
    const [m] = await this.db
      .select({
        id: matches.id,
        status: matches.status,
        isPublic: matches.isPublic,
        shortId: matches.shortId,
      })
      .from(matches)
      .where(eq(matches.shortId, code))
      .orderBy(asc(matches.createdAt))
      .limit(1);
    return m;
  }

  async followerCount(matchId: string): Promise<number> {
    const [r] = await this.db
      .select({ n: sql<number>`count(*)::int` })
      .from(notifyMatchFollows)
      .where(eq(notifyMatchFollows.matchId, matchId));
    return r?.n ?? 0;
  }

  async hasFollowers(matchId: string): Promise<boolean> {
    const [r] = await this.db
      .select({ one: sql<number>`1` })
      .from(notifyMatchFollows)
      .where(eq(notifyMatchFollows.matchId, matchId))
      .limit(1);
    return !!r;
  }

  /**
   * Follows `matchId` with this token: keeps at most 9 other matches for the
   * token (the newest), then adds or refreshes this one (legacy follow_match).
   */
  async follow(
    matchId: string,
    token: string,
    platform: string,
    userId: string | null,
  ): Promise<void> {
    await this.db.transaction(async (tx) => {
      const keep = tx
        .select({ matchId: notifyMatchFollows.matchId })
        .from(notifyMatchFollows)
        .where(
          and(
            eq(notifyMatchFollows.token, token),
            ne(notifyMatchFollows.matchId, matchId),
          ),
        )
        .orderBy(desc(notifyMatchFollows.createdAt))
        .limit(9);
      await tx
        .delete(notifyMatchFollows)
        .where(
          and(
            eq(notifyMatchFollows.token, token),
            ne(notifyMatchFollows.matchId, matchId),
            notInArray(notifyMatchFollows.matchId, keep),
          ),
        );
      await tx
        .insert(notifyMatchFollows)
        .values({
          matchId,
          token,
          platform,
          userId,
          createdAt: sql`clock_timestamp()`,
        })
        .onConflictDoUpdate({
          target: [notifyMatchFollows.matchId, notifyMatchFollows.token],
          set: {
            createdAt: sql`clock_timestamp()`,
            userId: sql`coalesce(excluded.user_id, ${notifyMatchFollows.userId})`,
          },
        });
    });
  }

  /** Legacy unfollow_match. */
  async unfollow(code: string, token: string): Promise<number> {
    const rows = await this.db
      .delete(notifyMatchFollows)
      .where(
        and(
          eq(notifyMatchFollows.token, token),
          inArray(
            notifyMatchFollows.matchId,
            this.db
              .select({ id: matches.id })
              .from(matches)
              .where(eq(matches.shortId, code)),
          ),
        ),
      )
      .returning({ matchId: notifyMatchFollows.matchId });
    return rows.length;
  }

  /** Short codes this token follows, newest first (legacy match_following). */
  async following(token: string): Promise<string[]> {
    const rows = await this.db
      .select({ code: matches.shortId })
      .from(notifyMatchFollows)
      .innerJoin(matches, eq(matches.id, notifyMatchFollows.matchId))
      .where(eq(notifyMatchFollows.token, token))
      .orderBy(desc(notifyMatchFollows.createdAt));
    return rows.map((r) => r.code ?? '');
  }

  followers(matchId: string): Promise<Follower[]> {
    return this.db
      .select({
        token: notifyMatchFollows.token,
        platform: notifyMatchFollows.platform,
      })
      .from(notifyMatchFollows)
      .where(eq(notifyMatchFollows.matchId, matchId));
  }

  /** Followers whose phone or browser is gone (legacy live_drop_tokens). */
  async dropTokens(tokens: string[]): Promise<void> {
    if (!tokens.length) return;
    await this.db
      .delete(notifyMatchFollows)
      .where(inArray(notifyMatchFollows.token, tokens));
  }

  /** What followers last saw, with the database's view of how long ago. */
  async lastSent(matchId: string) {
    const [r] = await this.db
      .select({
        card: notifyLiveSent.card,
        pending: notifyLiveSent.pending,
        within3s: sql<boolean>`${notifyLiveSent.at} > now() - interval '3 seconds'`,
        within10m: sql<boolean>`${notifyLiveSent.at} > now() - interval '10 minutes'`,
      })
      .from(notifyLiveSent)
      .where(eq(notifyLiveSent.matchId, matchId))
      .limit(1);
    return r;
  }

  /** A quiet update held back: the catch-up job sends it (legacy on_match_card). */
  async markPending(matchId: string, previousCard: unknown): Promise<void> {
    await this.db
      .update(notifyLiveSent)
      .set({
        pending: true,
        card: sql`coalesce(${notifyLiveSent.card}, ${jsonb(previousCard)})`,
      })
      .where(eq(notifyLiveSent.matchId, matchId));
  }

  /** Notes a send: when, and the card followers now see (legacy live_send). */
  async noteSent(matchId: string, card: unknown): Promise<void> {
    const value = jsonb(card);
    await this.db
      .insert(notifyLiveSent)
      .values({ matchId, at: sql`now()`, pending: false, card: value })
      .onConflictDoUpdate({
        target: notifyLiveSent.matchId,
        set: { at: sql`now()`, pending: false, card: value },
      });
  }

  async clearPending(matchId: string): Promise<void> {
    await this.db
      .update(notifyLiveSent)
      .set({ pending: false })
      .where(eq(notifyLiveSent.matchId, matchId));
  }

  /** The match is over: forget its followers and what was sent. */
  async dropMatch(matchId: string): Promise<void> {
    await this.db
      .delete(notifyMatchFollows)
      .where(eq(notifyMatchFollows.matchId, matchId));
    await this.db
      .delete(notifyLiveSent)
      .where(eq(notifyLiveSent.matchId, matchId));
  }

  /** Matches owing an update whose 3-second gap is over (legacy live_flush). */
  async pendingDue(): Promise<string[]> {
    const rows = await this.db
      .select({ matchId: notifyLiveSent.matchId })
      .from(notifyLiveSent)
      .where(
        and(
          eq(notifyLiveSent.pending, true),
          sql`${notifyLiveSent.at} <= now() - interval '3 seconds'`,
        ),
      )
      .orderBy(asc(notifyLiveSent.at));
    return rows.map((r) => r.matchId);
  }

  /** One pending match with its current card, if still due. */
  async pendingRow(matchId: string) {
    const [r] = await this.db
      .select({
        matchId: notifyLiveSent.matchId,
        card: notifyLiveSent.card,
        publicCard: matches.publicCard,
        shortId: matches.shortId,
        isPublic: matches.isPublic,
      })
      .from(notifyLiveSent)
      .innerJoin(matches, eq(matches.id, notifyLiveSent.matchId))
      .where(
        and(
          eq(notifyLiveSent.matchId, matchId),
          eq(notifyLiveSent.pending, true),
          sql`${notifyLiveSent.at} <= now() - interval '3 seconds'`,
        ),
      )
      .limit(1);
    return r;
  }

  /** Follows of matches that never finished go after three days. */
  async cleanup(): Promise<number> {
    const rows = await this.db
      .delete(notifyMatchFollows)
      .where(sql`${notifyMatchFollows.createdAt} < now() - interval '3 days'`)
      .returning({ matchId: notifyMatchFollows.matchId });
    return rows.length;
  }
}
