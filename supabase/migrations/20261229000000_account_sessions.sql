-- Devices and sign-in history ("Security & devices" in More).
--
-- Every sign-in is one row in auth.sessions (Supabase keeps it until the
-- person signs out, so the app stays signed in). This adds, per session, what
-- the person needs to recognise it: the device's name, the app, where it
-- connects from (IP, and the town looked up by the ip-place Edge Function),
-- and when it was last used. A person can end any of their sessions, or all
-- but this one; the device is sent to the sign-in screen the next time the app
-- checks in (on open, on resume and every minute while open).
--
-- account_events keeps a history of sign-ins, sign-outs, codes sent and wrong
-- codes for 90 days. A sign-in from a device the account hasn't used before is
-- flagged, and the person's other devices ask "Was this you?" about it.
--
-- Platform admins (owner, support) can list and end any person's sessions.

create table if not exists public.account_sessions (
  session_id uuid primary key,              -- auth.sessions.id, the JWT's session_id
  user_id uuid not null references auth.users (id) on delete cascade,
  device_key text not null default '',      -- random id kept by the app on the device
  device_name text not null default '',     -- "Samsung Galaxy A54", "Chrome on Windows"
  platform text not null default '',        -- android, ios, web, windows, macos, linux
  os text not null default '',              -- "Android 14", "Windows"
  app_version text not null default '',
  method text not null default 'email',     -- how it signed in
  ip inet,
  is_new_device boolean not null default false,
  reviewed_at timestamptz,                  -- "Yes, it was me", or not new
  created_at timestamptz not null default now(),
  last_seen_at timestamptz not null default now(),
  ended_at timestamptz,
  ended_by text                             -- self, other_device, not_me, admin
);
create index if not exists account_sessions_user_idx on public.account_sessions (user_id, last_seen_at desc);

create table if not exists public.account_events (
  id bigint generated always as identity primary key,
  user_id uuid not null references auth.users (id) on delete cascade,
  kind text not null check (kind in ('signed_in', 'signed_out', 'signed_out_remote', 'not_me', 'code_sent', 'wrong_code')),
  session_id uuid,
  device_key text not null default '',
  device_name text not null default '',
  platform text not null default '',
  method text,
  ip inet,
  is_new_device boolean not null default false,
  times integer not null default 1,         -- repeated wrong codes are one row
  by_device text,                           -- who ended a session: a device name, or 'admin'
  created_at timestamptz not null default now()
);
create index if not exists account_events_user_idx on public.account_events (user_id, created_at desc);

-- Towns for IPs, filled by the ip-place Edge Function (it only ever looks up
-- the IP of whoever calls it) and kept 30 days.
create table if not exists public.ip_places (
  ip inet primary key,
  city text not null default '',
  region text not null default '',
  country text not null default '',
  country_code text not null default '',
  network text not null default '',
  looked_up_at timestamptz not null default now()
);

alter table public.account_sessions enable row level security;
alter table public.account_events enable row level security;
alter table public.ip_places enable row level security;
-- Reads and writes go through the functions below.

-- ------------------------------------------------------------ helpers

create or replace function public._jwt_session()
returns uuid language sql stable set search_path = public as $$
  select nullif(coalesce(auth.jwt() ->> 'session_id', ''), '')::uuid;
$$;

-- The caller's IP, as the API gateway saw it.
create or replace function public._request_ip()
returns inet language plpgsql stable set search_path = public as $$
declare
  h text := split_part(coalesce(current_setting('request.headers', true)::json ->> 'x-forwarded-for', ''), ',', 1);
begin
  return nullif(trim(h), '')::inet;
exception when others then
  return null;
end $$;

create or replace function public._clean(p jsonb, k text, n integer default 80)
returns text language sql immutable as $$
  select left(trim(coalesce(p ->> k, '')), n);
$$;

-- One session as the app shows it.
create or replace function public._session_json(s auth.sessions, a public.account_sessions, current_sid uuid)
returns jsonb language sql stable set search_path = public as $$
  select jsonb_build_object(
    'session_id', s.id,
    'current', s.id = current_sid,
    'device_name', coalesce(a.device_name, ''),
    'platform', coalesce(a.platform, ''),
    'os', coalesce(a.os, ''),
    'app_version', coalesce(a.app_version, ''),
    'method', coalesce(a.method, 'email'),
    'user_agent', coalesce(s.user_agent, ''),
    'ip', host(coalesce(a.ip, s.ip)),
    'city', p.city, 'region', p.region, 'country', p.country, 'network', p.network,
    'created_at', s.created_at,
    'last_seen_at', greatest(a.last_seen_at, s.updated_at, s.refreshed_at at time zone 'utc'),
    'is_new_device', coalesce(a.is_new_device, false),
    'reviewed', a.reviewed_at is not null or a.session_id is null
  )
  from (select 1) x
  left join ip_places p on p.ip = coalesce(a.ip, s.ip);
$$;

-- Ends one session of user u: deletes it in auth (its refresh tokens go with
-- it, so it can't sign in again) and writes the history row.
create or replace function public._end_session(u uuid, sid uuid, reason text, by_name text)
returns boolean language plpgsql security definer set search_path = public as $$
declare
  a account_sessions;
  s auth.sessions;
begin
  select * into s from auth.sessions where id = sid and user_id = u;
  if s.id is null then
    return false;
  end if;
  select * into a from account_sessions where session_id = sid;
  delete from auth.sessions where id = sid;
  update account_sessions set ended_at = now(), ended_by = reason where session_id = sid;
  insert into account_events (user_id, kind, session_id, device_key, device_name, platform, ip, by_device)
  values (u, case when reason = 'not_me' then 'not_me' else 'signed_out_remote' end, sid,
          coalesce(a.device_key, ''), coalesce(a.device_name, ''), coalesce(a.platform, ''),
          coalesce(a.ip, s.ip), by_name);
  return true;
end $$;

create or replace function public._my_device_name()
returns text language sql stable security definer set search_path = public as $$
  select coalesce(nullif(device_name, ''), 'another device') from account_sessions where session_id = _jwt_session();
$$;

-- ------------------------------------------------------------ the app

-- Called on open, on resume and every minute. p_device: {key, name, platform,
-- os, app_version, method}. Returns {state: ended} when this session was
-- ended elsewhere (the app then signs out), else {state: ok, alerts: [...]},
-- the other devices that signed in for the first time and that nobody has
-- answered "Was this you?" for yet.
create or replace function public.touch_session(p_device jsonb default '{}')
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  uid uuid := auth.uid();
  sid uuid := _jwt_session();
  s auth.sessions;
  ip inet;
  first_seen timestamptz;
  fresh boolean;
  is_new boolean;
  k text := _clean(p_device, 'key', 64);
begin
  if uid is null or sid is null then
    raise exception 'Sign in first' using errcode = '42501';
  end if;
  select * into s from auth.sessions where id = sid and user_id = uid;
  if s.id is null then
    update account_sessions set ended_at = coalesce(ended_at, now()) where session_id = sid;
    return jsonb_build_object('state', 'ended');
  end if;
  ip := coalesce(_request_ip(), s.ip);

  insert into account_sessions as a (session_id, user_id, device_key, device_name, platform, os, app_version, method, ip, created_at, last_seen_at)
  values (sid, uid, k, _clean(p_device, 'name'), _clean(p_device, 'platform', 20), _clean(p_device, 'os', 40),
          _clean(p_device, 'app_version', 20), coalesce(nullif(_clean(p_device, 'method', 20), ''), 'email'),
          ip, s.created_at, now())
  on conflict (session_id) do update set
    last_seen_at = now(),
    ip = excluded.ip,
    device_name = coalesce(nullif(excluded.device_name, ''), a.device_name),
    os = coalesce(nullif(excluded.os, ''), a.os),
    app_version = coalesce(nullif(excluded.app_version, ''), a.app_version),
    device_key = coalesce(nullif(a.device_key, ''), excluded.device_key)
  returning (xmax = 0) into fresh;

  if fresh then
    -- New only if this account was already tracked before this session began
    -- and this device has never been used on it. Sessions from before this
    -- feature existed are not new.
    select min(created_at) into first_seen from account_sessions where user_id = uid and session_id <> sid;
    is_new := first_seen is not null and s.created_at > first_seen
      and not exists (select 1 from account_sessions where user_id = uid and session_id <> sid and k <> '' and device_key = k)
      and not exists (select 1 from account_events where user_id = uid and kind = 'signed_in' and k <> '' and device_key = k);
    update account_sessions set is_new_device = is_new, reviewed_at = case when is_new then null else now() end
    where session_id = sid;
    insert into account_events (user_id, kind, session_id, device_key, device_name, platform, method, ip, is_new_device, created_at)
    values (uid, 'signed_in', sid, k, _clean(p_device, 'name'), _clean(p_device, 'platform', 20),
            coalesce(nullif(_clean(p_device, 'method', 20), ''), 'email'), ip, is_new, s.created_at);
    -- Keep 90 days.
    delete from account_events where user_id = uid and created_at < now() - interval '90 days';
    delete from account_sessions where user_id = uid and ended_at < now() - interval '90 days';
    delete from account_sessions a2 where a2.user_id = uid and a2.ended_at is null
      and not exists (select 1 from auth.sessions x where x.id = a2.session_id)
      and a2.last_seen_at < now() - interval '90 days';
  end if;

  return jsonb_build_object(
    'state', 'ok',
    'alerts', coalesce((
      select jsonb_agg(_session_json(x, a, sid) order by a.created_at desc)
      from account_sessions a join auth.sessions x on x.id = a.session_id
      where a.user_id = uid and a.session_id <> sid and a.is_new_device and a.reviewed_at is null
        and a.created_at > now() - interval '14 days'), '[]'::jsonb));
end $$;

-- Every device signed in to my account, this one first.
create or replace function public.my_sessions()
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(_session_json(s, a, _jwt_session())
           order by (s.id = _jwt_session()) desc, greatest(a.last_seen_at, s.updated_at) desc), '[]'::jsonb)
  from auth.sessions s left join account_sessions a on a.session_id = s.id
  where s.user_id = auth.uid() and (s.not_after is null or s.not_after > now());
$$;

-- Ends one of my other sessions. p_reason: other_device, or not_me from
-- "No, sign it out".
create or replace function public.end_my_session(p_session uuid, p_reason text default 'other_device')
returns boolean language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then
    raise exception 'Sign in first' using errcode = '42501';
  end if;
  if p_session = _jwt_session() then
    raise exception 'Use sign out for this device';
  end if;
  return _end_session(auth.uid(), p_session, case when p_reason = 'not_me' then 'not_me' else 'other_device' end, _my_device_name());
end $$;

-- Ends every session but this one. Returns how many.
create or replace function public.end_my_other_sessions()
returns integer language plpgsql security definer set search_path = public as $$
declare
  n integer := 0;
  sid uuid;
  me text := _my_device_name();
begin
  if auth.uid() is null then
    raise exception 'Sign in first' using errcode = '42501';
  end if;
  for sid in select id from auth.sessions where user_id = auth.uid() and id <> coalesce(_jwt_session(), gen_random_uuid()) loop
    if _end_session(auth.uid(), sid, 'other_device', me) then n := n + 1; end if;
  end loop;
  return n;
end $$;

-- "Yes, it was me".
create or replace function public.confirm_my_session(p_session uuid)
returns void language sql security definer set search_path = public as $$
  update account_sessions set reviewed_at = now() where session_id = p_session and user_id = auth.uid();
$$;

-- Before this device signs out (the app then ends the session in auth).
create or replace function public.note_sign_out()
returns void language plpgsql security definer set search_path = public as $$
declare
  a account_sessions;
begin
  select * into a from account_sessions where session_id = _jwt_session() and user_id = auth.uid();
  if a.session_id is null then return; end if;
  update account_sessions set ended_at = now(), ended_by = 'self' where session_id = a.session_id;
  insert into account_events (user_id, kind, session_id, device_key, device_name, platform, ip)
  values (a.user_id, 'signed_out', a.session_id, a.device_key, a.device_name, a.platform, coalesce(_request_ip(), a.ip));
end $$;

-- My history, newest first.
create or replace function public.my_sign_in_history(p_limit integer default 300)
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(j order by t desc), '[]'::jsonb) from (
    select e.created_at t, jsonb_build_object(
      'kind', e.kind, 'at', e.created_at, 'session_id', e.session_id,
      'device_name', e.device_name, 'platform', e.platform, 'method', e.method,
      'ip', host(e.ip), 'city', p.city, 'region', p.region, 'country', p.country,
      'is_new_device', e.is_new_device, 'times', e.times, 'by_device', e.by_device,
      'this_device', e.session_id is not null and e.session_id = _jwt_session()) j
    from account_events e left join ip_places p on p.ip = e.ip
    where e.user_id = auth.uid()
    order by e.created_at desc
    limit least(greatest(p_limit, 1), 500)
  ) x;
$$;

-- From the sign-in screen, before there is a session: a code was sent, or a
-- wrong code was typed. Says nothing back, so it can't be used to find out
-- whether an email has an account. At most 30 rows an hour per account;
-- wrong codes from one device within 15 minutes add up in one row.
create or replace function public.note_code_event(p_email text, p_kind text, p_device jsonb default '{}')
returns void language plpgsql security definer set search_path = public as $$
declare
  uid uuid;
  k text := _clean(p_device, 'key', 64);
  last_id bigint;
begin
  if p_kind not in ('code_sent', 'wrong_code') then
    return;
  end if;
  select id into uid from auth.users where lower(email) = lower(trim(coalesce(p_email, ''))) limit 1;
  if uid is null then
    return;
  end if;
  if (select count(*) from account_events where user_id = uid and kind in ('code_sent', 'wrong_code')
      and created_at > now() - interval '1 hour') >= 30 then
    return;
  end if;
  if p_kind = 'wrong_code' then
    select id into last_id from account_events
    where user_id = uid and kind = 'wrong_code' and device_key = k and created_at > now() - interval '15 minutes'
    order by created_at desc limit 1;
    if last_id is not null then
      update account_events set times = times + 1, created_at = now(), ip = coalesce(_request_ip(), ip) where id = last_id;
      return;
    end if;
  end if;
  insert into account_events (user_id, kind, device_key, device_name, platform, ip)
  values (uid, p_kind, k, _clean(p_device, 'name'), _clean(p_device, 'platform', 20), _request_ip());
end $$;

-- ------------------------------------------------------------ ip-place

-- For the ip-place Edge Function only.
create or replace function public.ip_place_get(p_ip text)
returns jsonb language sql stable security definer set search_path = public as $$
  select to_jsonb(p) from ip_places p where p.ip = p_ip::inet and p.looked_up_at > now() - interval '30 days';
$$;

create or replace function public.ip_place_save(p_ip text, p_place jsonb)
returns void language sql security definer set search_path = public as $$
  insert into ip_places (ip, city, region, country, country_code, network, looked_up_at)
  values (p_ip::inet, _clean(p_place, 'city'), _clean(p_place, 'region'), _clean(p_place, 'country'),
          _clean(p_place, 'country_code', 4), _clean(p_place, 'network'), now())
  on conflict (ip) do update set city = excluded.city, region = excluded.region, country = excluded.country,
    country_code = excluded.country_code, network = excluded.network, looked_up_at = now();
$$;

-- ------------------------------------------------------------ platform admins

create or replace function public.admin_user_sessions(p_user uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not is_platform_admin(array['owner', 'support']) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'sessions', coalesce((
      select jsonb_agg(_session_json(s, a, null) order by greatest(a.last_seen_at, s.updated_at) desc)
      from auth.sessions s left join account_sessions a on a.session_id = s.id
      where s.user_id = p_user and (s.not_after is null or s.not_after > now())), '[]'::jsonb),
    'history', coalesce((
      select jsonb_agg(jsonb_build_object(
        'kind', e.kind, 'at', e.created_at, 'device_name', e.device_name, 'platform', e.platform,
        'method', e.method, 'ip', host(e.ip), 'city', p.city, 'country', p.country,
        'is_new_device', e.is_new_device, 'times', e.times, 'by_device', e.by_device) order by e.created_at desc)
      from (select * from account_events where user_id = p_user order by created_at desc limit 200) e
      left join ip_places p on p.ip = e.ip), '[]'::jsonb));
end $$;

-- Ends one session of a person (p_session), or all of them (null).
create or replace function public.admin_end_user_sessions(p_user uuid, p_session uuid default null)
returns integer language plpgsql security definer set search_path = public as $$
declare
  n integer := 0;
  sid uuid;
begin
  if not is_platform_admin(array['owner', 'support']) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  for sid in select id from auth.sessions where user_id = p_user and (p_session is null or id = p_session) loop
    if _end_session(p_user, sid, 'admin', 'admin') then n := n + 1; end if;
  end loop;
  return n;
end $$;

-- ------------------------------------------------------------ grants

revoke all on public.account_sessions, public.account_events, public.ip_places from anon, authenticated;
revoke all on function public._jwt_session() from public, anon, authenticated;
revoke all on function public._request_ip() from public, anon, authenticated;
revoke all on function public._clean(jsonb, text, integer) from public, anon, authenticated;
revoke all on function public._session_json(auth.sessions, public.account_sessions, uuid) from public, anon, authenticated;
revoke all on function public._end_session(uuid, uuid, text, text) from public, anon, authenticated;
revoke all on function public._my_device_name() from public, anon, authenticated;

revoke all on function public.touch_session(jsonb) from public, anon;
revoke all on function public.my_sessions() from public, anon;
revoke all on function public.end_my_session(uuid, text) from public, anon;
revoke all on function public.end_my_other_sessions() from public, anon;
revoke all on function public.confirm_my_session(uuid) from public, anon;
revoke all on function public.note_sign_out() from public, anon;
revoke all on function public.my_sign_in_history(integer) from public, anon;
grant execute on function public.touch_session(jsonb), public.my_sessions(), public.end_my_session(uuid, text),
  public.end_my_other_sessions(), public.confirm_my_session(uuid), public.note_sign_out(),
  public.my_sign_in_history(integer) to authenticated;

revoke all on function public.note_code_event(text, text, jsonb) from public;
grant execute on function public.note_code_event(text, text, jsonb) to anon, authenticated;

revoke all on function public.ip_place_get(text) from public, anon, authenticated;
revoke all on function public.ip_place_save(text, jsonb) from public, anon, authenticated;
grant execute on function public.ip_place_get(text), public.ip_place_save(text, jsonb) to service_role;

revoke all on function public.admin_user_sessions(uuid) from public, anon;
revoke all on function public.admin_end_user_sessions(uuid, uuid) from public, anon;
grant execute on function public.admin_user_sessions(uuid), public.admin_end_user_sessions(uuid, uuid) to authenticated;
