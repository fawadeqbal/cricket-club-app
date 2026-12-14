import { Injectable } from '@nestjs/common';
import { and, eq, inArray, isNotNull, ne, sql } from 'drizzle-orm';
import { InjectDb } from '../../database/database.module.js';
import type { Db } from '../../database/database.types.js';
import {
  clubMembers,
  notifications,
  notifySent,
  platformAdmins,
  profiles,
} from '../../database/schema/index.js';
import type {
  ClubRole,
  PlatformRole,
} from '../../modules/access/permissions.js';
import { DomainEvents } from '../events/domain-events.service.js';

/** One in-app notification (legacy notify_private.send arguments). */
export interface NewNotification {
  userId: string;
  clubId?: string | null;
  /** Stable kind the apps branch on: 'payment', 'match', 'support_reply', ... */
  kind: string;
  title: string;
  body?: string;
  /** Urdu text, used when the person's profile language is 'ur'. */
  titleUr?: string | null;
  bodyUr?: string | null;
  /** Where a tap goes: an app route, or 'url:https://...'. */
  link?: string;
  data?: Record<string, unknown>;
  /**
   * Send at most once per person for this key (legacy notify_private.sent):
   * the person's id is appended, so `payment:<id>` is enough.
   */
  key?: string | null;
}

export type NotificationTemplate = Omit<NewNotification, 'userId' | 'clubId'>;

/**
 * Writes in-app notifications, then fires `notifications.created` so the
 * notifications area pushes them to devices and live clients (legacy
 * notify_private.send / notify_private.club / notify_club and the
 * notifications insert trigger).
 *
 * Call it after your own transaction commits (it uses its own queries), the
 * same rule as domain events: nobody should be told about a change that then
 * rolls back.
 */
@Injectable()
export class NotifyService {
  constructor(
    @InjectDb() private readonly db: Db,
    private readonly events: DomainEvents,
  ) {}

  /** One person. Returns the notification id, or null (no person, or key already sent). */
  async send(n: NewNotification): Promise<string | null> {
    const id = await this.insert(n);
    if (id)
      this.events.emit('notifications.created', { notificationIds: [id] });
    return id;
  }

  /**
   * Every active member of a club with a sign-in (optionally only some roles,
   * optionally leaving one person out, usually whoever did the thing).
   * Returns how many were written. Legacy notify_private.club.
   */
  async toClub(
    clubId: string,
    n: NotificationTemplate,
    opts: { roles?: readonly ClubRole[]; except?: string | null } = {},
  ): Promise<number> {
    const rows = await this.db
      .selectDistinct({ userId: clubMembers.profileId })
      .from(clubMembers)
      .where(
        and(
          eq(clubMembers.clubId, clubId),
          isNotNull(clubMembers.profileId),
          eq(clubMembers.status, 'active'),
          opts.roles?.length
            ? inArray(clubMembers.role, [...opts.roles])
            : undefined,
          opts.except ? ne(clubMembers.profileId, opts.except) : undefined,
        ),
      );
    return this.many(
      rows.map((r) => r.userId!),
      { ...n, clubId },
    );
  }

  /** Platform admins (the admin panel team), optionally only some roles. */
  async toPlatformAdmins(
    n: NotificationTemplate,
    roles?: readonly PlatformRole[],
  ): Promise<number> {
    const rows = await this.db
      .select({ userId: platformAdmins.userId })
      .from(platformAdmins)
      .where(
        roles?.length ? inArray(platformAdmins.role, [...roles]) : undefined,
      );
    return this.many(
      rows.map((r) => r.userId),
      { ...n, clubId: null },
    );
  }

  private async many(
    userIds: string[],
    n: Omit<NewNotification, 'userId'>,
  ): Promise<number> {
    const ids: string[] = [];
    for (const userId of userIds) {
      const id = await this.insert({ ...n, userId });
      if (id) ids.push(id);
    }
    if (ids.length)
      this.events.emit('notifications.created', { notificationIds: ids });
    return ids.length;
  }

  private async insert(n: NewNotification): Promise<string | null> {
    if (!n.userId) return null;
    return this.db.transaction(async (tx) => {
      if (n.key) {
        const sent = await tx
          .insert(notifySent)
          .values({ key: `${n.key}:${n.userId}` })
          .onConflictDoNothing()
          .returning({ key: notifySent.key });
        if (!sent.length) return null;
      }
      const [p] = await tx
        .select({ language: profiles.language })
        .from(profiles)
        .where(eq(profiles.id, n.userId))
        .limit(1);
      const ur = p?.language === 'ur';
      const [row] = await tx
        .insert(notifications)
        .values({
          userId: n.userId,
          clubId: n.clubId ?? null,
          kind: n.kind,
          title: ur && n.titleUr ? n.titleUr : n.title,
          body: ur && n.bodyUr ? n.bodyUr : (n.body ?? ''),
          link: n.link ?? '',
          data: n.data ?? {},
        })
        .returning({ id: notifications.id });
      return row!.id;
    });
  }
}

/** For callers that build a dedupe key from a date (legacy notify_private.day). */
export const pkDay = sql<string>`to_char(now() at time zone 'Asia/Karachi', 'YYYY-MM-DD')`;
