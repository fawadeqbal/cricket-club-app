import { Module } from '@nestjs/common';
import { AdminAnnouncementsController } from './admin-announcements.controller.js';
import { AlertsListener } from './alerts.listener.js';
import { AlertsRepository } from './alerts.repository.js';
import { AnnouncementsService } from './announcements.service.js';
import { DeliveryListener } from './delivery.listener.js';
import { FcmClient } from './fcm.client.js';
import { InboxService } from './inbox.service.js';
import { LiveFollowRepository } from './live-follow.repository.js';
import { LiveFollowService } from './live-follow.service.js';
import { LiveFollowsController } from './live-follows.controller.js';
import { NotificationPrefsController } from './notification-prefs.controller.js';
import { NotificationsConfig } from './notifications.config.js';
import { NotificationsController } from './notifications.controller.js';
import { NotificationsJobs } from './notifications.jobs.js';
import { NotificationsRepository } from './notifications.repository.js';
import { PushTokensController } from './push-tokens.controller.js';
import { PushService } from './push.service.js';
import { SweepService } from './sweep.service.js';
import { VapidKeys } from './vapid-keys.service.js';
import { WebPushClient } from './web-push.client.js';

/**
 * The notifications area: the inbox, notification settings, phones' push
 * tokens, pushing to phones (FCM) and browsers (web push), the alerts made
 * from other areas' events, live match follow, announcement delivery and the
 * scheduled alerts. Mapping from Supabase: README.md in this folder.
 */
@Module({
  controllers: [
    NotificationsController,
    NotificationPrefsController,
    PushTokensController,
    LiveFollowsController,
    AdminAnnouncementsController,
  ],
  providers: [
    NotificationsConfig,
    FcmClient,
    WebPushClient,
    VapidKeys,
    NotificationsRepository,
    LiveFollowRepository,
    AlertsRepository,
    InboxService,
    PushService,
    LiveFollowService,
    AnnouncementsService,
    SweepService,
    AlertsListener,
    DeliveryListener,
    NotificationsJobs,
  ],
  exports: [PushService, LiveFollowService, NotificationsConfig, FcmClient],
})
export class NotificationsModule {}
