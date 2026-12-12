// End-to-end checks of the live site.
// 1. The Contact us page, in English and Urdu: it loads, the form has its
//    fields and the script turned it on (Supabase settings baked in), and a
//    made-up ticket link shows the not-found message. Nothing is sent.
// 2. With CODE, a public match or tournament page: it loads, joins Supabase
//    Realtime, and picks up a change to the match within a few seconds.
//   SITE_URL=... CODE=b66e7415 WAIT=240 node tool/public_site/smoke.mjs
//   SITE_URL=http://127.0.0.1:8080/ node tool/public_site/smoke.mjs   (contact page only)
// CONTACT=0 skips the contact page; CHROME=<path> uses that browser.
import { chromium } from 'playwright';

const site = (process.env.SITE_URL || 'https://cricket.fawadiqbal.dev/').replace(/\/?$/, '/');
const kind = process.env.KIND || 'm';
const code = process.env.CODE;
const wait = +(process.env.WAIT || 240) * 1000;
const out = process.env.OUT || 'smoke';
const log = (...a) => console.log(new Date().toISOString().slice(11, 19), ...a);

const browser = await chromium.launch(process.env.CHROME ? { executablePath: process.env.CHROME } : {});
let failed = 0;

if (process.env.CONTACT !== '0') {
  const FIELDS = ['#ct-name', '#ct-email', '#ct-phone', '#ct-category', '#ct-subject', '#ct-body', '#ct-files'];
  for (const [lang, path] of [['en', 'contact/'], ['ur', 'ur/contact/']]) {
    const page = await browser.newPage({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 2 });
    const errors = [];
    page.on('pageerror', (e) => errors.push(e.message));
    const problems = [];
    const res = await page.goto(site + path);
    if (res.status() !== 200) problems.push(`status ${res.status()}`);
    const info = await page.evaluate((fields) => ({
      lang: document.documentElement.lang, dir: document.documentElement.dir,
      title: document.title, canonical: document.querySelector('link[rel=canonical]')?.href || '',
      missing: fields.filter((f) => !document.querySelector(f)),
      topics: document.querySelectorAll('#ct-category option').length,
      honeypot: !!document.querySelector('.ct-hp input[name=website]'),
      footer: !!document.querySelector('.foot a[href$="contact/"]'),
    }), FIELDS);
    if (info.lang !== lang) problems.push(`lang ${info.lang}`);
    if (info.dir !== (lang === 'ur' ? 'rtl' : 'ltr')) problems.push(`dir ${info.dir}`);
    if (info.missing.length) problems.push(`missing ${info.missing.join(', ')}`);
    if (info.topics !== 7) problems.push(`${info.topics} topics`);
    if (!info.honeypot) problems.push('no honeypot field');
    if (!info.footer) problems.push('no Contact us link in the footer');
    try {
      await page.waitForFunction(() => !document.querySelector('[data-fields]').disabled, null, { timeout: 10000 });
    } catch {
      problems.push('form still off (no Supabase settings, or the script failed)');
    }
    await page.screenshot({ path: `${out}-contact-${lang}.png`, fullPage: true });
    // A made-up link: the page asks support_web_ticket and shows "not found".
    await page.goto(`${site}${path}#t=${'0'.repeat(64)}`);
    try {
      await page.waitForSelector('[data-view="missing"]:not([hidden])', { timeout: 15000 });
    } catch {
      problems.push('a wrong ticket link does not show the not-found message');
    }
    if (errors.length) problems.push(`page errors: ${errors.join(' | ')}`);
    log('contact', lang, problems.length ? 'FAILED: ' + problems.join('; ') : 'ok', JSON.stringify({ title: info.title, canonical: info.canonical }));
    failed += problems.length ? 1 : 0;
    await page.close();
  }
}
if (!code) {
  await browser.close();
  process.exit(failed ? 1 : 0);
}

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
process.exit(failed ? 1 : 0);
