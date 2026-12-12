-- Live split, stage 3: one path to the website and Facebook.
--
-- * The scorer's own phone films like any camera: the app makes a camera
--   link, registers itself as its camera with camera_self(), and sends RTMP
--   to the relay (rtmp://<relay host>/cam_<token>?key=<device key>). The
--   studio draws the strip and sends it on, as for a camera page.
-- * The studio is always on: the relay worker no longer sends to Facebook
--   itself, so studio_links() doesn't look at relay_private.config.studio.
--
-- The old phone path (fb_phone_live, studio_stand_ins) stays for phones on
-- older app versions until they update.

alter table public.camera_devices drop constraint if exists camera_devices_via_check;
alter table public.camera_devices add constraint camera_devices_via_check
  check (via in ('link', 'qr', 'phone'));

update relay_private.config set studio = true where id = 1;

create or replace function public.studio_links(p_secret text)
returns setof text
language plpgsql security definer
set search_path to 'public'
as $$
begin
  if not relay_private.secret_ok(p_secret) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  update relay_private.config set studio_seen_at = now()
   where id = 1 and (studio_seen_at is null or studio_seen_at < now() - interval '60 seconds');
  return query
    select c.token from live_cameras c
     where camera_usable(c) and (c.on_air_at is not null or c.live_since is not null);
end;
$$;
revoke execute on function public.studio_links(text) from public, anon, authenticated;
grant execute on function public.studio_links(text) to service_role;

-- This phone films the match's link: a scorer's phone becomes the link's
-- camera (the one allowed device), the live starts, and the phone gets the
-- address to send its picture to. [p_key] is the phone's own device key
-- (32 to 128 characters), sent again with each camera_report.
create or replace function public.camera_self(p_camera uuid, p_key text, p_device text default '')
returns jsonb
language plpgsql security definer
set search_path = public, extensions
as $$
declare
  c live_cameras;
  host text;
  hash text := encode(digest(coalesce(p_key, ''), 'sha256'), 'hex');
begin
  select * into c from live_cameras where id = p_camera for update;
  if c.id is null or not has_club_role(c.club_id, array['owner', 'admin', 'scorer']) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  if p_key is null or length(p_key) not between 32 and 128 then
    raise exception 'bad key' using errcode = '22023';
  end if;
  if not camera_usable(c) then
    return jsonb_build_object('state', 'ended');
  end if;
  select split_part(regexp_replace(url, '^[a-z]+://', ''), '/', 1) into host
    from relay_private.config where id = 1;
  host := split_part(host, ':', 1);
  if coalesce(host, '') = '' then
    return jsonb_build_object('state', 'no_relay');
  end if;
  if c.secure then
    -- This phone is the camera now: one allowed before it is removed.
    update camera_devices set status = 'removed', decided_at = now(), decided_name = 'This phone'
     where link_id = c.id and status = 'allowed' and key_hash <> hash;
    insert into camera_devices (link_id, club_id, key_hash, name, code, via, status, decided_at, decided_by, decided_name)
    values (c.id, c.club_id, hash, left(trim(coalesce(p_device, '')), 60),
            lpad(floor(random() * 10000)::int::text, 4, '0'), 'phone', 'allowed', now(), auth.uid(), 'This phone')
    on conflict (link_id, key_hash) do update
      set status = 'allowed', via = 'phone', decided_at = now(), decided_by = auth.uid(),
          decided_name = 'This phone', last_seen_at = now();
  end if;
  update live_cameras set on_air_at = coalesce(on_air_at, now()) where id = c.id;
  return jsonb_build_object(
    'state', 'ok',
    'token', c.token,
    'url', 'rtmp://' || host || '/cam_' || c.token || case when c.secure then '?key=' || p_key else '' end);
end;
$$;
revoke all on function public.camera_self(uuid, text, text) from public, anon;
grant execute on function public.camera_self(uuid, text, text) to authenticated;

notify pgrst, 'reload schema';
