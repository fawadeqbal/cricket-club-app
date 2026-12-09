-- Known cameras: a camera link only goes live from a device the scorer
-- knows (outcomes K1 to K11 in the live studio doc).
--
-- * A secure link (live_cameras.secure, set by the app for links it makes)
--   remembers each device that opens it, by the SHA-256 of a random key the
--   camera page keeps on that device.
-- * Pairing QR: the scorer's phone shows a code that works once, for
--   2 minutes (camera_pair_code). The camera page that scans it is allowed
--   at once (camera_pair): the scorer was standing there.
-- * Secure link sent by message: with live_cameras.approval on, a new
--   device waits, showing a 4-digit code, until the scorer allows it in the
--   app (camera_decide). With it off, the first device is allowed. New
--   devices may join until join_until (30 minutes, renewed when the scorer
--   sends the link again).
-- * One allowed device per link: a second one is refused, never swapped in.
--   The scorer removes a device in Manage (camera_remove): its pass ends,
--   the relay drops its stream, and another device may join.
-- * relay_check(token, key): the relay lets a page publish only with the
--   key of an allowed device. Links made by older apps (secure = false) and
--   the club camera's links work as before, by the token alone.
-- * camera_devices keeps who allowed, denied or removed which device and
--   when.

alter table public.live_cameras add column if not exists secure boolean not null default false;
alter table public.live_cameras add column if not exists approval boolean not null default true;
alter table public.live_cameras add column if not exists join_until timestamptz;
alter table public.live_cameras add column if not exists pair_code text;
alter table public.live_cameras add column if not exists pair_until timestamptz;

create table if not exists public.camera_devices (
  id uuid primary key default gen_random_uuid(),
  link_id uuid not null references public.live_cameras(id) on delete cascade,
  club_id uuid not null references public.clubs(id) on delete cascade,
  key_hash text not null,
  name text not null default '',
  code text not null,
  via text not null check (via in ('link', 'qr')),
  status text not null default 'waiting' check (status in ('waiting', 'allowed', 'denied', 'removed')),
  created_at timestamptz not null default now(),
  decided_at timestamptz,
  decided_by uuid,
  decided_name text,
  last_seen_at timestamptz not null default now(),
  unique (link_id, key_hash)
);
create index if not exists camera_devices_link on public.camera_devices (link_id, status);
alter table public.camera_devices enable row level security;
drop policy if exists "streamers read camera devices" on public.camera_devices;
create policy "streamers read camera devices" on public.camera_devices
  for select using (has_club_role(club_id, array['owner', 'admin', 'scorer']));
revoke all on public.camera_devices from anon, authenticated;
grant select on public.camera_devices to authenticated;

-- The device row for a page's key, if it has one.
create or replace function relay_private.camera_device(p_link uuid, p_key text)
returns public.camera_devices
language sql stable security definer
set search_path = public, extensions
as $$
  select * from camera_devices
   where link_id = p_link and p_key is not null and length(p_key) between 32 and 128
     and key_hash = encode(digest(p_key, 'sha256'), 'hex');
$$;
revoke all on function relay_private.camera_device(uuid, text) from public, anon, authenticated;

create or replace function relay_private.scorer_name(p_club uuid)
returns text
language sql stable security definer
set search_path = public
as $$
  select coalesce(nullif(trim(cm.name), ''), nullif(trim(p.name), ''), 'A scorer')
    from (select 1) one
    left join profiles p on p.id = auth.uid()
    left join club_members cm on cm.club_id = p_club and cm.profile_id = auth.uid() and cm.status = 'active';
$$;
revoke all on function relay_private.scorer_name(uuid) from public, anon, authenticated;

-- What camera_join and camera_pair send the page.
create or replace function relay_private.camera_payload(c public.live_cameras, dev public.camera_devices)
returns jsonb
language plpgsql stable security definer
set search_path = public
as $$
declare
  d record;
  club_name text;
  v_relay text;
begin
  select name into club_name from clubs where id = c.club_id;
  select name, kind into d from live_destinations where id = c.destination_id;
  select url into v_relay from relay_private.config where id = 1;
  return jsonb_build_object(
    'state', 'ok', 'id', c.id, 'token', c.token, 'title', c.title, 'subtitle', c.subtitle, 'club', club_name,
    'destination', case when d.name is null then null else jsonb_build_object('name', d.name, 'kind', d.kind) end,
    'overlay', c.overlay, 'overlay_seq', c.overlay_seq,
    'show_strip', c.show_strip, 'show_popups', c.show_popups,
    'camera_state', c.state, 'relay', coalesce(v_relay, ''),
    'secure', c.secure,
    'device', case when dev.id is null then null
                   else jsonb_build_object('status', dev.status, 'code', dev.code) end);
end;
$$;
revoke all on function relay_private.camera_payload(public.live_cameras, public.camera_devices) from public, anon, authenticated;

-- The camera page opens a link with its device key.
create or replace function public.camera_join(p_token text, p_key text, p_device text default '')
returns jsonb
language plpgsql security definer
set search_path = public, extensions
as $$
declare
  c live_cameras;
  dev camera_devices;
  club_name text;
begin
  select * into c from live_cameras where token = upper(trim(p_token)) for update;
  if not found then
    return jsonb_build_object('state', 'missing');
  end if;
  if not camera_usable(c) then
    select name into club_name from clubs where id = c.club_id;
    return jsonb_build_object('state', 'ended', 'title', c.title, 'club', club_name,
      'camera', c.camera, 'live_since', c.live_since, 'ended_at', c.ended_at, 'overlay', c.overlay);
  end if;
  if not c.secure then
    return relay_private.camera_payload(c, null);
  end if;
  if p_key is null or length(p_key) not between 32 and 128 then
    raise exception 'bad key' using errcode = '22023';
  end if;

  dev := relay_private.camera_device(c.id, p_key);
  if dev.id is null then
    if c.join_until is not null and c.join_until < now() then
      return jsonb_build_object('state', 'expired', 'title', c.title);
    end if;
    if exists (select 1 from camera_devices where link_id = c.id and status = 'allowed') then
      return jsonb_build_object('state', 'taken', 'title', c.title);
    end if;
    -- A stranger can't fill the list: at most 5 waiting at a time.
    if (select count(*) from camera_devices where link_id = c.id and status = 'waiting') >= 5 then
      return jsonb_build_object('state', 'busy', 'title', c.title);
    end if;
    insert into camera_devices (link_id, club_id, key_hash, name, code, via, status, decided_at)
    values (c.id, c.club_id, encode(digest(p_key, 'sha256'), 'hex'),
            left(trim(coalesce(p_device, '')), 60),
            lpad(floor(random() * 10000)::int::text, 4, '0'), 'link',
            case when c.approval then 'waiting' else 'allowed' end,
            case when c.approval then null else now() end)
    returning * into dev;
  else
    update camera_devices set last_seen_at = now(),
      name = case when coalesce(trim(p_device), '') = '' then name else left(trim(p_device), 60) end
     where id = dev.id
    returning * into dev;
  end if;
  return relay_private.camera_payload(c, dev);
end;
$$;

-- The scorer's phone makes a pairing code for its QR: once, 2 minutes.
create or replace function public.camera_pair_code(p_id uuid)
returns jsonb
language plpgsql security definer
set search_path = public, extensions
as $$
declare
  c live_cameras;
  abc constant text := '23456789ABCDEFGHJKLMNPQRSTUVWXYZ';
  code text := '';
  b bytea := gen_random_bytes(8);
begin
  select * into c from live_cameras where id = p_id for update;
  if c.id is null or not has_club_role(c.club_id, array['owner', 'admin', 'scorer']) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  for i in 0..7 loop
    code := code || substr(abc, (get_byte(b, i) % 32) + 1, 1);
  end loop;
  update live_cameras set pair_code = code, pair_until = now() + interval '2 minutes', secure = true
   where id = p_id;
  return jsonb_build_object('code', code, 'until', now() + interval '2 minutes');
end;
$$;

-- The camera page that scanned the QR: allowed at once.
create or replace function public.camera_pair(p_code text, p_key text, p_device text default '')
returns jsonb
language plpgsql security definer
set search_path = public, extensions
as $$
declare
  c live_cameras;
  dev camera_devices;
begin
  if p_key is null or length(p_key) not between 32 and 128 then
    raise exception 'bad key' using errcode = '22023';
  end if;
  select * into c from live_cameras
   where pair_code = upper(trim(p_code)) and pair_until > now()
   for update;
  if not found or not camera_usable(c) then
    return jsonb_build_object('state', 'expired');
  end if;
  update live_cameras set pair_code = null, pair_until = null where id = c.id;
  -- The scorer showed this QR in person: this phone becomes the camera, and
  -- one allowed before it is removed.
  update camera_devices set status = 'removed', decided_at = now(), decided_name = 'Pairing QR'
   where link_id = c.id and status = 'allowed'
     and key_hash <> encode(digest(p_key, 'sha256'), 'hex');
  insert into camera_devices (link_id, club_id, key_hash, name, code, via, status, decided_at, decided_name)
  values (c.id, c.club_id, encode(digest(p_key, 'sha256'), 'hex'), left(trim(coalesce(p_device, '')), 60),
          lpad(floor(random() * 10000)::int::text, 4, '0'), 'qr', 'allowed', now(), 'Pairing QR')
  on conflict (link_id, key_hash) do update
    set status = 'allowed', via = 'qr', decided_at = now(), decided_name = 'Pairing QR', last_seen_at = now()
  returning * into dev;
  return relay_private.camera_payload(c, dev);
end;
$$;

-- The scorer allows or denies a waiting device.
create or replace function public.camera_decide(p_device uuid, p_allow boolean)
returns jsonb
language plpgsql security definer
set search_path = public
as $$
declare
  dev camera_devices;
begin
  select * into dev from camera_devices where id = p_device for update;
  if dev.id is null or not has_club_role(dev.club_id, array['owner', 'admin', 'scorer']) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  perform 1 from live_cameras where id = dev.link_id for update;
  if p_allow and exists (select 1 from camera_devices
                          where link_id = dev.link_id and status = 'allowed' and id <> dev.id) then
    return jsonb_build_object('ok', false, 'reason', 'taken');
  end if;
  update camera_devices set status = case when p_allow then 'allowed' else 'denied' end,
         decided_at = now(), decided_by = auth.uid(), decided_name = relay_private.scorer_name(dev.club_id)
   where id = dev.id;
  return jsonb_build_object('ok', true);
end;
$$;

-- The scorer removes a device (lost phone, wrong phone): its pass ends now.
create or replace function public.camera_remove(p_device uuid)
returns void
language plpgsql security definer
set search_path = public
as $$
declare
  dev camera_devices;
begin
  select * into dev from camera_devices where id = p_device for update;
  if dev.id is null or not has_club_role(dev.club_id, array['owner', 'admin', 'scorer']) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  update camera_devices set status = 'removed', decided_at = now(), decided_by = auth.uid(),
         decided_name = relay_private.scorer_name(dev.club_id)
   where id = dev.id;
end;
$$;

-- The camera page's report, with its key: a device that isn't allowed (or
-- not yet) gets stop and its state.
create or replace function public.camera_report(p_token text, p_state text, p_camera jsonb, p_seq integer, p_key text)
returns jsonb
language plpgsql security definer
set search_path = public, extensions
as $$
declare
  c live_cameras;
  dev camera_devices;
  r jsonb;
begin
  select * into c from live_cameras where token = upper(trim(p_token));
  if found and c.secure then
    dev := relay_private.camera_device(c.id, p_key);
    if dev.id is null or dev.status <> 'allowed' then
      return jsonb_build_object('state', 'ok', 'stop', dev.status is distinct from 'waiting',
        'device', case when dev.id is null then null else jsonb_build_object('status', dev.status, 'code', dev.code) end);
    end if;
    update camera_devices set last_seen_at = now() where id = dev.id;
  end if;
  r := relay_private.camera_report_any(p_token, p_state, p_camera, p_seq);
  return r || jsonb_build_object('device',
    case when dev.id is null then null else jsonb_build_object('status', dev.status, 'code', dev.code) end);
end;
$$;

-- The report itself, as before keys (20261209000000_live_cameras.sql).
create or replace function relay_private.camera_report_any(p_token text, p_state text, p_camera jsonb, p_seq integer)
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
revoke all on function relay_private.camera_report_any(text, text, jsonb, integer) from public, anon, authenticated;

-- The old report (pages from before keys) keeps working for links without
-- keys only.

create or replace function public.camera_report(p_token text, p_state text, p_camera jsonb, p_seq integer)
returns jsonb
language plpgsql security definer
set search_path = public
as $$
begin
  if exists (select 1 from live_cameras where token = upper(trim(p_token)) and secure) then
    return jsonb_build_object('state', 'ok', 'stop', true);
  end if;
  return relay_private.camera_report_any(p_token, p_state, p_camera, p_seq);
end;
$$;

-- The old join (pages from before keys): links without keys only.
create or replace function public.camera_join(p_token text)
returns jsonb
language plpgsql stable security definer
set search_path = public
as $$
declare
  c live_cameras;
  club_name text;
begin
  select * into c from live_cameras where token = upper(trim(p_token));
  if not found then
    return jsonb_build_object('state', 'missing');
  end if;
  if not camera_usable(c) then
    select name into club_name from clubs where id = c.club_id;
    return jsonb_build_object('state', 'ended', 'title', c.title, 'club', club_name,
      'camera', c.camera, 'live_since', c.live_since, 'ended_at', c.ended_at, 'overlay', c.overlay);
  end if;
  if c.secure then
    -- Needs the newer camera page; a reload gets it.
    return jsonb_build_object('state', 'update', 'title', c.title);
  end if;
  return relay_private.camera_payload(c, null);
end;
$$;

-- For the relay: may this page publish? With a key for secure links.
create or replace function public.relay_check(p_token text, p_key text)
returns boolean
language sql stable security definer
set search_path = public
as $$
  select exists (
    select 1 from live_cameras c
     where c.token = upper(trim(p_token)) and camera_usable(c)
       and (not c.secure or (relay_private.camera_device(c.id, p_key)).status = 'allowed'));
$$;

create or replace function public.relay_check(p_token text)
returns boolean
language sql stable security definer
set search_path = public
as $$
  select exists (select 1 from live_cameras c
                  where c.token = upper(trim(p_token)) and camera_usable(c) and not c.secure);
$$;

revoke all on function public.camera_join(text, text, text) from public;
revoke all on function public.camera_pair_code(uuid) from public, anon;
revoke all on function public.camera_pair(text, text, text) from public;
revoke all on function public.camera_decide(uuid, boolean) from public, anon;
revoke all on function public.camera_remove(uuid) from public, anon;
revoke all on function public.camera_report(text, text, jsonb, integer, text) from public;
revoke all on function public.relay_check(text, text) from public;
grant execute on function public.camera_join(text, text, text) to anon, authenticated;
grant execute on function public.camera_pair_code(uuid) to authenticated;
grant execute on function public.camera_pair(text, text, text) to anon, authenticated;
grant execute on function public.camera_decide(uuid, boolean) to authenticated;
grant execute on function public.camera_remove(uuid) to authenticated;
grant execute on function public.camera_report(text, text, jsonb, integer, text) to anon, authenticated;
grant execute on function public.camera_report(text, text, jsonb, integer) to anon, authenticated;
grant execute on function public.camera_join(text) to anon, authenticated;
grant execute on function public.relay_check(text, text) to anon, authenticated;
grant execute on function public.relay_check(text) to anon, authenticated;

notify pgrst, 'reload schema';
