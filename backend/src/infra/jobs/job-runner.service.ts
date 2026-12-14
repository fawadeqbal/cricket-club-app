import { Inject, Injectable, Logger } from '@nestjs/common';
import type pg from 'pg';
import { PG_POOL } from '../../database/database.module.js';

/** A stable 31-bit key for a job name, for pg advisory locks. */
function lockKey(name: string): number {
  let h = 0;
  for (let i = 0; i < name.length; i++)
    h = (Math.imul(31, h) + name.charCodeAt(i)) | 0;
  return Math.abs(h) % 2_147_483_647;
}

/**
 * Runs scheduled work once across all API instances (replaces pg_cron).
 *
 *   @Cron('0 * * * * *', { name: 'notify-sweep' })
 *   sweep() { return this.jobs.exclusive('notify-sweep', () => this.notifications.sweep()); }
 *
 * Crons only run where JOBS_ENABLED=true; tests call the job's method directly.
 *
 * They also wait for the switch: until this database says it is the live one
 * (app_settings.backend = 'api', set by switch-backend), Supabase's own cron
 * jobs do this work for the same people. A copy of the data here must not
 * send them reminders a second time or start and stop their Facebook lives.
 */
@Injectable()
export class JobRunner {
  private readonly logger = new Logger(JobRunner.name);
  /** What the last check found, so a change is logged once. */
  private live?: boolean;

  constructor(@Inject(PG_POOL) private readonly pool: pg.Pool) {}

  /**
   * Runs `fn` unless another instance holds the job's lock or the switch
   * hasn't made this API the live backend. False when skipped or failed.
   */
  async exclusive(name: string, fn: () => Promise<unknown>): Promise<boolean> {
    const client = await this.pool.connect();
    const key = lockKey(name);
    try {
      if (!(await this.isLive(client))) return false;
      const { rows } = await client.query<{ ok: boolean }>(
        'select pg_try_advisory_lock($1) as ok',
        [key],
      );
      if (!rows[0]?.ok) return false;
      const started = Date.now();
      try {
        await fn();
        this.logger.debug({ job: name, ms: Date.now() - started }, 'Job done');
        return true;
      } catch (err) {
        this.logger.error({ err, job: name }, 'Job failed');
        return false;
      } finally {
        await client.query('select pg_advisory_unlock($1)', [key]);
      }
    } finally {
      client.release();
    }
  }

  private async isLive(client: pg.PoolClient): Promise<boolean> {
    const { rows } = await client.query<{ backend: string }>(
      'select backend from app_settings where id = 1',
    );
    const backend = rows[0]?.backend ?? 'supabase';
    const live = backend === 'api';
    if (live !== this.live) {
      this.live = live;
      if (live)
        this.logger.log('Scheduled jobs run: this API is the live backend');
      else
        this.logger.log(
          { backend },
          'Scheduled jobs wait: the switch has not made this API the live backend yet',
        );
    }
    return live;
  }
}
