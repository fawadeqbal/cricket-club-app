import { Module } from '@nestjs/common';
import { AdminSiteController, SiteController } from './site.controller.js';
import { SiteAnalyticsRepository } from './site-analytics.repository.js';
import { SiteAnalyticsService } from './site-analytics.service.js';
import { AdminSupportController } from './admin-support.controller.js';
import { SupportController } from './support.controller.js';
import { SupportJobs } from './support.jobs.js';
import { TicketFilesService } from './ticket-files.service.js';
import { TicketsRepository } from './tickets.repository.js';
import { TicketsService } from './tickets.service.js';
import { WebSupportController } from './web-support.controller.js';

/**
 * The support area: help tickets from the app, the website's Contact us form
 * and the admin panel (with files), and the website's visit analytics.
 * See README.md for what it ports from Supabase.
 */
@Module({
  controllers: [
    SupportController,
    WebSupportController,
    AdminSupportController,
    SiteController,
    AdminSiteController,
  ],
  providers: [
    TicketsRepository,
    TicketFilesService,
    TicketsService,
    SupportJobs,
    SiteAnalyticsRepository,
    SiteAnalyticsService,
  ],
  exports: [TicketsService],
})
export class SupportModule {}
