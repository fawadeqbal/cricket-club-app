import { Module } from '@nestjs/common';
import { AdminClubsController } from './admin-clubs.controller.js';
import { AdminClubsRepository } from './admin-clubs.repository.js';
import { AdminClubsService } from './admin-clubs.service.js';
import { AdminDashboardController } from './admin-dashboard.controller.js';
import { AdminLogController } from './admin-log.controller.js';
import { AdminLogRepository } from './admin-log.repository.js';
import { AdminLogService } from './admin-log.service.js';
import { AdminTeamController } from './admin-team.controller.js';
import { AdminTeamRepository } from './admin-team.repository.js';
import { AdminTeamService } from './admin-team.service.js';
import { AdminUsersController } from './admin-users.controller.js';
import { AdminUsersRepository } from './admin-users.repository.js';
import { AdminUsersService } from './admin-users.service.js';
import { AnnouncementsController } from './announcements.controller.js';
import { AnnouncementsRepository } from './announcements.repository.js';
import { AnnouncementsService } from './announcements.service.js';
import { DashboardRepository } from './dashboard.repository.js';
import { DashboardService } from './dashboard.service.js';
import { SettingsController } from './settings.controller.js';
import { SettingsRepository } from './settings.repository.js';
import { SettingsService } from './settings.service.js';

/**
 * The platform area: the admin panel's back office (team, dashboard, clubs,
 * users, audit log, app settings, announcements). See README.md for what it
 * ports from Supabase.
 */
@Module({
  controllers: [
    AdminTeamController,
    AdminDashboardController,
    AdminClubsController,
    AdminUsersController,
    AdminLogController,
    SettingsController,
    AnnouncementsController,
  ],
  providers: [
    AdminTeamRepository,
    AdminTeamService,
    DashboardRepository,
    DashboardService,
    AdminClubsRepository,
    AdminClubsService,
    AdminUsersRepository,
    AdminUsersService,
    AdminLogRepository,
    AdminLogService,
    SettingsRepository,
    SettingsService,
    AnnouncementsRepository,
    AnnouncementsService,
  ],
  exports: [AdminLogRepository],
})
export class PlatformModule {}
