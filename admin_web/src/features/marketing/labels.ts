/** Names people know for the marketing site's sources, buttons and countries (the same as Vibe's). */

export const SOURCE_LABELS: Record<string, string> = {
  google: "Google",
  bing: "Bing",
  duckduckgo: "DuckDuckGo",
  yahoo: "Yahoo",
  yandex: "Yandex",
  chatgpt: "ChatGPT",
  perplexity: "Perplexity",
  gemini: "Gemini",
  copilot: "Copilot",
  claude: "Claude",
  facebook: "Facebook",
  instagram: "Instagram",
  tiktok: "TikTok",
  youtube: "YouTube",
  whatsapp: "WhatsApp",
  x: "X (Twitter)",
  telegram: "Telegram",
  snapchat: "Snapchat",
  reddit: "Reddit",
  linkedin: "LinkedIn",
  email: "E-mail",
  play: "Google Play",
  app: "Shared from the app",
  direct: "Direct / typed",
};
export const sourceLabel = (s: string) => SOURCE_LABELS[s] ?? s;

export const MEDIUM_LABELS: Record<string, string> = {
  search: "Search",
  social: "Social",
  paid: "Ads",
  ai: "AI chat",
  referral: "Other site",
  email: "E-mail",
  share: "App share",
  direct: "Direct",
};
export const mediumLabel = (m: string) => MEDIUM_LABELS[m] ?? m;

/** Every Download and Google Play button on the site, by its data-b name (the ones never pressed are listed too). */
export const BUTTON_LABELS: Record<string, string> = {
  header: "Header · Download",
  menu: "Phone menu · Download for Android",
  footer: "Footer · Download",
  home_hero: "Home top · Download free for Android",
  home_hero_play: "Home top · Get it on Google Play",
  home_free: "Home plans · Free · Download free",
  home_trial: "Home plans · Pro · Start free trial",
  home_bottom: "Home bottom · Download free",
  features_bottom: "Features bottom · Download for Android",
  how_bottom: "How it works bottom · Download free",
  pricing_free: "Pricing · Free · Download free",
  pricing_trial: "Pricing · Pro · Start free trial",
  pricing_table_free: "Pricing table · Download free",
  pricing_table_trial: "Pricing table · Start free trial",
  pricing_bottom: "Pricing bottom · Download for Android",
  download_again: "Download page · Download again",
  download_play: "Download page · Get it on Google Play",
  invite_download: "Invite page · Download free for Android",
  invite_play: "Invite page · Get it on Google Play",
};
/** Not a button: the download page starting the APK by itself. */
export const AUTO_BUTTONS = new Set(["download_auto"]);
/** Other pages name their buttons "<page>_hero", "<page>_bottom": "cricket_scoring_app_hero" → "Cricket scoring app · top". */
function pageButton(b: string) {
  const m = /^([a-z0-9_]+?)_(hero|bottom|top|cta|play)$/.exec(b);
  if (!m) return b;
  const page = m[1].replace(/_/g, " ");
  const where = { hero: "top", bottom: "bottom", top: "top", cta: "button", play: "Google Play" }[m[2]];
  return `${page[0].toUpperCase()}${page.slice(1)} · ${where}`;
}
export const buttonLabel = (b: string) => BUTTON_LABELS[b] ?? (b === "download_auto" ? "Download page · started by itself" : pageButton(b));
export const targetLabel = (t: string | null) =>
  t === "play" ? "opens Google Play" : t === "apk" ? "starts the APK download" : t === "download" ? "opens the download page" : " ";

const regionNames = typeof Intl !== "undefined" && "DisplayNames" in Intl ? new Intl.DisplayNames(["en"], { type: "region" }) : null;
export const countryName = (code: string | null | undefined) => {
  if (!code || code === "Unknown") return "Unknown";
  if (!/^[A-Z]{2}$/.test(code)) return code;
  try {
    return regionNames?.of(code) ?? code;
  } catch {
    return code;
  }
};

/** "Lahore, Punjab, PK" without repeats or blanks. */
export const placeLabel = (v: { city?: string | null; region?: string | null; country?: string | null }) =>
  [v.city, v.region && v.region !== v.city ? v.region : null, v.country].filter(Boolean).join(", ") || "Unknown place";

export const DID_LABELS = {
  downloaded: { label: "Downloaded", tone: "ok" },
  clicked: { label: "Pressed Download", tone: "primary" },
  reading: { label: "Reading now", tone: "info" },
  left: { label: "Left", tone: "neutral" },
} as const;
export type { VisitOutcome } from "@/lib/data/types";
