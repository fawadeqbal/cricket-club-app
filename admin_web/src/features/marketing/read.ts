import type { MarketingReport, MarketingTotals } from "@/lib/data/types";

import { DEFINITIONS } from "./definitions";
import { AUTO_BUTTONS, BUTTON_LABELS, buttonLabel, sourceLabel } from "./labels";

/**
 * Turns the marketing report into plain answers: the visit → download steps
 * with where people are lost, a verdict per channel, and up to three notes.
 * Pure, so it is unit-tested. (Vibe's read.ts, with the steps ending at the
 * Android download: the app is installed from there.)
 */

const pct = (n: number, of: number) => (of > 0 ? `${Math.round((n / of) * 100)}%` : "—");

export interface Step {
  key: "visits" | "engaged" | "clicked" | "downloaded";
  label: string;
  value: number;
  /** "78% of visits" — always the same unit as the value. */
  rate: string;
  /** What the step counts (shown on hover). */
  hint: string;
  /** vs the period before: "new", "▲ 20%", "▼ 5%", "same", or "" when both are 0. */
  delta: { text: string; tone: "ok" | "bad" | "muted" };
  /** Lost before the next step ("−4"); null after the last one. */
  lostAfter: number | null;
  /** The biggest loss of the journey. */
  worst: boolean;
}

export function delta(now: number, before: number): Step["delta"] {
  if (before <= 0) return now > 0 ? { text: "new", tone: "ok" } : { text: "", tone: "muted" };
  const d = (now - before) / before;
  if (Math.abs(d) < 0.005) return { text: "same as before", tone: "muted" };
  return { text: `${d > 0 ? "▲" : "▼"} ${Math.round(Math.abs(d) * 100)}% vs before`, tone: d > 0 ? "ok" : "bad" };
}

/**
 * Visits → engaged → pressed Download → download started, all counted in
 * visits and each one inside the step before, so no rate can pass 100%.
 */
export function journey(t: MarketingTotals, p: MarketingTotals): Step[] {
  const raw: Omit<Step, "worst" | "lostAfter">[] = [
    {
      key: "visits",
      label: "Visits",
      value: t.visits,
      rate: `${format(t.visitors)} ${t.visitors === 1 ? "browser" : "browsers"}`,
      hint: DEFINITIONS.visits,
      delta: delta(t.visits, p.visits),
    },
    {
      key: "engaged",
      label: "Engaged",
      value: t.engagedVisits,
      rate: `${pct(t.engagedVisits, t.visits)} of visits`,
      hint: DEFINITIONS.engaged,
      delta: delta(t.engagedVisits, p.engagedVisits),
    },
    {
      key: "clicked",
      label: "Pressed Download",
      value: t.clickedVisits,
      rate: `${pct(t.clickedVisits, t.visits)} of visits`,
      hint: DEFINITIONS.clicked,
      delta: delta(t.clickedVisits, p.clickedVisits),
    },
    {
      key: "downloaded",
      label: "Download started",
      value: t.downloadedVisits,
      rate: `${pct(t.downloadedVisits, t.visits)} of visits`,
      hint: DEFINITIONS.downloaded,
      delta: delta(t.downloadedVisits, p.downloadedVisits),
    },
  ];
  const steps = raw.map((s, i) => ({ ...s, lostAfter: i < raw.length - 1 ? Math.max(0, s.value - raw[i + 1].value) : null }));
  // The step people didn't reach after the biggest loss.
  let worst: Step["key"] | null = null;
  let most = 0;
  for (let i = 0; i < steps.length - 1; i++) {
    const lost = steps[i].lostAfter ?? 0;
    if (lost > most) {
      most = lost;
      worst = steps[i + 1].key;
    }
  }
  return steps.map((s) => ({ ...s, worst: s.key === worst }));
}

const format = (n: number) => n.toLocaleString("en-US");

export type Verdict = { label: string; tone: "ok" | "warn" | "bad" | "neutral" };

/** A channel against the site average, in visits. Needs 5+ visits to call it better or worse. */
export function verdict(s: { visits: number; clicked: number; downloaded: number }, avg: { clickRate: number; downloadRate: number }): Verdict {
  const click = s.visits ? s.clicked / s.visits : 0;
  const download = s.visits ? s.downloaded / s.visits : 0;
  if (s.visits >= 5) {
    if (avg.downloadRate > 0 && download >= avg.downloadRate * 1.2) return { label: "Best", tone: "ok" };
    if (avg.clickRate > 0 && click >= avg.clickRate * 1.2) return { label: "Clicks well", tone: "ok" };
    if (s.clicked === 0) return { label: "Nobody clicked", tone: "bad" };
    if ((avg.downloadRate > 0 && download <= avg.downloadRate * 0.8) || (avg.clickRate > 0 && click <= avg.clickRate * 0.8))
      return { label: "Below average", tone: "warn" };
    return { label: "Average", tone: "neutral" };
  }
  if (s.downloaded > 0) return { label: "Brings downloads", tone: "ok" };
  if (s.clicked === 0) return { label: "Nobody clicked", tone: "warn" };
  return { label: "Too few to tell", tone: "neutral" };
}

export function averages(t: MarketingTotals) {
  return { clickRate: t.visits ? t.clickedVisits / t.visits : 0, downloadRate: t.visits ? t.downloadedVisits / t.visits : 0 };
}

/** Buttons on the site that nobody pressed in the period. */
export function neverPressed(buttons: MarketingReport["buttons"]): string[] {
  const pressed = new Set(buttons.map((b) => b.button));
  return Object.keys(BUTTON_LABELS)
    .filter((k) => !pressed.has(k))
    .map(buttonLabel);
}

/** Buttons people pressed (the download page starting by itself is not one). */
export const pressedButtons = (buttons: MarketingReport["buttons"]) => buttons.filter((b) => !AUTO_BUTTONS.has(b.button));

export interface Note {
  tone: "good" | "bad" | "info";
  title: string;
  text: string;
}

/** Up to three things worth knowing, worst first. Says nothing until there is something to say. */
export function notes(r: MarketingReport): Note[] {
  const t = r.totals;
  const out: Note[] = [];
  if (t.visits === 0) return out;

  // Where most people are lost.
  const lostDownload = t.clickedVisits - t.downloadedVisits;
  if (t.clickedVisits >= 3 && lostDownload / t.clickedVisits >= 0.4) {
    out.push({
      tone: "bad",
      title: `${lostDownload} of ${t.clickedVisits} visits that pressed Download never started it`,
      text: "They reach the download page and stop. Check that the APK link works and the page loads fast on a slow phone connection.",
    });
  } else if (t.visits >= 10 && t.clickedVisits / t.visits < 0.2) {
    out.push({
      tone: "bad",
      title: `Only ${pct(t.clickedVisits, t.visits)} of visits press Download`,
      text: "People read but don't go on. Make the first button bigger and say it's free, in Urdu as well as English.",
    });
  }

  // Phones: the app is Android only.
  const ios = r.devices.os.find((o) => o.name === "iOS");
  const allOs = r.devices.os.reduce((n, o) => n + o.visitors, 0);
  if (out.length < 2 && ios && allOs >= 10 && ios.visitors / allOs >= 0.15) {
    out.push({
      tone: "info",
      title: `${pct(ios.visitors, allOs)} of visitors are on an iPhone`,
      text: "There is no iPhone app yet, so they can't download. They can still follow live scores through the match links.",
    });
  }

  // Best channel: most downloads, then most clicks.
  const best = [...r.sources].filter((s) => s.visits > 0).sort((a, b) => b.downloaded - a.downloaded || b.clicked - a.clicked || b.visits - a.visits)[0];
  if (best && (best.downloaded > 0 || best.clicked > 0)) {
    const campaign = r.campaigns.find((c) => c.source === best.source && c.downloaded > 0);
    out.push({
      tone: "good",
      title: `${sourceLabel(best.source)} is your best channel${r.sources.length > 1 ? "" : " so far"}`,
      text: `${best.visits} ${best.visits === 1 ? "visit" : "visits"}: ${best.clicked} pressed Download, ${best.downloaded} started the download${campaign ? ` — your “${campaign.campaign}” link did it` : ""}.`,
    });
  }

  // Strongest landing page (at least 2 visits, most press Download).
  const page = [...r.pages].filter((p) => p.visits >= 2).sort((a, b) => b.clicked / b.visits - a.clicked / a.visits || b.visits - a.visits)[0];
  if (page && page.clicked / page.visits >= 0.5) {
    out.push({
      tone: "info",
      title: `${page.path} is your strongest page`,
      text: `${page.visits} visits, ${pct(page.clicked, page.visits)} pressed Download. More pages like it bring more clubs.`,
    });
  }

  // Channels that send people who never click.
  const dead = r.sources.filter((s) => s.visits >= 3 && s.clicked === 0);
  if (out.length < 3 && dead.length) {
    out.push({
      tone: "info",
      title: `${dead.map((d) => sourceLabel(d.source)).join(", ")} ${dead.length === 1 ? "sends" : "send"} visitors who never click`,
      text: "Check what those people land on: the page may not match what they were looking for.",
    });
  }
  return out.slice(0, 3);
}
