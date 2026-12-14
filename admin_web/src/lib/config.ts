/**
 * Which backend the panel talks to.
 *
 * - `supabase` (the default while the new API is tested): Supabase from the browser.
 * - `api`: the NestJS API (backend/), at NEXT_PUBLIC_API_URL.
 * - `demo`: sample data in memory, when the build has neither.
 *
 * NEXT_PUBLIC_BACKEND=api makes the API the default for a build. When a build has
 * both, `?backend=api` or `?backend=supabase` in the address switches this browser
 * (kept in localStorage), so the live panel can be tried on the API before the switch.
 */
export type BackendKind = "demo" | "supabase" | "api";

const SUPABASE_URL = process.env.NEXT_PUBLIC_SUPABASE_URL ?? "";
const SUPABASE_KEY = process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY ?? "";
const DEMO = process.env.NEXT_PUBLIC_DEMO === "1";

/** The API's address without a trailing slash, e.g. https://api.example.com (the panel adds /v1). */
export const apiUrl = (process.env.NEXT_PUBLIC_API_URL ?? "").trim().replace(/\/+$/, "");
export const hasApi = !DEMO && !!apiUrl;
export const hasSupabaseConfig = !DEMO && !!(SUPABASE_URL && SUPABASE_KEY);

const CHOICE_KEY = "cricket-admin-backend";

/** What the build asks for, before any choice made in this browser. */
export function buildDefault(env: { backend?: string; hasApi: boolean; hasSupabase: boolean }): BackendKind {
  if (env.backend === "api" && env.hasApi) return "api";
  if (env.hasSupabase) return "supabase";
  if (env.hasApi) return "api";
  return "demo";
}

/** The build's default, overridden by `?backend=` or an earlier choice in this browser when the build has both backends. */
export function pickBackend(env: { backend?: string; hasApi: boolean; hasSupabase: boolean }, search: string, saved: string | null): BackendKind {
  const fallback = buildDefault(env);
  if (!(env.hasApi && env.hasSupabase)) return fallback;
  const asked = new URLSearchParams(search).get("backend");
  const choice = asked === "api" || asked === "supabase" ? asked : saved;
  return choice === "api" || choice === "supabase" ? choice : fallback;
}

function detect(): BackendKind {
  const env = { backend: process.env.NEXT_PUBLIC_BACKEND, hasApi, hasSupabase: hasSupabaseConfig };
  if (typeof window === "undefined") return buildDefault(env);
  let saved: string | null = null;
  try {
    saved = window.localStorage.getItem(CHOICE_KEY);
  } catch {
    // Storage blocked: use the build's default.
  }
  const kind = pickBackend(env, window.location.search, saved);
  const asked = new URLSearchParams(window.location.search).get("backend");
  if (env.hasApi && env.hasSupabase && (asked === "api" || asked === "supabase")) {
    try {
      window.localStorage.setItem(CHOICE_KEY, asked);
    } catch {
      // Not kept; this page load still uses it.
    }
  }
  return kind;
}

export const backendKind: BackendKind = detect();
/** Both backends are configured, so this browser may switch between them. */
export const canSwitchBackend = hasApi && hasSupabaseConfig;

/** Switches this browser to the other backend and reloads. */
export function switchBackend(to: "api" | "supabase") {
  try {
    window.localStorage.setItem(CHOICE_KEY, to);
  } catch {
    // Fall back to the address bar.
  }
  const url = new URL(window.location.href);
  url.searchParams.set("backend", to);
  window.location.assign(url.toString());
}
