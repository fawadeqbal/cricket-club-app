// Sends new inbox rows (public.notifications) to the person's phones as push
// alerts, through Firebase Cloud Messaging (HTTP v1).
//
// Called by the database (notify_private.after_insert, via pg_net) with
// {"ids": [...]} and the x-push-secret header. Never called by the app.
//
// For each row: skips kinds the person muted (notification_prefs.muted),
// sends at night on the silent channel when quiet hours are on, sends to
// every phone of the person, drops tokens Firebase says are gone, and marks
// the row pushed_at.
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
  announcement: "news",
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
  if (!ACCOUNT) return new Response("FCM_SERVICE_ACCOUNT is not set", { status: 503 });
  const sa = JSON.parse(ACCOUNT);

  const { ids } = await req.json().catch(() => ({ ids: [] }));
  if (!Array.isArray(ids) || ids.length === 0) return Response.json({ sent: 0 });
  const list = ids.slice(0, 500).map((x: unknown) => String(x).replace(/[^0-9a-f-]/gi, "")).join(",");

  const rows: Row[] = await (await rest(
    `notifications?select=id,user_id,club_id,kind,title,body,link&id=in.(${list})&pushed_at=is.null`,
  )).json();
  if (!rows.length) return Response.json({ sent: 0 });

  const users = [...new Set(rows.map((r) => r.user_id))].join(",");
  const [tokens, prefs, unread] = await Promise.all([
    rest(`push_tokens?select=token,user_id&user_id=in.(${users})`).then((r) => r.json()),
    rest(`notification_prefs?select=user_id,muted,quiet,quiet_from,quiet_to&user_id=in.(${users})`).then((r) => r.json()),
    rest(`notifications?select=user_id&user_id=in.(${users})&read_at=is.null`).then((r) => r.json()),
  ]) as [
    { token: string; user_id: string }[],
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
          message: {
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
