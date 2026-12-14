import { describe, expect, it } from "vitest";

import { buildDefault, pickBackend } from "../config";
import { toClub, toDashboard, toMatch, toTeam } from "../data/api-backend";
import { ApiError, createApiClient } from "../data/api-client";

/** A fake API: answers by "METHOD /path", records every call. */
function fakeApi(routes: Record<string, (init: RequestInit, url: string) => { status?: number; body?: unknown }>) {
  const calls: { method: string; path: string; auth: string | null; body: unknown }[] = [];
  const fetch = (async (input: RequestInfo | URL, init: RequestInit = {}) => {
    const url = String(input);
    const path = url.replace("https://api.test/v1", "");
    const method = init.method ?? "GET";
    const headers = (init.headers ?? {}) as Record<string, string>;
    calls.push({ method, path, auth: headers.authorization ?? null, body: typeof init.body === "string" ? JSON.parse(init.body) : init.body });
    const key = `${method} ${path.split("?")[0]}`;
    const handler = routes[key];
    const r = handler ? handler(init, url) : { status: 404, body: { statusCode: 404, code: "NOT_FOUND", message: "Not found" } };
    const status = r.status ?? 200;
    return new Response(status === 204 ? null : JSON.stringify(r.body ?? {}), { status, headers: { "content-type": "application/json" } });
  }) as typeof globalThis.fetch;
  return { fetch, calls };
}

function memory() {
  const m = new Map<string, string>();
  return { getItem: (k: string) => m.get(k) ?? null, setItem: (k: string, v: string) => void m.set(k, v), removeItem: (k: string) => void m.delete(k), m };
}

const pair = (n: number) => ({ accessToken: `access-${n}`, refreshToken: `refresh-token-number-${n}`, tokenType: "Bearer", expiresIn: 900, sessionId: "s1" });

describe("which backend", () => {
  const both = { hasApi: true, hasSupabase: true };
  it("stays on Supabase unless the build or this browser asks for the API", () => {
    expect(buildDefault(both)).toBe("supabase");
    expect(buildDefault({ ...both, backend: "api" })).toBe("api");
    expect(buildDefault({ hasApi: false, hasSupabase: false })).toBe("demo");
    expect(buildDefault({ hasApi: true, hasSupabase: false })).toBe("api");
    expect(buildDefault({ hasApi: false, hasSupabase: true, backend: "api" })).toBe("supabase");
  });
  it("lets ?backend= or a saved choice switch only when both are built in", () => {
    expect(pickBackend(both, "?backend=api", null)).toBe("api");
    expect(pickBackend(both, "", "api")).toBe("api");
    expect(pickBackend({ ...both, backend: "api" }, "?backend=supabase", "api")).toBe("supabase");
    expect(pickBackend(both, "?backend=nonsense", null)).toBe("supabase");
    expect(pickBackend({ hasApi: false, hasSupabase: true }, "?backend=api", "api")).toBe("supabase");
  });
});

describe("API client", () => {
  it("signs in with the e-mailed code and sends the token after", async () => {
    const api = fakeApi({
      "POST /auth/otp": () => ({ status: 202, body: { sent: true } }),
      "POST /auth/otp/verify": () => ({ body: pair(1) }),
      "GET /me": () => ({ body: { id: "u1" } }),
    });
    const c = createApiClient({ baseUrl: "https://api.test/", fetch: api.fetch, storage: memory() });
    let changes = 0;
    c.onChange(() => changes++);
    await c.requestCode(" Owner@Example.com ");
    expect(api.calls[0].body).toMatchObject({ email: "Owner@Example.com", createUser: false });
    await c.verifyCode("owner@example.com", "123 456");
    expect(api.calls[1].body).toMatchObject({ code: "123456" });
    expect(c.signedIn()).toBe(true);
    expect(changes).toBe(1);
    await c.get("/me");
    expect(api.calls[2].auth).toBe("Bearer access-1");
  });

  it("refreshes once on 401 and retries; parallel requests share the refresh", async () => {
    let refreshes = 0;
    const api = fakeApi({
      "POST /auth/refresh": () => ({ body: pair(2 + refreshes++) }),
      "GET /me": (init) =>
        (init.headers as Record<string, string>).authorization === "Bearer access-1"
          ? { status: 401, body: { statusCode: 401, code: "UNAUTHENTICATED", message: "Sign in again" } }
          : { body: { ok: true } },
    });
    const store = memory();
    const c = createApiClient({ baseUrl: "https://api.test", fetch: api.fetch, storage: store });
    store.setItem("cricket-admin-api-auth", JSON.stringify({ ...pair(1), expiresAt: Date.now() + 600_000 }));
    const [a, b] = await Promise.all([c.get("/me"), c.get("/me")]);
    expect(a).toEqual({ ok: true });
    expect(b).toEqual({ ok: true });
    expect(refreshes).toBe(1);
    expect(c.tokens()?.accessToken).toBe("access-2");
  });

  it("refreshes ahead of time when the access token is about to run out", async () => {
    const api = fakeApi({ "POST /auth/refresh": () => ({ body: pair(5) }), "GET /me": () => ({ body: {} }) });
    const store = memory();
    store.setItem("cricket-admin-api-auth", JSON.stringify({ ...pair(4), expiresAt: Date.now() + 5_000 }));
    const c = createApiClient({ baseUrl: "https://api.test", fetch: api.fetch, storage: store });
    await c.get("/me");
    expect(api.calls.map((x) => x.path)).toEqual(["/auth/refresh", "/me"]);
    expect(api.calls[1].auth).toBe("Bearer access-5");
  });

  it("signs out when the refresh token is refused", async () => {
    const api = fakeApi({
      "POST /auth/refresh": () => ({ status: 401, body: { statusCode: 401, code: "SESSION_ENDED", message: "Signed out" } }),
      "GET /me": () => ({ status: 401, body: { statusCode: 401, code: "UNAUTHENTICATED", message: "Sign in again" } }),
    });
    const store = memory();
    store.setItem("cricket-admin-api-auth", JSON.stringify({ ...pair(1), expiresAt: Date.now() + 600_000 }));
    const c = createApiClient({ baseUrl: "https://api.test", fetch: api.fetch, storage: store });
    await expect(c.get("/me")).rejects.toMatchObject({ status: 401 });
    expect(c.signedIn()).toBe(false);
  });

  it("keeps the session when refreshing fails for another reason", async () => {
    const api = fakeApi({
      "POST /auth/refresh": () => ({ status: 503, body: {} }),
      "GET /me": () => ({ status: 401, body: { statusCode: 401, code: "UNAUTHENTICATED", message: "Sign in again" } }),
    });
    const store = memory();
    store.setItem("cricket-admin-api-auth", JSON.stringify({ ...pair(1), expiresAt: Date.now() + 600_000 }));
    const c = createApiClient({ baseUrl: "https://api.test", fetch: api.fetch, storage: store });
    await expect(c.get("/me")).rejects.toBeInstanceOf(ApiError);
    expect(c.signedIn()).toBe(true);
  });

  it("turns the API's errors into messages and codes the screens show", async () => {
    const api = fakeApi({
      "POST /admin/admins": () => ({ status: 422, body: { statusCode: 422, code: "LAST_OWNER", message: "There must always be one owner." } }),
      "PATCH /admin/plans/pro": () => ({
        status: 400,
        body: { statusCode: 400, code: "VALIDATION_FAILED", message: "Some fields are not valid", details: ["priceMonthPkr must not be less than 0"] },
      }),
    });
    const c = createApiClient({ baseUrl: "https://api.test", fetch: api.fetch });
    await expect(c.post("/admin/admins", {})).rejects.toMatchObject({ status: 422, code: "LAST_OWNER", message: "There must always be one owner." });
    await expect(c.patch("/admin/plans/pro", {})).rejects.toThrow("Some fields are not valid: priceMonthPkr must not be less than 0");
  });

  it("reads every page of a list, up to the limit", async () => {
    const api = fakeApi({
      "GET /admin/clubs": (_i, url) => {
        const cursor = new URL(url).searchParams.get("cursor");
        return cursor ? { body: { items: [{ id: "c3" }], nextCursor: null } } : { body: { items: [{ id: "c1" }, { id: "c2" }], nextCursor: "next" } };
      },
    });
    const c = createApiClient({ baseUrl: "https://api.test", fetch: api.fetch });
    expect((await c.all<{ id: string }>("/admin/clubs")).map((x) => x.id)).toEqual(["c1", "c2", "c3"]);
    expect(api.calls[0].path).toBe("/admin/clubs?limit=200");
    expect(api.calls[1].path).toBe("/admin/clubs?limit=200&cursor=next");
    expect(await c.all("/admin/clubs", 2)).toHaveLength(2);
  });
});

describe("API answers → panel types", () => {
  it("maps rupee fields, colours and scores", () => {
    const club = toClub({
      id: "c1",
      name: "Lions",
      plan: "pro",
      status: "active",
      moneyInPkr: 1500,
      moneyOutPkr: 200,
      createdAt: "2026-01-01",
      lastActivity: null,
    });
    expect(club).toMatchObject({ moneyIn: 1500, moneyOut: 200, lastActivity: "2026-01-01", plan: "pro" });
    expect(toTeam({ id: "t", color: 4279597660, players: 3 })).toMatchObject({ color: "#157a5c", players: 3 });
    expect(toMatch({ id: "m", summary: { a: { score: "120/4", overs: "18.2" }, b: { score: "" } }, tournamentName: "Cup", shortId: "abc" })).toMatchObject({
      scoreA: "120/4 (18.2)",
      scoreB: "",
      tournament: "Cup",
      publicCode: "abc",
    });
    const d = toDashboard({
      mrrPkr: 999,
      current: { revenuePkr: 5 },
      previous: {},
      daily: [{ day: "2026-12-01", revenuePkr: 7 }],
      queues: { supportToAnswer: 2 },
    });
    expect(d.mrr).toBe(999);
    expect(d.current.revenue).toBe(5);
    expect(d.daily[0].revenue).toBe(7);
    expect(d.queues.supportToAnswer).toBe(2);
  });
});
