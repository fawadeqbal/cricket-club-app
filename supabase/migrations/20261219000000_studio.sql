-- The relay's studio: one steady stream per camera link, from the first
-- time the camera goes live until the link ends. The camera page then only
-- sends the picture; the studio adds the strip, cards and moments, and
-- shows a score screen while the camera is away (relay/studio/).
--
-- * relay_private.config.studio turns studio mode on for every link. The
--   camera page asks camera_studio() and stops drawing the strip itself.
-- * live_cameras.on_air_at is set when the scorer taps Go live: the studio
--   then streams before any camera joins (Starting soon, then the score
--   screen), so the live video starts from the app.
-- * live_cameras.background is the scorer's choice of what viewers see:
--   auto (camera when there is one), camera, or score (the score screen).
-- * live_cameras.studio is what the studio reports: background, output ...
-- * studio_links(), studio_feed() and studio_report() are for the relay,
--   with its secret, like relay_target().

alter table relay_private.config add column if not exists studio boolean not null default false;

alter table public.live_cameras add column if not exists background text not null default 'auto';
alter table public.live_cameras drop constraint if exists live_cameras_background_check;
alter table public.live_cameras add constraint live_cameras_background_check
  check (background in ('auto', 'camera', 'score'));
alter table public.live_cameras add column if not exists on_air_at timestamptz;
alter table public.live_cameras add column if not exists studio jsonb not null default '{}'::jsonb;

create or replace function relay_private.secret_ok(p_secret text)
returns boolean
language sql stable security definer
set search_path = public, extensions
as $$
  select coalesce((select secret_hash <> '' and p_secret is not null
                          and encode(digest(p_secret, 'sha256'), 'hex') = secret_hash
                     from relay_private.config where id = 1), false);
$$;
revoke all on function relay_private.secret_ok(text) from public, anon, authenticated;

-- For the camera page: whether the studio adds the strip, so the page sends
-- a clean picture.
create or replace function public.camera_studio()
returns boolean
language sql stable security definer
set search_path = public
as $$
  select coalesce((select studio from relay_private.config where id = 1), false);
$$;

-- For the relay: the links that should be on air now. A link is on air from
-- Go live (or the first time its camera went live) until it ends.
create or replace function public.studio_links(p_secret text)
returns setof text
language plpgsql stable security definer
set search_path = public
as $$
begin
  if not relay_private.secret_ok(p_secret) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  if not coalesce((select studio from relay_private.config where id = 1), false) then
    return;
  end if;
  return query
    select c.token from live_cameras c
     where camera_usable(c) and (c.on_air_at is not null or c.live_since is not null)
       and c.destination_id is not null;
end;
$$;

-- For the relay: everything the studio draws, about once a second.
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
    'on_air_at', c.on_air_at,
    'camera_state', c.state,
    'camera_seen_at', c.camera_seen_at);
end;
$$;

-- For the relay: what the studio is showing, for the scorer's phone.
create or replace function public.studio_report(p_token text, p_secret text, p_state jsonb)
returns void
language plpgsql security definer
set search_path = public
as $$
begin
  if not relay_private.secret_ok(p_secret) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  update live_cameras
     set studio = coalesce(p_state, '{}'::jsonb) || jsonb_build_object('at', now())
   where token = upper(trim(p_token));
end;
$$;

revoke all on function public.camera_studio() from public;
revoke all on function public.studio_links(text) from public;
revoke all on function public.studio_feed(text, text) from public;
revoke all on function public.studio_report(text, text, jsonb) from public;
grant execute on function public.camera_studio() to anon, authenticated;
grant execute on function public.studio_links(text) to anon, authenticated;
grant execute on function public.studio_feed(text, text) to anon, authenticated;
grant execute on function public.studio_report(text, text, jsonb) to anon, authenticated;

alter function public.studio_feed(text, text) set statement_timeout = '10s';
alter function public.studio_report(text, text, jsonb) set statement_timeout = '10s';

notify pgrst, 'reload schema';
