import { randomUUID } from 'node:crypto';
import { readFileSync } from 'node:fs';
import path from 'node:path';
import type { AddressInfo } from 'node:net';
import pg from 'pg';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import {
  check,
  readState,
  SwitchRefused,
  switchTo,
  type SwitchEnv,
} from '../../src/database/switch-backend.js';
import { adminUrl, databaseUrl, templateDb } from '../support/global-setup.js';
import { createTestApp, type TestApp } from '../support/test-app.js';

/**
 * The switch's fresh start (--fresh), for when Supabase holds nothing worth
 * keeping: nothing is copied, no Supabase settings are needed, the relay's
 * address is set here, and Supabase is only told when SUPABASE_DB_URL is set.
 */
const API = 'https://api.example.test';
const SITE = 'https://cricket.fawadiqbal.dev';
const RELAY = 'https://cam.example.test';
const GH = 'https://api.github.com/repos/owner/repo';

describe('the switch, starting fresh', () => {
  let t: TestApp;
  let apiBase: string;
  let targetUrl: string;
  let sourceName: string;
  let sourceUrl: string;
  let src: pg.Client;
  const githubVars = new Map<string, string>();
  const dispatches: unknown[] = [];

  /** The API's HTTP server for check(), GitHub as a fake. */
  const fakeFetch: typeof fetch = async (input, init) => {
    const url = typeof input === 'string' ? input : (input as URL).toString();
    if (url.startsWith(API))
      return fetch(apiBase + url.slice(API.length), init);
    if (!url.startsWith(GH)) throw new Error(`unexpected fetch ${url}`);
    const route = url.slice(GH.length);
    const method = init?.method ?? 'GET';
    const body = (
      typeof init?.body === 'string' ? JSON.parse(init.body) : undefined
    ) as { name?: string; value?: string; ref?: string } | undefined;
    const name = /\/actions\/variables\/([A-Z_]+)$/.exec(route)?.[1];
    if (method === 'GET' && name)
      return githubVars.has(name)
        ? Response.json({ name, value: githubVars.get(name) })
        : new Response(null, { status: 404 });
    if (method === 'PATCH' && name) {
      if (!githubVars.has(name)) return new Response(null, { status: 404 });
      githubVars.set(name, body!.value!);
      return new Response(null, { status: 204 });
    }
    if (method === 'POST' && route === '/actions/variables') {
      githubVars.set(body!.name!, body!.value!);
      return new Response(null, { status: 201 });
    }
    if (method === 'POST' && route.endsWith('/dispatches')) {
      dispatches.push(body);
      return new Response(null, { status: 204 });
    }
    return Response.json({}, { status: 200 });
  };

  /** Only what a fresh start needs: no Supabase settings at all. */
  const env = (over: Partial<SwitchEnv> = {}): SwitchEnv => ({
    apiDbUrl: targetUrl,
    appPublicUrl: API,
    siteOrigin: SITE,
    relayUrl: RELAY,
    github: {
      token: 't',
      repo: 'owner/repo',
      workflow: 'admin-web.yml',
      ref: 'main',
    },
    fetch: fakeFetch,
    log: () => undefined,
    ...over,
  });

  const one = async <T extends pg.QueryResultRow>(
    url: string,
    sql: string,
  ): Promise<T | undefined> => {
    const c = new pg.Client({ connectionString: url });
    await c.connect();
    try {
      return (await c.query<T>(sql)).rows[0];
    } finally {
      await c.end();
    }
  };

  beforeAll(async () => {
    t = await createTestApp({
      env: { APP_PUBLIC_URL: API, CORS_ORIGINS: SITE },
    });
    targetUrl = process.env.DATABASE_URL!;
    await new Promise<void>((resolve) =>
      t.app.getHttpServer().listen(0, '127.0.0.1', resolve),
    );
    const port = (t.app.getHttpServer().address() as AddressInfo).port;
    apiBase = `http://127.0.0.1:${port}`;

    // A database shaped like the Supabase project, with the switch and a club.
    sourceName = `cricket_src_${randomUUID().slice(0, 8)}`;
    const admin = new pg.Client({ connectionString: adminUrl() });
    await admin.connect();
    await admin.query(`create database ${sourceName} template ${templateDb()}`);
    await admin.end();
    sourceUrl = databaseUrl(sourceName);
    src = new pg.Client({ connectionString: sourceUrl });
    await src.connect();
    await src.query(
      readFileSync(
        path.resolve(
          import.meta.dirname,
          '../../../supabase/migrations/20270120000000_backend_switch.sql',
        ),
        'utf8',
      ),
    );
    await src.query(
      `insert into public.clubs (id, name, invite_code) values ($1, 'Lions', 'LIONS1')`,
      [randomUUID()],
    );
  });

  afterAll(async () => {
    await src?.end();
    await t?.close();
    const admin = new pg.Client({ connectionString: adminUrl() });
    await admin.connect();
    await admin.query(`drop database if exists ${sourceName} with (force)`);
    await admin.end();
  });

  it('without Supabase settings, only a fresh start can go', async () => {
    expect(await check(env(), 'api', API)).toEqual([
      expect.stringMatching(/SUPABASE_DB_URL isn't set.*--fresh/),
    ]);
    expect(await check(env(), 'api', API, { fresh: true })).toEqual([]);
    expect((await readState(env())).supabase).toBeNull();
  });

  it('a fresh start needs the relay address, as https', async () => {
    expect(
      await check(env({ relayUrl: undefined }), 'api', API, { fresh: true }),
    ).toEqual([expect.stringMatching(/RELAY_URL isn't set/)]);
    expect(
      await check(env({ relayUrl: 'http://cam.example.test/x' }), 'api', API, {
        fresh: true,
      }),
    ).toEqual([expect.stringMatching(/https address/)]);
  });

  it('moves to the API on its own data and leaves Supabase alone', async () => {
    const lines: string[] = [];
    await switchTo(env({ log: (l) => lines.push(l) }), 'api', API, {
      fresh: true,
    });

    const s = await readState(env());
    expect(s.api).toEqual({ backend: 'api', apiUrl: API });
    expect(s.github).toEqual({ backend: 'api', apiUrl: API });
    expect(dispatches).toEqual([{ ref: 'main' }]);
    expect(
      await one(
        targetUrl,
        'select url, studio from relay_private.config where id = 1',
      ),
    ).toEqual({ url: RELAY, studio: true });

    // Nothing was copied, and Supabase still says supabase and takes writes.
    expect(
      await one(targetUrl, 'select count(*)::int as n from public.clubs'),
    ).toEqual({ n: 0 });
    expect(
      await one(
        sourceUrl,
        'select backend from public.app_settings where id = 1',
      ),
    ).toEqual({ backend: 'supabase' });
    await src.query(
      `insert into public.announcements (title, body) values ('Still', 'writable')`,
    );
    expect(lines.join('\n')).toMatch(/Supabase wasn't touched/);

    // What every client reads.
    const settings = await t.http.get('/v1/settings').expect(200);
    expect(settings.body).toMatchObject({ backend: 'api', apiUrl: API });
  });

  it('running it again changes nothing more', async () => {
    await switchTo(env(), 'api', API, { fresh: true });
    expect((await readState(env())).api).toEqual({
      backend: 'api',
      apiUrl: API,
    });
    expect(
      await one(targetUrl, 'select count(*)::int as n from public.clubs'),
    ).toEqual({ n: 0 });
  });

  it('going back without Supabase settings needs a yes, then flips this API back', async () => {
    await expect(switchTo(env(), 'supabase', undefined)).rejects.toBeInstanceOf(
      SwitchRefused,
    );
    await switchTo(env(), 'supabase', undefined, { yes: true });
    expect((await readState(env())).api.backend).toBe('supabase');
    expect(githubVars.get('BACKEND')).toBe('supabase');
    const settings = await t.http.get('/v1/settings').expect(200);
    expect(settings.body.backend).toBe('supabase');
  });

  it('with SUPABASE_DB_URL it also makes Supabase read-only and tells phones, still copying nothing', async () => {
    const withSupabase = env({ supabaseDbUrl: sourceUrl, relayStudio: false });
    expect(await check(withSupabase, 'api', API, { fresh: true })).toEqual([]);
    await switchTo(withSupabase, 'api', API, { fresh: true });

    const s = await readState(withSupabase);
    expect(s.supabase).toMatchObject({ backend: 'api', apiUrl: API });
    expect(s.supabase!.guardedTables).toBeGreaterThan(50);
    expect(s.api).toEqual({ backend: 'api', apiUrl: API });
    expect(
      await one(
        targetUrl,
        'select studio from relay_private.config where id = 1',
      ),
    ).toEqual({ studio: false });
    expect(
      await one(targetUrl, 'select count(*)::int as n from public.clubs'),
    ).toEqual({ n: 0 });
    await expect(
      src.query(
        `insert into public.announcements (title, body) values ('Late', 'refused')`,
      ),
    ).rejects.toMatchObject({ code: 'PT410' });

    await switchTo(withSupabase, 'supabase', undefined, { yes: true });
    expect((await readState(withSupabase)).supabase).toMatchObject({
      backend: 'supabase',
      guardedTables: 0,
    });
    await src.query(
      `insert into public.announcements (title, body) values ('Back', 'works')`,
    );
  });
});
