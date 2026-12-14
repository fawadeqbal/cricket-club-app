import { randomUUID } from 'node:crypto';
import type { IncomingMessage, ServerResponse } from 'node:http';
import { Module } from '@nestjs/common';
import { APP_GUARD } from '@nestjs/core';
import { ThrottlerGuard, ThrottlerModule } from '@nestjs/throttler';
import { LoggerModule } from 'nestjs-pino';
import { AppConfig } from './config/app-config.js';
import { ConfigModule } from './config/config.module.js';
import { DatabaseModule } from './database/database.module.js';
import { EventsModule } from './infra/events/events.module.js';
import { JobsModule } from './infra/jobs/jobs.module.js';
import { MailModule } from './infra/mail/mail.module.js';
import { NotifyModule } from './infra/notify/notify.module.js';
import { RealtimeModule } from './infra/realtime/realtime.module.js';
import { StorageModule } from './infra/storage/storage.module.js';
import { AccessGuard } from './modules/access/access.guard.js';
import { AccessModule } from './modules/access/access.module.js';
import { AuthGuard } from './modules/auth/auth.guard.js';
import { AuthModule } from './modules/auth/auth.module.js';
import { BillingModule } from './modules/billing/billing.module.js';
import { ClubsModule } from './modules/clubs/clubs.module.js';
import { CricketModule } from './modules/cricket/cricket.module.js';
import { EntitlementsModule } from './modules/entitlements/entitlements.module.js';
import { FacebookModule } from './modules/facebook/facebook.module.js';
import { HealthModule } from './modules/health/health.module.js';
import { IntegrationsModule } from './modules/integrations/integrations.module.js';
import { LiveModule } from './modules/live/live.module.js';
import { NotificationsModule } from './modules/notifications/notifications.module.js';
import { PlatformModule } from './modules/platform/platform.module.js';
import { SupportModule } from './modules/support/support.module.js';
import { TournamentsModule } from './modules/tournaments/tournaments.module.js';

const REQUEST_ID = /^[A-Za-z0-9._-]{8,64}$/;

/** Reads JOBS_ENABLED before Nest's config exists (module imports are decided at load time). */
const jobsEnabled = !['false', '0', 'no'].includes(
  String(process.env.JOBS_ENABLED ?? 'true'),
);

@Module({
  imports: [
    // Infrastructure
    ConfigModule,
    LoggerModule.forRootAsync({
      inject: [AppConfig],
      useFactory: (config: AppConfig) => ({
        pinoHttp: {
          level: config.get('LOG_LEVEL'),
          genReqId: (req: IncomingMessage, res: ServerResponse) => {
            const given = req.headers['x-request-id'];
            const id =
              typeof given === 'string' && REQUEST_ID.test(given)
                ? given
                : randomUUID();
            res.setHeader('x-request-id', id);
            return id;
          },
          redact: [
            'req.headers.authorization',
            'req.headers.cookie',
            'req.headers["x-relay-secret"]',
          ],
          autoLogging: {
            ignore: (req: IncomingMessage) => !!req.url?.startsWith('/health'),
          },
          transport:
            config.get('NODE_ENV') === 'development'
              ? { target: 'pino-pretty', options: { singleLine: true } }
              : undefined,
        },
      }),
    }),
    ThrottlerModule.forRootAsync({
      inject: [AppConfig],
      useFactory: (config: AppConfig) => ({
        throttlers: [
          {
            name: 'default',
            ttl: config.get('THROTTLE_TTL_SECONDS') * 1000,
            limit: config.get('THROTTLE_LIMIT'),
          },
        ],
      }),
    }),
    DatabaseModule,
    EventsModule,
    MailModule,
    NotifyModule,
    StorageModule,
    JobsModule.forRoot(jobsEnabled),
    RealtimeModule,

    // Cross-cutting areas
    AccessModule,
    AuthModule,
    EntitlementsModule,
    HealthModule,

    // Business areas (one per part of the old Supabase backend)
    ClubsModule,
    CricketModule,
    TournamentsModule,
    BillingModule,
    PlatformModule,
    IntegrationsModule,
    LiveModule,
    FacebookModule,
    NotificationsModule,
    SupportModule,
  ],
  providers: [
    // Order matters: rate limit, then who is calling, then may they.
    { provide: APP_GUARD, useClass: ThrottlerGuard },
    { provide: APP_GUARD, useExisting: AuthGuard },
    { provide: APP_GUARD, useExisting: AccessGuard },
  ],
})
export class AppModule {}
