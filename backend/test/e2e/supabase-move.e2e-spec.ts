import { randomUUID } from 'node:crypto';
import { mkdtempSync, readFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import type { AddressInfo } from 'node:net';
import bcrypt from 'bcryptjs';
import pg from 'pg';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import {
  copyDatabase,
  copyFiles,
  loadPlan,
  storageFromEnv,
  type Table,
} from '../../src/database/copy-from-supabase.js';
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
 * Moving off Supabase: the data copy (copy-from-supabase.ts) and the one
 * switch (switch-backend.ts), from a database shaped like the Supabase
 * project (auth.users.encrypted_password, storage.objects, the switch
 * migration) into the API's own.
 */
const SUPABASE = 'https://abcd.supabase.co';
const API = 'https://api.example.test';
const SITE = 'https://cricket.fawadiqbal.dev';
const LOGOS = `${SUPABASE}/storage/v1/object/public/logos`;
const PASSWORD = 'Reviewer-pass-123';

const ids = {
  owner: randomUUID(),
  two: randomUUID(),
  lions: randomUUID(),
  kings: randomUUID(),
  cup: randomUUID(),
  match: randomUUID(),
  fixture: randomUUID(),
};

describe('moving off Supabase', () => {
  let t: TestApp;
  let sourceName: string;
  let sourceUrl: string;
  let targetUrl: string;
  let src: pg.Client;
  let apiBase: string;
  const github: { method: string; route: string; body?: unknown }[] = [];
  const githubVars = new Map<string, string>();

  /** The API's HTTP server for check(), GitHub as a fake. */
  const fakeFetch: typeof fetch = async (input, init) => {
    const url = typeof input === 'string' ? input : (input as URL).toString();
    if (url.startsWith(API))
      return fetch(apiBase + url.slice(API.length), init);
    if (url.startsWith('https://api.github.com/repos/owner/repo')) {
      const route = url.slice('https://api.github.com/repos/owner/repo'.length);
      const method = init?.method ?? 'GET';
      const body = init?.body
        ? JSON.parse(typeof init.body === 'string' ? init.body : '{}')
        : undefined;
      github.push({ method, route, body });
      const name = /\/actions\/variables\/([A-Z_]+)$/.exec(route)?.[1];
      if (method === 'GET' && name)
        return githubVars.has(name)
          ? Response.json({ name, value: githubVars.get(name) })
          : new Response(null, { status: 404 });
      if (method === 'PATCH' && name) {
        if (!githubVars.has(name)) return new Response(null, { status: 404 });
        githubVars.set(name, (body as { value: string }).value);
        return new Response(null, { status: 204 });
      }
      if (method === 'POST' && route === '/actions/variables') {
        const b = body as { name: string; value: string };
        githubVars.set(b.name, b.value);
        return new Response(null, { status: 201 });
      }
      if (method === 'POST' && route.endsWith('/dispatches'))
        return new Response(null, { status: 204 });
      return Response.json({}, { status: 200 });
    }
    throw new Error(`unexpected fetch ${url}`);
  };

  const env = (over: Partial<SwitchEnv> = {}): SwitchEnv => ({
    apiDbUrl: targetUrl,
    supabaseDbUrl: sourceUrl,
    supabaseUrl: SUPABASE,
    appPublicUrl: API,
    siteOrigin: SITE,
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

  beforeAll(async () => {
    t = await createTestApp({
      env: {
        APP_PUBLIC_URL: API,
        CORS_ORIGINS: SITE,
        SUPABASE_URL: SUPABASE,
      },
    });
    targetUrl = process.env.DATABASE_URL!;
    await new Promise<void>((resolve) =>
      t.app.getHttpServer().listen(0, '127.0.0.1', resolve),
    );
    const port = (t.app.getHttpServer().address() as AddressInfo).port;
    apiBase = `http://127.0.0.1:${port}`;

    // A database shaped like the Supabase project.
    sourceName = `cricket_src_${randomUUID().slice(0, 8)}`;
    const admin = new pg.Client({ connectionString: adminUrl() });
    await admin.connect();
    await admin.query(`create database ${sourceName} template ${templateDb()}`);
    await admin.end();
    sourceUrl = databaseUrl(sourceName);
    src = new pg.Client({ connectionString: sourceUrl });
    await src.connect();
    await src.query(`
      alter table auth.users rename column password_hash to encrypted_password;
      create schema storage;
      create table storage.objects (id uuid primary key default gen_random_uuid(),
        bucket_id text, name text, metadata jsonb);
    `);
    await src.query(
      readFileSync(
        path.resolve(
          import.meta.dirname,
          '../../../supabase/migrations/20270120000000_backend_switch.sql',
        ),
        'utf8',
      ),
    );
    const hash = await bcrypt.hash(PASSWORD, 4);
    await src.query(
      `insert into auth.users (id, email, phone, encrypted_password) values
         ($1, 'Owner@Example.COM', '', $3), ($2, 'two@example.com', '+923001112223', '')`,
      [ids.owner, ids.two, hash],
    );
    await src.query(
      `insert into public.clubs (id, name, invite_code, logo_url) values ($1, 'Lions', 'LIONS1', $2)`,
      [ids.lions, `${LOGOS}/${ids.lions}/club/logo.png?v=2`],
    );
    await src.query(
      `insert into public.clubs (id, name, invite_code, referred_by) values ($1, 'Kings', 'KINGS1', $2)`,
      [ids.kings, ids.lions],
    );
    await src.query(
      `insert into public.tournaments (id, club_id, name) values ($1, $2, 'Cup')`,
      [ids.cup, ids.lions],
    );
    await src.query(
      `insert into public.matches (id, club_id, team_a, team_b, tournament_id) values ($1, $2, 'A', 'B', $3)`,
      [ids.match, ids.lions, ids.cup],
    );
    await src.query(
      `insert into public.fixtures (id, tournament_id, starts_at, match_id) values ($1, $2, now(), $3)`,
      [ids.fixture, ids.cup, ids.match],
    );
    await src.query(`update public.matches set fixture_id = $1 where id = $2`, [
      ids.fixture,
      ids.match,
    ]);
    await src.query(
      `insert into public.ball_events (id, match_id, innings_no, seq, payload)
       select gen_random_uuid(), $1, 1, g, '{}' from generate_series(1, 2500) g`,
      [ids.match],
    );
    await src.query(
      `insert into public.support_tickets (number, subject) overriding system value values (41, 'Old question')`,
    );
    await src.query(
      `insert into public.account_events (id, user_id, kind) overriding system value values (7, $1, 'signed_in')`,
      [ids.owner],
    );
    await src.query(
      `insert into public.notifications (user_id, kind, title, data) values ($1, 'x', 'Logo', $2)`,
      [ids.owner, { logo: `${LOGOS}/${ids.lions}/team/a.png` }],
    );
    await src.query(
      `insert into storage.objects (bucket_id, name, metadata) values
         ('logos', $1, '{"mimetype":"image/png"}'),
         ('logos', $2, '{}'),
         ('payment-receipts', $3, '{"mimetype":"image/jpeg"}'),
         ('support-files', 't/k/My File (1).png', '{}')`,
      [
        `${ids.lions}/club/logo.png`,
        `${ids.lions}/.emptyFolderPlaceholder`,
        `${ids.lions}/r.jpg`,
      ],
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

  const target = async <T extends pg.QueryResultRow>(
    sql: string,
    params: unknown[] = [],
  ): Promise<T[]> => {
    const c = new pg.Client({ connectionString: targetUrl });
    await c.connect();
    try {
      return (await c.query<T>(sql, params)).rows;
    } finally {
      await c.end();
    }
  };

  describe('the data copy', () => {
    it('a dry run checks every count and keeps nothing', async () => {
      const r = await copyDatabase({
        sourceUrl,
        targetUrl,
        dryRun: true,
        log: () => undefined,
      });
      expect(r.committed).toBe(false);
      expect(r.tables.every((x) => x.source === x.copied)).toBe(true);
      expect(
        r.tables.find((x) => x.table === 'public.ball_events')?.copied,
      ).toBe(2500);
      expect(await target('select id from public.clubs')).toEqual([]);
      // auth.sessions & co. are this API's own: never part of the copy.
      expect(r.tables.map((x) => x.table)).not.toContain('auth.sessions');
    });

    it('copies every table, the accounts and their passwords', async () => {
      const r = await copyDatabase({
        sourceUrl,
        targetUrl,
        supabaseUrl: SUPABASE,
        appPublicUrl: API,
        log: () => undefined,
      });
      expect(r.committed).toBe(true);
      expect(r.passwords).toBe(1);
      expect(r.rewrittenLinks).toBe(2);
      const users = await target<{
        email: string;
        phone: string | null;
        has: boolean;
      }>(
        'select email, phone, password_hash is not null as has from auth.users order by email',
      );
      expect(users).toEqual([
        { email: 'owner@example.com', phone: null, has: true },
        { email: 'two@example.com', phone: '+923001112223', has: false },
      ]);
    });

    it('keeps references to the same table and the match <-> fixture loop', async () => {
      const [kings] = await target<{ referred_by: string }>(
        'select referred_by from public.clubs where id = $1',
        [ids.kings],
      );
      expect(kings!.referred_by).toBe(ids.lions);
      const [m] = await target<{ fixture_id: string; short_id: string }>(
        'select fixture_id, short_id from public.matches where id = $1',
        [ids.match],
      );
      expect(m!.fixture_id).toBe(ids.fixture);
      expect(m!.short_id).toMatch(/^[0-9a-f]{8}$/);
      const [f] = await target<{ match_id: string }>(
        'select match_id from public.fixtures where id = $1',
        [ids.fixture],
      );
      expect(f!.match_id).toBe(ids.match);
    });

    it('points logo links at this API, in text and in JSON', async () => {
      const [club] = await target<{ logo_url: string }>(
        'select logo_url from public.clubs where id = $1',
        [ids.lions],
      );
      expect(club!.logo_url).toBe(
        `${API}/v1/files/logos/${ids.lions}/club/logo.png?v=2`,
      );
      const [n] = await target<{ data: { logo: string } }>(
        'select data from public.notifications',
      );
      expect(n!.data.logo).toBe(
        `${API}/v1/files/logos/${ids.lions}/team/a.png`,
      );
    });

    it('signs in with the copied password; numbers carry on after the copied ones', async () => {
      const res = await t.http
        .post('/v1/auth/password')
        .send({ email: 'OWNER@example.com', password: PASSWORD })
        .expect(200);
      expect(res.body.user.id).toBe(ids.owner);
      const ticket = await t.http
        .post('/v1/support/tickets')
        .set({ Authorization: `Bearer ${res.body.accessToken}` })
        .send({ subject: 'After the move', body: 'Hello', category: 'other' })
        .expect(201);
      expect(Number(ticket.body.number)).toBe(42);
      const [ev] = await target<{ id: string }>(
        "select max(id)::text as id from public.account_events where kind = 'signed_in'",
      );
      expect(Number(ev!.id)).toBeGreaterThan(7);
    });

    it('refuses to copy over data unless asked to replace it', async () => {
      await expect(
        copyDatabase({ sourceUrl, targetUrl, log: () => undefined }),
      ).rejects.toThrow(/--replace/);
      const r = await copyDatabase({
        sourceUrl,
        targetUrl,
        replace: true,
        log: () => undefined,
      });
      expect(r.tables.every((x) => x.source === x.copied)).toBe(true);
      const [n] = await target<{ n: number }>(
        'select count(*)::int as n from public.support_tickets',
      );
      expect(n!.n).toBe(1);
    });

    it('copies the files once, and reports names it cannot store', async () => {
      const dir = mkdtempSync(path.join(tmpdir(), 'cricket-move-'));
      const storage = storageFromEnv({
        STORAGE_DRIVER: 'local',
        STORAGE_DIR: dir,
        APP_PUBLIC_URL: API,
      });
      const asked: string[] = [];
      const files: typeof fetch = async (input, init) => {
        asked.push(input instanceof Request ? input.url : input.toString());
        expect(new Headers(init?.headers).get('authorization')).toBe(
          'Bearer service-key',
        );
        return new Response(Buffer.from('file'), {
          headers: { 'content-type': 'image/png' },
        });
      };
      const opts = {
        sourceUrl,
        supabaseUrl: SUPABASE,
        serviceRoleKey: 'service-key',
        storage,
        fetchImpl: files,
        log: () => undefined,
      };
      const first = await copyFiles(opts);
      expect(first).toMatchObject({ listed: 3, copied: 2, present: 0 });
      expect(first.failed.map((f) => f.name)).toEqual(['t/k/My File (1).png']);
      expect(asked[0]).toBe(
        `${SUPABASE}/storage/v1/object/authenticated/logos/${ids.lions}/club/logo.png`,
      );
      expect(
        (
          await storage.get('logos', `${ids.lions}/club/logo.png`)
        )?.body.toString(),
      ).toBe('file');
      const second = await copyFiles(opts);
      expect(second).toMatchObject({ copied: 0, present: 2 });
    });

    it('stops on a loop of references that cannot start empty', () => {
      const table = (key: string, parent: string): Table => ({
        key,
        sql: key,
        columns: [
          { name: 'p', type: 'uuid', generated: false, nullable: false },
        ],
        pk: ['id'],
        fks: [{ parent, cols: ['p'] }],
      });
      expect(() => loadPlan([table('a', 'b'), table('b', 'a')])).toThrow(
        /loop with no column that may be null/,
      );
    });
  });

  describe('the one switch', () => {
    it('says where everything points', async () => {
      githubVars.clear();
      const s = await readState(env());
      expect(s.supabase).toMatchObject({
        backend: 'supabase',
        ready: true,
        guardedTables: 0,
      });
      expect(s.api.backend).toBe('supabase');
      expect(s.github).toEqual({ backend: null, apiUrl: null });
    });

    it('lists what stops it, and changes nothing', async () => {
      await src.query(
        `update public.matches set status = 'live' where id = $1`,
        [ids.match],
      );
      const problems = await check(
        env({ siteOrigin: 'https://other.example' }),
        'api',
        `${API}/v1`,
      );
      await src.query(
        `update public.matches set status = 'upcoming' where id = $1`,
        [ids.match],
      );
      expect(problems.join('\n')).toMatch(/leave \/v1 off/);
      expect(problems.join('\n')).toMatch(/1 match is live/);
      expect(problems.join('\n')).toMatch(
        /does not let https:\/\/other.example in/,
      );
      expect(problems.join('\n')).toMatch(/SUPABASE_SERVICE_ROLE_KEY/);
      expect(
        await check(env({ github: undefined }), 'api', API, {
          skipFiles: true,
        }),
      ).toEqual([expect.stringMatching(/GH_TOKEN/)]);
      expect(
        await check(env(), 'api', 'http://api.example.test', {
          skipFiles: true,
        }),
      ).toEqual(
        expect.arrayContaining([expect.stringMatching(/phones need https/)]),
      );
      expect((await readState(env())).supabase!.backend).toBe('supabase');
    });

    it('notices an address that answers from another database', async () => {
      await target(
        "update public.app_settings set updated_at = now() - interval '1 day'",
      );
      const other = await check(env({ apiDbUrl: sourceUrl }), 'api', API, {
        skipFiles: true,
      });
      expect(other.join('\n')).toMatch(/another database/);
    });

    it('moves everything to the API: Supabase read-only, data copied, phones and websites told', async () => {
      await src.query(
        `insert into public.announcements (title, body) values ('Last one', 'on Supabase')`,
      );
      await switchTo(env(), 'api', API, { skipFiles: true });

      const s = await readState(env());
      expect(s.supabase).toMatchObject({ backend: 'api', apiUrl: API });
      expect(s.supabase!.guardedTables).toBeGreaterThan(50);
      expect(s.api).toEqual({ backend: 'api', apiUrl: API });
      expect(s.github).toEqual({ backend: 'api', apiUrl: API });
      expect(github.filter((g) => g.route.endsWith('/dispatches'))).toEqual([
        {
          method: 'POST',
          route: '/actions/workflows/admin-web.yml/dispatches',
          body: { ref: 'main' },
        },
      ]);

      // The last write on Supabase came over; Supabase takes no more.
      const [a] = await target<{ n: number }>(
        "select count(*)::int as n from public.announcements where title = 'Last one'",
      );
      expect(a!.n).toBe(1);
      await expect(
        src.query(
          `insert into public.announcements (title, body) values ('Late', 'refused')`,
        ),
      ).rejects.toMatchObject({ code: 'PT410' });

      // What every client reads.
      const settings = await t.http.get('/v1/settings').expect(200);
      expect(settings.body).toMatchObject({ backend: 'api', apiUrl: API });
    });

    it('running it again finishes the rest without copying over newer data', async () => {
      await target(
        `insert into public.announcements (title, body) values ('Written on the API', 'kept')`,
      );
      github.length = 0;
      await switchTo(env(), 'api', API, { skipFiles: true });
      const [a] = await target<{ n: number }>(
        "select count(*)::int as n from public.announcements where title = 'Written on the API'",
      );
      expect(a!.n).toBe(1);
      expect(github.some((g) => g.route.endsWith('/dispatches'))).toBe(true);
    });

    it('going back needs a yes, then lets Supabase take writes again', async () => {
      await expect(
        switchTo(env(), 'supabase', undefined),
      ).rejects.toBeInstanceOf(SwitchRefused);
      const lines: string[] = [];
      await switchTo(
        env({ log: (l) => lines.push(l) }),
        'supabase',
        undefined,
        { yes: true },
      );
      expect(lines.join('\n')).toMatch(
        /public.announcements \d+ here, \d+ on Supabase/,
      );

      const s = await readState(env());
      expect(s.supabase).toMatchObject({
        backend: 'supabase',
        guardedTables: 0,
      });
      expect(s.api.backend).toBe('supabase');
      expect(s.github?.backend).toBe('supabase');
      await src.query(
        `insert into public.announcements (title, body) values ('Back', 'works')`,
      );
      const settings = await t.http.get('/v1/settings').expect(200);
      expect(settings.body.backend).toBe('supabase');
    });

    it('the admin panel cannot flip the switch', async () => {
      const res = await t.http
        .patch('/v1/admin/settings')
        .send({ backend: 'api', apiUrl: 'https://evil.example' });
      expect([400, 401, 403]).toContain(res.status);
    });
  });
});
