-- Live streaming hardening, from the review of the relay and studio.
--
-- 1. The security fixes made straight on the project on 11 Dec 2026
--    (security_advisor_fixes_low_risk, security_advisor_fix_relay_functions),
--    saved here so a rebuild from the migrations has them too. Running this
--    on the project again changes nothing.
-- 2. The relay's functions are for the relay only: it calls them with the
--    project's secret key (service_role). relay_check and drone_check join
--    them; camera_studio stays open (the camera page and the app read it).
-- 3. relay_target only uses a destination of the camera's own club, and a
--    camera link or the club's live settings can't point at another club's
--    destination.
--    The app can't change a link's token, drone key, club or the relay's own
--    columns either (only Supabase's functions do).
-- 4. A fixed search_path on the notify_private helpers the advisor lists.
-- 5. Studio heartbeat: each studio_links call (every 2 to 10 s from the
--    studio) notes when the studio was last seen. While the studio is on, a
--    cron job alerts the platform admins when it hasn't been seen for
--    3 minutes, and again when it's back.
-- 6. Facebook profile login: a profile login runs out about 60 days after
--    it was connected. The club's owner and admins get an alert 7 days and
--    1 day before, and when it has run out, to connect Facebook again.

-- ------------------------------------------- 1. the 11 Dec security fixes
-- Each statement only runs where the function exists (rls_auto_enable was
-- made on the project, outside these migrations).
do $$
declare
  f text;
begin
  foreach f in array array[
    'public.note_code_event(text, text, jsonb)',
    'public.club_plan(uuid)',
    'public.club_limit(uuid, text)',
    'public.admin_actions_from_billing()',
    'public.enforce_match_limit()',
    'public.require_live_stream()',
    'public.rls_auto_enable()'
  ] loop
    if to_regprocedure(f) is not null then
      execute format('revoke execute on function %s from public, anon, authenticated', f);
    end if;
  end loop;
  foreach f in array array[
    'fb_private.busy_text(integer)',
    'fb_private.busy_wait(integer)',
    'fb_private.error_text(jsonb)',
    'fb_private.is_busy(jsonb)',
    'fb_private.live_verdict(jsonb)',
    'fb_private.note(uuid, text)',
    'fb_private.stand_in_of(fb_private.phone_lives)',
    'public._clean(jsonb, text, integer)'
  ] loop
    if to_regprocedure(f) is not null then
      execute format('alter function %s set search_path = %L', f, '');
    end if;
  end loop;
end $$;

-- --------------------------------------- 2. relay functions: relay only
do $$
declare
  f text;
begin
  foreach f in array array[
    'public.relay_check(text)',
    'public.relay_check(text, text)',
    'public.drone_check(text)',
    'public.relay_report(text, text, text, text)',
    'public.relay_target(text, text)',
    'public.relay_targets(text, text)',
    'public.studio_comment_source(text, text)',
    'public.studio_comments(text, text, jsonb)',
    'public.studio_fans(text, text)',
    'public.studio_feed(text, text)',
    'public.studio_links(text)',
    'public.studio_report(text, text, jsonb)',
    'public.studio_stand_in_report(text, text, text, text)',
    'public.studio_stand_ins(text)'
  ] loop
    if to_regprocedure(f) is not null then
      execute format('revoke execute on function %s from public, anon, authenticated', f);
      execute format('grant execute on function %s to service_role', f);
    end if;
  end loop;
end $$;

-- -------------------------------------- 3. destinations stay in the club
-- As before, with the destination looked up in the camera's own club.
create or replace function public.relay_target(p_token text, p_secret text)
returns text
language plpgsql security definer
set search_path = public, extensions
set statement_timeout = '20s'
as $$
declare
  want text;
  c live_cameras;
  k text;
  page text;
begin
  select secret_hash into want from relay_private.config where id = 1;
  if want is null or want = '' or p_secret is null
     or encode(digest(p_secret, 'sha256'), 'hex') <> want then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  select * into c from live_cameras where token = upper(trim(p_token)) and camera_usable(live_cameras);
  if c.id is null then
    return null;
  end if;
  select d.stream_key, d.fb_page_id into k, page
    from live_destinations d
   where d.id = c.destination_id and d.club_id = c.club_id;
  if page is not null then
    begin
      return fb_private.live_target(c, page);
    exception when others then
      perform fb_private.note(c.id, 'Couldn''t reach Facebook (' || left(sqlerrm, 120) || ')');
      return null;
    end;
  end if;
  k := trim(k);
  if k is null or k = '' then
    return null;
  end if;
  if k like 'rtmp://%' or k like 'rtmps://%' then
    return k;
  end if;
  return 'rtmps://live-api-s.facebook.com:443/rtmp/' || k;
end;
$$;
revoke execute on function public.relay_target(text, text) from public, anon, authenticated;
grant execute on function public.relay_target(text, text) to service_role;

-- A camera link or the club's live settings may only use the club's own
-- destinations (a scorer can update their link, so this is checked here).
create or replace function public.destination_in_club()
returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  if new.destination_id is not null and not exists (
    select 1 from public.live_destinations d
     where d.id = new.destination_id and d.club_id = new.club_id) then
    raise exception 'That destination belongs to another club' using errcode = '42501';
  end if;
  return new;
end;
$$;
revoke execute on function public.destination_in_club() from public, anon, authenticated;

drop trigger if exists live_cameras_destination_in_club on public.live_cameras;
create trigger live_cameras_destination_in_club
  before insert or update of destination_id, club_id on public.live_cameras
  for each row execute function public.destination_in_club();
drop trigger if exists club_live_destination_in_club on public.club_live;
create trigger club_live_destination_in_club
  before insert or update of destination_id, club_id on public.club_live
  for each row execute function public.destination_in_club();

-- The app edits a link (note, overlay, background, drone, stop) but never
-- its token, drone key or club, or what the relay and the studio write.
-- Supabase's own functions run as their owner, so they aren't stopped.
create or replace function public.camera_link_guard()
returns trigger
language plpgsql security invoker
set search_path = ''
as $$
begin
  if current_user in ('anon', 'authenticated') and (
       new.token is distinct from old.token
    or new.club_id is distinct from old.club_id
    or new.drone_key is distinct from old.drone_key
    or new.relay is distinct from old.relay
    or new.fans is distinct from old.fans) then
    raise exception 'These camera link details can''t be changed from the app' using errcode = '42501';
  end if;
  return new;
end;
$$;
revoke execute on function public.camera_link_guard() from public, anon, authenticated;
drop trigger if exists live_cameras_link_guard on public.live_cameras;
create trigger live_cameras_link_guard
  before update on public.live_cameras
  for each row execute function public.camera_link_guard();

-- ------------------------------------ 4. notify_private search_path
do $$
declare
  f text;
begin
  foreach f in array array[
    'notify_private.ann_body(public.announcements)',
    'notify_private.ann_link(public.announcements)',
    'notify_private.code_of(text)',
    'notify_private.day(timestamptz)',
    'notify_private.live_event(jsonb, jsonb)',
    'notify_private.pk_time(timestamptz)',
    'notify_private.rs(integer)',
    'notify_private.set_push(text)',
    'notify_private.web_push_ok(text)'
  ] loop
    if to_regprocedure(f) is not null then
      execute format('alter function %s set search_path = %L', f, '');
    end if;
  end loop;
end $$;

-- ------------------------------------------------ 5. studio heartbeat
alter table relay_private.config
  add column if not exists studio_seen_at timestamptz,
  add column if not exists studio_alerted_at timestamptz;

-- As before, and notes when the studio last asked (at most once a minute,
-- so the idle studio's calls stay reads).
create or replace function public.studio_links(p_secret text)
returns setof text
language plpgsql volatile security definer
set search_path = public
as $$
begin
  if not relay_private.secret_ok(p_secret) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  update relay_private.config set studio_seen_at = now()
   where id = 1 and (studio_seen_at is null or studio_seen_at < now() - interval '60 seconds');
  if not coalesce((select studio from relay_private.config where id = 1), false) then
    return;
  end if;
  return query
    select c.token from live_cameras c
     where camera_usable(c) and (c.on_air_at is not null or c.live_since is not null)
       and c.destination_id is not null;
end;
$$;
revoke execute on function public.studio_links(text) from public, anon, authenticated;
grant execute on function public.studio_links(text) to service_role;

-- Every minute: with the studio on and not seen for 3 minutes, each platform
-- admin gets one alert for that outage; when it's seen again, one more.
create or replace function relay_private.studio_watch()
returns void
language plpgsql security definer
set search_path = ''
as $$
declare
  c relay_private.config;
  u uuid;
begin
  select * into c from relay_private.config where id = 1;
  if c.id is null or not coalesce(c.studio, false) then
    return;
  end if;
  if c.studio_alerted_at is null
     and (c.studio_seen_at is null or c.studio_seen_at < now() - interval '3 minutes') then
    for u in select user_id from public.platform_admins loop
      perform notify_private.send(u, null, 'studio_down',
        'Live studio is not responding',
        'The relay''s studio hasn''t checked in since '
          || coalesce(to_char(c.studio_seen_at at time zone 'Asia/Karachi', 'HH12:MI AM'), 'it was turned on')
          || '. Live streams may not reach Facebook. Check the relay server.',
        null, null, '', '{}'::jsonb,
        'studio_down:' || coalesce(c.studio_seen_at::text, 'never'));
    end loop;
    update relay_private.config set studio_alerted_at = now() where id = 1;
  elsif c.studio_alerted_at is not null and c.studio_seen_at > c.studio_alerted_at then
    for u in select user_id from public.platform_admins loop
      perform notify_private.send(u, null, 'studio_down',
        'Live studio is back',
        'The relay''s studio is checking in again.',
        null, null, '', '{}'::jsonb,
        'studio_back:' || c.studio_alerted_at::text);
    end loop;
    update relay_private.config set studio_alerted_at = null where id = 1;
  end if;
exception when others then
  raise warning 'studio watch: %', sqlerrm;
end;
$$;
revoke execute on function relay_private.studio_watch() from public, anon, authenticated;

do $$
begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    create extension if not exists pg_cron with schema pg_catalog;
    perform cron.schedule('studio-watch', '* * * * *', 'select relay_private.studio_watch()');
  end if;
end $$;

-- ---------------------------------- 6. Facebook profile login runs out
-- Facebook doesn't always say when; then about 60 days from connecting.
create or replace function fb_private.login_ends(p fb_private.pages)
returns timestamptz
language sql stable
set search_path = ''
as $$
  select coalesce(p.expires_at, p.connected_at + interval '60 days');
$$;

create or replace function fb_private.login_watch()
returns integer
language plpgsql security definer
set search_path = ''
as $$
declare
  p fb_private.pages;
  ends timestamptz;
  left_days integer;
  n integer := 0;
  who constant text[] := array['owner', 'admin'];
begin
  for p in select * from fb_private.pages where kind = 'profile' loop
    ends := fb_private.login_ends(p);
    left_days := (ends at time zone 'Asia/Karachi')::date - (now() at time zone 'Asia/Karachi')::date;
    if ends < now() and ends > now() - interval '3 days' then
      n := n + notify_private.club(p.club_id, 'fb_login',
        'Facebook login ran out',
        'Live streams can''t go to your Facebook profile until you connect Facebook again in Live settings.',
        'فیس بک لاگ ان ختم ہو گیا',
        'لائیو سیٹنگز میں فیس بک دوبارہ جوڑیں، ورنہ لائیو آپ کی فیس بک پروفائل پر نہیں جائے گا۔',
        '', who, null, 'fbend:' || p.club_id || ':' || p.page_id || ':' || ends::date);
    elsif left_days in (7, 1) then
      n := n + notify_private.club(p.club_id, 'fb_login',
        'Facebook login runs out ' || case when left_days = 1 then 'tomorrow' else 'in 7 days' end,
        'Connect Facebook again in Live settings so your live streams keep going to your profile.',
        'فیس بک لاگ ان ' || case when left_days = 1 then 'کل' else '7 دن میں' end || ' ختم ہو گا',
        'لائیو سیٹنگز میں فیس بک دوبارہ جوڑیں تاکہ لائیو آپ کی پروفائل پر جاتا رہے۔',
        '', who, null, 'fbsoon' || left_days || ':' || p.club_id || ':' || p.page_id || ':' || ends::date);
    end if;
  end loop;
  return n;
exception when others then
  raise warning 'facebook login watch: %', sqlerrm;
  return n;
end;
$$;
revoke execute on function fb_private.login_watch() from public, anon, authenticated;

do $$
begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    create extension if not exists pg_cron with schema pg_catalog;
    -- 10:00 in Pakistan.
    perform cron.schedule('fb-login-watch', '0 5 * * *', 'select fb_private.login_watch()');
  end if;
end $$;

notify pgrst, 'reload schema';
