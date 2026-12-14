// The accounts service: the one part of the relay that talks to Facebook's
// Graph API. The backend queues the calls; this takes them (accounts_claim,
// or POST /v1/relay/accounts/claim), adds nothing of its own, calls Facebook
// and hands each answer back (accounts_done, or .../jobs/:id/done). The
// backend finishes the step. While this runs, the backend makes no Facebook
// calls of its own for the relay's work.
//
// RELAY_BACKEND picks the backend: supabase (the default) or api (the NestJS
// API at API_URL, with RELAY_SECRET in x-relay-secret).
'use strict';

const fs = require('fs');

const SUPABASE_URL = (process.env.SUPABASE_URL || '').replace(/\/$/, '');
const SUPABASE_KEY = process.env.SUPABASE_KEY || '';
const RELAY_SECRET = process.env.RELAY_SECRET || '';
const RELAY_BACKEND = (process.env.RELAY_BACKEND || 'supabase').trim().toLowerCase();
const API_URL = (process.env.API_URL || '').replace(/\/$/, '');
const POLL_MS = +(process.env.ACCOUNTS_POLL_MS || 1000);
const GRAPH_TIMEOUT_MS = +(process.env.GRAPH_TIMEOUT_MS || 10000);
const HEARTBEAT_FILE = process.env.HEARTBEAT_FILE || '/tmp/accounts-heartbeat';
const BATCH = +(process.env.ACCOUNTS_BATCH || 10);

const log = (...a) => console.log(new Date().toISOString().slice(11, 19), ...a);

async function rpc(fn, args, timeoutMs = 10000) {
  const ctl = new AbortController();
  const t = setTimeout(() => ctl.abort(), timeoutMs);
  try {
    const r = await fetch(`${SUPABASE_URL}/rest/v1/rpc/${fn}`, {
      method: 'POST', signal: ctl.signal,
      headers: { apikey: SUPABASE_KEY, 'Content-Type': 'application/json' },
      body: JSON.stringify(args),
    });
    const body = await r.text();
    if (!r.ok) throw new Error(`${fn} ${r.status} ${body.slice(0, 160)}`);
    return body ? JSON.parse(body) : null;
  } finally { clearTimeout(t); }
}

/** The NestJS API: /v1/relay/<path>, with the shared secret. */
async function api(method, path, body, timeoutMs = 10000) {
  const ctl = new AbortController();
  const t = setTimeout(() => ctl.abort(), timeoutMs);
  try {
    const r = await fetch(`${API_URL}/v1/relay/${path}`, {
      method, signal: ctl.signal,
      headers: { 'x-relay-secret': RELAY_SECRET, 'Content-Type': 'application/json' },
      body: body === undefined ? undefined : JSON.stringify(body),
    });
    const text = await r.text();
    if (!r.ok) throw new Error(`${path} ${r.status} ${text.slice(0, 160)}`);
    return text ? JSON.parse(text) : null;
  } finally { clearTimeout(t); }
}

/** The two calls, the same answers from either backend. */
const backend = RELAY_BACKEND === 'api'
  ? {
    claim: (max) => api('POST', 'accounts/claim', { max }),
    done: (id, status, body, usage) => api('POST', `accounts/jobs/${id}/done`, { status, body, usage }),
  }
  : {
    claim: (max) => rpc('accounts_claim', { p_secret: RELAY_SECRET, p_max: max }),
    done: (id, status, body, usage) => rpc('accounts_done', { p_secret: RELAY_SECRET, p_id: id, p_status: status, p_body: body, p_usage: usage }),
  };

function form(params) {
  const q = new URLSearchParams();
  for (const [k, v] of Object.entries(params || {})) {
    q.append(k, typeof v === 'string' ? v : JSON.stringify(v));
  }
  return q;
}

function headerJson(res, name) {
  const v = res.headers.get(name);
  if (!v) return null;
  try { return JSON.parse(v); } catch (e) { return null; }
}

/** One Graph call: {status, body, usage}. Never throws. */
async function graph(base, job) {
  const ctl = new AbortController();
  const t = setTimeout(() => ctl.abort(), GRAPH_TIMEOUT_MS);
  const url = `${base}/${job.path}`;
  try {
    const res = job.method === 'GET'
      ? await fetch(`${url}?${form(job.params)}`, { signal: ctl.signal })
      : await fetch(url, { method: 'POST', signal: ctl.signal, body: form(job.params) });
    const text = await res.text();
    let body;
    try { body = JSON.parse(text); } catch (e) { body = { raw: text.slice(0, 300) }; }
    const usage = {};
    const app = headerJson(res, 'x-app-usage');
    const buc = headerJson(res, 'x-business-use-case-usage');
    if (app) usage.app = app;
    if (buc) usage.buc = buc;
    return { status: res.status, body, usage: Object.keys(usage).length ? usage : null };
  } catch (e) {
    const why = ctl.signal.aborted ? 'timed out' : e.message;
    return { status: 0, body: { error: { message: `Facebook didn't answer: ${String(why).slice(0, 120)}` } }, usage: null };
  } finally { clearTimeout(t); }
}

async function run(base, job) {
  const r = await graph(base, job);
  if (r.status !== 200) log(`job ${job.id} ${job.method} ${job.path}: HTTP ${r.status}`);
  try {
    await backend.done(job.id, r.status, r.body, r.usage);
  } catch (e) {
    // Not handed back: the backend gives the job out again after a minute.
    log(`job ${job.id} not handed back: ${e.message}`);
  }
}

let stopping = false;
async function loop() {
  while (!stopping) {
    let got = 0;
    try {
      const out = await backend.claim(BATCH);
      const base = (out && out.graph || 'https://graph.facebook.com/v21.0').replace(/\/$/, '');
      const jobs = (out && out.jobs) || [];
      got = jobs.length;
      await Promise.all(jobs.map((j) => run(base, j)));
      fs.writeFileSync(HEARTBEAT_FILE, String(Date.now()));
    } catch (e) {
      log('claim:', e.message);
    }
    await new Promise((r) => setTimeout(r, got ? 0 : POLL_MS));
  }
}

function main() {
  if (!['supabase', 'api'].includes(RELAY_BACKEND)) { log(`RELAY_BACKEND must be supabase or api, not ${RELAY_BACKEND}`); process.exit(1); }
  const need = RELAY_BACKEND === 'api' ? ['API_URL', 'RELAY_SECRET'] : ['SUPABASE_URL', 'SUPABASE_KEY', 'RELAY_SECRET'];
  const missing = need.filter((k) => !process.env[k]);
  if (missing.length) { log('missing settings:', missing.join(', ')); process.exit(1); }
  log(`accounts: taking Facebook calls from ${RELAY_BACKEND === 'api' ? `the API (${API_URL})` : 'Supabase'}`);
  loop();
  const bye = () => { stopping = true; setTimeout(() => process.exit(0), 200); };
  process.on('SIGTERM', bye); process.on('SIGINT', bye);
}

if (require.main === module) main();
module.exports = { form, graph, backend };
