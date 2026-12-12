// Sends push alerts. Called only by the database (via pg_net), with the
// x-push-secret header:
//
// {"ids": [...]}  new inbox rows (public.notifications, from
//   notify_private.after_insert) to the person's phones, through Firebase
//   Cloud Messaging (HTTP v1). Skips kinds the person muted
//   (notification_prefs.muted), sends at night on the silent channel when
//   quiet hours are on, sends to every phone of the person, drops tokens
//   Firebase says are gone, and marks the row pushed_at. Phones on the app
//   version that draws its own alerts (device "Android rich") get the data
//   only, so the app can stack them and add buttons; older ones get a
//   ready-made notification.
//
// {"live": {...}, "to": [{"t", "p"}]}  the score of a followed match
//   (notify_private.on_match_card): to phones (p = android) as data for the
//   app's pinned score, and to browsers (p = web) as an empty web push; the
//   page's service worker fetches the score itself. The web push key pair
//   (VAPID) is made here the first time and kept in the database.
//
// Settings (Edge Function secret):
//   FCM_SERVICE_ACCOUNT    the Firebase service account JSON (whole file)
// The x-push-secret header is checked against the database
// (public.push_secret_ok), which made it in notify_private.set_push().
// SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY are set by Supabase.
//
// Deploy with verify_jwt off (the secret header is the check):
//   supabase functions deploy push-send --no-verify-jwt

const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const SERVICE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const ACCOUNT = Deno.env.get("FCM_SERVICE_ACCOUNT") ?? "";

// What each kind of alert is filed under in the app's settings, and the
// Android channel it rings on (the app makes the channels).
const GROUP: Record<string, string> = {
  match_reminder: "reminders",
  match_live: "live",
  match_result: "live",
  payment: "money",
  member_joined: "club",
  trial_ending: "pro",
  pro_ending: "pro",
  pro_expired: "pro",
  pro_reward: "pro",
  invite_used: "pro",
  plan_changed: "pro",
  trial_extended: "pro",
  payment_approved: "pro",
  payment_rejected: "pro",
  club_status: "club",
  announcement: "news",
  offer: "news",
};

type Live = {
  match: string;
  code: string;
  kind: string;
  big: boolean;
  final: boolean;
  title: string;
  body: string;
  teams: string;
  lines: string[];
  progress: number;
  max: number;
  seq: number;
};

type Row = {
  id: string;
  user_id: string;
  club_id: string | null;
  kind: string;
  title: string;
  body: string;
  link: string;
};

const rest = (path: string, init: RequestInit = {}) =>
  fetch(`${SUPABASE_URL}/rest/v1/${path}`, {
    ...init,
    headers: {
      apikey: SERVICE_KEY,
      Authorization: `Bearer ${SERVICE_KEY}`,
      "Content-Type": "application/json",
      ...(init.headers ?? {}),
    },
  });

// ---------------------------------------------------------------- Google auth
let cached: { token: string; until: number } | null = null;

function b64url(data: ArrayBuffer | string): string {
  const bytes = typeof data === "string" ? new TextEncoder().encode(data) : new Uint8Array(data);
  let s = "";
  for (const b of bytes) s += String.fromCharCode(b);
  return btoa(s).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

async function accessToken(sa: { client_email: string; private_key: string }): Promise<string> {
  if (cached && cached.until > Date.now() + 60_000) return cached.token;
  const now = Math.floor(Date.now() / 1000);
  const head = b64url(JSON.stringify({ alg: "RS256", typ: "JWT" }));
  const claim = b64url(JSON.stringify({
    iss: sa.client_email,
    scope: "https://www.googleapis.com/auth/firebase.messaging",
    aud: "https://oauth2.googleapis.com/token",
    iat: now,
    exp: now + 3600,
  }));
  const pem = sa.private_key.replace(/-----[^-]+-----/g, "").replace(/\s+/g, "");
  const der = Uint8Array.from(atob(pem), (c) => c.charCodeAt(0));
  const key = await crypto.subtle.importKey(
    "pkcs8", der, { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" }, false, ["sign"],
  );
  const sig = await crypto.subtle.sign("RSASSA-PKCS1-v1_5", key, new TextEncoder().encode(`${head}.${claim}`));
  const r = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion: `${head}.${claim}.${b64url(sig)}`,
    }),
  });
  const j = await r.json();
  if (!r.ok) throw new Error(`Google sign-in failed: ${JSON.stringify(j)}`);
  cached = { token: j.access_token, until: Date.now() + (j.expires_in ?? 3600) * 1000 };
  return cached.token;
}

// ----------------------------------------------------------------- web push
// Browsers' push services only (the database checks this too).
const WEB_PUSH = /^https:\/\/(fcm\.googleapis\.com|updates\.push\.services\.mozilla\.com|[a-z0-9.-]+\.push\.apple\.com|[a-z0-9.-]+\.notify\.windows\.com)\//;

let vapid: { pub: string; key: CryptoKey } | null = null;

// The VAPID key pair: read from the database, or made and saved the first
// time (push_vapid_set keeps whichever pair was saved first).
async function vapidKeys(): Promise<{ pub: string; key: CryptoKey }> {
  if (vapid) return vapid;
  const rpc = (fn: string, body: unknown) =>
    rest(`rpc/${fn}`, { method: "POST", body: JSON.stringify(body) }).then((r) => r.json());
  let saved = await rpc("push_vapid", {}) as { public: string | null; private: string | null };
  if (!saved?.public || !saved?.private) {
    const pair = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"]);
    const pub = b64url(await crypto.subtle.exportKey("raw", pair.publicKey));
    const jwk = JSON.stringify(await crypto.subtle.exportKey("jwk", pair.privateKey));
    saved = await rpc("push_vapid_set", { p_public: pub, p_private: jwk });
  }
  const key = await crypto.subtle.importKey(
    "jwk", JSON.parse(saved.private!), { name: "ECDSA", namedCurve: "P-256" }, false, ["sign"],
  );
  vapid = { pub: saved.public!, key };
  return vapid;
}

// One web push with no payload; the service worker fetches the score.
async function webPush(endpoint: string, live: Live): Promise<"ok" | "gone" | "error"> {
  if (!WEB_PUSH.test(endpoint)) return "gone";
  const { pub, key } = await vapidKeys();
  const head = b64url(JSON.stringify({ typ: "JWT", alg: "ES256" }));
  const claim = b64url(JSON.stringify({
    aud: new URL(endpoint).origin,
    exp: Math.floor(Date.now() / 1000) + 12 * 3600,
    sub: "https://cricket.fawadiqbal.dev/",
  }));
  const sig = await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, key, new TextEncoder().encode(`${head}.${claim}`));
  const r = await fetch(endpoint, {
    method: "POST",
    headers: {
      Authorization: `vapid t=${head}.${claim}.${b64url(sig)}, k=${pub}`,
      TTL: live.final ? "3600" : "300",
      // Every score change is time-sensitive; "normal" lets Android hold it back.
      Urgency: "high",
      // A newer score replaces one still waiting to be delivered.
      Topic: `live${live.code}`.replace(/[^A-Za-z0-9_-]/g, "").slice(0, 32),
      "Content-Length": "0",
    },
  });
  await r.body?.cancel();
  if (r.ok) return "ok";
  if (r.status === 404 || r.status === 410) return "gone";
  console.error("web push", r.status, new URL(endpoint).host);
  return "error";
}

// --------------------------------------------------------------- live score
async function sendLive(live: Live, to: { t: string; p: string }[]): Promise<Response> {
  const phones = to.filter((x) => x.p === "android").map((x) => x.t);
  const webs = to.filter((x) => x.p === "web").map((x) => x.t);
  const gone: string[] = [];
  let sent = 0;

  if (phones.length && ACCOUNT) {
    const sa = JSON.parse(ACCOUNT);
    const auth = await accessToken(sa);
    // Firebase data values are strings.
    const data: Record<string, string> = {
      type: "live",
      match: live.match,
      code: live.code,
      kind: live.kind,
      big: live.big ? "1" : "0",
      final: live.final ? "1" : "0",
      title: live.title,
      body: live.body,
      teams: live.teams,
      lines: (live.lines ?? []).join("\n"),
      progress: String(live.progress ?? 0),
      max: String(live.max ?? 0),
      seq: String(live.seq ?? Date.now()),
    };
    await Promise.all(phones.map(async (token) => {
      const r = await fetch(`https://fcm.googleapis.com/v1/projects/${sa.project_id}/messages:send`, {
        method: "POST",
        headers: { Authorization: `Bearer ${auth}`, "Content-Type": "application/json" },
        body: JSON.stringify({
          message: {
            token,
            data,
            android: {
              priority: "HIGH",
              ttl: live.final ? "3600s" : live.big ? "600s" : "120s",
              collapse_key: `live-${live.code}`,
            },
          },
        }),
      });
      if (r.ok) {
        sent++;
        await r.body?.cancel();
      } else {
        const code = JSON.stringify(await r.json().catch(() => ({})));
        if (r.status === 404 || code.includes("UNREGISTERED")) gone.push(token);
        else console.error("FCM live", r.status, code);
      }
    }));
  }

  await Promise.all(webs.map(async (endpoint) => {
    try {
      const r = await webPush(endpoint, live);
      if (r === "ok") sent++;
      if (r === "gone") gone.push(endpoint);
    } catch (e) {
      console.error("web push", String(e));
    }
  }));

  if (gone.length) {
    await rest("rpc/live_drop_tokens", { method: "POST", body: JSON.stringify({ p_tokens: gone }) });
  }
  return Response.json({ sent, removed: gone.length });
}

// ------------------------------------------------------------------- helpers
function quietNow(p: { quiet: boolean; quiet_from: number; quiet_to: number } | undefined): boolean {
  const q = p ?? { quiet: true, quiet_from: 23, quiet_to: 7 };
  if (!q.quiet) return false;
  // Pakistan time; the app is used there.
  const h = (new Date().getUTCHours() + 5) % 24;
  return q.quiet_from > q.quiet_to ? h >= q.quiet_from || h < q.quiet_to : h >= q.quiet_from && h < q.quiet_to;
}

Deno.serve(async (req) => {
  if (req.method !== "POST") return new Response("POST only", { status: 405 });
  const secret = req.headers.get("x-push-secret") ?? "";
  const ok = secret && await (await rest("rpc/push_secret_ok", {
    method: "POST",
    body: JSON.stringify({ p_secret: secret }),
  })).json().catch(() => false);
  if (ok !== true) return new Response("Not allowed", { status: 401 });
  const payload = await req.json().catch(() => ({}));
  if (payload?.live && Array.isArray(payload.to)) return sendLive(payload.live as Live, payload.to);
  // Makes the web push key if there is none yet (once, after set-up).
  if (payload?.init) return Response.json({ web_key: (await vapidKeys()).pub });
  if (!ACCOUNT) return new Response("FCM_SERVICE_ACCOUNT is not set", { status: 503 });
  const sa = JSON.parse(ACCOUNT);

  const ids = payload?.ids;
  if (!Array.isArray(ids) || ids.length === 0) return Response.json({ sent: 0 });
  const list = ids.slice(0, 500).map((x: unknown) => String(x).replace(/[^0-9a-f-]/gi, "")).join(",");

  const rows: Row[] = await (await rest(
    `notifications?select=id,user_id,club_id,kind,title,body,link&id=in.(${list})&pushed_at=is.null`,
  )).json();
  if (!rows.length) return Response.json({ sent: 0 });

  const users = [...new Set(rows.map((r) => r.user_id))].join(",");
  const [tokens, prefs, unread] = await Promise.all([
    rest(`push_tokens?select=token,user_id,device&user_id=in.(${users})`).then((r) => r.json()),
    rest(`notification_prefs?select=user_id,muted,quiet,quiet_from,quiet_to&user_id=in.(${users})`).then((r) => r.json()),
    rest(`notifications?select=user_id&user_id=in.(${users})&read_at=is.null`).then((r) => r.json()),
  ]) as [
    { token: string; user_id: string; device: string }[],
    { user_id: string; muted: string[]; quiet: boolean; quiet_from: number; quiet_to: number }[],
    { user_id: string }[],
  ];
  const prefOf = new Map(prefs.map((p) => [p.user_id, p]));
  const badge = new Map<string, number>();
  for (const u of unread) badge.set(u.user_id, (badge.get(u.user_id) ?? 0) + 1);

  const auth = await accessToken(sa);
  const gone: string[] = [];
  let sent = 0;

  await Promise.all(rows.map(async (n) => {
    const group = GROUP[n.kind] ?? "club";
    const p = prefOf.get(n.user_id);
    if (p?.muted?.includes(group)) return;
    const quiet = quietNow(p);
    const channel = quiet ? "quiet" : group;
    for (const t of tokens.filter((x) => x.user_id === n.user_id)) {
      const r = await fetch(`https://fcm.googleapis.com/v1/projects/${sa.project_id}/messages:send`, {
        method: "POST",
        headers: { Authorization: `Bearer ${auth}`, "Content-Type": "application/json" },
        body: JSON.stringify({
          message: /rich/i.test(t.device ?? "")
            ? {
              // The app draws it: stacked with the others, with buttons.
              token: t.token,
              data: {
                type: "notice",
                id: n.id,
                kind: n.kind,
                group,
                channel,
                title: n.title,
                body: n.body,
                link: n.link,
                club: n.club_id ?? "",
                unread: String(badge.get(n.user_id) ?? 1),
              },
              android: { priority: "HIGH", ttl: "86400s" },
            }
            : {
              token: t.token,
              notification: { title: n.title, body: n.body },
              data: { id: n.id, kind: n.kind, link: n.link, club: n.club_id ?? "", group },
              android: {
                priority: group === "live" || group === "reminders" ? "HIGH" : "NORMAL",
                // A newer score for the same match replaces the older one.
                collapse_key: n.link || n.id,
                notification: {
                  channel_id: channel,
                  tag: n.kind === "match_live" || n.kind === "match_result" ? n.link : n.id,
                  icon: "ic_stat_notify",
                  color: "#0F5C46",
                  notification_count: badge.get(n.user_id) ?? 1,
                },
              },
            },
        }),
      });
      if (r.ok) {
        sent++;
      } else {
        const j = await r.json().catch(() => ({}));
        const code = JSON.stringify(j);
        if (r.status === 404 || code.includes("UNREGISTERED")) gone.push(t.token);
        else console.error("FCM", r.status, code);
      }
    }
  }));

  await Promise.all([
    rest(`notifications?id=in.(${rows.map((r) => r.id).join(",")})`, {
      method: "PATCH",
      body: JSON.stringify({ pushed_at: new Date().toISOString() }),
    }),
    gone.length
      ? rest(`push_tokens?token=in.(${gone.map((g) => `"${g}"`).join(",")})`, { method: "DELETE" })
      : Promise.resolve(),
  ]);
  return Response.json({ sent, removed: gone.length });
});
