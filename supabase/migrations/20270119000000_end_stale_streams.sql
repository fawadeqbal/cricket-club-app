-- Streams left behind end by themselves, and End in the match ends the live
-- straight away.
--
-- A camera link's state (waiting, live, reconnecting, ended) came only from
-- the camera page. When the scorer tapped End, started a new live for the
-- match, or the link's end time passed (a minute after the result), the
-- page was told to stop and then reported "ended". When the page was gone
-- by then (tab closed, phone locked or dead, no signal), nothing reported,
-- and the link stayed "live" or "waiting" for good: the admin panel's
-- Streams and Live now pages showed it as on air.
-- A live the scorer never ended stayed open for a day after its camera
-- left, and the studio kept the score screen on Facebook all that time,
-- starting a new Facebook video each time Facebook's 8-hour limit ended one.
--
-- * Stopping a link (End in the app, a new live for the match, Stop in the
--   admin panel) ends it at once: state 'ended', ended_at now. Its Facebook
--   videos are ended at once through the accounts service's queue; while
--   the service is down, the every-minute sweep ends them (as before).
-- * camera_usable: a link also stops when nothing has been heard from it
--   for 2 hours: no camera report, and no check-in from the scorer's phone
--   (camera_direct, every 20 s while the scoring screen is open).
-- * Every minute (pg_cron), relay_private.end_stale_links() ends the links
--   that can't stream any more and whose camera has been quiet for
--   2 minutes (a camera that is still there ends the link itself), with
--   ended_at the last time anything was heard from or sent for it.
-- * The links already left behind are ended now.

-- ------------------------------------------------ stopping ends a link now

create or replace function public.camera_link_stopped()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.state := 'ended';
  new.ended_at := coalesce(new.ended_at, now());
  return new;
end;
$$;
revoke execute on function public.camera_link_stopped() from public, anon, authenticated;
drop trigger if exists live_cameras_stopped on public.live_cameras;
create trigger live_cameras_stopped
  before update of stop_requested on public.live_cameras
  for each row when (new.stop_requested and not old.stop_requested and new.state <> 'ended')
  execute function public.camera_link_stopped();

-- An ended link's Facebook videos end now. Only through the accounts
-- service's queue: a call that waited on Facebook here would hold up the
-- scorer's End, so while the service is down fb_private.sweep_lives ends
-- them within the minute.
create or replace function fb_private.link_ended()
returns trigger
language plpgsql security definer
set search_path = fb_private, public
as $$
begin
  if fb_private.accounts_on() then
    perform fb_private.end_live(new.id);
  end if;
  return null;
end;
$$;
revoke execute on function fb_private.link_ended() from public, anon, authenticated;
drop trigger if exists live_cameras_ended on public.live_cameras;
create trigger live_cameras_ended
  after update on public.live_cameras
  for each row when (old.state <> 'ended' and new.state = 'ended')
  execute function fb_private.link_ended();

-- ------------------------------------------------- nobody there: it stops

-- As in 20261226000000_pro_plans.sql, and a link stops when neither a camera
-- nor the scorer's phone has been heard from for 2 hours. The studio's own
-- reports don't count: it would send the score screen to nobody for ever.
create or replace function public.camera_usable(c public.live_cameras)
returns boolean
language sql stable
set search_path = public
as $$
  select c.state <> 'ended' and not c.stop_requested
     and (c.end_at is null or c.end_at > now())
     and greatest(c.created_at, coalesce(c.camera_seen_at, c.created_at)) > now() - interval '1 day'
     and greatest(c.created_at, c.live_since, c.camera_seen_at, c.director_seen_at) > now() - interval '2 hours'
     and (club_has(c.club_id, 'live_stream')
          or (c.live_since is not null and c.live_since > now() - interval '6 hours'));
$$;

-- --------------------------------------------------------------- the sweep

-- A time from the studio's or relay's notes on a link, or null when it
-- isn't one (the app can write the studio column).
create or replace function relay_private.at_or_null(p text)
returns timestamptz
language plpgsql stable
set search_path = ''
as $$
begin
  return p::timestamptz;
exception when others then
  return null;
end;
$$;

-- Ends the links that can't stream any more (stopped, past their end time,
-- nobody there for 2 hours, the club's plan ended) and whose camera has
-- been quiet for 2 minutes. ended_at is the last time anything was heard
-- from or sent for the link. Returns how many it ended.
create or replace function relay_private.end_stale_links()
returns integer
language plpgsql
set search_path = public
set statement_timeout = '50s'
as $$
declare
  n integer;
begin
  update live_cameras c
     set state = 'ended',
         ended_at = coalesce(c.ended_at, least(now(), greatest(
           c.created_at, c.live_since, c.camera_seen_at, c.director_seen_at,
           relay_private.at_or_null(c.studio->>'at'), relay_private.at_or_null(c.relay->>'at'),
           case when c.end_at <= now() then c.end_at end)))
   where c.state <> 'ended'
     and not camera_usable(c)
     and coalesce(c.camera_seen_at, c.created_at) < now() - interval '2 minutes';
  get diagnostics n = row_count;
  return n;
end;
$$;
revoke all on function relay_private.at_or_null(text) from public, anon, authenticated;
revoke all on function relay_private.end_stale_links() from public, anon, authenticated;

-- The sweep only looks at links still open.
create index if not exists live_cameras_open on public.live_cameras (created_at) where state <> 'ended';

do $$
begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    create extension if not exists pg_cron with schema pg_catalog;
    perform cron.schedule('end-stale-links', '* * * * *', 'select relay_private.end_stale_links()');
  end if;
end;
$$;

-- The links already left behind.
select relay_private.end_stale_links();
