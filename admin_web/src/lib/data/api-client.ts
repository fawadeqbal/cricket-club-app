/**
 * The HTTP client for the NestJS API (backend/): bearer tokens, one refresh at a
 * time when the access token runs out, the API's error shape turned into
 * Errors the screens already understand (`status`, `code`), and cursor paging.
 */

export interface Tokens {
  accessToken: string;
  refreshToken: string;
  /** Epoch ms when the access token stops working. */
  expiresAt: number;
  sessionId: string;
}

/** `{ statusCode, code, message, details?, requestId }` from the API, as an Error. */
export class ApiError extends Error {
  status: number;
  code: string;
  details?: unknown;
  requestId?: string;
  constructor(status: number, code: string, message: string, details?: unknown, requestId?: string) {
    super(message);
    this.name = "ApiError";
    this.status = status;
    this.code = code;
    this.details = details;
    this.requestId = requestId;
  }
}

export interface Page<T> {
  items: T[];
  nextCursor: string | null;
}

interface Store {
  getItem(k: string): string | null;
  setItem(k: string, v: string): void;
  removeItem(k: string): void;
}

export interface ApiClientOptions {
  /** The API's address without /v1, e.g. https://api.example.com */
  baseUrl: string;
  storage?: Store | null;
  fetch?: typeof fetch;
  /** Sent with sign-in so the person's device list names this browser. */
  device?: () => Record<string, string>;
  now?: () => number;
}

const KEY = "cricket-admin-api-auth";
/** Refresh a little before the access token expires, so a request doesn't race it. */
const EARLY_MS = 30_000;
/** The API sends at most 200 rows a page; lists show the newest this many, as with Supabase. */
export const LIST_LIMIT = 1000;

function memoryStore(): Store {
  const m = new Map<string, string>();
  return { getItem: (k) => m.get(k) ?? null, setItem: (k, v) => void m.set(k, v), removeItem: (k) => void m.delete(k) };
}

/** Turns an error answer into an ApiError, keeping the API's message (shown to people as is). */
async function toError(res: Response): Promise<ApiError> {
  let body: { statusCode?: number; code?: string; message?: string | string[]; details?: unknown; requestId?: string } = {};
  try {
    body = await res.json();
  } catch {
    // Not JSON (a proxy's error page): fall back to the status text.
  }
  const details = Array.isArray(body.details) ? body.details : undefined;
  const message = (Array.isArray(body.message) ? body.message.join(", ") : body.message) || res.statusText || `Request failed (${res.status})`;
  // "Some fields are not valid" says little on its own: add which ones.
  const full = body.code === "VALIDATION_FAILED" && details?.length ? `${message}: ${details.join(", ")}` : message;
  return new ApiError(res.status, body.code ?? `HTTP_${res.status}`, full, body.details, body.requestId);
}

export function createApiClient(opts: ApiClientOptions) {
  const base = `${opts.baseUrl.replace(/\/+$/, "")}/v1`;
  const store = opts.storage ?? memoryStore();
  const doFetch = opts.fetch ?? ((...a: Parameters<typeof fetch>) => fetch(...a));
  const now = opts.now ?? (() => Date.now());
  const listeners = new Set<() => void>();

  const read = (): Tokens | null => {
    try {
      const raw = store.getItem(KEY);
      const t = raw ? (JSON.parse(raw) as Tokens) : null;
      return t?.accessToken && t.refreshToken ? t : null;
    } catch {
      return null;
    }
  };
  const write = (t: Tokens | null) => {
    try {
      if (t) store.setItem(KEY, JSON.stringify(t));
      else store.removeItem(KEY);
    } catch {
      // Storage full or blocked: this tab keeps working until it reloads.
    }
    listeners.forEach((f) => f());
  };
  const fromPair = (p: { accessToken: string; refreshToken: string; expiresIn: number; sessionId: string }): Tokens => ({
    accessToken: p.accessToken,
    refreshToken: p.refreshToken,
    expiresAt: now() + p.expiresIn * 1000,
    sessionId: p.sessionId,
  });

  let refreshing: Promise<Tokens | null> | null = null;
  /** Swaps the refresh token for a new pair. One at a time; another tab may already have done it. */
  const refresh = (used: Tokens): Promise<Tokens | null> => {
    refreshing ??= (async () => {
      const latest = read();
      // Another tab refreshed since this request started: use its tokens.
      if (latest && latest.refreshToken !== used.refreshToken) return latest;
      if (!latest) return null;
      const res = await doFetch(`${base}/auth/refresh`, {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ refreshToken: latest.refreshToken }),
      });
      if (!res.ok) {
        // A network or server fault keeps the tokens for a later try; a refused token signs out.
        if (res.status === 401 || res.status === 400 || res.status === 403) write(null);
        return null;
      }
      const t = fromPair(await res.json());
      write(t);
      return t;
    })().finally(() => {
      refreshing = null;
    });
    return refreshing;
  };

  /** A token good for the next request, refreshed first when it is about to expire. */
  const token = async (): Promise<Tokens | null> => {
    const t = read();
    if (!t) return null;
    if (t.expiresAt - EARLY_MS > now()) return t;
    return (await refresh(t)) ?? null;
  };

  /** Any request; signed in when there are tokens. Retries once after a refresh when the API says 401. */
  async function send(method: string, path: string, init: { body?: BodyInit; json?: unknown; signal?: AbortSignal } = {}): Promise<Response> {
    const go = (t: Tokens | null) => {
      const headers: Record<string, string> = { accept: "application/json" };
      if (t) headers.authorization = `Bearer ${t.accessToken}`;
      let body = init.body;
      if (init.json !== undefined) {
        headers["content-type"] = "application/json";
        body = JSON.stringify(init.json);
      }
      return doFetch(`${base}${path}`, { method, headers, body, signal: init.signal });
    };
    let t = await token();
    let res = await go(t);
    if (res.status === 401 && t) {
      // A refused refresh token signs out (in refresh); then the 401 below reaches the screen.
      t = await refresh(t);
      if (t) res = await go(t);
    }
    if (!res.ok) throw await toError(res);
    return res;
  }

  async function json<T>(method: string, path: string, body?: unknown): Promise<T> {
    const res = await send(method, path, body === undefined ? {} : { json: body });
    if (res.status === 204) return undefined as T;
    const text = await res.text();
    return (text ? JSON.parse(text) : undefined) as T;
  }

  /** Every page of a cursor-paged list, newest first, up to `max` rows. */
  async function all<T>(path: string, max = LIST_LIMIT): Promise<T[]> {
    const out: T[] = [];
    let cursor: string | null = null;
    const sep = path.includes("?") ? "&" : "?";
    do {
      const limit = Math.min(200, max - out.length);
      const page: Page<T> = await json<Page<T>>("GET", `${path}${sep}limit=${limit}${cursor ? `&cursor=${encodeURIComponent(cursor)}` : ""}`);
      out.push(...page.items);
      cursor = page.nextCursor;
    } while (cursor && out.length < max);
    return out;
  }

  const device = () => opts.device?.() ?? {};

  return {
    base,
    send,
    get: <T>(path: string) => json<T>("GET", path),
    post: <T>(path: string, body?: unknown) => json<T>("POST", path, body ?? {}),
    put: <T>(path: string, body?: unknown) => json<T>("PUT", path, body ?? {}),
    patch: <T>(path: string, body?: unknown) => json<T>("PATCH", path, body ?? {}),
    del: <T = void>(path: string) => json<T>("DELETE", path),
    all,
    /** A private file (a receipt, a ticket's photo) as a blob: link the page can show. */
    async blobUrl(path: string): Promise<string | null> {
      const res = await send("GET", path);
      const blob = await res.blob();
      return URL.createObjectURL(blob);
    },

    signedIn: () => !!read(),
    tokens: read,
    onChange(f: () => void) {
      listeners.add(f);
      return () => void listeners.delete(f);
    },
    /** E-mails a six-digit code. Only existing accounts get one (the API answers the same either way). */
    async requestCode(email: string) {
      await json("POST", "/auth/otp", { email: email.trim(), createUser: false, device: device() });
    },
    async verifyCode(email: string, code: string) {
      const pair = await json<{ accessToken: string; refreshToken: string; expiresIn: number; sessionId: string }>("POST", "/auth/otp/verify", {
        email: email.trim(),
        code: code.replace(/\s/g, ""),
        device: device(),
      });
      write(fromPair(pair));
    },
    async signOut() {
      try {
        if (read()) await send("POST", "/auth/sign-out");
      } catch {
        // Signed out here either way.
      } finally {
        write(null);
      }
    },
  };
}

export type ApiClient = ReturnType<typeof createApiClient>;

const DEVICE_KEY = "cricket-admin-device";

/** How this browser shows up in the person's device list. */
export function browserDevice(): Record<string, string> {
  if (typeof window === "undefined") return {};
  let key = "";
  try {
    key = window.localStorage.getItem(DEVICE_KEY) ?? "";
    if (!key) {
      key = Array.from(crypto.getRandomValues(new Uint8Array(16)), (b) => b.toString(16).padStart(2, "0")).join("");
      window.localStorage.setItem(DEVICE_KEY, key);
    }
  } catch {
    // No storage: the API treats each sign-in as a new device.
  }
  const ua = navigator.userAgent;
  const os = /Windows/.test(ua)
    ? "Windows"
    : /Android/.test(ua)
      ? "Android"
      : /iPhone|iPad/.test(ua)
        ? "iOS"
        : /Mac OS X/.test(ua)
          ? "macOS"
          : /Linux/.test(ua)
            ? "Linux"
            : "";
  const browser = /Edg\//.test(ua) ? "Edge" : /Chrome\//.test(ua) ? "Chrome" : /Firefox\//.test(ua) ? "Firefox" : /Safari\//.test(ua) ? "Safari" : "Browser";
  return { key, name: `Admin panel · ${browser}`.slice(0, 80), platform: "web", os: os.slice(0, 40), appVersion: "admin" };
}
