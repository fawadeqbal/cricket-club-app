import { describe, expect, it } from "vitest";

import { demoSiteReport, demoSiteVisits } from "@/lib/data/demo-site";
import type { MarketingReport, MarketingTotals } from "@/lib/data/types";

import { buildExport, exportName } from "./export";
import { buttonLabel } from "./labels";
import { delta, journey, neverPressed, notes, pressedButtons, verdict } from "./read";

const totals = (x: Partial<MarketingTotals> = {}): MarketingTotals => ({
  visitors: 0,
  visits: 0,
  pageViews: 0,
  engagedVisits: 0,
  clickedVisits: 0,
  clicks: 0,
  downloadedVisits: 0,
  downloads: 0,
  medianSeconds: 0,
  newClubs: 0,
  ...x,
});

const report = (x: Partial<MarketingReport> = {}): MarketingReport => ({
  days: 7,
  generatedAt: "2026-12-11T08:00:00.000Z",
  totals: totals(),
  previous: totals(),
  daily: [],
  sources: [],
  campaigns: [],
  pages: [],
  buttons: [],
  countries: [],
  cities: [],
  devices: { device: [], os: [], browser: [], lang: [], site: [] },
  live: { now: 0, recent: [] },
  ...x,
});

describe("journey", () => {
  it("counts every step in visits and marks the biggest loss", () => {
    const steps = journey(totals({ visitors: 80, visits: 100, engagedVisits: 70, clickedVisits: 20, downloadedVisits: 15 }), totals({ visits: 50 }));
    expect(steps.map((s) => s.value)).toEqual([100, 70, 20, 15]);
    expect(steps.map((s) => s.lostAfter)).toEqual([30, 50, 5, null]);
    expect(steps.find((s) => s.worst)?.key).toBe("clicked");
    expect(steps[2].rate).toBe("20% of visits");
    expect(steps[0].delta).toEqual({ text: "▲ 100% vs before", tone: "ok" });
  });
  it("says new, same, or nothing", () => {
    expect(delta(3, 0).text).toBe("new");
    expect(delta(0, 0).text).toBe("");
    expect(delta(10, 10).text).toBe("same as before");
    expect(delta(5, 10)).toEqual({ text: "▼ 50% vs before", tone: "bad" });
  });
});

describe("verdict", () => {
  const avg = { clickRate: 0.3, downloadRate: 0.2 };
  it("needs 5 visits to compare", () => {
    expect(verdict({ visits: 3, clicked: 1, downloaded: 1 }, avg).label).toBe("Brings downloads");
    expect(verdict({ visits: 3, clicked: 0, downloaded: 0 }, avg).label).toBe("Nobody clicked");
  });
  it("compares with the site average", () => {
    expect(verdict({ visits: 10, clicked: 4, downloaded: 3 }, avg).label).toBe("Best");
    expect(verdict({ visits: 10, clicked: 4, downloaded: 2 }, avg).label).toBe("Clicks well");
    expect(verdict({ visits: 10, clicked: 1, downloaded: 1 }, avg).label).toBe("Below average");
    expect(verdict({ visits: 10, clicked: 0, downloaded: 0 }, avg).label).toBe("Nobody clicked");
  });
});

describe("notes", () => {
  it("says nothing without visits", () => {
    expect(notes(report())).toEqual([]);
  });
  it("names the best channel and where people are lost", () => {
    const n = notes(
      report({
        totals: totals({ visits: 40, clickedVisits: 10, downloadedVisits: 4 }),
        sources: [
          { source: "whatsapp", medium: "social", visitors: 20, visits: 25, clicked: 8, downloaded: 4 },
          { source: "bing", medium: "search", visitors: 5, visits: 5, clicked: 0, downloaded: 0 },
        ],
        campaigns: [{ campaign: "eid-cup", source: "whatsapp", medium: "social", visitors: 5, visits: 6, clicked: 3, downloaded: 2 }],
      }),
    );
    expect(n[0].title).toBe("6 of 10 visits that pressed Download never started it");
    expect(n[1].title).toBe("WhatsApp is your best channel");
    expect(n[1].text).toContain("eid-cup");
    expect(n.some((x) => x.title.startsWith("Bing sends"))).toBe(true);
  });
});

describe("buttons", () => {
  it("lists buttons nobody pressed, and leaves out the download page starting by itself", () => {
    const b = [
      { button: "home_hero", target: "download", clicks: 4, downloaded: 3 },
      { button: "download_auto", target: "apk", clicks: 3, downloaded: 3 },
    ];
    expect(pressedButtons(b).map((x) => x.button)).toEqual(["home_hero"]);
    expect(neverPressed(b)).not.toContain(buttonLabel("home_hero"));
    expect(neverPressed(b)).toContain("Header · Download");
    expect(buttonLabel("cricket_scoring_app_hero")).toBe("Cricket scoring app · top");
    expect(buttonLabel("odd-id")).toBe("odd-id");
  });
});

describe("sample data", () => {
  it("adds up like the database does", () => {
    const r = demoSiteReport(30);
    expect(r.totals.visits).toBeGreaterThan(100);
    expect(r.sources.reduce((s, x) => s + x.visits, 0)).toBe(r.totals.visits);
    expect(r.daily.reduce((s, x) => s + x.visits, 0)).toBe(r.totals.visits);
    expect(r.totals.downloadedVisits).toBeLessThanOrEqual(r.totals.clickedVisits);
    const v = demoSiteVisits({ days: 30, page: 1, pageSize: 20 });
    expect(v.counts.all).toBe(r.totals.visits);
    expect(v.counts.downloaded).toBe(r.totals.downloadedVisits);
    expect(v.items).toHaveLength(20);
  });
});

describe("export", () => {
  it("puts the whole period in one file", () => {
    const r = demoSiteReport(7);
    const v = demoSiteVisits({ days: 7, page: 1, pageSize: 10_000 });
    const x = buildExport(r, { items: v.items, total: v.total, counts: v.counts }, new Date("2026-12-11T08:00:00Z"), "https://cricket.fawadiqbal.dev");
    expect(x.site).toBe("https://cricket.fawadiqbal.dev");
    expect(x.journey).toHaveLength(4);
    expect(x.visits.complete).toBe(true);
    expect(x.buttons[0].label).toBeTruthy();
    expect(exportName(30, new Date("2026-12-11T08:00:00Z"))).toBe("cricket-marketing-30-days-2026-12-11.json");
  });
});
