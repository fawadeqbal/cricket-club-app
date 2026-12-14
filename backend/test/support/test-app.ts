import { randomBytes } from 'node:crypto';
import { mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import type { INestApplication } from '@nestjs/common';
import type { NestExpressApplication } from '@nestjs/platform-express';
import { Test, type TestingModuleBuilder } from '@nestjs/testing';
import { drizzle } from 'drizzle-orm/node-postgres';
import pg from 'pg';
import request from 'supertest';
import type TestAgent from 'supertest/lib/agent.js';
import * as schema from '../../src/database/schema/index.js';
import type { Db } from '../../src/database/database.types.js';
import { DomainEvents } from '../../src/infra/events/domain-events.service.js';
import { adminUrl, databaseUrl, templateDb } from './global-setup.js';

export const TEST_RELAY_SECRET = 'test-relay-secret-0123456789';

export interface TestApp {
  app: INestApplication;
  /** supertest against the app; paths include the /v1 prefix. */
  http: TestAgent;
  /** Direct database access for arranging data and checking results. */
  db: Db;
  /** Waits until every domain-event listener has finished (notifications, pushes, ...). */
  settle(): Promise<void>;
  /** Resolve any provider: `t.get(MailService)`. */
  get<T>(token: (new (...args: never[]) => T) | string | symbol): T;
  close(): Promise<void>;
}

export interface TestAppOptions {
  /** Extra or changed environment variables. */
  env?: Record<string, string>;
  /**
   * Replace providers, e.g. outbound HTTP clients:
   * `(b) => b.overrideProvider(GraphClient).useValue(fake)`.
   */
  configure?: (builder: TestingModuleBuilder) => TestingModuleBuilder;
}

/**
 * Boots the whole API on a fresh copy of the migrated template database.
 * One per test file (in beforeAll); call close() in afterAll.
 */
export async function createTestApp(
  opts: TestAppOptions = {},
): Promise<TestApp> {
  const name = `cricket_t_${randomBytes(6).toString('hex')}`;
  const admin = new pg.Client({ connectionString: adminUrl() });
  await admin.connect();
  await admin.query(`create database ${name} template ${templateDb()}`);
  await admin.end();

  Object.assign(process.env, {
    NODE_ENV: 'test',
    DATABASE_URL: databaseUrl(name),
    DATABASE_POOL_MAX: '5',
    JWT_ACCESS_SECRET: 'test-secret-that-is-long-enough-for-hs256-0123456789',
    MAIL_DRIVER: 'memory',
    JOBS_ENABLED: 'false',
    LOG_LEVEL: process.env.TEST_LOG_LEVEL ?? 'silent',
    IP_LOOKUP_ENABLED: 'false',
    THROTTLE_LIMIT: '100000',
    SWAGGER_ENABLED: 'false',
    OTP_RESEND_SECONDS: '0',
    STORAGE_DRIVER: 'local',
    STORAGE_DIR: mkdtempSync(path.join(tmpdir(), 'cricket-files-')),
    RELAY_SECRET: TEST_RELAY_SECRET,
    APP_PUBLIC_URL: 'http://localhost:3000',
    ...opts.env,
  });

  // Imported after the environment is set: modules read it when they load.
  const { AppModule } = await import('../../src/app.module.js');
  const { configureApp } = await import('../../src/app.setup.js');
  const builder = Test.createTestingModule({ imports: [AppModule] });
  const moduleRef = await (
    opts.configure ? opts.configure(builder) : builder
  ).compile();
  const app = moduleRef.createNestApplication<NestExpressApplication>({
    rawBody: true,
  });
  configureApp(app);
  await app.init();

  const pool = new pg.Pool({ connectionString: databaseUrl(name), max: 3 });
  pool.on('error', () => undefined);
  const db = drizzle(pool, { schema });

  return {
    app,
    http: request(app.getHttpServer()),
    db,
    get: <T>(token: (new (...args: never[]) => T) | string | symbol): T =>
      app.get<T>(token as never),
    settle: () => app.get(DomainEvents).idle(),
    async close() {
      await app.close();
      await pool.end();
      const c = new pg.Client({ connectionString: adminUrl() });
      await c.connect();
      // pool.end() resolves before every connection has finished closing:
      // wait for them, so dropping the database doesn't cut one off on its
      // way out (an unhandled "terminating connection" error in the run).
      for (let i = 0; i < 100; i++) {
        const { rows } = await c.query<{ n: number }>(
          'select count(*)::int as n from pg_stat_activity where datname = $1',
          [name],
        );
        if (!rows[0]!.n) break;
        await new Promise((r) => setTimeout(r, 20));
      }
      await c.query(`drop database if exists ${name} with (force)`);
      await c.end();
    },
  };
}
