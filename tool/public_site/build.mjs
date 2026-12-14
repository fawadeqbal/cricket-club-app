// Builds the GitHub Pages site around the admin panel (already in <site>/admin).
//
//   node tool/public_site/build.mjs <site dir>
//
// 0. Writes the marketing site from web_site/ (every index.html in it, English
//    and Urdu), wrapped in the shared header and footer from site_layout.mjs,
//    with the download link, version, prices, limits and Free/Pro features from
//    Supabase public_site_config (edited in the admin panel's Plans page). The
//    pages refresh those values again on load. Also sitemap.xml and robots.txt.
// 1. Copies web_public/pub (page script, styles, vendored supabase-js).
// 2. Writes m/index.html and t/index.html, and a 404.html router so any
//    /m/<code> or /t/<code> link opens the public page. Also cam/index.html,
//    the camera page the scorer's app links to (/cam/#<token>).
// 3. Asks Supabase for public matches and tournaments changed in the last
//    RECENT_DAYS days and writes a real page for each one, with link-preview
//    tags and a 1200x630 og.png, so WhatsApp shows the score in the preview.
// 4. Writes pub/index.json; the workflow compares it with the live site to
//    skip deploys when nothing changed.
//
// Environment: SITE_URL, BASE, SUPABASE_URL, SUPABASE_KEY, APK_URL, OG_TZ,
// RECENT_DAYS, GITHUB_SHA. Without SUPABASE_URL it only writes the shell pages.
//
// The NestJS API (backend/): API_URL is its address without /v1. WEB_BACKEND=nest
// makes it the default for this build and for the pages it writes; anything
// else keeps Supabase, and the pages still carry API_URL so one browser can
// try the API with ?backend=nest (see web_public/pub/api.js).
import { createHash } from 'node:crypto';
import { cpSync, existsSync, mkdirSync, readdirSync, readFileSync, writeFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { BOTH, fillPlans, renderPage, WORDS } from './site_layout.mjs';
import { LANDING, landingSource } from './landing_pages.mjs';
import QRCode from 'qrcode';

const require = createRequire(import.meta.url);
const here = dirname(fileURLToPath(import.meta.url));
const root = resolve(here, '../..');
const site = resolve(process.argv[2] || 'build/web');
const env = process.env;
const BASE = env.BASE || '/';
const SITE_URL = (env.SITE_URL || 'https://cricket.fawadiqbal.dev/').replace(/\/?$/, '/');
const SUPABASE_URL = env.SUPABASE_URL || '';
const SUPABASE_KEY = env.SUPABASE_KEY || '';
const API_URL = (env.API_URL || '').replace(/\/+$/, '');
if (API_URL && !/^https?:\/\//.test(API_URL)) throw new Error('API_URL must start with https:// (or http:// for a local test)');
const NEST = !!API_URL && env.WEB_BACKEND === 'nest';
if (env.WEB_BACKEND === 'nest' && !API_URL) throw new Error('WEB_BACKEND=nest needs API_URL');
// What the pages read: the Supabase pair, plus the API when it is set.
const BACKEND_CFG = {
  url: SUPABASE_URL, key: SUPABASE_KEY,
  ...(API_URL ? { api: API_URL, backend: NEST ? 'nest' : 'supabase' } : {}),
};
// The API's answers in the Supabase shape the build reads.
const snake = (k) => k.replace(/[A-Z]/g, (c) => `_${c.toLowerCase()}`);
const deepSnake = (v) => Array.isArray(v) ? v.map(deepSnake)
  : v && typeof v === 'object' ? Object.fromEntries(Object.entries(v).map(([k, x]) => [snake(k), deepSnake(x)])) : v;
const shallowSnake = (v) => v && typeof v === 'object' && !Array.isArray(v)
  ? Object.fromEntries(Object.entries(v).map(([k, x]) => [snake(k), x])) : v;
const PRECONNECT = (NEST ? API_URL : SUPABASE_URL) || 'https://supabase.co';
const DEFAULT_APK = env.APK_URL || 'https://github.com/fawadeqbal/cricket-club-app/releases/latest/download/cricket-club-manager.apk';
// "Get the app" on public pages goes through /download, which reads the
// admin-controlled link at click time.
const APK_URL = SITE_URL + 'download/';
const OG_TZ = env.OG_TZ || 'Asia/Karachi';
const RECENT_DAYS = +(env.RECENT_DAYS || 45);

const esc = (s) => String(s ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]);
const write = (p, s) => { mkdirSync(dirname(p), { recursive: true }); writeFileSync(p, s); };

// ---------------------------------------------------------------- marketing site
// The plan defaults match supabase/migrations/20261226000000_pro_plans.sql.
// A limit of null means unlimited.
const FEATURES = ['live_stream', 'player_stats', 'brackets', 'exports', 'fund_goals', 'auto_reminders'];
const DEFAULT_SITE = {
  apk_url: DEFAULT_APK, play_url: '', version: '', apk_size: '',
  plans: {
    free: {
      price_month_pkr: 0, price_year_pkr: 0, trial_days: 0,
      max_members: 25, max_matches_month: 4, max_active_tournaments: 1, max_tournament_teams: 8,
      ...Object.fromEntries(FEATURES.map((f) => [f, false])),
    },
    pro: {
      price_month_pkr: 999, price_year_pkr: 9999, trial_days: 7,
      max_members: null, max_matches_month: null, max_active_tournaments: null, max_tournament_teams: null,
      ...Object.fromEntries(FEATURES.map((f) => [f, true])),
    },
  },
};
async function siteConfig() {
  if (!NEST && (!SUPABASE_URL || !SUPABASE_KEY)) return DEFAULT_SITE;
  try {
    const res = NEST
      ? await fetch(`${API_URL}/v1/public/site-config`)
      : await fetch(`${SUPABASE_URL}/rest/v1/rpc/public_site_config`, {
        method: 'POST',
        headers: { apikey: SUPABASE_KEY, 'Content-Type': 'application/json' },
        body: '{}',
      });
    if (!res.ok) throw new Error(`HTTP ${res.status}`);
    const c = NEST ? deepSnake(await res.json()) : await res.json();
    if (!c || !/^https:\/\//.test(c.apk_url || '')) throw new Error('no apk_url');
    const plans = {};
    for (const k of ['free', 'pro']) plans[k] = { ...DEFAULT_SITE.plans[k], ...(c.plans?.[k] || {}) };
    return { ...DEFAULT_SITE, ...c, plans };
  } catch (e) {
    console.warn('public_site_config unavailable, using defaults:', e.message);
    return DEFAULT_SITE;
  }
}
// Version and size left blank in the admin panel come from the latest GitHub
// release, when the link is the default releases/latest one.
async function latestRelease() {
  const m = /^https:\/\/github\.com\/([^/]+\/[^/]+)\/releases\/latest\/download\/([^/?#]+)$/.exec(SITE.apk_url);
  if (!m) return {};
  try {
    const headers = { Accept: 'application/vnd.github+json' };
    if (env.GITHUB_TOKEN) headers.Authorization = `Bearer ${env.GITHUB_TOKEN}`;
    const res = await fetch(`https://api.github.com/repos/${m[1]}/releases/latest`, { headers });
    if (!res.ok) throw new Error(`HTTP ${res.status}`);
    const r = await res.json();
    const asset = (r.assets || []).find((a) => a.name === m[2]);
    return {
      version: String(r.tag_name || '').replace(/^v/, ''),
      apk_size: asset ? `${Math.round(asset.size / 1048576)} MB` : '',
    };
  } catch (e) {
    console.warn('latest release lookup failed:', e.message);
    return {};
  }
}
const SITE = await siteConfig();
{
  const rel = await latestRelease();
  SITE.version = SITE.version || rel.version || '';
  SITE.apk_size = SITE.apk_size || rel.apk_size || '';
}
const siteSrc = join(root, 'web_site');
const SITE_VER = createHash('sha1')
  .update(['site.css', 'site.js'].map((f) => readFileSync(join(siteSrc, f)))
    .concat(readFileSync(join(root, 'web_public/pub/api.js'))).join('\n'))
  .digest('hex').slice(0, 10);
{
  const n = (v) => (v === null || v === undefined ? 'Unlimited' : Number(v).toLocaleString('en-US'));
  const p = SITE.plans;
  const vals = {
    __BASE__: BASE,
    __SITE__: SITE_URL,
    __HOST__: SITE_URL.replace(/^https?:\/\//, ''),
    __VER__: SITE_VER,
    __APK__: esc(SITE.apk_url),
    __PLAY__: esc(SITE.play_url || '#'),
    __PLAY_HIDDEN__: SITE.play_url ? '' : 'hidden',
    __VERSION__: esc(SITE.version),
    __VERSION_HIDDEN__: SITE.version ? '' : 'hidden',
    __SIZE__: esc(SITE.apk_size),
    __SIZE_HIDDEN__: SITE.apk_size ? '' : 'hidden',
    __FREE_MEMBERS__: n(p.free?.max_members),
    __FREE_MATCHES__: n(p.free?.max_matches_month),
    __FREE_TOURS__: n(p.free?.max_active_tournaments),
    __FREE_TEAMS__: n(p.free?.max_tournament_teams),
    __PRO_MONTH__: n(p.pro?.price_month_pkr),
    __PRO_YEAR__: n(p.pro?.price_year_pkr),
    // Search Console / Bing Webmaster verification codes (repository
    // variables GOOGLE_SITE_VERIFICATION and BING_SITE_VERIFICATION).
    __VERIFY__: [
      env.GOOGLE_SITE_VERIFICATION && `<meta name="google-site-verification" content="${esc(env.GOOGLE_SITE_VERIFICATION)}">\n`,
      env.BING_SITE_VERIFICATION && `<meta name="msvalidate.01" content="${esc(env.BING_SITE_VERIFICATION)}">\n`,
    ].filter(Boolean).join(''),
    // QR code next to the hero download button, for visitors on a computer.
    // It opens the download page on the phone; utm_source=qr lets the
    // analytics show those visits as their own source.
    __QR__: (await QRCode.toString(`${SITE_URL}download/?utm_source=qr&utm_medium=website&utm_campaign=home`,
      { type: 'svg', margin: 0, errorCorrectionLevel: 'M', color: { dark: '#0B3D2E', light: '#ffffff' } }))
      .replace('<svg ', '<svg role="img" aria-label="QR code for the download page" '),
    __CFG__: JSON.stringify(BACKEND_CFG).replace(/</g, '\\u003c'),
    // Privacy and data deletion pages (Meta needs both before the Facebook
    // app can go Live). CONTACT_EMAIL is a repository variable.
    __CONTACT__: env.CONTACT_EMAIL
      ? `<a href="mailto:${esc(env.CONTACT_EMAIL)}">${esc(env.CONTACT_EMAIL)}</a>`
      : '<a href="https://github.com/fawadeqbal/cricket-club-app/issues">open an issue on GitHub</a>',
    __CONTACT_HREF__: env.CONTACT_EMAIL
      ? `mailto:${esc(env.CONTACT_EMAIL)}`
      : 'https://github.com/fawadeqbal/cricket-club-app/issues',
  };
  const fill = (html) => html.replace(/__[A-Z_]+__/g, (k) => (k in vals ? vals[k] : k));
  cpSync(join(siteSrc, 'img'), join(site, 'img'), { recursive: true });
  for (const f of ['site.css', 'site.js']) cpSync(join(siteSrc, f), join(site, f));
  // Android App Links: lets shared /m/, /t/ and /invite/ links open the app
  // (the release key's fingerprint; see AndroidManifest.xml).
  cpSync(join(siteSrc, '.well-known'), join(site, '.well-known'), { recursive: true });
  cpSync(join(root, 'web/favicon.png'), join(site, 'favicon.png'));
  // Every page is web_site/<path>/index.html. A page that starts with a
  // <!--page {...}--> settings line gets the shared layout and plan values.
  const pages = [];
  const walk = (dir) => {
    for (const e of readdirSync(join(siteSrc, dir), { withFileTypes: true })) {
      if (e.isDirectory() && e.name !== 'img') walk(join(dir, e.name));
      else if (e.name === 'index.html') pages.push(dir);
    }
  };
  walk('');
  // Search landing pages (landing_pages.mjs), in English and Urdu.
  const landing = new Map();
  for (const p of LANDING) for (const lang of ['en', 'ur']) landing.set(`${lang === 'en' ? '' : 'ur/'}${p.slug}`, landingSource(p, lang, esc));
  const have = (path) => landing.has(path.replace(/\/$/, '')) || existsSync(join(siteSrc, path, 'index.html'));
  const urls = [];
  const render = (dir, src) => {
    let html = src;
    if (src.startsWith('<!--page ')) {
      const page = renderPage(src, esc, have);
      html = fillPlans(page.html, SITE.plans, page.meta.lang);
      if (!page.meta.noindex) urls.push(page.meta);
    }
    write(join(site, dir, 'index.html'), fill(html));
  };
  for (const dir of pages.sort()) render(dir, readFileSync(join(siteSrc, dir, 'index.html'), 'utf8'));
  for (const [dir, src] of landing) render(dir, src);

  // Sitemap with both languages of each page (hreflang) and the screenshots.
  const alts = (m) => (BOTH[m.page]
    ? ['en', 'ur', 'x-default'].map((l, i) => `<xhtml:link rel="alternate" hreflang="${l}" href="${esc(SITE_URL + BOTH[m.page][i % 2 ? 1 : 0])}"/>`).join('')
    : '');
  const pri = (m) => (m.path === '' || m.path === 'ur/' ? '1.0' : landing.has(m.path.replace(/\/$/, '')) ? '0.9' : /privacy|terms|delete/.test(m.page) ? '0.3' : m.page === 'contact' ? '0.5' : '0.8');
  urls.sort((a, b) => pri(b) - pri(a) || a.path.localeCompare(b.path));
  write(join(site, 'sitemap.xml'), `<?xml version="1.0" encoding="UTF-8"?>
<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9" xmlns:xhtml="http://www.w3.org/1999/xhtml" xmlns:image="http://www.google.com/schemas/sitemap-image/1.1">
${urls.map((m) => `<url><loc>${esc(SITE_URL + m.path)}</loc>${m.updated ? `<lastmod>${m.updated}</lastmod>` : ''}<priority>${pri(m)}</priority>${alts(m)}${m.path === '' || m.path === 'ur/' ? `<image:image><image:loc>${esc(SITE_URL)}img/og.png</image:loc></image:image>` : ''}</url>`).join('\n')}
</urlset>
`);
  // robots.txt only means something at the root of the domain. Search and AI
  // answer engines are named so a later "block all bots" line can't hide the
  // site from them by accident.
  if (BASE === '/') {
    const bots = ['Googlebot', 'Bingbot', 'OAI-SearchBot', 'ChatGPT-User', 'GPTBot', 'PerplexityBot', 'ClaudeBot',
      'Claude-SearchBot', 'Google-Extended', 'Applebot', 'DuckDuckBot', 'YandexBot'];
    const rules = 'Allow: /\nDisallow: /admin/\nDisallow: /cam/\n';
    write(join(site, 'robots.txt'), `${bots.map((b) => `User-agent: ${b}`).join('\n')}\n${rules}\nUser-agent: *\n${rules}\nSitemap: ${SITE_URL}sitemap.xml\n`);
  }
  write(join(site, 'site.webmanifest'), JSON.stringify({
    name: 'Club Manager', short_name: 'Club Manager', description: WORDS.en.blurb, lang: 'en',
    start_url: BASE, scope: BASE, display: 'browser', background_color: '#ffffff', theme_color: '#0F5C46',
    icons: [{ src: `${BASE}img/app-icon.png`, sizes: '512x512', type: 'image/png' }],
  }, null, 1));
  // llms.txt: a plain summary for ChatGPT, Perplexity, Gemini and Claude answers.
  const line = (m) => `- [${m.title}](${SITE_URL}${m.path}): ${m.description}`;
  write(join(site, 'llms.txt'), `# Club Manager

> ${WORDS.en.blurb} Free Android app by CodeCrood (Pakistan). Download: ${SITE_URL}download/

Club Manager is a cricket scoring and club management app for Android. Clubs score matches ball by ball (MCC Laws, works offline), share live score links on WhatsApp, run tournaments with fixtures, points table and net run rate, collect member fees with WhatsApp reminders, keep player records, and go live on Facebook with the score on screen (Pro). The app and this website are in English and Urdu.

## Pages
${urls.filter((m) => m.lang === 'en').map(line).join('\n')}

## Urdu
${urls.filter((m) => m.lang === 'ur').map(line).join('\n')}
`);
}

// ---------------------------------------------------------------- assets
const pubSrc = join(root, 'web_public/pub');
cpSync(pubSrc, join(site, 'pub'), { recursive: true });
const VER = createHash('sha1')
  .update(['api.js', 'app.js', 'app.css', 'og.js', 'cam.js', 'cam.css', 'strip.js'].map((f) => readFileSync(join(pubSrc, f))).join('\n'))
  .digest('hex').slice(0, 10);
const CFG = JSON.stringify({ ...BACKEND_CFG, site: SITE_URL, apk: APK_URL });
const template = readFileSync(join(root, 'web_public/page.html'), 'utf8');

function pageHtml({ title, meta = '' }) {
  return template
    .replaceAll('__BASE__', BASE)
    .replaceAll('__TITLE__', esc(title))
    .replaceAll('__META__', meta)
    .replaceAll('__VER__', VER)
    .replaceAll('__SUPABASE__', PRECONNECT)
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

// The camera page. The token is in the #hash, so one static page serves every
// link and the token never reaches a server log.
write(join(site, 'cam', 'index.html'), readFileSync(join(root, 'web_public/cam.html'), 'utf8')
  .replaceAll('__BASE__', BASE)
  .replaceAll('__VER__', VER)
  .replaceAll('__SUPABASE__', PRECONNECT)
  .replaceAll('__CFG__', CFG.replace(/</g, '\\u003c')));

// ---------------------------------------------------------------- 404 router
// GitHub Pages serves 404.html for any unknown path. /m/<code> and /t/<code>
// render the public page; /invite/<code> (typed by hand) opens the invite
// page with that code; anything else goes to the home page.
write(join(site, '404.html'), pageHtml({ title: generic.title, meta: ogMeta({ ...generic, url: SITE_URL }) })
  .replace('<head>', `<head>\n<script>(function (p, b) { var i = /\\/(ur\\/)?invite\\/([A-Za-z0-9]{6,12})\\/?$/.exec(p);
if (i) location.replace(b + (i[1] || '') + 'invite/?c=' + i[2].toUpperCase());
else if (!/\\/(m|t)\\/[A-Za-z0-9-]{4,40}\\/?$/.test(p)) location.replace(b); })(location.pathname, ${JSON.stringify(BASE)});</script>`));

// ---------------------------------------------------------------- per-match pages
async function recent() {
  if (!NEST && (!SUPABASE_URL || !SUPABASE_KEY)) return [];
  const since = new Date(Date.now() - RECENT_DAYS * 86400e3).toISOString();
  if (NEST) {
    const res = await fetch(`${API_URL}/v1/public/recent?since=${encodeURIComponent(since)}`);
    if (!res.ok) throw new Error(`public/recent: HTTP ${res.status} ${await res.text()}`);
    return (await res.json()).map(shallowSnake);
  }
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
      description: [score(a), score(b), s.pom ? `Player of the match: ${s.pom}` : ''].filter(Boolean).join(' · ') +
        (card.manual ? ' · Result entered after the match.' : ' · Full scorecard and commentary.'),
    };
  }
  return {
    title: `${vs} · ${card.no_date ? 'Date to be announced' : when(card.starts_at)}`,
    description: `${card.comp}${card.venue ? ' · ' + card.venue : ''}. Follow the live score on this link.`,
  };
}

// ver changes when the page assets or anything the marketing site shows
// (download link, version, plans) change, so scheduled runs redeploy then.
const SITE_STAMP = createHash('sha1').update(SITE_VER + JSON.stringify(SITE)).digest('hex').slice(0, 10);
const index = { sha: env.GITHUB_SHA || '', ver: `${VER}-${SITE_STAMP}`, items: {} };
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
      description: [`${card.teams_count} teams`, card.format, card.dates, `${card.played} of ${card.total} matches played`, card.champion ? `Champions: ${card.champion}` : '', card.runner_up ? `Runners-up: ${card.runner_up}` : ''].filter(Boolean).join(' · '),
    };
    if (canvas) write(join(site, 't', r.code, 'og.png'), png((ctx) => OG.drawTournament(ctx, card)));
  }
  write(join(site, r.kind, r.code, 'index.html'), pageHtml({ title: `${texts.title} · Club Manager`, meta: ogMeta({ ...texts, url, image }) }));
  n++;
}
write(join(site, 'pub', 'index.json'), JSON.stringify(index));
console.log(`public site: ${n} pages, assets v${VER}`);
