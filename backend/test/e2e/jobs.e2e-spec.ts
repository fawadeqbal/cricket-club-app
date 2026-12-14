import { eq } from 'drizzle-orm';
import { appSettings } from '../../src/database/schema/index.js';
import { JobRunner } from '../../src/infra/jobs/job-runner.service.js';
import { SupportJobs } from '../../src/modules/support/support.jobs.js';
import { createTestApp, type TestApp } from '../support/test-app.js';

/**
 * Scheduled jobs wait for the switch: while Supabase is the live backend its
 * own cron jobs do the work, so a copy of the data here must not do it twice.
 */
describe('scheduled jobs run only where the switch made this API live', () => {
  let t: TestApp;
  let jobs: JobRunner;
  const backend = (value: 'supabase' | 'moving' | 'api') =>
    t.db
      .update(appSettings)
      .set({ backend: value })
      .where(eq(appSettings.id, 1));

  beforeAll(async () => {
    t = await createTestApp();
    jobs = t.get(JobRunner);
  });
  afterAll(() => t.close());

  it('waits while Supabase is live, and while the final copy runs', async () => {
    let ran = 0;
    const job = () => Promise.resolve(ran++);
    expect(await jobs.exclusive('test-job', job)).toBe(false);
    await backend('moving');
    expect(await jobs.exclusive('test-job', job)).toBe(false);
    expect(await t.get(SupportJobs).sweep()).toBe(false);
    expect(ran).toBe(0);
  });

  it('runs once the switch says api, and waits again after a switch back', async () => {
    let ran = 0;
    const job = () => Promise.resolve(ran++);
    await backend('api');
    expect(await jobs.exclusive('test-job', job)).toBe(true);
    expect(await t.get(SupportJobs).sweep()).toBe(true);
    expect(ran).toBe(1);
    await backend('supabase');
    expect(await jobs.exclusive('test-job', job)).toBe(false);
    expect(ran).toBe(1);
  });

  it('skips a job another instance is running', async () => {
    await backend('api');
    let inner: boolean | undefined;
    const outer = await jobs.exclusive('test-job', async () => {
      inner = await jobs.exclusive('test-job', () => Promise.resolve());
    });
    expect(outer).toBe(true);
    expect(inner).toBe(false);
  });
});
