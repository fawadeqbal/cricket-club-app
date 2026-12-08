// Adds the public match and tournament pages to the GitHub Pages site.
//
//   node tool/public_site/build.mjs <site dir>
//
// 1. Copies web_public/pub (page script, styles, vendored supabase-js).
// 2. Writes m/index.html and t/index.html, and turns the admin's 404.html into
//    a router so any /m/<code> or /t/<code> link opens the public page.
// 3. Asks Supabase for public matches and tournaments changed in the last
//    RECENT_DAYS days and writes a real page for each one, with link-preview
//    tags and a 1200x630 og.png, so WhatsApp shows the score in the preview.
// 4. Writes pub/index.json; the workflow compares it with the live site to
//    skip deploys when nothing changed.
//
// Environment: SITE_URL, BASE, SUPABASE_URL, SUPABASE_KEY, APK_URL, OG_TZ,
// RECENT_DAYS, GITHUB_SHA. Without SUPABASE_URL it only writes the shell pages.
import { createHash } from 'node:crypto';
import { cpSync, existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const require = createRequire(import.meta.url);
const here = dirname(fileURLToPath(import.meta.url));
const root = resolve(here, '../..');
const site = resolve(process.argv[2] || 'build/web');
const env = process.env;
const BASE = env.BASE || '/cricket-club-app/';
const SITE_URL = (env.SITE_URL || 'https://fawadeqbal.github.io/cricket-club-app/').replace(/\/?$/, '/');
const SUPABASE_URL = env.SUPABASE_URL || '';
const SUPABASE_KEY = env.SUPABASE_KEY || '';
const APK_URL = env.APK_URL || 'https://github.com/fawadeqbal/cricket-club-app/releases/latest/download/cricket-club-manager.apk';
const OG_TZ = env.OG_TZ || 'Asia/Karachi';
const RECENT_DAYS = +(env.RECENT_DAYS || 45);

const esc = (s) => String(s ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]);
const write = (p, s) => { mkdirSync(dirname(p), { recursive: true }); writeFileSync(p, s); };

// ---------------------------------------------------------------- assets
const pubSrc = join(root, 'web_public/pub');
cpSync(pubSrc, join(site, 'pub'), { recursive: true });
const VER = createHash('sha1')
  .update(['app.js', 'app.css', 'og.js'].map((f) => readFileSync(join(pubSrc, f))).join('\n'))
  .digest('hex').slice(0, 10);
const CFG = JSON.stringify({ url: SUPABASE_URL, key: SUPABASE_KEY, site: SITE_URL, apk: APK_URL });
const template = readFileSync(join(root, 'web_public/page.html'), 'utf8');

function pageHtml({ title, meta = '' }) {
  return template
    .replaceAll('__BASE__', BASE)
    .replaceAll('__TITLE__', esc(title))
    .replaceAll('__META__', meta)
    .replaceAll('__VER__', VER)
    .replaceAll('__SUPABASE__', SUPABASE_URL || 'https://supabase.co')
    .replaceAll('__CFG__', CFG.replace(/</g, '\\u003c'));
}

function ogMeta({ title, description, url, image }) {
  return [
    `<meta name="description" content="${esc(description)}">`,
    `<meta property="og:type" content="website">`,
    `<meta property="og:site_name" content="Club Manager">`,
    `<meta property="og:title" content="${esc(title)}">`,
    `<meta property="og:description" content="${esc(description)}">`,
    `<meta property="og:url" content="${esc(url)}">`,
    image ? `<meta property="og:image" content="${esc(image)}">` : '',
    image ? `<meta property="og:image:width" content="1200">\n<meta property="og:image:height" content="630">` : '',
    `<meta name="twitter:card" content="${image ? 'summary_large_image' : 'summary'}">`,
  ].filter(Boolean).join('\n');
}

const generic = {
  title: 'Live cricket score · Club Manager',
  description: 'Ball-by-ball live scores, scorecards and results from club cricket, scored with Club Manager.',
};
for (const k of ['m', 't']) {
  write(join(site, k, 'index.html'), pageHtml({ title: generic.title, meta: ogMeta({ ...generic, url: SITE_URL + k + '/' }) }));
}

// ---------------------------------------------------------------- 404 router
// The admin panel needs 404.html for its own deep links, so the router only
// takes over for /m/<code> and /t/<code>.
const adminIndex = join(site, 'index.html');
if (existsSync(adminIndex)) {
  let html = readFileSync(adminIndex, 'utf8');
  const boot = /<script src="flutter_bootstrap\.js" async><\/script>/;
  if (!boot.test(html)) throw new Error('flutter_bootstrap.js tag not found in index.html');
  const headIn = `<script>
(function () {
  if (!/\\/(m|t)\\/[A-Za-z0-9-]{4,40}\\/?$/.test(location.pathname)) return;
  window.__publicRoute = true;
  document.write('<meta name="viewport" content="width=device-width, initial-scale=1">' +
    '<meta name="theme-color" content="#0F5C46">' +
    '<link rel="stylesheet" href="https://fonts.googleapis.com/css2?family=Inter:wght@400;500;600;700&family=Space+Grotesk:wght@500;600;700&display=swap">' +
    '<link rel="stylesheet" href="pub/app.css?v=${VER}">');
})();
</script>`;
  const bodyIn = `<script>
if (window.__publicRoute) {
  window.PUBLIC_CFG = ${CFG.replace(/</g, '\\u003c')};
  document.write('<div id="app"></div><script src="pub/og.js?v=${VER}"><\\/script><script src="pub/app.js?v=${VER}"><\\/script>');
} else {
  var s = document.createElement('script'); s.src = 'flutter_bootstrap.js'; s.async = true; document.body.appendChild(s);
}
</script>`;
  html = html.replace(/(<base [^>]*>)/, `$1\n${headIn}`).replace(boot, bodyIn);
  write(join(site, '404.html'), html);
}

// ---------------------------------------------------------------- per-match pages
async function recent() {
  if (!SUPABASE_URL || !SUPABASE_KEY) return [];
  const since = new Date(Date.now() - RECENT_DAYS * 86400e3).toISOString();
  const res = await fetch(`${SUPABASE_URL}/rest/v1/rpc/public_recent`, {
    method: 'POST',
    headers: { apikey: SUPABASE_KEY, 'Content-Type': 'application/json' },
    body: JSON.stringify({ since }),
  });
  if (!res.ok) throw new Error(`public_recent: HTTP ${res.status} ${await res.text()}`);
  return res.json();
}

let canvas = null;
try {
  canvas = require('@napi-rs/canvas');
  const fonts = join(root, 'assets/fonts');
  canvas.GlobalFonts.registerFromPath(join(fonts, 'Inter.ttf'), 'Inter');
  canvas.GlobalFonts.registerFromPath(join(fonts, 'SpaceGrotesk.ttf'), 'Space Grotesk');
} catch (e) {
  console.warn('No @napi-rs/canvas, skipping preview images:', e.message);
  canvas = null;
}
const OG = require(join(pubSrc, 'og.js'));

function png(draw) {
  const c = canvas.createCanvas(OG.W, OG.H);
  draw(c.getContext('2d'));
  return c.toBuffer('image/png');
}

function when(iso) {
  const d = new Date(iso);
  return new Intl.DateTimeFormat('en-GB', { weekday: 'short', day: 'numeric', month: 'short', timeZone: OG_TZ }).format(d).replace(',', '') +
    ' · ' + new Intl.DateTimeFormat('en-US', { hour: 'numeric', minute: '2-digit', hour12: true, timeZone: OG_TZ }).format(d);
}

function matchTexts(card) {
  const s = card.summary || {};
  const a = s.a || {}, b = s.b || {};
  const vs = `${a.name} v ${b.name}`;
  const score = (x) => (x.score ? `${x.name} ${x.score} (${x.overs})` : '');
  if (card.status === 'live') {
    const lead = s.lead === 'B' ? b : a, other = s.lead === 'B' ? a : b;
    return {
      title: `LIVE · ${vs}`,
      description: [score(lead), score(other), s.line].filter(Boolean).join(' · ') + ' · Ball-by-ball live score.',
    };
  }
  if (card.status === 'completed') {
    return {
      title: card.result ? `${card.result} · ${vs}` : vs,
      description: [score(a), score(b), s.pom ? `Player of the match: ${s.pom}` : ''].filter(Boolean).join(' · ') + ' · Full scorecard and commentary.',
    };
  }
  return {
    title: `${vs} · ${when(card.starts_at)}`,
    description: `${card.comp}${card.venue ? ' · ' + card.venue : ''}. Follow the live score on this link.`,
  };
}

const index = { sha: env.GITHUB_SHA || '', ver: VER, items: {} };
let rows = [];
try {
  rows = await recent();
} catch (e) {
  // Keep the deploy going with the shell pages; links still work through 404.html.
  console.error(e.message);
  index.error = true;
}
let n = 0;
for (const r of rows) {
  const card = r.card;
  if (!card || !r.code || !/^[a-z0-9]{4,40}$/.test(r.code)) continue;
  const stamp = Math.floor(new Date(r.updated_at).getTime() / 1000);
  index.items[`${r.kind}/${r.code}`] = stamp;
  const url = `${SITE_URL}${r.kind}/${r.code}`;
  const image = canvas ? `${url}/og.png?v=${stamp}` : '';
  let texts;
  if (r.kind === 'm') {
    texts = matchTexts(card);
    if (canvas) {
      write(join(site, 'm', r.code, 'og.png'), png((ctx) => OG.drawMatch(ctx, { initials: card.club?.initials, ...card.summary }, { tz: OG_TZ })));
    }
  } else {
    texts = {
      title: `${card.name} · fixtures, results and table`,
      description: [`${card.teams_count} teams`, card.format, card.dates, `${card.played} of ${card.total} matches played`, card.champion ? `Champions: ${card.champion}` : ''].filter(Boolean).join(' · '),
    };
    if (canvas) write(join(site, 't', r.code, 'og.png'), png((ctx) => OG.drawTournament(ctx, card)));
  }
  write(join(site, r.kind, r.code, 'index.html'), pageHtml({ title: `${texts.title} · Club Manager`, meta: ogMeta({ ...texts, url, image }) }));
  n++;
}
write(join(site, 'pub', 'index.json'), JSON.stringify(index));
console.log(`public site: ${n} pages, assets v${VER}`);
