/**
 * The one switch between Supabase and this API, for the app, the admin panel,
 * the websites and (through scripts/switch-backend.sh) the camera relay.
 *
 *   node dist/database/switch-backend.js status
 *   node dist/database/switch-backend.js check api https://api.example.com
 *   node dist/database/switch-backend.js api https://api.example.com [--force]
 *   node dist/database/switch-backend.js api https://api.example.com --fresh
 *   node dist/database/switch-backend.js check supabase
 *   node dist/database/switch-backend.js supabase --yes
 *
 * Moving to the API, in this order (it stops before changing anything if a
 * check fails, and puts Supabase back if a step before the flip fails):
 *  1. checks: the API answers at that address from this database, lets the
 *     website in (CORS), and APP_PUBLIC_URL matches; Supabase has the switch
 *     (migration 20270120000000_backend_switch.sql); no match is live (or
 *     --force); GitHub can be updated (or --skip-github);
 *  2. files copied while everything still runs;
 *  3. Supabase read-only and its cron jobs paused (backend = moving);
 *  4. the final data copy (copy-from-supabase.ts), then files added since;
 *  5. backend = api with the address, here and on Supabase: phones move;
 *  6. GitHub repository variables BACKEND=api and API_URL, and the Website
 *     workflow started: the admin panel and websites rebuild on the API.
 * Running it again after a half-done switch skips the copy (Supabase already
 * says api) and redoes the rest.
 *
 * A fresh start (api <URL> --fresh) copies nothing: this API keeps the data it
 * has (a new database: no clubs or accounts yet), for when Supabase holds
 * nothing worth keeping. It needs no Supabase settings. It sets the relay's
 * address here (RELAY_URL; a new database has none), then steps 5 and 6.
 * Supabase is only told (read-only, cron paused, phones move) when
 * SUPABASE_DB_URL is set; otherwise it is left as it is.
 *
 * Going back (supabase --yes) flips the same switches the other way. What was
 * written on this API in between stays here: it lists the tables that differ.
 *
 * Settings (the API's .env): DATABASE_URL, SUPABASE_DB_URL, SUPABASE_URL,
 * SUPABASE_SERVICE_ROLE_KEY, APP_PUBLIC_URL, storage settings, GH_TOKEN
 * (fine-grained, this repository: Variables and Actions read/write), and
 * optionally GH_REPO, GH_WORKFLOW, GH_REF, SITE_ORIGIN. A fresh start needs
 * only DATABASE_URL, APP_PUBLIC_URL, RELAY_URL (RELAY_STUDIO=0 leaves the
 * relay's studio off) and GH_TOKEN.
 */
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import pg from 'pg';
import type { StorageService } from '../infra/storage/storage.service.js';
import {
  COPIED_SCHEMAS,
  copyDatabase,
  copyFiles,
  storageFromEnv,
} from './copy-from-supabase.js';

export type Target = 'api' | 'supabase';

export interface GitHubSettings {
  token: string;
  /** owner/name */
  repo: string;
  /** The workflow that builds the admin panel and websites. */
  workflow: string;
  ref: string;
}

export interface SwitchEnv {
  /** This API's database (DATABASE_URL). */
  apiDbUrl: string;
  /** Supabase's Postgres (SUPABASE_DB_URL). Only a fresh start goes without. */
  supabaseDbUrl?: string;
  /** The camera relay's https address (RELAY_URL), for a fresh start. */
  relayUrl?: string;
  /** Whether a fresh start turns the relay's studio on (RELAY_STUDIO, default on). */
  relayStudio?: boolean;
  /** https://<ref>.supabase.co, for files and logo links. */
  supabaseUrl?: string;
  serviceRoleKey?: string;
  /** What this API calls itself (APP_PUBLIC_URL): logo links point there. */
  appPublicUrl?: string;
  /** The website's origin, which must be allowed by CORS. */
  siteOrigin: string;
  github?: GitHubSettings;
  storage?: StorageService;
  fetch: typeof fetch;
  log: (line: string) => void;
}

export interface SwitchOptions {
  /** Switch even while matches are live. */
  force?: boolean;
  /** Leave the GitHub variables alone (the websites stay where they are). */
  skipGithub?: boolean;
  /** Don't copy files (rehearsals). */
  skipFiles?: boolean;
  /** Going back to Supabase loses what was written here: confirm it. */
  yes?: boolean;
  /** Start on this database as it is: copy nothing from Supabase. */
  fresh?: boolean;
}

export interface SwitchState {
  /** null without SUPABASE_DB_URL. */
  supabase: {
    backend: string;
    apiUrl: string;
    /** switch_backend() is there (the Supabase migration ran). */
    ready: boolean;
    guardedTables: number;
    pausedJobs: number;
    liveMatches: number;
  } | null;
  api: { backend: string; apiUrl: string };
  github?: { backend: string | null; apiUrl: string | null; error?: string };
}

const trimUrl = (u: string): string => u.trim().replace(/\/+$/, '');

async function withClient<T>(
  url: string,
  name: string,
  fn: (c: pg.Client) => Promise<T>,
): Promise<T> {
  const c = new pg.Client({ connectionString: url, application_name: name });
  await c.connect();
  try {
    return await fn(c);
  } finally {
    await c.end();
  }
}

async function supabaseState(
  c: pg.ClientBase,
): Promise<NonNullable<SwitchState['supabase']>> {
  const cols = await c.query<{ n: number }>(
    `select count(*)::int as n from information_schema.columns
      where table_schema = 'public' and table_name = 'app_settings'
        and column_name in ('backend', 'api_url')`,
  );
  const ready =
    cols.rows[0]!.n === 2 &&
    (
      await c.query<{ ok: boolean }>(
        `select to_regprocedure('public.switch_backend(text, text)') is not null as ok`,
      )
    ).rows[0]!.ok;
  const row = ready
    ? (
        await c.query<{ backend: string; api_url: string }>(
          'select backend, api_url from public.app_settings where id = 1',
        )
      ).rows[0]
    : undefined;
  const guarded = await c.query<{ n: number }>(
    `select count(*)::int as n from pg_trigger where tgname = 'backend_moved_guard'`,
  );
  const paused = ready
    ? (
        await c.query<{ n: number }>(
          'select count(*)::int as n from switch_private.paused_jobs',
        )
      ).rows[0]!.n
    : 0;
  const live = await c.query<{ n: number }>(
    `select count(*)::int as n from public.matches where status = 'live'`,
  );
  return {
    backend: row?.backend ?? 'supabase',
    apiUrl: row?.api_url ?? '',
    ready,
    guardedTables: guarded.rows[0]!.n,
    pausedJobs: paused,
    liveMatches: live.rows[0]!.n,
  };
}

async function apiState(c: pg.ClientBase): Promise<SwitchState['api']> {
  const r = await c.query<{ backend: string; api_url: string }>(
    'select backend, api_url from public.app_settings where id = 1',
  );
  return {
    backend: r.rows[0]?.backend ?? 'supabase',
    apiUrl: r.rows[0]?.api_url ?? '',
  };
}

/** GitHub's REST API for the two repository variables and the Website workflow. */
class GitHub {
  constructor(
    private readonly s: GitHubSettings,
    private readonly fetchFn: typeof fetch,
  ) {}

  private call(method: string, route: string, body?: unknown) {
    return this.fetchFn(`https://api.github.com/repos/${this.s.repo}${route}`, {
      method,
      headers: {
        authorization: `Bearer ${this.s.token}`,
        accept: 'application/vnd.github+json',
        'x-github-api-version': '2022-11-28',
        'user-agent': 'cricket-backend-switch',
        ...(body ? { 'content-type': 'application/json' } : {}),
      },
      body: body ? JSON.stringify(body) : undefined,
      signal: AbortSignal.timeout(20_000),
    });
  }

  async variable(name: string): Promise<string | null> {
    const r = await this.call('GET', `/actions/variables/${name}`);
    if (r.status === 404) return null;
    if (!r.ok) throw new Error(`GitHub answered ${r.status} reading ${name}`);
    return ((await r.json()) as { value: string }).value;
  }

  /** Problems that would stop the switch from updating GitHub. */
  async problems(): Promise<string[]> {
    const out: string[] = [];
    const vars = await this.call('GET', '/actions/variables?per_page=1');
    if (!vars.ok)
      out.push(
        `GitHub: the token can't read the repository variables of ${this.s.repo} (${vars.status}). It needs Variables: read and write.`,
      );
    const wf = await this.call('GET', `/actions/workflows/${this.s.workflow}`);
    if (!wf.ok)
      out.push(
        `GitHub: can't see the workflow ${this.s.workflow} (${wf.status}). The token needs Actions: read and write.`,
      );
    return out;
  }

  async setVariable(name: string, value: string): Promise<void> {
    const r = await this.call('PATCH', `/actions/variables/${name}`, {
      name,
      value,
    });
    if (r.status === 404) {
      const c = await this.call('POST', '/actions/variables', { name, value });
      if (!c.ok)
        throw new Error(`GitHub answered ${c.status} creating ${name}`);
    } else if (!r.ok)
      throw new Error(`GitHub answered ${r.status} setting ${name}`);
  }

  async runWorkflow(): Promise<void> {
    const r = await this.call(
      'POST',
      `/actions/workflows/${this.s.workflow}/dispatches`,
      { ref: this.s.ref },
    );
    if (!r.ok)
      throw new Error(
        `GitHub answered ${r.status} starting ${this.s.workflow}`,
      );
  }
}

/** Where everything points now. */
export async function readState(env: SwitchEnv): Promise<SwitchState> {
  const supabase = env.supabaseDbUrl
    ? await withClient(env.supabaseDbUrl, 'cricket-switch', (c) =>
        supabaseState(c),
      )
    : null;
  const api = await withClient(env.apiDbUrl, 'cricket-switch', (c) =>
    apiState(c),
  );
  let github: SwitchState['github'];
  if (env.github) {
    const gh = new GitHub(env.github, env.fetch);
    try {
      github = {
        backend: await gh.variable('BACKEND'),
        apiUrl: await gh.variable('API_URL'),
      };
    } catch (err) {
      github = {
        backend: null,
        apiUrl: null,
        error: err instanceof Error ? err.message : String(err),
      };
    }
  }
  return { supabase, api, github };
}

/** Everything that would stop the switch; empty when it can go ahead. Changes nothing. */
export async function check(
  env: SwitchEnv,
  target: Target,
  apiUrl: string | undefined,
  opts: SwitchOptions = {},
): Promise<string[]> {
  const problems: string[] = [];
  const fresh = target === 'api' && !!opts.fresh;
  if (target === 'api' && !fresh && !env.supabaseDbUrl)
    problems.push(
      "SUPABASE_DB_URL isn't set, so nothing can be copied from Supabase: set it, or add --fresh to start on this API's own data (nothing copied).",
    );
  let st: SwitchState;
  try {
    st = await readState({ ...env, github: undefined });
  } catch (err) {
    return [
      `Can't read the databases: ${err instanceof Error ? err.message : String(err)}`,
    ];
  }
  const sb = st.supabase;
  if (sb && !sb.ready)
    problems.push(
      'Supabase has no switch yet: apply supabase/migrations/20270120000000_backend_switch.sql there first.',
    );

  if (target === 'api') {
    const url = apiUrl ? trimUrl(apiUrl) : '';
    let parsed: URL | undefined;
    try {
      parsed = new URL(url);
    } catch {
      problems.push(
        'Give the API address, like https://api.example.com (without /v1).',
      );
    }
    if (parsed) {
      const local = ['localhost', '127.0.0.1', '[::1]'].includes(
        parsed.hostname,
      );
      if (parsed.protocol !== 'https:' && !local)
        problems.push(`${url}: phones need https.`);
      if (parsed.pathname.endsWith('/v1'))
        problems.push(`${url}: leave /v1 off the address.`);
      if (env.appPublicUrl && trimUrl(env.appPublicUrl) !== url)
        problems.push(
          `APP_PUBLIC_URL is ${env.appPublicUrl}, not ${url}: set it to the address phones will use (logo links and files point there).`,
        );
      problems.push(...(await apiProblems(env, url)));
    }
    if (!fresh && sb?.backend === 'api' && st.api.backend !== 'api')
      problems.push(
        "Supabase says everything moved, but this database doesn't: it won't copy again over what was written here. If this database is a fresh or test copy, run `supabase --yes` first, then switch again.",
      );
    if (sb && sb.backend !== 'api' && sb.liveMatches > 0 && !opts.force)
      problems.push(
        `${sb.liveMatches} match${sb.liveMatches === 1 ? ' is' : 'es are'} live on Supabase: switch when ${sb.liveMatches === 1 ? 'it ends' : 'they end'}, or add --force.`,
      );
    if (fresh) problems.push(...(await relayProblems(env)));
    else if (
      env.supabaseDbUrl &&
      !opts.skipFiles &&
      !(env.supabaseUrl && env.serviceRoleKey && env.storage)
    )
      problems.push(
        'Files: set SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY to copy logos, receipts and support files (or add --skip-files).',
      );
  } else if (
    (sb ? sb.backend === 'api' : st.api.backend === 'api') &&
    !opts.yes
  ) {
    problems.push(
      'Going back leaves what was written on the new server since the switch there (add --yes once you have read that).',
    );
  }

  if (!opts.skipGithub) {
    if (!env.github)
      problems.push(
        'GitHub: set GH_TOKEN (fine-grained, this repository, Variables and Actions read/write) so the admin panel and websites move too, or add --skip-github.',
      );
    else {
      try {
        problems.push(...(await new GitHub(env.github, env.fetch).problems()));
      } catch (err) {
        problems.push(
          `GitHub: ${err instanceof Error ? err.message : String(err)}`,
        );
      }
    }
  }
  return problems;
}

/** The API at that address is up, uses this database and lets the website in. */
async function apiProblems(env: SwitchEnv, url: string): Promise<string[]> {
  const out: string[] = [];
  const get = async (p: string, init?: RequestInit) =>
    env.fetch(`${url}${p}`, {
      ...init,
      signal: AbortSignal.timeout(15_000),
    });
  try {
    const ready = await get('/health/ready');
    if (!ready.ok) out.push(`${url}/health/ready answered ${ready.status}.`);
  } catch (err) {
    return [
      `${url} does not answer: ${err instanceof Error ? err.message : String(err)}`,
    ];
  }
  try {
    const res = await get('/v1/settings');
    const served = res.ok
      ? ((await res.json()) as { updatedAt?: string }).updatedAt
      : undefined;
    const mine = await withClient(env.apiDbUrl, 'cricket-switch', async (c) => {
      const r = await c.query<{ at: Date }>(
        'select updated_at as at from public.app_settings where id = 1',
      );
      return r.rows[0]?.at.toISOString();
    });
    if (!served || served !== mine)
      out.push(
        `${url} answers from another database than DATABASE_URL (settings from ${served ?? 'nowhere'}, here ${mine ?? 'none'}).`,
      );
  } catch (err) {
    out.push(
      `${url}/v1/settings: ${err instanceof Error ? err.message : String(err)}`,
    );
  }
  try {
    const pre = await get('/v1/settings', {
      method: 'OPTIONS',
      headers: {
        origin: env.siteOrigin,
        'access-control-request-method': 'GET',
      },
    });
    if (pre.headers.get('access-control-allow-origin') !== env.siteOrigin)
      out.push(
        `The API does not let ${env.siteOrigin} in: add it to CORS_ORIGINS and restart the API.`,
      );
  } catch (err) {
    out.push(`CORS check: ${err instanceof Error ? err.message : String(err)}`);
  }
  return out;
}

/** The relay's address that this database already has ('' when none). */
async function relayUrlHere(env: SwitchEnv): Promise<string> {
  return withClient(env.apiDbUrl, 'cricket-switch', async (c) => {
    const r = await c.query<{ url: string }>(
      'select url from relay_private.config where id = 1',
    );
    return r.rows[0]?.url ?? '';
  });
}

/** A fresh start sets the relay's address here, so it must know it. */
async function relayProblems(env: SwitchEnv): Promise<string[]> {
  if (env.relayUrl) {
    return /^https:\/\/[^/]+$/.test(trimUrl(env.relayUrl))
      ? []
      : [
          `RELAY_URL is ${env.relayUrl}: give the camera relay's https address, like https://cam.example.com.`,
        ];
  }
  return (await relayUrlHere(env))
    ? []
    : [
        "RELAY_URL isn't set and this database has no relay address: set it to the camera relay's address (like https://cam.example.com), so camera pages know where to send video.",
      ];
}

/** SUPABASE_DB_URL, which check() made sure of before anything uses it. */
function supabaseDb(env: SwitchEnv): string {
  if (!env.supabaseDbUrl) throw new Error('SUPABASE_DB_URL is not set.');
  return env.supabaseDbUrl;
}

async function setApiSwitch(
  env: SwitchEnv,
  backend: string,
  url: string,
): Promise<void> {
  await withClient(env.apiDbUrl, 'cricket-switch', (c) =>
    c.query(
      'update public.app_settings set backend = $1, api_url = $2 where id = 1',
      [backend, url],
    ),
  );
}

async function setSupabaseSwitch(
  env: SwitchEnv,
  backend: string,
  url: string | null,
): Promise<Record<string, unknown>> {
  return withClient(supabaseDb(env), 'cricket-switch', async (c) => {
    const r = await c.query<{ r: Record<string, unknown> }>(
      'select public.switch_backend($1, $2) as r',
      [backend, url],
    );
    return r.rows[0]!.r;
  });
}

async function copyAllFiles(env: SwitchEnv, when: string): Promise<void> {
  if (!env.supabaseUrl || !env.serviceRoleKey || !env.storage) return;
  const r = await copyFiles({
    sourceUrl: supabaseDb(env),
    supabaseUrl: env.supabaseUrl,
    serviceRoleKey: env.serviceRoleKey,
    storage: env.storage,
    log: env.log,
  });
  env.log(
    `Files ${when}: ${r.copied} copied, ${r.present} already here, ${r.failed.length} failed (of ${r.listed}).`,
  );
}

async function tablesThatDiffer(env: SwitchEnv): Promise<string[]> {
  const counts = async (url: string) =>
    withClient(url, 'cricket-switch', async (c) => {
      const t = await c.query<{ key: string }>(
        `select n.nspname || '.' || c.relname as key
           from pg_class c join pg_namespace n on n.oid = c.relnamespace
          where c.relkind in ('r', 'p') and n.nspname = any($1)`,
        [COPIED_SCHEMAS],
      );
      const out = new Map<string, number>();
      for (const { key } of t.rows) {
        const name = key
          .split('.')
          .map((p) => `"${p.replace(/"/g, '""')}"`)
          .join('.');
        const r = await c.query<{ n: number }>(
          `select count(*)::int as n from ${name}`,
        );
        out.set(key, r.rows[0]!.n);
      }
      return out;
    });
  const here = await counts(env.apiDbUrl);
  const there = await counts(supabaseDb(env));
  return [...here]
    .filter(([k, n]) => there.has(k) && there.get(k) !== n)
    .map(([k, n]) => `${k} ${n} here, ${there.get(k)} on Supabase`);
}

/**
 * Moves everything to the API at apiUrl, or back to Supabase. Runs check()
 * first and changes nothing if it finds a problem.
 */
export async function switchTo(
  env: SwitchEnv,
  target: Target,
  apiUrl: string | undefined,
  opts: SwitchOptions = {},
): Promise<void> {
  const problems = await check(env, target, apiUrl, opts);
  if (problems.length) throw new SwitchRefused(problems);
  const st = await readState({ ...env, github: undefined });
  const gh =
    env.github && !opts.skipGithub ? new GitHub(env.github, env.fetch) : null;

  if (target === 'api') {
    const url = trimUrl(apiUrl!);
    if (opts.fresh) {
      await startFresh(env, st, url);
    } else if (st.supabase!.backend === 'api' && st.api.backend === 'api') {
      env.log('Supabase and this API already say api: no copy, only the rest.');
      if (st.supabase!.apiUrl !== url || st.api.apiUrl !== url) {
        await setApiSwitch(env, 'api', url);
        await setSupabaseSwitch(env, 'api', url);
        env.log(`The address phones use is now ${url}.`);
      }
    } else {
      if (!opts.skipFiles) await copyAllFiles(env, 'before the switch');
      const frozen = await setSupabaseSwitch(env, 'moving', url);
      env.log(
        `Supabase is read-only now (${String(frozen.guarded_tables)} tables) and its ${String(frozen.paused_jobs)} cron jobs are paused.`,
      );
      try {
        const report = await copyDatabase({
          sourceUrl: supabaseDb(env),
          targetUrl: env.apiDbUrl,
          replace: true,
          supabaseUrl: env.supabaseUrl,
          appPublicUrl: env.appPublicUrl,
          log: env.log,
        });
        const rows = report.tables.reduce((n, t) => n + t.copied, 0);
        env.log(
          `Data copied: ${report.tables.length} tables, ${rows} rows, counts match; ${report.passwords} accounts with a password.`,
        );
        if (!opts.skipFiles) await copyAllFiles(env, 'added since');
        await setApiSwitch(env, 'api', url);
        await setSupabaseSwitch(env, 'api', url);
      } catch (err) {
        env.log(
          'Something failed before phones were told to move: putting Supabase back.',
        );
        await setApiSwitch(env, 'supabase', st.api.apiUrl).catch(
          () => undefined,
        );
        await setSupabaseSwitch(env, 'supabase', null);
        throw err;
      }
      env.log(`Phones move to ${url} (the switch says api on both sides).`);
    }
    if (gh) {
      await gh.setVariable('BACKEND', 'api');
      await gh.setVariable('API_URL', url);
      await gh.runWorkflow();
      env.log(
        `GitHub: BACKEND=api and API_URL=${url}; the Website workflow is rebuilding the admin panel and websites.`,
      );
    }
    return;
  }

  if (st.supabase?.backend === 'api') {
    const differ = await tablesThatDiffer(env);
    if (differ.length) {
      env.log('These stay on the new server (not copied back):');
      for (const d of differ) env.log(`  ${d}`);
    }
  }
  await setApiSwitch(env, 'supabase', st.api.apiUrl);
  if (st.supabase) {
    const back = await setSupabaseSwitch(env, 'supabase', null);
    env.log(
      `Supabase takes writes again and its cron jobs run (${String(back.guarded_tables)} guards left). Phones move back.`,
    );
  } else {
    env.log(
      "This API says supabase again and its scheduled jobs stop. Supabase itself wasn't touched (no SUPABASE_DB_URL). Phones move back.",
    );
  }
  if (gh) {
    await gh.setVariable('BACKEND', 'supabase');
    await gh.runWorkflow();
    env.log(
      'GitHub: BACKEND=supabase; the Website workflow is rebuilding the admin panel and websites on Supabase.',
    );
  }
}

/**
 * A fresh start: nothing is copied. The relay's address is set here, then
 * this API says api (its jobs start), then Supabase is told if it is set up.
 * In that order, so a failure half-way leaves phones where they were;
 * running it again finishes it.
 */
async function startFresh(
  env: SwitchEnv,
  st: SwitchState,
  url: string,
): Promise<void> {
  if (env.relayUrl) {
    const relay = trimUrl(env.relayUrl);
    const studio = env.relayStudio ?? true;
    await withClient(env.apiDbUrl, 'cricket-switch', (c) =>
      c.query(
        'update relay_private.config set url = $1, studio = $2, updated_at = now() where id = 1',
        [relay, studio],
      ),
    );
    env.log(`The camera relay is ${relay} (studio ${studio ? 'on' : 'off'}).`);
  }
  await setApiSwitch(env, 'api', url);
  env.log(
    'This API runs on its own data from now on (nothing was copied from Supabase), and its scheduled jobs start.',
  );
  if (st.supabase) {
    const r = await setSupabaseSwitch(env, 'api', url);
    env.log(
      `Supabase is read-only now (${String(r.guarded_tables)} tables), its ${String(r.paused_jobs)} cron jobs are paused, and phones move to ${url}.`,
    );
  } else {
    env.log(
      `Supabase wasn't touched (no SUPABASE_DB_URL): phones that read the switch there stay on Supabase; those that read it here (${url}/v1/settings) use this API.`,
    );
  }
}

export class SwitchRefused extends Error {
  constructor(readonly problems: string[]) {
    super(
      `Nothing was changed:\n${problems.map((p) => `  - ${p}`).join('\n')}`,
    );
  }
}

/** The settings, from the environment (the API's .env). */
export function switchEnvFrom(e: NodeJS.ProcessEnv): SwitchEnv {
  if (!e.DATABASE_URL)
    throw new Error('Set DATABASE_URL (this API) in the API settings.');
  const filesReady = !!(e.SUPABASE_URL && e.SUPABASE_SERVICE_ROLE_KEY);
  return {
    apiDbUrl: e.DATABASE_URL,
    supabaseDbUrl: e.SUPABASE_DB_URL || undefined,
    relayUrl: e.RELAY_URL || undefined,
    relayStudio: !['0', 'off', 'false', 'no'].includes(
      (e.RELAY_STUDIO ?? '').trim().toLowerCase(),
    ),
    supabaseUrl: e.SUPABASE_URL ? trimUrl(e.SUPABASE_URL) : undefined,
    serviceRoleKey: e.SUPABASE_SERVICE_ROLE_KEY,
    appPublicUrl: e.APP_PUBLIC_URL,
    siteOrigin: trimUrl(e.SITE_ORIGIN || 'https://cricket.fawadiqbal.dev'),
    github: e.GH_TOKEN
      ? {
          token: e.GH_TOKEN,
          repo: e.GH_REPO || 'fawadeqbal/cricket-club-app',
          workflow: e.GH_WORKFLOW || 'admin-web.yml',
          ref: e.GH_REF || 'main',
        }
      : undefined,
    storage: filesReady ? storageFromEnv(e) : undefined,
    fetch,
    log: (line) => console.log(line),
  };
}

function printState(s: SwitchState): void {
  const sb = s.supabase;
  console.log(
    sb
      ? `Supabase:  ${sb.ready ? sb.backend : 'no switch yet (apply the migration)'}${sb.apiUrl ? ` -> ${sb.apiUrl}` : ''}` +
          `${sb.guardedTables ? `, read-only (${sb.guardedTables} tables)` : ''}` +
          `${sb.pausedJobs ? `, ${sb.pausedJobs} cron jobs paused` : ''}` +
          `${sb.liveMatches ? `, ${sb.liveMatches} live matches` : ''}`
      : 'Supabase:  not connected (no SUPABASE_DB_URL)',
  );
  console.log(
    `This API:  ${s.api.backend}${s.api.apiUrl ? ` -> ${s.api.apiUrl}` : ''}`,
  );
  if (s.github)
    console.log(
      s.github.error
        ? `GitHub:    can't read the variables (${s.github.error})`
        : `GitHub:    BACKEND=${s.github.backend ?? '(unset)'} API_URL=${s.github.apiUrl ?? '(unset)'}`,
    );
}

async function main(): Promise<number> {
  const argv = process.argv.slice(2);
  const flags = new Set(argv.filter((a) => a.startsWith('--')));
  const args = argv.filter((a) => !a.startsWith('--'));
  const opts: SwitchOptions = {
    force: flags.has('--force'),
    yes: flags.has('--yes'),
    skipGithub: flags.has('--skip-github'),
    skipFiles: flags.has('--skip-files'),
    fresh: flags.has('--fresh'),
  };
  const word = (w: string | undefined): Target | undefined =>
    w === 'api' || w === 'nestjs'
      ? 'api'
      : w === 'supabase'
        ? 'supabase'
        : undefined;
  const env = switchEnvFrom(process.env);
  const [cmd, a1, a2] = args;

  if (cmd === 'status' || !cmd) {
    printState(await readState(env));
    return 0;
  }
  if (cmd === 'check') {
    const target = word(a1);
    if (!target) throw new Error('check api <URL> or check supabase');
    const problems = await check(env, target, a2, opts);
    if (problems.length) {
      console.log('Not ready:');
      for (const p of problems) console.log(`  - ${p}`);
      return 1;
    }
    console.log(`Ready to switch to ${target}.`);
    return 0;
  }
  const target = word(cmd);
  if (!target)
    throw new Error(
      'Use: status | check api <URL> [--fresh] | check supabase | api <URL> [--fresh] | supabase',
    );
  await switchTo(env, target, a1, opts);
  printState(await readState(env));
  return 0;
}

const isMain =
  process.argv[1] &&
  path.resolve(process.argv[1]) === fileURLToPath(import.meta.url);
if (isMain) {
  main()
    .then((code) => process.exit(code))
    .catch((err: unknown) => {
      console.error(err instanceof Error ? err.message : err);
      process.exit(1);
    });
}
