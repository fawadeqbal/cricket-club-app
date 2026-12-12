-- The club's own live page shows the video whenever the studio sends it,
-- whatever Facebook does, and Facebook's request limits are waited out
-- instead of hammered.
--
-- * public_watch: the studio now always sends the club page first and
--   copies it to Facebook (relay/studio/studio.js). It reports the club
--   page's stream as live_cameras.studio.web. The page shows the video
--   while web is sending; an older studio (no web) while output is sending,
--   as before.
-- * Facebook's request limits ((#4) app, (#17) user, (#32) page, (#613)
--   calls, (#80001) page): fb_private.graph notes them in
--   fb_private.config.busy_until, and usage_pct() then says 100 for a
--   while, so the fan and viewer readers stop asking.
-- * The main place's live video is checked at most every 90 s (each check
--   is a call to Facebook), and an answer that says "busy" or "can't reach"
--   keeps the video going instead of starting another one.
-- * Making a live video that Facebook refused as busy is asked again after
--   2 minutes, then 4, 8, then every 15, instead of every 2 minutes. Retry
--   in the app asks straight away. The scorer sees "Facebook is busy ...
--   your website live keeps going" instead of the bare (#4) message.

alter table fb_private.config add column if not exists busy_until timestamptz;
alter table fb_private.lives add column if not exists checked_at timestamptz;
alter table fb_private.lives add column if not exists busy_count integer not null default 0;
alter table fb_private.extra_lives add column if not exists busy_count integer not null default 0;

-- ------------------------------------------------------------ the page

create or replace function public.public_watch(code text)
returns jsonb
language plpgsql stable security definer
set search_path = public, extensions
as $$
declare
  m record;
  c live_cameras;
  v_relay text;
begin
  select x.id, x.is_public into m
    from matches x
   where x.short_id = lower(left(replace(code, '-', ''), 8))
     and (length(code) < 36 or x.id::text = lower(code))
   order by x.created_at
   limit 1;
  if not found or not m.is_public then
    return null;
  end if;
  select url into v_relay from relay_private.config where id = 1 and studio;
  if coalesce(v_relay, '') = '' then
    return null;
  end if;
  select * into c from live_cameras l
   where l.match_id = m.id::text and camera_usable(l)
     and coalesce(l.studio->>'web', l.studio->>'output') = 'sending'
     and (l.studio->>'at')::timestamptz > now() - interval '45 seconds'
   order by l.created_at desc
   limit 1;
  if c.id is null then
    return null;
  end if;
  return jsonb_build_object(
    'whep', rtrim(v_relay, '/') || '/watch_' || left(encode(digest(c.token, 'sha256'), 'hex'), 16) || '/whep',
    'showing', c.studio->>'background');
end;
$$;
revoke all on function public.public_watch(text) from public;
grant execute on function public.public_watch(text) to anon, authenticated;
alter function public.public_watch(text) set statement_timeout = '5s';

-- ------------------------------------------------------- request limits

-- Whether a Graph answer is one of Facebook's request limits.
create or replace function fb_private.is_busy(r jsonb)
returns boolean
language sql immutable
as $$
  select coalesce(r->'body'->'error'->>'code' in ('4', '17', '32', '613', '80001'), false);
$$;

-- How long to wait before asking Facebook for a new live video again after
-- it said busy [n] times in a row: 2, 4, 8, then 15 minutes.
create or replace function fb_private.busy_wait(n integer)
returns interval
language sql immutable
as $$
  select make_interval(mins => least(15, 2 * power(2, greatest(coalesce(n, 1), 1) - 1)::integer));
$$;

-- What the scorer sees for a place Facebook said busy to.
create or replace function fb_private.busy_text(n integer)
returns text
language sql immutable
as $$
  select 'Facebook is busy (too many requests). Trying again in '
         || extract(epoch from fb_private.busy_wait(n))::integer / 60
         || ' min. Your website live keeps going.';
$$;

-- As in 20261216000000_fb_fans.sql, and a request limit is noted for a
-- while (usage_pct says 100 until then).
create or replace function fb_private.graph(p_method text, p_path text, p_params jsonb)
returns jsonb
language plpgsql
set search_path = fb_private, extensions, public
as $$
declare
  base text;
  r extensions.http_response;
  body jsonb;
  app text;
  buc text;
begin
  select graph into base from fb_private.config where id = 1;
  perform extensions.http_set_curlopt('CURLOPT_TIMEOUT_MS', '5000');
  if p_method = 'GET' then
    r := extensions.http_get(base || '/' || p_path || '?' || extensions.urlencode(p_params));
  else
    r := extensions.http_post(base || '/' || p_path, extensions.urlencode(p_params),
                              'application/x-www-form-urlencoded');
  end if;
  begin
    body := r.content::jsonb;
  exception when others then
    body := jsonb_build_object('raw', left(r.content, 300));
  end;
  -- How much of its hourly allowance the app has used, as Facebook says.
  -- Skipped when another call is saving it at the same moment.
  begin
    select max(h.value) filter (where lower(h.field) = 'x-app-usage'),
           max(h.value) filter (where lower(h.field) = 'x-business-use-case-usage')
      into app, buc
      from unnest(r.headers) h;
    if app is not null or buc is not null then
      update fb_private.config set
        usage = coalesce(usage, '{}'::jsonb)
                || (case when app is not null then jsonb_build_object('app', app::jsonb) else '{}'::jsonb end)
                || (case when buc is not null then jsonb_build_object('buc', buc::jsonb) else '{}'::jsonb end),
        usage_at = now()
      where id = (select id from fb_private.config where id = 1 for update skip locked);
    end if;
    if fb_private.is_busy(jsonb_build_object('body', body)) then
      update fb_private.config set busy_until = now() + interval '5 minutes'
       where id = (select id from fb_private.config where id = 1 for update skip locked);
    end if;
  exception when others then
    null;
  end;
  return jsonb_build_object('status', r.status, 'body', body);
end;
$$;

-- As in 20261216000000_fb_fans.sql, and 100 while Facebook said busy lately.
create or replace function fb_private.usage_pct()
returns integer
language plpgsql stable
set search_path = fb_private, public
as $$
declare
  u jsonb;
  pct numeric := 0;
begin
  if exists (select 1 from fb_private.config where id = 1 and busy_until > now()) then
    return 100;
  end if;
  select usage into u from fb_private.config where id = 1 and usage_at > now() - interval '15 minutes';
  if u is null then
    return 0;
  end if;
  if jsonb_typeof(u->'app') = 'object' then
    select greatest(pct, coalesce(max(v::numeric), 0)) into pct
      from jsonb_each_text(u->'app') as e(k, v)
     where k in ('call_count', 'total_time', 'total_cputime') and v ~ '^[0-9.]+$';
  end if;
  if jsonb_typeof(u->'buc') = 'object' then
    select greatest(pct, coalesce(max((x->>k)::numeric), 0)) into pct
      from jsonb_each(u->'buc') as b(page, arr),
           jsonb_array_elements(case when jsonb_typeof(arr) = 'array' then arr else '[]'::jsonb end) as x,
           unnest(array['call_count', 'total_time', 'total_cputime']) as k
     where x->>k ~ '^[0-9.]+$';
  end if;
  return round(pct)::integer;
exception when others then
  return 0;
end;
$$;

-- ------------------------------------------------------- the main video

-- As in 20261229000000_lives_kept.sql, checked at most every 90 s, kept
-- through a busy or unreachable Facebook, and longer waits after "busy".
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
  st integer;
  n integer;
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
    -- Asked at most every 90 s: each check is a call to Facebook.
    if l.checked_at > now() - interval '90 seconds' and l.stream_url is not null then
      return l.stream_url;
    end if;
    r := fb_private.graph('GET', l.live_id, jsonb_build_object('fields', 'status,secure_stream_url', 'access_token', tok));
    st := coalesce((r->>'status')::int, 0);
    if st = 200
       and r->'body'->>'status' in ('LIVE', 'LIVE_STOPPED', 'UNPUBLISHED', 'SCHEDULED_LIVE', 'SCHEDULED_UNPUBLISHED') then
      update fb_private.lives
         set checked_at = now(), stream_url = coalesce(r->'body'->>'secure_stream_url', stream_url)
       where camera_id = c.id;
      return coalesce(r->'body'->>'secure_stream_url', l.stream_url);
    end if;
    if fb_private.is_busy(r) or (st <> 200 and st not in (400, 404)) then
      -- Facebook busy or out of reach: keep sending where we were.
      return l.stream_url;
    end if;
    -- Facebook ended it (the camera was away too long): start another.
  end if;
  -- Facebook said no a moment ago: don't spend another call on it yet.
  if l.error_at is not null and l.error_at > now() - (case
       when l.error ~ '^\(#(4|17|32|613|80001)\)' then fb_private.busy_wait(l.busy_count)
       else interval '30 seconds' end) then
    return null;
  end if;
  r := fb_private.new_live(p_page, tok, c.title, fb_private.post_text(c));
  v := fb_private.live_verdict(r);
  perform fb_private.record_check(c.club_id, p_page, v);
  if (r->>'status')::int <> 200 or r->'body'->>'secure_stream_url' is null then
    err := fb_private.error_text(r);
    if fb_private.is_busy(r) and err !~ '^\(#' then
      err := '(#' || (r->'body'->'error'->>'code') || ') ' || err;
    end if;
    perform fb_private.note(c.id, err);
    n := 0;
    if fb_private.is_busy(r) then
      update fb_private.lives set busy_count = busy_count + 1 where camera_id = c.id returning busy_count into n;
    else
      update fb_private.lives set busy_count = 0 where camera_id = c.id;
    end if;
    perform fb_private.place(c.id, c.destination_id, jsonb_build_object(
      'state', 'failed', 'error', left(case when n > 0 then fb_private.busy_text(n) else err end, 200),
      'reason', v->>'reason', 'at', now()));
    return null;
  end if;
  insert into fb_private.lives (camera_id, page_id, live_id, stream_url, created_at, ended_at, error, error_at,
                                permalink, comment_id, checked_at, busy_count)
  values (c.id, p_page, r->'body'->>'id', r->'body'->>'secure_stream_url', now(), null, null, null, null, null,
          now(), 0)
  on conflict (camera_id) do update set
    page_id = excluded.page_id, live_id = excluded.live_id, stream_url = excluded.stream_url,
    created_at = now(), ended_at = null, error = null, error_at = null, permalink = null, comment_id = null,
    checked_at = now(), busy_count = 0;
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

-- ------------------------------------------------------ the other places

-- As in 20261229000000_lives_kept.sql, kept through a busy Facebook, and
-- longer waits after "busy".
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
  n integer;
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
    if fb_private.is_busy(r) or (st <> 200 and st not in (400, 404)) then
      -- Facebook busy or out of reach: keep sending where we were.
      return l.stream_url;
    end if;
    -- Facebook ended it: start another.
  end if;
  -- Facebook said no a while ago: wait before asking again, longer when the
  -- page or profile can't go live at all yet (Retry asks straight away).
  if l.error_at is not null and l.error_at > now() - (case
       when l.error_kind = 'eligibility' then interval '10 minutes'
       when l.error ~ '^\(#(4|17|32|613|80001)\)' then fb_private.busy_wait(l.busy_count)
       else interval '30 seconds' end) then
    return null;
  end if;
  r := fb_private.new_live(p_page, tok, c.title, fb_private.post_text(c));
  v := fb_private.live_verdict(r);
  perform fb_private.record_check(c.club_id, p_page, v);
  if (r->>'status')::int <> 200 or r->'body'->>'secure_stream_url' is null then
    err := fb_private.error_text(r);
    if fb_private.is_busy(r) and err !~ '^\(#' then
      err := '(#' || (r->'body'->'error'->>'code') || ') ' || err;
    end if;
    perform fb_private.extra_note(c.id, p_dest, p_page, err,
      case when v->>'ok' = 'false' then 'eligibility' end);
    n := 0;
    if fb_private.is_busy(r) then
      update fb_private.extra_lives set busy_count = busy_count + 1
       where camera_id = c.id and page_id = p_page returning busy_count into n;
      perform fb_private.place(c.id, p_dest, jsonb_build_object('error', left(fb_private.busy_text(n), 200)));
    else
      update fb_private.extra_lives set busy_count = 0 where camera_id = c.id and page_id = p_page;
    end if;
    if v->>'reason' is not null then
      perform fb_private.place(c.id, p_dest, jsonb_build_object('reason', v->>'reason'));
    end if;
    return null;
  end if;
  insert into fb_private.extra_lives (camera_id, destination_id, page_id, live_id, stream_url, permalink, comment_id,
                                      created_at, checked_at, ended_at, error, error_at, error_kind, busy_count)
  values (c.id, p_dest, p_page, r->'body'->>'id', r->'body'->>'secure_stream_url', null, null,
          now(), now(), null, null, null, null, 0)
  on conflict (camera_id, page_id) do update set
    destination_id = excluded.destination_id, live_id = excluded.live_id, stream_url = excluded.stream_url,
    permalink = null, comment_id = null, created_at = now(), checked_at = now(), ended_at = null,
    error = null, error_at = null, error_kind = null, busy_count = 0;
  perform fb_private.place(c.id, p_dest, jsonb_build_object(
    'state', 'made', 'error', null, 'reason', null, 'url', null, 'since', now(), 'at', now()));
  perform fb_private.read_cap(c.club_id, p_page, r->'body'->>'id', tok);
  if not exists (select 1 from public.live_cameras x
                  where x.id = c.id and public.camera_usable(x) for update) then
    perform fb_private.end_live(c.id);
    return null;
  end if;
  return r->'body'->>'secure_stream_url';
end;
$$;

revoke all on function fb_private.is_busy(jsonb) from public;
revoke all on function fb_private.busy_wait(integer) from public;
revoke all on function fb_private.busy_text(integer) from public;
revoke all on function fb_private.graph(text, text, jsonb) from public;
revoke all on function fb_private.usage_pct() from public;
revoke all on function fb_private.live_target(public.live_cameras, text) from public;
revoke all on function fb_private.extra_target(public.live_cameras, uuid, text) from public;

notify pgrst, 'reload schema';
