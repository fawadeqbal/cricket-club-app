// Connects a club's Facebook page, or a person's own profile, once, so
// matches go live on it by themselves (no Go live button in Facebook).
//
// 1. The app gets a one-time code from fb_connect_start() and opens
//    .../functions/v1/fb-oauth?state=<code> in the browser.
//    With &for=profile it connects the person's profile instead.
// 2. This sends the browser to Facebook Login, asking to post on the
//    person's pages (or to post live videos on their profile).
// 3. Facebook sends the browser back here with ?code=...&state=...: the code
//    becomes a long-lived token, and each page's own token (which doesn't
//    expire) is saved through fb_connect_save(). For a profile, the
//    person's long-lived token (about 60 days) is saved instead. Tokens never
//    reach a phone.
//
// A profile only works for people with a role on the Meta app until the app
// passes App Review for publish_video (docs/facebook-profile-live.md).
//
// Settings (Edge Function secrets): FB_APP_SECRET, and FB_APP_ID to use a
// different Meta app (the App ID is public: it is in every login link).
// Supabase provides SUPABASE_URL and the project's secret key.
// Deployed with verify_jwt off: Facebook's redirect carries no Supabase
// login; the one-time state code is the check.

const GRAPH = 'https://graph.facebook.com/v26.0';
const DIALOG = 'https://www.facebook.com/v26.0/dialog/oauth';
const SCOPES = 'pages_show_list,pages_read_engagement,pages_manage_posts';
const PROFILE_SCOPES = 'publish_video';

const SB = (Deno.env.get('SUPABASE_URL') ?? '').replace(/\/+$/, '');
const SELF = `${SB}/functions/v1/fb-oauth`;
const APP_ID = Deno.env.get('FB_APP_ID') || '1834097141073592';
const APP_SECRET = Deno.env.get('FB_APP_SECRET') ?? '';
// The project's secret key (bypasses RLS; fb_connect_save is granted only to
// it). Newer projects have SUPABASE_SECRET_KEYS; older ones the legacy JWT.
function secretKey(): { key: string; legacy: boolean } {
  try {
    const k = JSON.parse(Deno.env.get('SUPABASE_SECRET_KEYS') ?? '{}')?.default;
    if (k) return { key: k, legacy: false };
  } catch (_) { /* fall through */ }
  return { key: Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '', legacy: true };
}
const SERVICE = secretKey();

function esc(s: string) {
  return s.replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]!);
}

function page(title: string, body: string, ok: boolean, status = 200) {
  const html = `<!doctype html><html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1"><title>${esc(title)}</title>
<style>
body{margin:0;font:16px/1.45 system-ui,-apple-system,"Segoe UI",Roboto,sans-serif;background:#F4F6F5;color:#13201B;display:grid;place-items:center;min-height:100vh}
main{max-width:420px;margin:24px;background:#fff;border:1px solid #D9E1DC;border-radius:16px;padding:28px 24px;text-align:center}
.ic{width:56px;height:56px;border-radius:28px;margin:0 auto 12px;display:grid;place-items:center;font:700 28px system-ui;color:#fff;background:${ok ? '#1B7F47' : '#C62828'}}
h1{font-size:20px;margin:0 0 8px}p{margin:0;color:#53625C}
</style></head><body><main><div class="ic">${ok ? '✓' : '!'}</div><h1>${esc(title)}</h1><p>${body}</p></main></body></html>`;
  return new Response(html, { status, headers: { 'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': 'no-store' } });
}

class FbError extends Error {}

async function graph(path: string, params: Record<string, string>) {
  const url = `${GRAPH}/${path}?${new URLSearchParams(params)}`;
  const r = await fetch(url);
  const j = await r.json().catch(() => ({}));
  if (!r.ok || j.error) {
    // Facebook's message only: the URL holds the secret and tokens.
    throw new FbError(j.error?.error_user_msg || j.error?.message || `Facebook answered ${r.status}`);
  }
  return j;
}

async function save(state: string, user: string, pages: unknown[]) {
  const r = await fetch(`${SB}/rest/v1/rpc/fb_connect_save`, {
    method: 'POST',
    // A new secret key goes on apikey only; the legacy key is also a JWT.
    headers: {
      apikey: SERVICE.key,
      ...(SERVICE.legacy ? { Authorization: `Bearer ${SERVICE.key}` } : {}),
      'Content-Type': 'application/json',
    },
    body: JSON.stringify({ p_state: state, p_user: user, p_pages: pages }),
  });
  if (!r.ok) throw new Error(`saving the pages failed (${r.status})`);
  return await r.json();
}

const againPage = 'Open <b>More › Facebook live</b> in the app and tap <b>Connect Facebook page</b> again.';
const againProfile = 'Open <b>More › Facebook live</b> in the app and tap <b>Connect my profile</b> again.';

// Facebook sends the state back as given: "<code>" for pages, "<code>.u" for
// a profile.
function readState(raw: string): { state: string; profile: boolean } | null {
  const m = /^([0-9a-f]{48})(\.u)?$/.exec(raw);
  return m ? { state: m[1], profile: !!m[2] } : null;
}

async function connectProfile(state: string, token: string, expiresIn: number | undefined) {
  const perms = await graph('me/permissions', { access_token: token });
  const granted = (perms.data ?? []).some(
    (p: { permission: string; status: string }) => p.permission === 'publish_video' && p.status === 'granted');
  if (!granted) {
    return page('Live videos weren\'t allowed',
      `Facebook needs your OK to post live videos on your profile. ${againProfile} Then allow everything Facebook asks.`, false);
  }
  const me = await graph('me', { fields: 'id,name', access_token: token });
  const expires = expiresIn ? new Date(Date.now() + expiresIn * 1000).toISOString() : '';
  const saved = await save(state, me.name ?? '', [
    { id: me.id, name: me.name ?? 'My profile', token, kind: 'profile', expires_at: expires },
  ]);
  if (saved?.state === 'expired') return page('This link has expired', againProfile, false, 400);
  if (saved?.state !== 'ok') return page('Couldn\'t connect the profile', againProfile, false);
  return page('Facebook profile connected',
    `<b>${esc(me.name ?? '')}</b>. Go back to the app. Every match you start now goes live on your profile by itself. ` +
    'Facebook asks you to log in again about every 60 days.', true);
}

Deno.serve(async (req) => {
  const u = new URL(req.url);
  const parsed = readState(u.searchParams.get('state') ?? '');
  // The first visit, from the app, says what to connect; Facebook's answer
  // carries it in the state.
  const profile = parsed?.profile || u.searchParams.get('for') === 'profile';
  const again = profile ? againProfile : againPage;
  if (!parsed) {
    return page('This link has expired', again, false, 400);
  }
  const state = parsed.state;
  if (!APP_ID || !APP_SECRET || !SERVICE.key) {
    return page('Facebook isn\'t set up yet', 'The Facebook app ID or secret is missing on the server.', false, 500);
  }
  const fbErr = u.searchParams.get('error');
  if (fbErr) {
    const why = u.searchParams.get('error_description') || u.searchParams.get('error_reason') || fbErr;
    return page('Not connected', `Facebook said: ${esc(why)}. ${again}`, false);
  }
  const code = u.searchParams.get('code');
  if (!code) {
    // From the app: on to Facebook Login.
    const to = new URL(DIALOG);
    to.search = new URLSearchParams({
      client_id: APP_ID,
      redirect_uri: SELF,
      state: profile ? `${state}.u` : state,
      scope: profile ? PROFILE_SCOPES : SCOPES,
      response_type: 'code',
      auth_type: 'rerequest',
    }).toString();
    return Response.redirect(to.toString(), 302);
  }

  try {
    const short = await graph('oauth/access_token', {
      client_id: APP_ID, client_secret: APP_SECRET, redirect_uri: SELF, code,
    });
    const long = await graph('oauth/access_token', {
      grant_type: 'fb_exchange_token', client_id: APP_ID, client_secret: APP_SECRET,
      fb_exchange_token: short.access_token,
    });
    const token = long.access_token as string;
    if (profile) return await connectProfile(state, token, long.expires_in as number | undefined);
    const perms = await graph('me/permissions', { access_token: token });
    const granted = new Set((perms.data ?? []).filter((p: { status: string }) => p.status === 'granted')
      .map((p: { permission: string }) => p.permission));
    if (!granted.has('pages_manage_posts') || !granted.has('pages_show_list')) {
      return page('Posting wasn\'t allowed',
        `Facebook needs your OK to post live videos on the page. ${again} Then allow everything Facebook asks.`, false);
    }
    const me = await graph('me', { fields: 'name', access_token: token });
    const accts = await graph('me/accounts', { fields: 'id,name,access_token', limit: '100', access_token: token });
    const pages = (accts.data ?? [])
      .filter((p: { access_token?: string }) => p.access_token)
      .map((p: { id: string; name: string; access_token: string }) => ({ id: p.id, name: p.name, token: p.access_token }));
    if (!pages.length) {
      return page('No Facebook page found',
        `Log in with the Facebook account that is an admin of the club page, and tick the page when Facebook asks. ${again}`, false);
    }
    const saved = await save(state, me.name ?? '', pages);
    if (saved?.state === 'expired') return page('This link has expired', again, false, 400);
    if (saved?.state !== 'ok') return page('No Facebook page found', again, false);
    const names = (saved.pages as string[]).map(esc).join(', ');
    return page('Facebook page connected',
      `<b>${names}</b>. Go back to the app. Every match you start now goes live on Facebook by itself.`, true);
  } catch (e) {
    const msg = e instanceof FbError ? `Facebook said: ${esc(e.message)}` : 'Something went wrong on our side.';
    console.error('fb-oauth failed:', e instanceof Error ? e.message : e);
    return page(profile ? 'Couldn\'t connect the profile' : 'Couldn\'t connect the page', `${msg} ${again}`, false, 502);
  }
});
