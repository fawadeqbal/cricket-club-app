import { Injectable } from '@nestjs/common';
import {
  and,
  desc,
  eq,
  inArray,
  isNotNull,
  isNull,
  sql,
  type SQL,
} from 'drizzle-orm';
import { InjectDb } from '../../database/database.module.js';
import type { Db, DbOrTx } from '../../database/database.types.js';
import {
  notificationPrefs,
  notifications,
  notifyConfig,
  pushTokens,
} from '../../database/schema/index.js';

export type NotificationRow = typeof notifications.$inferSelect;
export type PrefsRow = typeof notificationPrefs.$inferSelect;
export type PushTokenRow = typeof pushTokens.$inferSelect;

/** Exact (microsecond) position of a row in the inbox, for cursors. */
const cursorAt = sql<string>`to_char(${notifications.createdAt} at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"')`;

/**
 * Queries for the inbox (notifications), the phones (push_tokens), what buzzes
 * (notification_prefs) and the web push key pair (notify_private.config).
 * Every inbox query is scoped by the person, as the RLS policies were.
 */
@Injectable()
export class NotificationsRepository {
  constructor(@InjectDb() private readonly db: Db) {}

  // ------------------------------------------------------------- inbox

  /** Newest first, after the cursor position. */
  page(
    userId: string,
    limit: number,
    after?: { at: string; id: string },
  ): Promise<(NotificationRow & { cursorAt: string })[]> {
    return this.db
      .select({
        id: notifications.id,
        userId: notifications.userId,
        clubId: notifications.clubId,
        kind: notifications.kind,
        title: notifications.title,
        body: notifications.body,
        link: notifications.link,
        data: notifications.data,
        readAt: notifications.readAt,
        pushedAt: notifications.pushedAt,
        createdAt: notifications.createdAt,
        cursorAt,
      })
      .from(notifications)
      .where(
        and(
          eq(notifications.userId, userId),
          after
            ? sql`(${notifications.createdAt}, ${notifications.id}) < (${after.at}::timestamptz, ${after.id}::uuid)`
            : undefined,
        ),
      )
      .orderBy(desc(notifications.createdAt), desc(notifications.id))
      .limit(limit);
  }

  async unreadCount(userId: string): Promise<number> {
    const [r] = await this.db
      .select({ n: sql<number>`count(*)::int` })
      .from(notifications)
      .where(
        and(eq(notifications.userId, userId), isNull(notifications.readAt)),
      );
    return r?.n ?? 0;
  }

  /** Unread counts of several people (the badge on their phones). */
  async unreadCounts(userIds: string[]): Promise<Map<string, number>> {
    if (!userIds.length) return new Map();
    const rows = await this.db
      .select({
        userId: notifications.userId,
        n: sql<number>`count(*)::int`,
      })
      .from(notifications)
      .where(
        and(
          inArray(notifications.userId, userIds),
          isNull(notifications.readAt),
        ),
      )
      .groupBy(notifications.userId);
    return new Map(rows.map((r) => [r.userId, r.n]));
  }

  /** Marks unread rows read: these ids, or all of them (null). Legacy mark_notifications_read. */
  async markRead(userId: string, ids: string[] | null): Promise<number> {
    if (ids && !ids.length) return 0;
    const rows = await this.db
      .update(notifications)
      .set({ readAt: sql`now()` })
      .where(
        and(
          eq(notifications.userId, userId),
          isNull(notifications.readAt),
          ids ? inArray(notifications.id, ids) : undefined,
        ),
      )
      .returning({ id: notifications.id });
    return rows.length;
  }

  /** Makes read rows unread again (the app's "Mark as unread"). */
  async markUnread(userId: string, ids: string[]): Promise<number> {
    if (!ids.length) return 0;
    const rows = await this.db
      .update(notifications)
      .set({ readAt: null })
      .where(
        and(
          eq(notifications.userId, userId),
          isNotNull(notifications.readAt),
          inArray(notifications.id, ids),
        ),
      )
      .returning({ id: notifications.id });
    return rows.length;
  }

  async remove(userId: string, id: string): Promise<boolean> {
    const rows = await this.db
      .delete(notifications)
      .where(and(eq(notifications.id, id), eq(notifications.userId, userId)))
      .returning({ id: notifications.id });
    return rows.length > 0;
  }

  byIds(ids: string[]): Promise<NotificationRow[]> {
    if (!ids.length) return Promise.resolve([]);
    return this.db
      .select()
      .from(notifications)
      .where(inArray(notifications.id, ids));
  }

  /** The rows not yet pushed (push-send skipped rows with pushed_at). */
  unpushed(ids: string[]): Promise<NotificationRow[]> {
    if (!ids.length) return Promise.resolve([]);
    return this.db
      .select()
      .from(notifications)
      .where(
        and(inArray(notifications.id, ids), isNull(notifications.pushedAt)),
      );
  }

  async setPushed(ids: string[], at: Date): Promise<void> {
    if (!ids.length) return;
    await this.db
      .update(notifications)
      .set({ pushedAt: at })
      .where(inArray(notifications.id, ids));
  }

  // ------------------------------------------------------------- prefs

  async prefs(userId: string): Promise<PrefsRow | undefined> {
    const [r] = await this.db
      .select()
      .from(notificationPrefs)
      .where(eq(notificationPrefs.userId, userId))
      .limit(1);
    return r;
  }

  prefsFor(userIds: string[]): Promise<PrefsRow[]> {
    if (!userIds.length) return Promise.resolve([]);
    return this.db
      .select()
      .from(notificationPrefs)
      .where(inArray(notificationPrefs.userId, userIds));
  }

  /** Insert or update; fields left out keep their value (or the default). */
  async savePrefs(
    userId: string,
    values: Partial<
      Pick<PrefsRow, 'muted' | 'quiet' | 'quietFrom' | 'quietTo'>
    >,
  ): Promise<PrefsRow> {
    const [r] = await this.db
      .insert(notificationPrefs)
      .values({ userId, ...values, updatedAt: new Date() })
      .onConflictDoUpdate({
        target: notificationPrefs.userId,
        set: { ...values, updatedAt: new Date() },
      })
      .returning();
    return r!;
  }

  // ------------------------------------------------------------ tokens

  /** A token moves with whoever signed in last on that phone (legacy register_push_token). */
  async registerToken(
    userId: string,
    token: string,
    device: string,
  ): Promise<PushTokenRow> {
    const now = new Date();
    const [r] = await this.db
      .insert(pushTokens)
      .values({ token, userId, device, updatedAt: now })
      .onConflictDoUpdate({
        target: pushTokens.token,
        set: { userId, device, updatedAt: now },
      })
      .returning();
    return r!;
  }

  async unregisterToken(userId: string, token: string): Promise<number> {
    const rows = await this.db
      .delete(pushTokens)
      .where(and(eq(pushTokens.token, token), eq(pushTokens.userId, userId)))
      .returning({ token: pushTokens.token });
    return rows.length;
  }

  tokensOf(userId: string): Promise<PushTokenRow[]> {
    return this.db
      .select()
      .from(pushTokens)
      .where(eq(pushTokens.userId, userId))
      .orderBy(desc(pushTokens.updatedAt));
  }

  tokensFor(userIds: string[]): Promise<PushTokenRow[]> {
    if (!userIds.length) return Promise.resolve([]);
    return this.db
      .select()
      .from(pushTokens)
      .where(inArray(pushTokens.userId, userIds));
  }

  /** Phones Firebase says are gone. */
  async deleteTokens(tokens: string[]): Promise<void> {
    if (!tokens.length) return;
    await this.db.delete(pushTokens).where(inArray(pushTokens.token, tokens));
  }

  // -------------------------------------------------------------- VAPID

  /** The saved web push key pair (legacy push_vapid). */
  async vapidPair(
    db: DbOrTx = this.db,
  ): Promise<{ publicKey: string | null; privateKey: string | null }> {
    const [r] = await db
      .select({
        publicKey: sql<string | null>`nullif(${notifyConfig.vapidPublic}, '')`,
        privateKey: sql<
          string | null
        >`nullif(${notifyConfig.vapidPrivate}, '')`,
      })
      .from(notifyConfig)
      .where(eq(notifyConfig.id, 1))
      .limit(1);
    return r ?? { publicKey: null, privateKey: null };
  }

  /**
   * Saves a key pair unless one is saved already, so two instances starting at
   * once agree on the first (legacy push_vapid_set). Returns the saved pair.
   */
  async saveVapidPairIfNone(
    publicKey: string,
    privateKey: string,
  ): Promise<{ publicKey: string | null; privateKey: string | null }> {
    await this.db
      .insert(notifyConfig)
      .values({ id: 1 })
      .onConflictDoNothing({ target: notifyConfig.id });
    const keep: SQL[] = [
      eq(notifyConfig.id, 1),
      eq(notifyConfig.vapidPublic, ''),
    ];
    if (publicKey && privateKey)
      await this.db
        .update(notifyConfig)
        .set({ vapidPublic: publicKey, vapidPrivate: privateKey })
        .where(and(...keep));
    return this.vapidPair();
  }
}
