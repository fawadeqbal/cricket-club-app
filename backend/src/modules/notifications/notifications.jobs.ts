import { Injectable } from '@nestjs/common';
import { Cron } from '@nestjs/schedule';
import { JobRunner } from '../../infra/jobs/job-runner.service.js';
import { LiveFollowService } from './live-follow.service.js';
import { SweepService } from './sweep.service.js';

/** The area's scheduled work (legacy pg_cron jobs). Tests call these directly. */
@Injectable()
export class NotificationsJobs {
  constructor(
    private readonly jobs: JobRunner,
    private readonly sweeper: SweepService,
    private readonly follows: LiveFollowService,
  ) {}

  /** Match reminders, Pro and trial ending (legacy notify-sweep, every 5 minutes). */
  @Cron('*/5 * * * *', { name: 'notify-sweep', timeZone: 'UTC' })
  sweep(): Promise<boolean> {
    return this.jobs.exclusive('notify-sweep', () => this.sweeper.sweep());
  }

  /** Held quiet live updates go out (legacy live-follow-catch-up, every 5 seconds). */
  @Cron('*/5 * * * * *', { name: 'live-follow-catch-up' })
  liveCatchUp(): Promise<boolean> {
    return this.jobs.exclusive('live-follow-catch-up', () =>
      this.follows.flush(),
    );
  }

  /** Follows older than 3 days go (legacy live-follow-cleanup, 03:17 UTC daily). */
  @Cron('17 3 * * *', { name: 'live-follow-cleanup', timeZone: 'UTC' })
  liveFollowCleanup(): Promise<boolean> {
    return this.jobs.exclusive('live-follow-cleanup', () =>
      this.follows.cleanup(),
    );
  }
}
