import { Injectable } from '@nestjs/common';
import { Errors } from '../../common/errors/app.exception.js';
import {
  decodeCursor,
  encodeCursor,
  type Page,
} from '../../common/http/pagination.js';
import type { AuthUser } from '../access/auth-user.js';
import {
  type NotificationRow,
  NotificationsRepository,
  type PrefsRow,
  type PushTokenRow,
} from './notifications.repository.js';

/** One row of the inbox, as the app reads it. */
export interface NotificationView {
  id: string;
  clubId: string | null;
  /** match_reminder, match_live, match_result, payment, member_joined, ... */
  kind: string;
  title: string;
  body: string;
  /** What a tap opens: match:<id>, entry:<id>, member:<id>, pro, invite, news:<id>, url:<https link>. */
  link: string;
  data: unknown;
  readAt: Date | null;
  createdAt: Date;
}

/** What buzzes a person's phones (notification_prefs). */
export interface PrefsView {
  /** Groups that don't buzz: reminders, live, money, club, pro, news. They still show in the inbox. */
  muted: string[];
  quiet: boolean;
  quietFrom: number;
  quietTo: number;
  /** Null until the person saves their settings (these are the defaults then). */
  updatedAt: Date | null;
}

export interface PushTokenView {
  token: string;
  platform: string;
  device: string;
  updatedAt: Date;
}

export const toNotificationView = (r: NotificationRow): NotificationView => ({
  id: r.id,
  clubId: r.clubId,
  kind: r.kind,
  title: r.title,
  body: r.body,
  link: r.link,
  data: r.data,
  readAt: r.readAt,
  createdAt: r.createdAt,
});

const toPrefsView = (p: PrefsRow | undefined): PrefsView => ({
  muted: p?.muted ?? [],
  quiet: p?.quiet ?? true,
  quietFrom: p?.quietFrom ?? 23,
  quietTo: p?.quietTo ?? 7,
  updatedAt: p?.updatedAt ?? null,
});

const toTokenView = (t: PushTokenRow): PushTokenView => ({
  token: t.token,
  platform: t.platform,
  device: t.device,
  updatedAt: t.updatedAt,
});

/**
 * A person's own inbox, settings and phones: the RLS policies on
 * notifications, notification_prefs and push_tokens ("own" rows only) and
 * the legacy mark_notifications_read, register_push_token and
 * unregister_push_token.
 */
@Injectable()
export class InboxService {
  constructor(private readonly repo: NotificationsRepository) {}

  async list(
    user: AuthUser,
    limit: number,
    cursor?: string,
  ): Promise<Page<NotificationView>> {
    const after = decodeCursor<{ at: string; id: string }>(cursor);
    const valid =
      after && typeof after.at === 'string' && typeof after.id === 'string'
        ? after
        : undefined;
    if (cursor && !valid)
      throw Errors.badRequest('Invalid cursor', 'INVALID_CURSOR');
    const rows = await this.repo.page(user.id, limit + 1, valid);
    const items = rows.slice(0, limit);
    const last = items[items.length - 1];
    return {
      items: items.map(toNotificationView),
      nextCursor:
        rows.length > limit && last
          ? encodeCursor({ at: last.cursorAt, id: last.id })
          : null,
    };
  }

  unreadCount(user: AuthUser): Promise<number> {
    return this.repo.unreadCount(user.id);
  }

  /** These ids, or every unread one (null): legacy mark_notifications_read. */
  markRead(user: AuthUser, ids: string[] | null): Promise<number> {
    return this.repo.markRead(user.id, ids);
  }

  markUnread(user: AuthUser, ids: string[]): Promise<number> {
    return this.repo.markUnread(user.id, ids);
  }

  async remove(user: AuthUser, id: string): Promise<void> {
    if (!(await this.repo.remove(user.id, id)))
      throw Errors.notFound('Notification not found', 'NOTIFICATION_NOT_FOUND');
  }

  async prefs(user: AuthUser): Promise<PrefsView> {
    return toPrefsView(await this.repo.prefs(user.id));
  }

  async savePrefs(
    user: AuthUser,
    input: {
      muted?: string[];
      quiet?: boolean;
      quietFrom?: number;
      quietTo?: number;
    },
  ): Promise<PrefsView> {
    const values: Parameters<NotificationsRepository['savePrefs']>[1] = {};
    if (input.muted !== undefined)
      values.muted = [...new Set(input.muted.map((m) => m.trim()))].filter(
        Boolean,
      );
    if (input.quiet !== undefined) values.quiet = input.quiet;
    if (input.quietFrom !== undefined) values.quietFrom = input.quietFrom;
    if (input.quietTo !== undefined) values.quietTo = input.quietTo;
    return toPrefsView(await this.repo.savePrefs(user.id, values));
  }

  async tokens(user: AuthUser): Promise<PushTokenView[]> {
    return (await this.repo.tokensOf(user.id)).map(toTokenView);
  }

  /** This phone's token, after sign-in; it moves to whoever signed in last on the phone. */
  async registerToken(
    user: AuthUser,
    token: string,
    device: string | undefined,
  ): Promise<PushTokenView> {
    const row = await this.repo.registerToken(
      user.id,
      token,
      (device ?? '').slice(0, 80),
    );
    return toTokenView(row);
  }

  /** Before sign-out, so the next person on the phone doesn't get these alerts. */
  async unregisterToken(user: AuthUser, token: string): Promise<boolean> {
    return (await this.repo.unregisterToken(user.id, token)) > 0;
  }
}
