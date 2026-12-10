-- No live video left behind on Facebook, and a phone live picked back up.
--
-- * A link that ends while Facebook is still making its video: the video is
--   ended straight away (live_target, extra_target). Before, it stayed
--   "LIVE" on Facebook with nothing on it until Facebook's 8-hour limit.
-- * This phone: each live video is kept with its match
--   (fb_private.phone_lives). When the scorer comes back to the match, the
--   phone carries on the same video while Facebook still takes it
--   (fb_phone_live). The phone says it is still sending (fb_phone_seen), and
--   the video is ended on Facebook when the scorer ends the live
--   (fb_phone_end).
-- * Every minute (pg_cron), fb_private.sweep_lives ends on Facebook the
--   videos of links that have ended, and phone videos nothing has been sent
--   to for 20 minutes (5 when nothing ever was).

create table if not exists fb_private.phone_lives (
  live_id text primary key,
  club_id uuid not null references public.clubs(id) on delete cascade,
  destination_id uuid,
  page_id text not null,
  match_id uuid,
  user_id uuid,
  stream_url text,
  created_at timestamptz not null default now(),
  seen_at timestamptz, -- the phone last said it was sending
  ended_at timestamptz,
  note text
);
create index if not exists phone_lives_open on fb_private.phone_lives (club_id, match_id) where ended_at is null;
alter table fb_private.phone_lives enable row level security;
revoke all on fb_private.phone_lives from public, anon, authenticated;

-- ------------------------------------------- links that end mid-start

-- As in 20261228000000_live_everywhere.sql, and the video is ended when the
-- link ended while Facebook made it.
create or replace function fb_private.live_target(c public.live_cameras, p_page text)
returns text
language plpgsql
set search_path = fb_private, public
as $$
declare
  tok text;
  l fb_private.lives;
  r jsonb;
  v jsonb;
  err text;
begin
  select token into tok from fb_private.pages where club_id = c.club_id and page_id = p_page;
  if tok is null then
    err := 'The Facebook page isn''t connected any more. Connect it again in More › Facebook live.';
    perform fb_private.note(c.id, err);
    perform fb_private.place(c.id, c.destination_id, jsonb_build_object('state', 'failed', 'error', err, 'at', now()));
    return null;
  end if;
  select * into l from fb_private.lives where camera_id = c.id;
  if l.live_id is not null and l.ended_at is null and l.page_id = p_page then
    r := fb_private.graph('GET', l.live_id, jsonb_build_object('fields', 'status,secure_stream_url', 'access_token', tok));
    if (r->>'status')::int = 200
       and r->'body'->>'status' in ('LIVE', 'LIVE_STOPPED', 'UNPUBLISHED', 'SCHEDULED_LIVE', 'SCHEDULED_UNPUBLISHED') then
      return coalesce(r->'body'->>'secure_stream_url', l.stream_url);
    end if;
    -- Facebook ended it (the camera was away too long): start another.
  end if;
  -- Facebook said no a moment ago: don't spend another call on it yet.
  if l.error_at is not null and l.error_at > now() - (case
       when l.error ~ '^\(#(4|17|32|613)\)' then interval '2 minutes'
       else interval '30 seconds' end) then
    return null;
  end if;
  r := fb_private.new_live(p_page, tok, c.title, fb_private.post_text(c));
  v := fb_private.live_verdict(r);
  perform fb_private.record_check(c.club_id, p_page, v);
  if (r->>'status')::int <> 200 or r->'body'->>'secure_stream_url' is null then
    err := fb_private.error_text(r);
    perform fb_private.note(c.id, err);
    perform fb_private.place(c.id, c.destination_id, jsonb_build_object(
      'state', 'failed', 'error', left(err, 200), 'reason', v->>'reason', 'at', now()));
    return null;
  end if;
  insert into fb_private.lives (camera_id, page_id, live_id, stream_url, created_at, ended_at, error, error_at,
                                permalink, comment_id)
  values (c.id, p_page, r->'body'->>'id', r->'body'->>'secure_stream_url', now(), null, null, null, null, null)
  on conflict (camera_id) do update set
    page_id = excluded.page_id, live_id = excluded.live_id, stream_url = excluded.stream_url,
    created_at = now(), ended_at = null, error = null, error_at = null, permalink = null, comment_id = null;
  perform fb_private.place(c.id, c.destination_id, jsonb_build_object(
    'state', 'made', 'error', null, 'reason', null, 'url', null, 'since', now(), 'at', now()));
  perform fb_private.read_cap(c.club_id, p_page, r->'body'->>'id', tok);
  -- The link ended while Facebook was making the video: end it now, or it
  -- stays "LIVE" on Facebook with nothing on it. The camera row is locked so
  -- an end that comes at the same moment waits for this and then sees it.
  if not exists (select 1 from public.live_cameras x
                  where x.id = c.id and public.camera_usable(x) for update) then
    perform fb_private.end_live(c.id);
    return null;
  end if;
  return r->'body'->>'secure_stream_url';
end;
$$;

create or replace function fb_private.extra_target(c public.live_cameras, p_dest uuid, p_page text)
returns text
language plpgsql
set search_path = fb_private, public
as $$
declare
  tok text;
  l fb_private.extra_lives;
  r jsonb;
  v jsonb;
  err text;
  st integer;
begin
  select token into tok from fb_private.pages where club_id = c.club_id and page_id = p_page;
  if tok is null then
    perform fb_private.extra_note(c.id, p_dest, p_page,
      'This page isn''t connected any more. Connect it again in More › Facebook live.');
    return null;
  end if;
  select * into l from fb_private.extra_lives where camera_id = c.id and page_id = p_page;
  if l.live_id is not null and l.ended_at is null then
    -- Asked at most every 90 s: each check is a call to Facebook.
    if l.checked_at > now() - interval '90 seconds' then
      return l.stream_url;
    end if;
    r := fb_private.graph('GET', l.live_id, jsonb_build_object('fields', 'status,secure_stream_url', 'access_token', tok));
    st := coalesce((r->>'status')::int, 0);
    if st = 200 and r->'body'->>'status' in ('LIVE', 'LIVE_STOPPED', 'UNPUBLISHED', 'SCHEDULED_LIVE', 'SCHEDULED_UNPUBLISHED') then
      update fb_private.extra_lives
         set checked_at = now(), stream_url = coalesce(r->'body'->>'secure_stream_url', stream_url)
       where camera_id = c.id and page_id = p_page;
      return coalesce(r->'body'->>'secure_stream_url', l.stream_url);
    end if;
    if st <> 200 and st not in (400, 404) then
      -- Facebook busy or out of reach: keep sending where we were.
      return l.stream_url;
    end if;
    -- Facebook ended it: start another.
  end if;
  -- Facebook said no a while ago: wait before asking again, longer when the
  -- page or profile can't go live at all yet (Retry asks straight away).
  if l.error_at is not null and l.error_at > now() - (case
       when l.error_kind = 'eligibility' then interval '10 minutes'
       when l.error ~ '^\(#(4|17|32|613)\)' then interval '2 minutes'
       else interval '30 seconds' end) then
    return null;
  end if;
  r := fb_private.new_live(p_page, tok, c.title, fb_private.post_text(c));
  v := fb_private.live_verdict(r);
  perform fb_private.record_check(c.club_id, p_page, v);
  if (r->>'status')::int <> 200 or r->'body'->>'secure_stream_url' is null then
    err := fb_private.error_text(r);
    perform fb_private.extra_note(c.id, p_dest, p_page, err,
      case when v->>'ok' = 'false' then 'eligibility' end);
    if v->>'reason' is not null then
      perform fb_private.place(c.id, p_dest, jsonb_build_object('reason', v->>'reason'));
    end if;
    return null;
  end if;
  insert into fb_private.extra_lives (camera_id, destination_id, page_id, live_id, stream_url, permalink, comment_id,
                                      created_at, checked_at, ended_at, error, error_at, error_kind)
  values (c.id, p_dest, p_page, r->'body'->>'id', r->'body'->>'secure_stream_url', null, null,
          now(), now(), null, null, null, null)
  on conflict (camera_id, page_id) do update set
    destination_id = excluded.destination_id, live_id = excluded.live_id, stream_url = excluded.stream_url,
    permalink = null, comment_id = null, created_at = now(), checked_at = now(), ended_at = null,
    error = null, error_at = null, error_kind = null;
  perform fb_private.place(c.id, p_dest, jsonb_build_object(
    'state', 'made', 'error', null, 'reason', null, 'url', null, 'since', now(), 'at', now()));
  perform fb_private.read_cap(c.club_id, p_page, r->'body'->>'id', tok);
  -- The link ended while Facebook was making the video: end it now, or it
  -- stays "LIVE" on Facebook with nothing on it. The camera row is locked so
  -- an end that comes at the same moment waits for this and then sees it.
  if not exists (select 1 from public.live_cameras x
                  where x.id = c.id and public.camera_usable(x) for update) then
    perform fb_private.end_live(c.id);
    return null;
  end if;
  return r->'body'->>'secure_stream_url';
end;
$$;

-- --------------------------------------------------------- this phone

-- Ends a phone video on Facebook, once.
create or replace function fb_private.end_phone_live(p_live text, p_note text)
returns void
language plpgsql
set search_path = fb_private, public
as $$
declare
  o fb_private.phone_lives;
  tok text;
begin
  update fb_private.phone_lives set ended_at = now(), note = left(p_note, 200)
   where live_id = p_live and ended_at is null
  returning * into o;
  if o.live_id is null then
    return;
  end if;
  select token into tok from fb_private.pages where club_id = o.club_id and page_id = o.page_id;
  if tok is not null then
    begin
      perform fb_private.graph('POST', o.live_id, jsonb_build_object('end_live_video', 'true', 'access_token', tok));
    exception when others then
      null; -- Facebook ends it by itself in time
    end;
  end if;
end;
$$;

-- The phone's live video for this match on this page or profile: the one it
-- had, while Facebook still takes it (resumed), else a new one.
-- {url, live_id, resumed}.
create or replace function public.fb_phone_live(p_destination uuid, p_match uuid, p_title text, p_description text)
returns jsonb
language plpgsql security definer
set search_path = public
set statement_timeout = '30s'
as $$
declare
  d live_destinations;
  tok text;
  o fb_private.phone_lives;
  r jsonb;
  st integer;
begin
  select * into d from live_destinations where id = p_destination;
  if d.id is null or not has_club_role(d.club_id, array['owner', 'admin', 'scorer']) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  if not club_has(d.club_id, 'live_stream') then
    raise exception 'Live streaming is a Pro feature. Start the free trial or upgrade to Pro.' using errcode = '42501';
  end if;
  select token into tok from fb_private.pages where club_id = d.club_id and page_id = d.fb_page_id;
  if tok is null then
    raise exception 'The Facebook page isn''t connected. Connect it in More › Facebook live.';
  end if;

  if p_match is not null then
    select * into o from fb_private.phone_lives
     where club_id = d.club_id and match_id = p_match and page_id = d.fb_page_id and ended_at is null
     order by created_at desc
     limit 1;
    if o.live_id is not null then
      r := fb_private.graph('GET', o.live_id, jsonb_build_object('fields', 'status,secure_stream_url', 'access_token', tok));
      st := coalesce((r->>'status')::int, 0);
      if st = 200 and r->'body'->>'status' in ('LIVE', 'LIVE_STOPPED', 'UNPUBLISHED') then
        update fb_private.phone_lives
           set stream_url = coalesce(r->'body'->>'secure_stream_url', stream_url), seen_at = now()
         where live_id = o.live_id;
        return jsonb_build_object('url', coalesce(r->'body'->>'secure_stream_url', o.stream_url),
                                  'live_id', o.live_id, 'resumed', true);
      elsif st not in (200, 400, 404) and o.stream_url is not null then
        -- Facebook out of reach: try the same address.
        return jsonb_build_object('url', o.stream_url, 'live_id', o.live_id, 'resumed', true);
      end if;
      -- Facebook has ended it.
      update fb_private.phone_lives set ended_at = now(), note = 'Facebook had ended it' where live_id = o.live_id;
    end if;
  end if;

  r := fb_private.new_live(d.fb_page_id, tok, p_title, p_description);
  if (r->>'status')::int <> 200 or r->'body'->>'secure_stream_url' is null then
    raise exception 'Facebook said: %', fb_private.error_text(r);
  end if;
  insert into fb_private.phone_lives (live_id, club_id, destination_id, page_id, match_id, user_id, stream_url)
  values (r->'body'->>'id', d.club_id, d.id, d.fb_page_id, p_match, auth.uid(), r->'body'->>'secure_stream_url')
  on conflict (live_id) do nothing;
  return jsonb_build_object('url', r->'body'->>'secure_stream_url', 'live_id', r->'body'->>'id', 'resumed', false);
end;
$$;

-- The phone is sending to this video.
create or replace function public.fb_phone_seen(p_live text)
returns void
language plpgsql security definer
set search_path = public
as $$
declare
  o fb_private.phone_lives;
begin
  select * into o from fb_private.phone_lives where live_id = p_live;
  if o.live_id is null or not has_club_role(o.club_id, array['owner', 'admin', 'scorer']) then
    return;
  end if;
  update fb_private.phone_lives set seen_at = now() where live_id = p_live and ended_at is null;
end;
$$;

-- The scorer ended the live (or the phone couldn't start it): end the video
-- on Facebook now.
create or replace function public.fb_phone_end(p_live text)
returns void
language plpgsql security definer
set search_path = public
set statement_timeout = '15s'
as $$
declare
  o fb_private.phone_lives;
begin
  select * into o from fb_private.phone_lives where live_id = p_live;
  if o.live_id is null then
    return;
  end if;
  if not has_club_role(o.club_id, array['owner', 'admin', 'scorer']) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  perform fb_private.end_phone_live(p_live, 'Ended in the app');
end;
$$;

-- ---------------------------------------------------------- the sweep

-- Ends on Facebook what nothing is sending to any more: videos of links that
-- have ended, and phone videos the phone stopped sending to. A few per run.
create or replace function fb_private.sweep_lives()
returns integer
language plpgsql
set search_path = fb_private, public
set statement_timeout = '50s'
as $$
declare
  x record;
  n integer := 0;
begin
  for x in
    select distinct l.camera_id
      from (select camera_id, created_at from fb_private.lives where live_id is not null and ended_at is null
            union all
            select camera_id, created_at from fb_private.extra_lives where live_id is not null and ended_at is null) l
      join public.live_cameras c on c.id = l.camera_id
     where l.created_at > now() - interval '12 hours'
       and not public.camera_usable(c)
     limit 5
  loop
    perform fb_private.end_live(x.camera_id);
    n := n + 1;
  end loop;
  for x in
    select live_id from fb_private.phone_lives
     where ended_at is null
       and ((seen_at is null and created_at < now() - interval '5 minutes')
            or seen_at < now() - interval '20 minutes')
     order by created_at
     limit 5
  loop
    perform fb_private.end_phone_live(x.live_id, 'Nothing was sent to it for a while');
    n := n + 1;
  end loop;
  return n;
end;
$$;

do $$
begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    create extension if not exists pg_cron with schema pg_catalog;
    perform cron.schedule('end-stale-lives', '* * * * *', 'select fb_private.sweep_lives()');
  end if;
end;
$$;

revoke all on function fb_private.live_target(public.live_cameras, text) from public;
revoke all on function fb_private.extra_target(public.live_cameras, uuid, text) from public;
revoke all on function fb_private.end_phone_live(text, text) from public;
revoke all on function fb_private.sweep_lives() from public;
revoke all on function public.fb_phone_live(uuid, uuid, text, text) from public, anon;
revoke all on function public.fb_phone_seen(text) from public, anon;
revoke all on function public.fb_phone_end(text) from public, anon;
grant execute on function public.fb_phone_live(uuid, uuid, text, text) to authenticated;
grant execute on function public.fb_phone_seen(text) to authenticated;
grant execute on function public.fb_phone_end(text) to authenticated;

notify pgrst, 'reload schema';
