-- A drone on the live stream, as a cut-in between overs.
--
-- * Each camera link gets its own drone key. The drone's app (DJI Fly:
--   Live Streaming Platforms -> RTMP, or any app that streams to RTMP) sends
--   to rtmp://<relay>/live/<drone key>. The relay's worker lets it in while
--   drone_check(key) says yes: the key belongs to a link still in use.
-- * The scorer cuts to it: drone_show is off, full (the drone takes the
--   screen) or corner (the ground camera stays, the drone small, top left).
--   drone_until is when the studio goes back by itself; null = until the
--   scorer switches back. A drone that drops goes back at once.
-- * studio_feed() gives the studio the key and the scorer's choice. The
--   studio reports studio.drone (sending | off) for the scorer's phone.

create or replace function public.drone_key()
returns text
language sql volatile
set search_path = public, extensions
as $$
  select string_agg(substr('abcdefghjkmnpqrstuvwxyz23456789', 1 + (get_byte(b, i) % 31), 1), '' order by i)
    from (select gen_random_bytes(16) as b) x, generate_series(0, 15) as i;
$$;

alter table public.live_cameras add column if not exists drone_key text not null default public.drone_key();
alter table public.live_cameras add column if not exists drone_show text not null default 'off';
alter table public.live_cameras add column if not exists drone_until timestamptz;
alter table public.live_cameras drop constraint if exists live_cameras_drone_show_check;
alter table public.live_cameras add constraint live_cameras_drone_show_check
  check (drone_show in ('off', 'full', 'corner'));
create unique index if not exists live_cameras_drone_key on public.live_cameras (drone_key);

-- For the relay's worker: may this key stream? Only says yes or no.
create or replace function public.drone_check(p_key text)
returns boolean
language sql stable security definer
set search_path = public
as $$
  select coalesce((select camera_usable(c) from live_cameras c
                    where c.drone_key = lower(trim(p_key))), false);
$$;

revoke all on function public.drone_check(text) from public;
grant execute on function public.drone_check(text) to anon, authenticated;
alter function public.drone_check(text) set statement_timeout = '5s';

-- For the scorer's app: where the drone streams. Server and key apart (as
-- YouTube and Facebook show them) and together, for apps with one box.
-- Null when the relay has no address yet.
create or replace function public.drone_address(p_camera uuid)
returns jsonb
language plpgsql stable security definer
set search_path = public
as $$
declare
  c live_cameras;
  host text;
begin
  select * into c from live_cameras where id = p_camera;
  if c.id is null or not has_club_role(c.club_id, array['owner', 'admin', 'scorer']) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  select split_part(regexp_replace(url, '^[a-z]+://', ''), '/', 1) into host
    from relay_private.config where id = 1;
  host := split_part(host, ':', 1);
  if coalesce(host, '') = '' then
    return null;
  end if;
  return jsonb_build_object(
    'server', 'rtmp://' || host || '/live',
    'key', c.drone_key,
    'url', 'rtmp://' || host || '/live/' || c.drone_key);
end;
$$;

revoke all on function public.drone_address(uuid) from public, anon;
grant execute on function public.drone_address(uuid) to authenticated;

-- As in 20261228000000_live_everywhere.sql, with the drone.
create or replace function public.studio_feed(p_token text, p_secret text)
returns jsonb
language plpgsql stable security definer
set search_path = public
as $$
declare
  c live_cameras;
begin
  if not relay_private.secret_ok(p_secret) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  select * into c from live_cameras where token = upper(trim(p_token));
  if c.id is null then
    return jsonb_build_object('stop', true);
  end if;
  return jsonb_build_object(
    'stop', not camera_usable(c),
    'overlay', c.overlay,
    'overlay_seq', c.overlay_seq,
    'show_strip', c.show_strip,
    'show_popups', c.show_popups,
    'fans', c.fans,
    'background', c.background,
    'note', c.note,
    'on_air_at', c.on_air_at,
    'camera_state', c.state,
    'camera_seen_at', c.camera_seen_at,
    'director_seen_at', c.director_seen_at,
    'places', 1 + cardinality(c.extra_destinations),
    'retry_at', c.retry_at,
    'drone_key', c.drone_key,
    'drone_show', c.drone_show,
    -- Seconds left, so the studio's clock and the database's needn't agree.
    'drone_left', case when c.drone_until is null then null
                       else greatest(0, extract(epoch from c.drone_until - now()))::int end);
end;
$$;

notify pgrst, 'reload schema';
