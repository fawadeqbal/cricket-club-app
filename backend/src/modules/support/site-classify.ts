/**
 * How the website's visits are classified: where a visit came from, the
 * device, and the bot check. Pure functions, ported one for one from the SQL
 * helpers of supabase/migrations/20270102000000_site_analytics.sql
 * (site_param, site_host, site_in_app, site_source, site_device, site_is_bot).
 */

/** The first `n` characters (code points, as Postgres left() counts them). */
const left = (value: string, n: number): string => {
  const chars = Array.from(value);
  return chars.length <= n ? value : chars.slice(0, n).join('');
};

/** One query parameter of a page address, cleaned to a short lowercase word (legacy site_param). */
export function siteParam(
  url: string | null | undefined,
  name: string,
): string | null {
  const m = new RegExp(`[?&]${name}=([^&#]*)`).exec(url ?? '');
  if (!m) return null;
  const word = m[1]!
    .replaceAll('+', '-')
    .replaceAll('%20', '-')
    .toLowerCase()
    .replace(/%[0-9a-f]{2}/g, '')
    .replace(/[^a-z0-9._-]+/g, '-');
  return left(word, 60) || null;
}

/** "https://m.facebook.com/…" → "facebook.com" (legacy site_host). */
export function siteHost(url: string | null | undefined): string | null {
  const m = /^[a-zA-Z][a-zA-Z0-9+.-]*:\/\/([^/:?#]+)/.exec(url ?? '');
  if (!m) return null;
  return (
    m[1]!.toLowerCase().replace(/^(www\.|m\.|l\.|lm\.|mobile\.)/, '') || null
  );
}

/** A link opened inside a social app's own browser says so in the user agent (legacy site_in_app). */
export function siteInApp(ua: string | null | undefined): string | null {
  const s = ua ?? '';
  if (/instagram/i.test(s)) return 'instagram';
  if (/FBAN|FBAV|FB_IAB|FBIOS|\[FB/i.test(s)) return 'facebook';
  if (/musical_ly|tiktok|bytedance/i.test(s)) return 'tiktok';
  if (/snapchat/i.test(s)) return 'snapchat';
  if (/LinkedInApp/i.test(s)) return 'linkedin';
  if (/Twitter/i.test(s)) return 'x';
  return null;
}

const BOT =
  /bot|crawl|spider|slurp|preview|headless|lighthouse|pagespeed|gtmetrix|python|curl|wget|httpclient|okhttp|java\/|go-http|axios|node-fetch|facebookexternalhit|facebookcatalog|whatsapp\/|phantom|selenium|puppeteer|playwright|monitor|uptime|scan/i;

/** Bots, link previews, headless browsers and scripts, or no user agent at all (legacy site_is_bot). */
export const siteIsBot = (ua: string | null | undefined): boolean =>
  !ua || BOT.test(ua);

export interface SiteDevice {
  device: 'phone' | 'tablet' | 'computer';
  os: string;
  browser: string;
}

/** Device, system and browser from the user agent (legacy site_device). */
export function siteDevice(ua: string): SiteDevice {
  const has = (re: RegExp) => re.test(ua);
  const device =
    has(/ipad|tablet|kindle|silk|playbook/i) ||
    (has(/android/i) && !has(/mobile/i))
      ? 'tablet'
      : has(/mobi|iphone|ipod|android|windows phone/i)
        ? 'phone'
        : 'computer';
  const os = has(/android/i)
    ? 'Android'
    : has(/iphone|ipad|ipod/i)
      ? 'iOS'
      : has(/windows/i)
        ? 'Windows'
        : has(/CrOS/i)
          ? 'ChromeOS'
          : has(/macintosh|mac os x/i)
            ? 'macOS'
            : has(/linux/i)
              ? 'Linux'
              : 'Other';
  const browsers: [RegExp, string][] = [
    [/FBAN|FBAV|FB_IAB|\[FB/i, 'Facebook app'],
    [/instagram/i, 'Instagram app'],
    [/musical_ly|tiktok|bytedance/i, 'TikTok app'],
    [/Edg[A-Z]*\//i, 'Edge'],
    [/OPR\/|Opera|OPiOS/i, 'Opera'],
    [/SamsungBrowser/i, 'Samsung Internet'],
    [/UCBrowser/i, 'UC Browser'],
    [/MiuiBrowser|XiaoMi/i, 'Mi Browser'],
    [/Firefox|FxiOS/i, 'Firefox'],
    [/CriOS|Chrome/i, 'Chrome'],
    [/Safari/i, 'Safari'],
  ];
  const browser = browsers.find(([re]) => has(re))?.[1] ?? 'Other';
  return { device, os, browser };
}

export interface SiteSource {
  source: string;
  medium: string;
  campaign: string | null;
  referrerHost: string | null;
}

const UTM_ALIASES: Record<string, string> = {
  fb: 'facebook',
  ig: 'instagram',
  insta: 'instagram',
  yt: 'youtube',
  wa: 'whatsapp',
  tt: 'tiktok',
  twitter: 'x',
  'google-ads': 'google',
  adwords: 'google',
};
const SEARCH = ['google', 'bing', 'duckduckgo', 'yahoo', 'yandex'];
const AI = ['chatgpt', 'perplexity', 'gemini', 'copilot', 'claude'];
const SOCIAL = [
  'facebook',
  'instagram',
  'tiktok',
  'youtube',
  'whatsapp',
  'x',
  'telegram',
  'snapchat',
  'reddit',
  'linkedin',
];

/** Known referring sites, first match wins (the order matters, as in the SQL). */
const REFERRERS: [RegExp, string, string][] = [
  [/(^|\.)bing\.com$/, 'bing', 'search'],
  [/(^|\.)duckduckgo\.com$/, 'duckduckgo', 'search'],
  [/(^|\.)yahoo\.[a-z.]+$/, 'yahoo', 'search'],
  [/(^|\.)yandex\.[a-z.]+$/, 'yandex', 'search'],
  [/(^|\.)(chatgpt\.com|openai\.com)$/, 'chatgpt', 'ai'],
  [/(^|\.)perplexity\.ai$/, 'perplexity', 'ai'],
  [/^gemini\.google\.com$/, 'gemini', 'ai'],
  [/(^|\.)copilot\.microsoft\.com$/, 'copilot', 'ai'],
  [/(^|\.)claude\.ai$/, 'claude', 'ai'],
  [
    /(^|\.)(facebook\.com|fb\.com|fb\.me|messenger\.com)$/,
    'facebook',
    'social',
  ],
  [/(^|\.)instagram\.com$/, 'instagram', 'social'],
  [/(^|\.)tiktok\.com$/, 'tiktok', 'social'],
  [/(^|\.)(youtube\.com|youtu\.be)$/, 'youtube', 'social'],
  [/(^|\.)(whatsapp\.com|wa\.me)$/, 'whatsapp', 'social'],
  [/(^|\.)(t\.co|twitter\.com|x\.com)$/, 'x', 'social'],
  [/(^|\.)(t\.me|telegram\.org)$/, 'telegram', 'social'],
  [/(^|\.)snapchat\.com$/, 'snapchat', 'social'],
  [/(^|\.)reddit\.com$/, 'reddit', 'social'],
  [/(^|\.)(linkedin\.com|lnkd\.in)$/, 'linkedin', 'social'],
  [
    /(^|\.)(gmail\.com|mail\.google\.com|outlook\.(live|office)\.com|mail\.yahoo\.com)$/,
    'email',
    'email',
  ],
  [/(^|\.)(play\.google\.com|android-app)$/, 'play', 'referral'],
];

function knownReferrer(host: string): [string, string] | null {
  // Google search, but not Gemini (which is AI chat, below).
  if (/(^|\.)google\.[a-z.]+$/.test(host) && !host.startsWith('gemini.'))
    return ['google', 'search'];
  const hit = REFERRERS.find(([re]) => re.test(host));
  return hit ? [hit[1], hit[2]] : null;
}

/**
 * Where a visit came from (legacy site_source). Order: the link's utm tags,
 * ad click ids, the referring site, an in-app browser, else direct. The site
 * itself is never a source (`own` is the site's host name).
 */
export function siteSource(
  url: string,
  ref: string | null | undefined,
  ua: string,
  own: string | null | undefined,
): SiteSource {
  const host = siteHost(ref);
  const ownHost = (own ?? '').toLowerCase().replace(/^www\./, '');
  const referrerHost =
    host === null ||
    host === ownHost ||
    /(^|\.)(fawadiqbal\.dev|github\.io|localhost)$/.test(host)
      ? null
      : host;
  const campaign = siteParam(url, 'utm_campaign');
  const out = (source: string, medium: string): SiteSource => ({
    source,
    medium,
    campaign,
    referrerHost,
  });

  const utm = siteParam(url, 'utm_source');
  if (utm !== null) {
    const source = UTM_ALIASES[utm] ?? utm;
    const medium =
      siteParam(url, 'utm_medium') ??
      (SEARCH.includes(source)
        ? 'search'
        : AI.includes(source)
          ? 'ai'
          : SOCIAL.includes(source)
            ? 'social'
            : 'referral');
    return out(source, medium);
  }
  if (/[?&](gclid|gbraid|wbraid)=/.test(url)) return out('google', 'paid');
  if (/[?&]msclkid=/.test(url)) return out('bing', 'paid');
  if (/[?&]ttclid=/.test(url)) return out('tiktok', 'paid');

  if (referrerHost !== null) {
    const hit = knownReferrer(referrerHost);
    return hit ? out(hit[0], hit[1]) : out(left(referrerHost, 60), 'referral');
  }
  if (/[?&]fbclid=/.test(url))
    return out(siteInApp(ua) ?? 'facebook', 'social');
  const app = siteInApp(ua);
  if (app !== null) return out(app, 'social');
  return out('direct', 'direct');
}
