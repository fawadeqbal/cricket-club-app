// Looks up the town of the caller's own IP, for "Security & devices".
//
// The app calls this after it checks in (touch_session) and on the sign-in
// screen. It only ever looks up the IP the request comes from, so it can't be
// used to locate anyone else. Results are kept 30 days in public.ip_places,
// which the device list and the sign-in history read.
//
// Places come from ipwho.is (no key needed). With the IPINFO_TOKEN secret set,
// ipinfo.io is used instead.
//
// Deployed with verify_jwt off: the sign-in screen has no login yet, and the
// app's publishable key is not a JWT.

const SB = (Deno.env.get('SUPABASE_URL') ?? '').replace(/\/+$/, '');
const IPINFO = Deno.env.get('IPINFO_TOKEN') ?? '';

function secretKey(): { key: string; legacy: boolean } {
  try {
    const k = JSON.parse(Deno.env.get('SUPABASE_SECRET_KEYS') ?? '{}')?.default;
    if (k) return { key: k, legacy: false };
  } catch (_) { /* fall through */ }
  return { key: Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '', legacy: true };
}
const SERVICE = secretKey();

const CORS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, apikey, content-type, x-client-info',
  'Access-Control-Allow-Methods': 'GET, POST, OPTIONS',
};

async function rpc(name: string, body: unknown) {
  const r = await fetch(`${SB}/rest/v1/rpc/${name}`, {
    method: 'POST',
    headers: {
      apikey: SERVICE.key,
      ...(SERVICE.legacy ? { Authorization: `Bearer ${SERVICE.key}` } : {}),
      'Content-Type': 'application/json',
    },
    body: JSON.stringify(body),
  });
  if (!r.ok) throw new Error(`${name} failed (${r.status})`);
  const t = await r.text();
  return t ? JSON.parse(t) : null;
}

type Place = { city: string; region: string; country: string; country_code: string; network: string };

async function lookUp(ip: string): Promise<Place | null> {
  if (IPINFO) {
    const r = await fetch(`https://ipinfo.io/${encodeURIComponent(ip)}/json?token=${IPINFO}`);
    if (!r.ok) return null;
    const j = await r.json();
    if (j.bogon) return null;
    return {
      city: j.city ?? '', region: j.region ?? '', country: j.country_name ?? j.country ?? '',
      country_code: j.country ?? '', network: (j.org ?? '').replace(/^AS\d+\s+/, ''),
    };
  }
  const r = await fetch(`https://ipwho.is/${encodeURIComponent(ip)}?fields=success,city,region,country,country_code,connection`);
  if (!r.ok) return null;
  const j = await r.json();
  if (!j.success) return null;
  return {
    city: j.city ?? '', region: j.region ?? '', country: j.country ?? '',
    country_code: j.country_code ?? '', network: j.connection?.isp || j.connection?.org || '',
  };
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: CORS });
  const json = (b: unknown, status = 200) =>
    new Response(JSON.stringify(b), { status, headers: { ...CORS, 'Content-Type': 'application/json' } });
  const ip = (req.headers.get('x-forwarded-for') ?? '').split(',')[0].trim();
  if (!ip) return json({ error: 'no ip' }, 400);
  try {
    const kept = await rpc('ip_place_get', { p_ip: ip });
    if (kept) return json({ ip, ...kept, cached: true });
    const place = await lookUp(ip);
    if (!place) return json({ ip });
    await rpc('ip_place_save', { p_ip: ip, p_place: place });
    return json({ ip, ...place });
  } catch (e) {
    return json({ ip, error: `${e}` }, 502);
  }
});
