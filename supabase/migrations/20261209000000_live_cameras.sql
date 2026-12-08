-- Camera links: the scorer's phone only scores, and another phone or laptop
-- films through a web page (/cam/#<token>). The page draws the score strip
-- onto the picture and sends it over WebRTC to the club's relay server, which
-- passes it on to Facebook.
--
-- The scorer's app writes the strip (the same data the in-app stream draws)
-- into `overlay` after every ball. The camera page reads it, and reports how
-- the stream is going, through camera_report() every second or two. The token
-- in the link is the only thing the camera page knows: it never sees the
-- stream key. The relay server asks for the Facebook address with its own
-- secret, whose hash is kept in relay_private.config.

-- 10 characters from an alphabet without look-alikes (no 0/O, 1/I/L).
create or replace function public.camera_token()
returns text
language sql volatile
set search_path = public, extensions
as $$
  select string_agg(substr('23456789ABCDEFGHJKMNPQRSTUVWXYZ', 1 + (get_byte(b, i) % 31), 1), '' order by i)
    from (select gen_random_bytes(10) as b) x, generate_series(0, 9) as i;
$$;

create table if not exists public.live_cameras (
  id uuid primary key default gen_random_uuid(),
  club_id uuid not null references public.clubs(id) on delete cascade,
  match_id text not null check (length(match_id) <= 64),
  destination_id uuid references public.live_destinations(id) on delete set null,
  token text not null unique default public.camera_token(),
  title text not null default '' check (length(title) <= 120),
  subtitle text not null default '' check (length(subtitle) <= 160),
  overlay jsonb,
  overlay_seq integer not null default 0,
  show_strip boolean not null default true,
  show_popups boolean not null default true,
  state text not null default 'waiting' check (state in ('waiting', 'live', 'reconnecting', 'ended')),
  camera jsonb not null default '{}'::jsonb,
  camera_seen_at timestamptz,
  relay jsonb not null default '{}'::jsonb,  -- {state: sending|retrying|idle, note, at}
  live_since timestamptz,
  stop_requested boolean not null default false,
  created_by uuid default auth.uid(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  ended_at timestamptz
);
create index if not exists live_cameras_match on public.live_cameras (club_id, match_id, created_at desc);

alter table public.live_cameras enable row level security;

do $$
begin
  if not exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'live_cameras'
                  and policyname = 'streamers read cameras') then
    create policy "streamers read cameras" on public.live_cameras for select
      using (has_club_role(club_id, array['owner', 'admin', 'scorer']));
  end if;
  if not exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'live_cameras'
                  and policyname = 'streamers add cameras') then
    create policy "streamers add cameras" on public.live_cameras for insert
      with check (has_club_role(club_id, array['owner', 'admin', 'scorer']));
  end if;
  if not exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'live_cameras'
                  and policyname = 'streamers edit cameras') then
    create policy "streamers edit cameras" on public.live_cameras for update
      using (has_club_role(club_id, array['owner', 'admin', 'scorer']))
      with check (has_club_role(club_id, array['owner', 'admin', 'scorer']));
  end if;
  if not exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'live_cameras'
                  and policyname = 'streamers delete cameras') then
    create policy "streamers delete cameras" on public.live_cameras for delete
      using (has_club_role(club_id, array['owner', 'admin', 'scorer']));
  end if;
end $$;

do $$
begin
  if not exists (select 1 from pg_trigger
                  where tgname = 't_touch' and tgrelid = 'public.live_cameras'::regclass) then
    create trigger t_touch before update on public.live_cameras
      for each row execute function public.touch_updated_at();
  end if;
end $$;

grant select, insert, update, delete on public.live_cameras to authenticated;

-- Relay server settings. Not reachable through the API: only the functions
-- below read it.
create schema if not exists relay_private;
revoke all on schema relay_private from public, anon, authenticated;

create table if not exists relay_private.config (
  id integer primary key default 1 check (id = 1),
  url text not null default '',          -- https address of the relay, e.g. https://relay.example.com
  secret_hash text not null default '',  -- sha256 (hex) of the relay's secret
  updated_at timestamptz not null default now()
);

-- A link works while the scorer hasn't stopped it, for a day after it was
-- made or last used.
create or replace function public.camera_usable(c public.live_cameras)
returns boolean
language sql stable
set search_path = public
as $$
  select c.state <> 'ended' and not c.stop_requested
     and greatest(c.created_at, coalesce(c.camera_seen_at, c.created_at)) > now() - interval '1 day';
$$;

-- What the camera page needs to start: the match, where it posts, the strip
-- and the relay address. Never the stream key.
create or replace function public.camera_join(p_token text)
returns jsonb
language plpgsql stable security definer
set search_path = public
as $$
declare
  c public.live_cameras;
  d record;
  club_name text;
  v_relay text;
begin
  select * into c from live_cameras where token = upper(trim(p_token));
  if not found then
    return jsonb_build_object('state', 'missing');
  end if;
  select name into club_name from clubs where id = c.club_id;
  if not camera_usable(c) then
    return jsonb_build_object('state', 'ended', 'title', c.title, 'club', club_name,
      'camera', c.camera, 'live_since', c.live_since, 'ended_at', c.ended_at, 'overlay', c.overlay);
  end if;
  select name, kind into d from live_destinations where id = c.destination_id;
  select url into v_relay from relay_private.config where id = 1;
  return jsonb_build_object(
    'state', 'ok', 'id', c.id, 'title', c.title, 'subtitle', c.subtitle, 'club', club_name,
    'destination', case when d.name is null then null else jsonb_build_object('name', d.name, 'kind', d.kind) end,
    'overlay', c.overlay, 'overlay_seq', c.overlay_seq,
    'show_strip', c.show_strip, 'show_popups', c.show_popups,
    'camera_state', c.state, 'relay', coalesce(v_relay, ''));
end;
$$;

-- Called by the camera page every second or two: says how the stream is
-- going and gets the strip back when it changed since [p_seq].
create or replace function public.camera_report(p_token text, p_state text, p_camera jsonb, p_seq integer)
returns jsonb
language plpgsql security definer
set search_path = public
as $$
declare
  c public.live_cameras;
begin
  if p_state not in ('waiting', 'live', 'reconnecting', 'ended') then
    raise exception 'bad state';
  end if;
  if p_camera is not null and length(p_camera::text) > 2000 then
    raise exception 'camera info too long';
  end if;
  select * into c from live_cameras where token = upper(trim(p_token)) for update;
  if not found then
    return jsonb_build_object('state', 'missing');
  end if;
  if c.state = 'ended' then
    return jsonb_build_object('state', 'ended', 'stop', true);
  end if;
  if not camera_usable(c) and p_state <> 'ended' then
    -- The scorer pressed End: the page stops and reports 'ended'.
    return jsonb_build_object('state', 'ok', 'stop', true);
  end if;
  update live_cameras set
    state = p_state,
    camera = coalesce(p_camera, camera),
    camera_seen_at = now(),
    live_since = case when p_state = 'live' and live_since is null then now() else live_since end,
    ended_at = case when p_state = 'ended' then now() else ended_at end
  where id = c.id;
  return jsonb_build_object(
    'state', 'ok', 'stop', c.stop_requested or p_state = 'ended',
    'overlay', case when c.overlay_seq <> coalesce(p_seq, -1) then c.overlay end,
    'overlay_seq', c.overlay_seq,
    'show_strip', c.show_strip, 'show_popups', c.show_popups,
    'relay', c.relay);
end;
$$;

-- For the relay: may this link publish video now?
create or replace function public.relay_check(p_token text)
returns boolean
language sql stable security definer
set search_path = public
as $$
  select exists (select 1 from live_cameras c where c.token = upper(trim(p_token)) and camera_usable(c));
$$;

-- For the relay: the Facebook address for this link. Needs the relay's
-- secret, so a camera page can't ask for it.
create or replace function public.relay_target(p_token text, p_secret text)
returns text
language plpgsql stable security definer
set search_path = public, extensions
as $$
declare
  want text;
  k text;
begin
  select secret_hash into want from relay_private.config where id = 1;
  if want is null or want = '' or p_secret is null
     or encode(digest(p_secret, 'sha256'), 'hex') <> want then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  select d.stream_key into k
    from live_cameras c join live_destinations d on d.id = c.destination_id
   where c.token = upper(trim(p_token)) and camera_usable(c);
  if k is null then
    return null;
  end if;
  k := trim(k);
  if k like 'rtmp://%' or k like 'rtmps://%' then
    return k;
  end if;
  return 'rtmps://live-api-s.facebook.com:443/rtmp/' || k;
end;
$$;

-- For the relay: says whether Facebook is taking the video, so the camera
-- page and the scorer can show it.
create or replace function public.relay_report(p_token text, p_secret text, p_state text, p_note text)
returns void
language plpgsql security definer
set search_path = public, extensions
as $$
declare
  want text;
begin
  select secret_hash into want from relay_private.config where id = 1;
  if want is null or want = '' or p_secret is null
     or encode(digest(p_secret, 'sha256'), 'hex') <> want then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  if p_state not in ('sending', 'retrying', 'idle') then
    raise exception 'bad state';
  end if;
  update live_cameras
     set relay = jsonb_build_object('state', p_state, 'note', left(coalesce(p_note, ''), 200), 'at', now())
   where token = upper(trim(p_token));
end;
$$;

revoke all on function public.camera_join(text) from public;
revoke all on function public.camera_report(text, text, jsonb, integer) from public;
revoke all on function public.relay_check(text) from public;
revoke all on function public.relay_target(text, text) from public;
revoke all on function public.relay_report(text, text, text, text) from public;
grant execute on function public.camera_join(text) to anon, authenticated;
grant execute on function public.camera_report(text, text, jsonb, integer) to anon, authenticated;
grant execute on function public.relay_check(text) to anon, authenticated;
grant execute on function public.relay_target(text, text) to anon, authenticated;
grant execute on function public.relay_report(text, text, text, text) to anon, authenticated;
