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
 */
@Injectable()
export class JobRunner {
  private readonly logger = new Logger(JobRunner.name);

  constructor(@Inject(PG_POOL) private readonly pool: pg.Pool) {}

  /** Runs `fn` unless another instance holds the job's lock. False when skipped or failed. */
  async exclusive(name: string, fn: () => Promise<unknown>): Promise<boolean> {
    const client = await this.pool.connect();
    const key = lockKey(name);
    try {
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
}
