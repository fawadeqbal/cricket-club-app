import { formatDistanceToNowStrict, format as fmt } from "date-fns";

const nf = new Intl.NumberFormat("en-US");
const compact = new Intl.NumberFormat("en-US", { notation: "compact", maximumFractionDigits: 1 });
const pkr = new Intl.NumberFormat("en-US", { style: "currency", currency: "PKR", maximumFractionDigits: 0 });
const pct = new Intl.NumberFormat("en-US", { style: "percent", maximumFractionDigits: 1 });

/** Formatting in one place so every screen shows numbers, money and time the same way. */
export const format = {
  number: (n: number | null | undefined) => (n == null ? "—" : nf.format(n)),
  compact: (n: number | null | undefined) => (n == null ? "—" : n >= 10_000 ? compact.format(n) : nf.format(n)),
  /** 1 → "1 club", 3 → "3 clubs"; pass the plural when it isn't just an added "s". */
  count: (n: number, one: string, many = `${one}s`) => `${nf.format(n)} ${n === 1 ? one : many}`,
  /** Whole rupees → "PKR 2,800". */
  pkr: (n: number | null | undefined) => (n == null ? "—" : pkr.format(n)),
  percent: (n: number | null | undefined) => (n == null ? "—" : pct.format(n)),
  date: (iso: string | null | undefined) => (iso ? fmt(new Date(iso), "d MMM yyyy") : "—"),
  dateTime: (iso: string | null | undefined) => (iso ? fmt(new Date(iso), "d MMM yyyy, HH:mm") : "—"),
  ago: (iso: string | null | undefined) => (iso ? `${formatDistanceToNowStrict(new Date(iso))} ago` : "—"),
  /** "3 hours ago" or "in 2 days", whichever side of now it is. */
  relative: (iso: string | null | undefined) =>
    !iso ? "—" : new Date(iso).getTime() > Date.now() ? `in ${formatDistanceToNowStrict(new Date(iso))}` : `${formatDistanceToNowStrict(new Date(iso))} ago`,
  /** 45 → "45s", 135 → "2m 15s", 4000 → "1h 6m" */
  duration: (seconds: number | null | undefined) => {
    if (seconds == null) return "—";
    const s = Math.round(seconds);
    if (s < 60) return `${s}s`;
    const m = Math.floor(s / 60);
    if (m < 60) return `${m}m ${s % 60}s`;
    return `${Math.floor(m / 60)}h ${m % 60}m`;
  },
  /** "TRIAL_EXTENDED" → "Trial extended" */
  enum: (v: string | null | undefined) =>
    v
      ? v
          .toLowerCase()
          .split("_")
          .map((w, i) => (i === 0 ? w[0].toUpperCase() + w.slice(1) : w))
          .join(" ")
          .replace("Jazzcash", "JazzCash")
      : "—",
  initials: (name: string) =>
    name
      .split(/\s+/)
      .filter(Boolean)
      .slice(0, 2)
      .map((w) => w[0]?.toUpperCase())
      .join("") || "?",
};
