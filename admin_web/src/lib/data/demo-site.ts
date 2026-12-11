import type { MarketingReport, MarketingTotals, MarketingVisit, MarketingVisitsPage, MarketingVisitsQuery, VisitOutcome } from "./types";

/**
 * Sample website visits for the Marketing site screens, counted the same way
 * as admin_site_report / admin_site_visits in the database. Seeded, so every
 * load looks the same.
 */
const DAY = 86_400_000;
const MIN = 60_000;

let seed = 7;
const rnd = () => {
  seed = (seed * 16807) % 2147483647;
  return (seed - 1) / 2147483646;
};
const pick = <T>(xs: [T, number][]): T => {
  const total = xs.reduce((s, x) => s + x[1], 0);
  let r = rnd() * total;
  for (const [x, w] of xs) if ((r -= w) <= 0) return x;
  return xs[xs.length - 1][0];
};

interface DemoVisit extends MarketingVisit {
  visitor: string;
  clicks: number;
  downloads: number;
}

const SOURCES: [[string, string, string | null], number][] = [
  [["whatsapp", "social", null], 30],
  [["google", "search", null], 22],
  [["direct", "direct", null], 18],
  [["facebook", "social", null], 14],
  [["whatsapp", "social", "eid-cup"], 6],
  [["facebook", "social", "lahore-league"], 4],
  [["youtube", "social", null], 3],
  [["chatgpt", "ai", null], 2],
  [["instagram", "social", null], 2],
  [["bing", "search", null], 1],
  [["cricketpakistan.com.pk", "referral", null], 1],
];
const PAGES: [string, number][] = [
  ["/", 40],
  ["/ur/", 16],
  ["/pricing/", 12],
  ["/features/", 9],
  ["/how-it-works/", 7],
  ["/help/", 6],
  ["/ur/pricing/", 4],
  ["/download/", 4],
  ["/privacy/", 1],
];
const PLACES: [[string, string | null, string | null], number][] = [
  [["PK", "Punjab", "Lahore"], 26],
  [["PK", "Sindh", "Karachi"], 16],
  [["PK", "Islamabad", "Islamabad"], 9],
  [["PK", "Punjab", "Faisalabad"], 7],
  [["PK", "Punjab", "Rawalpindi"], 6],
  [["PK", "Khyber Pakhtunkhwa", "Peshawar"], 5],
  [["PK", "Punjab", "Multan"], 4],
  [["PK", "Punjab", "Sialkot"], 3],
  [["AE", "Dubai", "Dubai"], 6],
  [["SA", "Riyadh Region", "Riyadh"], 4],
  [["GB", "England", "Birmingham"], 3],
  [["QA", null, "Doha"], 1],
  [["CA", "Ontario", "Toronto"], 1],
];
const DEVICES: [[string, string, string], number][] = [
  [["phone", "Android", "Chrome"], 48],
  [["phone", "Android", "Facebook app"], 10],
  [["phone", "Android", "Samsung Internet"], 6],
  [["phone", "iOS", "Safari"], 9],
  [["computer", "Windows", "Chrome"], 15],
  [["computer", "Windows", "Edge"], 5],
  [["computer", "macOS", "Safari"], 3],
  [["tablet", "Android", "Chrome"], 2],
];
const BUTTONS: [[string, string], number][] = [
  [["home_hero", "download"], 30],
  [["header", "download"], 18],
  [["pricing_free", "download"], 10],
  [["home_bottom", "download"], 8],
  [["menu", "download"], 8],
  [["pricing_trial", "download"], 6],
  [["home_hero_play", "play"], 5],
  [["features_bottom", "download"], 4],
  [["home_free", "download"], 3],
  [["how_bottom", "download"], 3],
];

let cache: DemoVisit[] | null = null;
function visits(): DemoVisit[] {
  if (cache) return cache;
  seed = 7;
  const now = Date.now();
  const out: DemoVisit[] = [];
  let n = 0;
  for (let d = 180; d >= 0; d--) {
    const dow = new Date(now - d * DAY).getDay();
    const growth = 1 + (180 - d) / 120;
    const count = Math.round((dow === 0 || dow === 6 ? 14 : 9) * growth * (0.7 + rnd() * 0.6) + (d === 12 ? 40 : 0));
    for (let i = 0; i < count; i++) {
      const start = now - d * DAY - Math.floor(rnd() * DAY);
      if (start > now) continue;
      const [source, medium, campaign] = d === 12 && i < 40 ? (["whatsapp", "social", "eid-cup"] as const) : pick(SOURCES);
      const [country, region, city] = pick(PLACES);
      const [device, os, browser] = pick(DEVICES);
      const path = pick(PAGES);
      const pages = pick([
        [1, 52],
        [2, 22],
        [3, 14],
        [4, 7],
        [6, 5],
      ]);
      const seconds = pages === 1 && rnd() < 0.5 ? int(0, 9) : int(12, 60 * (pages + 1));
      const clickP = medium === "search" ? 0.42 : campaign ? 0.5 : source === "direct" ? 0.38 : 0.26;
      const clicks =
        rnd() < clickP
          ? pick([
              [1, 70],
              [2, 25],
              [3, 5],
            ])
          : 0;
      const [button, target] = clicks ? pick(BUTTONS) : [null, null];
      const downloads = clicks && rnd() < (target === "play" ? 0.9 : 0.82) ? 1 : 0;
      const last = Math.min(now, start + seconds * 1000);
      out.push({
        visitor: `u${n % 7 === 0 ? n - 3 : n}`,
        at: new Date(last).toISOString(),
        startedAt: new Date(start).toISOString(),
        country,
        region,
        city,
        source,
        medium,
        campaign,
        path: path === "/download/" && !clicks ? "/" : path,
        device,
        os,
        browser,
        lang: path.startsWith("/ur/") ? "ur" : rnd() < 0.9 ? "en" : "ur",
        pages,
        seconds,
        clicks,
        downloads,
        button,
        did: "left",
      });
      n++;
    }
  }
  // A few people on the site right now.
  for (let i = 0; i < 4; i++) {
    const start = now - int(1, 9) * MIN;
    out.push({
      visitor: `now${i}`,
      at: new Date(now - int(0, 4) * MIN - int(0, 50) * 1000).toISOString(),
      startedAt: new Date(start).toISOString(),
      country: "PK",
      region: i % 2 ? "Sindh" : "Punjab",
      city: ["Lahore", "Karachi", "Gujranwala", "Hyderabad"][i],
      source: ["whatsapp", "google", "facebook", "direct"][i],
      medium: ["social", "search", "social", "direct"][i],
      campaign: null,
      path: ["/", "/pricing/", "/ur/", "/features/"][i],
      device: "phone",
      os: "Android",
      browser: "Chrome",
      lang: "en",
      pages: i + 1,
      seconds: (i + 1) * 70,
      clicks: i === 1 ? 1 : 0,
      downloads: i === 1 ? 1 : 0,
      button: i === 1 ? "pricing_free" : null,
      did: "left",
    });
  }
  const fresh = now - 5 * MIN;
  for (const v of out) v.did = v.downloads ? "downloaded" : v.clicks ? "clicked" : Date.parse(v.at) >= fresh ? "reading" : "left";
  cache = out.sort((a, b) => b.at.localeCompare(a.at));
  return cache;
}
function int(a: number, b: number) {
  return a + Math.floor(rnd() * (b - a + 1));
}

const engaged = (v: DemoVisit) => v.pages > 1 || v.seconds >= 10 || v.clicks > 0;
const distinct = (xs: DemoVisit[]) => new Set(xs.map((v) => v.visitor)).size;
const median = (xs: number[]) => {
  const s = xs.filter((x) => x > 0).sort((a, b) => a - b);
  if (!s.length) return 0;
  const m = (s.length - 1) / 2;
  return Math.round((s[Math.floor(m)] + s[Math.ceil(m)]) / 2);
};
function totals(w: DemoVisit[], newClubs: number): MarketingTotals {
  return {
    visitors: distinct(w),
    visits: w.length,
    pageViews: w.reduce((s, v) => s + v.pages, 0),
    engagedVisits: w.filter(engaged).length,
    clickedVisits: w.filter((v) => v.clicks).length,
    clicks: w.reduce((s, v) => s + v.clicks, 0),
    downloadedVisits: w.filter((v) => v.downloads).length,
    downloads: w.reduce((s, v) => s + v.downloads, 0),
    medianSeconds: median(w.map((v) => v.seconds)),
    newClubs,
  };
}
function group<K>(w: DemoVisit[], key: (v: DemoVisit) => K | null, id: (k: K) => string) {
  const m = new Map<string, { key: K; rows: DemoVisit[] }>();
  for (const v of w) {
    const k = key(v);
    if (k === null) continue;
    const s = id(k);
    if (!m.has(s)) m.set(s, { key: k, rows: [] });
    m.get(s)!.rows.push(v);
  }
  return [...m.values()];
}
const named = (w: DemoVisit[], key: (v: DemoVisit) => string) =>
  group(w, key, (k) => k)
    .map((g) => ({ name: g.key, visitors: distinct(g.rows) }))
    .sort((a, b) => b.visitors - a.visitors);
const local = (iso: string) => new Date(Date.parse(iso) + 5 * 3_600_000).toISOString().slice(0, 10);

export function demoSiteReport(days: number): MarketingReport {
  const all = visits();
  const now = Date.now();
  const t0 = now - days * DAY;
  const p0 = now - 2 * days * DAY;
  const w = all.filter((v) => Date.parse(v.startedAt) >= t0);
  const pw = all.filter((v) => Date.parse(v.startedAt) >= p0 && Date.parse(v.startedAt) < t0);
  const daily = new Map<string, DemoVisit[]>();
  for (let t = t0; t <= now + DAY / 2; t += DAY) {
    const k = local(new Date(Math.min(t, now)).toISOString());
    if (!daily.has(k)) daily.set(k, []);
  }
  for (const v of w) daily.get(local(v.startedAt))?.push(v);
  const counted = (rows: DemoVisit[]) => ({
    visitors: distinct(rows),
    visits: rows.length,
    clicked: rows.filter((v) => v.clicks).length,
    downloaded: rows.filter((v) => v.downloads).length,
  });
  const fresh = now - 5 * 60_000;
  const clicks = w.flatMap((v) => (v.button ? Array.from({ length: v.clicks }, () => v) : []));
  return {
    days,
    generatedAt: new Date(now - 20_000).toISOString(),
    totals: totals(w, Math.round(days * 0.55) + 1),
    previous: totals(pw, Math.round(days * 0.45)),
    daily: [...daily.entries()].map(([day, rows]) => ({ day, ...counted(rows) })),
    sources: group(
      w,
      (v) => [v.source, v.medium] as const,
      (k) => k.join("|"),
    )
      .map((g) => ({ source: g.key[0], medium: g.key[1], ...counted(g.rows) }))
      .sort((a, b) => b.visits - a.visits),
    campaigns: group(
      w,
      (v) => (v.campaign ? ([v.campaign, v.source, v.medium] as const) : null),
      (k) => k.join("|"),
    )
      .map((g) => ({ campaign: g.key[0], source: g.key[1], medium: g.key[2], ...counted(g.rows) }))
      .sort((a, b) => b.visits - a.visits),
    pages: group(
      w,
      (v) => v.path,
      (k) => k,
    )
      .map((g) => ({ path: g.key, visits: g.rows.length, clicked: counted(g.rows).clicked, downloaded: counted(g.rows).downloaded }))
      .sort((a, b) => b.visits - a.visits),
    buttons: group(
      clicks,
      (v) => v.button,
      (k) => k ?? "",
    )
      .map((g) => ({
        button: g.key!,
        target: BUTTONS.find(([[b]]) => b === g.key)?.[0][1] ?? "download",
        clicks: g.rows.length,
        downloaded: w.filter((v) => v.button === g.key && v.downloads).length,
      }))
      .sort((a, b) => b.clicks - a.clicks),
    countries: group(
      w,
      (v) => v.country ?? "Unknown",
      (k) => k,
    )
      .map((g) => ({
        country: g.key,
        visitors: distinct(g.rows),
        regions: named(
          g.rows.filter((v) => v.region),
          (v) => v.region!,
        ),
      }))
      .sort((a, b) => b.visitors - a.visitors),
    cities: group(
      w,
      (v) => (v.city ? ([v.city, v.country] as const) : null),
      (k) => k.join("|"),
    )
      .map((g) => ({ city: g.key[0], country: g.key[1], visitors: distinct(g.rows) }))
      .sort((a, b) => b.visitors - a.visitors),
    devices: {
      device: named(w, (v) => v.device),
      os: named(w, (v) => v.os),
      browser: named(w, (v) => v.browser),
      lang: named(w, (v) => v.lang ?? "?"),
      site: named(w, (v) => (v.path.startsWith("/ur/") ? "ur" : "en")),
    },
    live: {
      now: all.filter((v) => Date.parse(v.at) >= fresh).length,
      recent: all.slice(0, 10).map((v) => ({
        at: v.at,
        country: v.country,
        region: v.region,
        city: v.city,
        source: v.source,
        path: v.path,
        did: v.did,
        button: v.button,
      })),
    },
  };
}

export function demoSiteVisits(q: MarketingVisitsQuery): MarketingVisitsPage {
  const t0 = Date.now() - q.days * DAY;
  const w = visits().filter((v) => Date.parse(v.startedAt) >= t0);
  const s = q.q?.trim().toLowerCase();
  const f = w.filter(
    (v) => (!q.source || v.source === q.source) && (!s || [v.city, v.region, v.country, v.path, v.campaign, v.source].join(" ").toLowerCase().includes(s)),
  );
  const shown = q.did ? f.filter((v) => v.did === q.did) : f;
  const count = (d: VisitOutcome) => f.filter((v) => v.did === d).length;
  const sources = new Map<string, number>();
  w.forEach((v) => sources.set(v.source, (sources.get(v.source) ?? 0) + 1));
  return {
    page: q.page,
    pageSize: q.pageSize,
    total: shown.length,
    counts: { all: f.length, downloaded: count("downloaded"), clicked: count("clicked"), reading: count("reading"), left: count("left") },
    sources: [...sources.entries()].sort((a, b) => b[1] - a[1]).map(([k]) => k),
    items: shown.slice((q.page - 1) * q.pageSize, q.page * q.pageSize).map((v) => ({
      at: v.at,
      startedAt: v.startedAt,
      country: v.country,
      region: v.region,
      city: v.city,
      source: v.source,
      medium: v.medium,
      campaign: v.campaign,
      path: v.path,
      device: v.device,
      os: v.os,
      browser: v.browser,
      lang: v.lang,
      pages: v.pages,
      seconds: v.seconds,
      did: v.did,
      button: v.button,
    })),
  };
}
