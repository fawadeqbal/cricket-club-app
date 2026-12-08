// End-to-end check of a live public page: it loads, joins Supabase Realtime,
// and picks up a change to the match within a few seconds.
//   SITE_URL=... CODE=b66e7415 WAIT=240 node tool/public_site/smoke.mjs
import { chromium } from 'playwright';

const site = (process.env.SITE_URL || 'https://fawadeqbal.github.io/cricket-club-app/').replace(/\/?$/, '/');
const kind = process.env.KIND || 'm';
const code = process.env.CODE;
const wait = +(process.env.WAIT || 240) * 1000;
const out = process.env.OUT || 'smoke';
const log = (...a) => console.log(new Date().toISOString().slice(11, 19), ...a);

const browser = await chromium.launch();
const page = await browser.newPage({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 2 });
page.on('console', (m) => { if (m.type() === 'error' || m.type() === 'warning') log('console', m.type(), m.text()); });
page.on('pageerror', (e) => log('page error', e.message));
const url = `${site}${kind}/${code}`;
const res = await page.goto(url);
log('opened', url, 'status', res.status());
await page.waitForFunction(() => window.__public && (window.__public.data || window.__public.err), null, { timeout: 30000 });
const first = await page.evaluate(() => ({ state: window.__public.data?.state, status: window.__public.data?.status, updated: window.__public.data?.updated_at, err: String(window.__public.err || '') }));
log('loaded', JSON.stringify(first));
await page.screenshot({ path: `${out}-start.png`, fullPage: true });
try {
  await page.waitForFunction(() => window.__public.conn === 'live', null, { timeout: 30000 });
  log('realtime: SUBSCRIBED');
} catch {
  log('realtime: not subscribed, conn =', await page.evaluate(() => window.__public.conn));
}
const t0 = Date.now();
let changed = null;
while (Date.now() - t0 < wait) {
  const s = await page.evaluate(() => ({ updated: window.__public.data?.updated_at, events: window.__public.events || 0, conn: window.__public.conn }));
  if (s.events > 0 || s.updated !== first.updated) { changed = s; break; }
  await page.waitForTimeout(500);
}
if (changed) {
  await page.waitForTimeout(1500);
  const s = await page.evaluate(() => ({ updated: window.__public.data?.updated_at, events: window.__public.events || 0, conn: window.__public.conn }));
  log('change seen after', Math.round((Date.now() - t0) / 1000), 's:', JSON.stringify(s), s.events ? '(pushed by realtime)' : '(found by polling)');
} else {
  log('no change within', wait / 1000, 's');
}
await page.screenshot({ path: `${out}-end.png`, fullPage: true });
await page.setViewportSize({ width: 1280, height: 900 });
await page.waitForTimeout(500);
await page.screenshot({ path: `${out}-desktop.png`, fullPage: true });
await browser.close();
