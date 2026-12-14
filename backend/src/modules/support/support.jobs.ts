import { Injectable } from '@nestjs/common';
import { Cron } from '@nestjs/schedule';
import { JobRunner } from '../../infra/jobs/job-runner.service.js';
import { TicketsService } from './tickets.service.js';

/** Scheduled work of the support area (replaces pg_cron). */
@Injectable()
export class SupportJobs {
  constructor(
    private readonly jobs: JobRunner,
    private readonly tickets: TicketsService,
  ) {}

  /** Legacy cron 'support-sweep' (hourly at minute 23): closes resolved and abandoned tickets. */
  @Cron('23 * * * *', { name: 'support-sweep' })
  sweep(): Promise<boolean> {
    return this.jobs.exclusive('support-sweep', () => this.tickets.sweep());
  }
}
