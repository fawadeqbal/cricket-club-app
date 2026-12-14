import { Injectable } from '@nestjs/common';
import { OnEvent } from '@nestjs/event-emitter';
import type { DomainEventMap } from '../../infra/events/domain-events.js';
import { RealtimeService } from '../../infra/realtime/realtime.service.js';
import { toNotificationView } from './inbox.service.js';
import { NotificationsRepository } from './notifications.repository.js';
import { PushService } from './push.service.js';

/**
 * New inbox rows (from NotifyService, any area): straight to the person's open
 * apps over realtime (`user:<id>` room, `notification.created`, with the new
 * unread count for the bell), then to their phones. Replaces the
 * notifications insert trigger (notify_private.after_insert) and the
 * Supabase Realtime subscription on notifications.
 */
@Injectable()
export class DeliveryListener {
  constructor(
    private readonly repo: NotificationsRepository,
    private readonly realtime: RealtimeService,
    private readonly push: PushService,
  ) {}

  @OnEvent('notifications.created')
  async onCreated(e: DomainEventMap['notifications.created']): Promise<void> {
    const ids = [...new Set(e.notificationIds)];
    if (!ids.length) return;
    const rows = await this.repo.byIds(ids);
    const unread = await this.repo.unreadCounts([
      ...new Set(rows.map((r) => r.userId)),
    ]);
    for (const r of rows)
      this.realtime.publish(`user:${r.userId}`, 'notification.created', {
        notification: toNotificationView(r),
        unread: unread.get(r.userId) ?? 0,
      });
    await this.push.pushNotifications(ids);
  }
}
