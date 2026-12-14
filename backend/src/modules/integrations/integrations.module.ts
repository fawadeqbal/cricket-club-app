import { Module } from '@nestjs/common';
import { MailModule } from '../../infra/mail/mail.module.js';
import { FacebookModule } from '../facebook/facebook.module.js';
import { NotificationsModule } from '../notifications/notifications.module.js';
import { PlatformModule } from '../platform/platform.module.js';
import { IntegrationChecks } from './integration-checks.js';
import { IntegrationsController } from './integrations.controller.js';
import { IntegrationsRepository } from './integrations.repository.js';
import { IntegrationsService } from './integrations.service.js';

/**
 * The Integrations page: the platform owner's keys for email, push
 * notifications and the Facebook app, which win over the server's .env.
 */
@Module({
  imports: [MailModule, NotificationsModule, FacebookModule, PlatformModule],
  controllers: [IntegrationsController],
  providers: [IntegrationsRepository, IntegrationsService, IntegrationChecks],
  exports: [IntegrationsService],
})
export class IntegrationsModule {}
