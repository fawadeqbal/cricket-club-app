import { Injectable, Module, type OnModuleInit } from '@nestjs/common';
import { Cron, CronExpression } from '@nestjs/schedule';
import { eq } from 'drizzle-orm';
import { InjectDb } from '../../database/database.module.js';
import type { Db } from '../../database/database.types.js';
import { cameraDevices } from '../../database/schema/index.js';
import { JobRunner } from '../../infra/jobs/job-runner.service.js';
import { ClubResolver } from '../access/club-resolver.js';
import { AdminActionsRepository } from './admin-actions.repository.js';
import { AdminStreamsController } from './admin-streams.controller.js';
import { AdminStreamsService } from './admin-streams.service.js';
import { CameraDevicesController } from './camera-devices.controller.js';
import { CameraDevicesService } from './camera-devices.service.js';
import { CameraPageController } from './camera-page.controller.js';
import { CameraPageService } from './camera-page.service.js';
import { CamerasController } from './cameras.controller.js';
import { CamerasRepository } from './cameras.repository.js';
import { CamerasService } from './cameras.service.js';
import { ClubLiveController } from './club-live.controller.js';
import { ClubLiveRepository } from './club-live.repository.js';
import { ClubLiveService } from './club-live.service.js';
import { DestinationsController } from './destinations.controller.js';
import { DestinationsRepository } from './destinations.repository.js';
import { DestinationsService } from './destinations.service.js';
import { DevicesRepository } from './devices.repository.js';
import { LiveCommon } from './live-common.service.js';
import { RelayConfigRepository } from './relay-config.repository.js';
import { RelayController } from './relay.controller.js';
import { RelayService } from './relay.service.js';
import { StaleLinksService } from './stale-links.service.js';
import { StudioWatchService } from './studio-watch.service.js';

/** Replaces the pg_cron jobs relay_private.studio_watch and end_stale_links (every minute). */
@Injectable()
export class LiveJobs {
  constructor(
    private readonly jobs: JobRunner,
    private readonly watch: StudioWatchService,
    private readonly staleLinks: StaleLinksService,
  ) {}

  @Cron(CronExpression.EVERY_MINUTE, { name: 'studio-watch' })
  studioWatch(): Promise<boolean> {
    return this.jobs.exclusive('studio-watch', () => this.watch.run());
  }

  @Cron(CronExpression.EVERY_MINUTE, { name: 'end-stale-links' })
  endStaleLinks(): Promise<boolean> {
    return this.jobs.exclusive('end-stale-links', () => this.staleLinks.run());
  }
}

/** Lets @RequireClub(..., { via: 'cameraDevice' }) find a phone's club. */
@Injectable()
class LiveResolvers implements OnModuleInit {
  constructor(
    private readonly resolver: ClubResolver,
    @InjectDb() private readonly db: Db,
  ) {}

  onModuleInit(): void {
    this.resolver.register('cameraDevice', async (id) => {
      const [row] = await this.db
        .select({ clubId: cameraDevices.clubId })
        .from(cameraDevices)
        .where(eq(cameraDevices.id, id))
        .limit(1);
      return row?.clubId ?? null;
    });
  }
}

/** The live area: destinations, camera links, phones, the relay and the studio. See README.md. */
@Module({
  controllers: [
    DestinationsController,
    ClubLiveController,
    CamerasController,
    CameraDevicesController,
    CameraPageController,
    RelayController,
    AdminStreamsController,
  ],
  providers: [
    AdminActionsRepository,
    CamerasRepository,
    ClubLiveRepository,
    DestinationsRepository,
    DevicesRepository,
    RelayConfigRepository,
    LiveCommon,
    DestinationsService,
    ClubLiveService,
    CamerasService,
    CameraDevicesService,
    CameraPageService,
    RelayService,
    AdminStreamsService,
    StudioWatchService,
    StaleLinksService,
    LiveJobs,
    LiveResolvers,
  ],
})
export class LiveModule {}
