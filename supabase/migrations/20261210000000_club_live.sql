-- Facebook live, set up once for the club.
--
-- club_live holds the club's choices: the page every match posts on, whether
-- a match goes live by itself when the scorer starts it, and the club camera
-- link. That link (`/cam/#<camera_token>`, 12 characters) is opened once on
-- the phone or laptop that films and kept. The page waits, and when the
-- scorer starts a match with "Live on Facebook" on, the app makes a camera
-- link for that match with auto = true; the club camera finds it through
-- club_camera_report() and goes live with it.
--
-- live_cameras.end_at ends a link at a set time: the app sets it a minute
-- after the result, so the video ends by itself.

create or replace function public.club_camera_token()
returns text
language sql volatile
set search_path = public, extensions
as $$
  select string_agg(substr('23456789ABCDEFGHJKMNPQRSTUVWXYZ', 1 + (get_byte(b, i) % 31), 1), '' order by i)
    from (select gen_random_bytes(12) as b) x, generate_series(0, 11) as i;
$$;

create table if not exists public.club_live (
  club_id uuid primary key references public.clubs(id) on delete cascade,
  destination_id uuid references public.live_destinations(id) on delete set null,
  auto_start boolean not null default true,
  show_strip boolean not null default true,
  show_popups boolean not null default true,
  end_after_result boolean not null default true,
  camera_token text not null unique default public.club_camera_token(),
  camera jsonb not null default '{}'::jsonb,  -- device, battery ... as the club camera page reports it
  camera_seen_at timestamptz,
  updated_at timestamptz not null default now()
);

alter table public.club_live enable row level security;

do $$
begin
  if not exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'club_live'
                  and policyname = 'streamers read club live') then
    create policy "streamers read club live" on public.club_live for select
      using (has_club_role(club_id, array['owner', 'admin', 'scorer']));
  end if;
  if not exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'club_live'
                  and policyname = 'streamers add club live') then
    create policy "streamers add club live" on public.club_live for insert
      with check (has_club_role(club_id, array['owner', 'admin', 'scorer']));
  end if;
  if not exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'club_live'
                  and policyname = 'streamers edit club live') then
    create policy "streamers edit club live" on public.club_live for update
      using (has_club_role(club_id, array['owner', 'admin', 'scorer']))
      with check (has_club_role(club_id, array['owner', 'admin', 'scorer']));
  end if;
end $$;

do $$
begin
  if not exists (select 1 from pg_trigger
                  where tgname = 't_touch' and tgrelid = 'public.club_live'::regclass) then
    create trigger t_touch before update on public.club_live
      for each row execute function public.touch_updated_at();
  end if;
end $$;

grant select, insert, update on public.club_live to authenticated;

alter table public.live_cameras add column if not exists auto boolean not null default false;
alter table public.live_cameras add column if not exists end_at timestamptz;

-- A link also stops at its end time.
create or replace function public.camera_usable(c public.live_cameras)
returns boolean
language sql stable
set search_path = public
as $$
  select c.state <> 'ended' and not c.stop_requested
     and (c.end_at is null or c.end_at > now())
     and greatest(c.created_at, coalesce(c.camera_seen_at, c.created_at)) > now() - interval '1 day';
$$;

-- Called by the club camera page every few seconds: says the camera is
-- there, and brings back the match to film when the scorer starts one.
create or replace function public.club_camera_report(p_token text, p_camera jsonb)
returns jsonb
language plpgsql security definer
set search_path = public
as $$
declare
  cl public.club_live;
  lk public.live_cameras;
  club_name text;
  d record;
  v_relay text;
begin
  if p_camera is not null and length(p_camera::text) > 2000 then
    raise exception 'camera info too long';
  end if;
  select * into cl from club_live where camera_token = upper(trim(p_token)) for update;
  if not found then
    return jsonb_build_object('state', 'missing');
  end if;
  update club_live set camera = coalesce(p_camera, camera), camera_seen_at = now()
   where club_id = cl.club_id;
  select name into club_name from clubs where id = cl.club_id;
  select name, kind into d from live_destinations where id = cl.destination_id;
  select url into v_relay from relay_private.config where id = 1;
  select * into lk from live_cameras c
   where c.club_id = cl.club_id and c.auto and camera_usable(c)
   order by c.created_at desc limit 1;
  return jsonb_build_object(
    'state', 'ok', 'club', club_name,
    'destination', case when d.name is null then null else jsonb_build_object('name', d.name, 'kind', d.kind) end,
    'relay', coalesce(v_relay, ''),
    'link', case when lk.id is null then null else jsonb_build_object('token', lk.token, 'title', lk.title) end);
end;
$$;

revoke all on function public.club_camera_report(text, jsonb) from public;
grant execute on function public.club_camera_report(text, jsonb) to anon, authenticated;
