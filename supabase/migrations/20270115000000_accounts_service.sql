-- Live streaming split, stage 2: Facebook calls leave the database.
--
-- Until now the database called Facebook itself (fb_private.graph over the
-- http extension) in the middle of the relay's and the studio's requests:
-- making a live video, checking it, ending it, reading viewers and comments,
-- posting the first comment. A slow Facebook made those requests slow.
--
-- Now the background calls go through fb_private.call(), which puts them in
-- a queue (fb_private.jobs) while the accounts service on the relay server
-- is running. The service takes jobs with accounts_claim(), adds the page's
-- token, calls Facebook and hands the answer back with accounts_done(). The
-- database then finishes the step in a small handler (fb_private.after_*),
-- so each step's logic is written once, whoever made the call.
--
-- While the service isn't running (not deployed yet, or down for more than
-- 30 s), fb_private.call() makes the call at once, as before, and runs the
-- same handler straight away. So this changes nothing until the service is
-- up, and a service that stops never strands a live.
--
-- The calls a person waits on in the app (fan_act, fan_live_url,
-- fb_check_live, fb_phone_live, connecting a page) still go straight to
-- Facebook for now.

alter table relay_private.config add column if not exists accounts_seen_at timestamptz;

create table if not exists fb_private.jobs (
  id bigserial primary key,
  key text,
  club_id uuid not null,
  page_id text not null,
  method text not null check (method in ('GET', 'POST')),
  path text not null,
  params jsonb not null default '{}'::jsonb,
  after text check (after ~ '^[a-z_]+$'),
  ctx jsonb not null default '{}'::jsonb,
  state text not null default 'queued' check (state in ('queued', 'running', 'done')),
  attempts integer not null default 0,
  created_at timestamptz not null default now(),
  claimed_at timestamptz,
  done_at timestamptz,
  status integer,
  body jsonb,
  note text
);
-- One open job per key, so a step asked for on every relay poll is queued once.
create unique index if not exists jobs_key_open on fb_private.jobs (key) where state <> 'done' and key is not null;
create index if not exists jobs_open on fb_private.jobs (id) where state <> 'done';
create index if not exists jobs_done_at on fb_private.jobs (done_at) where state = 'done';
alter table fb_private.jobs enable row level security;
revoke all on fb_private.jobs from public, anon, authenticated;

-- ------------------------------------------------------------ the transport

create or replace function fb_private.accounts_on()
returns boolean
language sql
stable
set search_path to ''
as $$
  select coalesce((select accounts_seen_at > now() - interval '30 seconds'
                     from relay_private.config where id = 1), false);
$$;

-- Facebook's usage headers and "busy" answers, wherever the call was made.
create or replace function fb_private.note_usage(p_app jsonb, p_buc jsonb, p_body jsonb)
returns void
language plpgsql
set search_path to 'fb_private', 'public'
as $$
begin
  if p_app is not null or p_buc is not null then
    update fb_private.config set
      usage = coalesce(usage, '{}'::jsonb)
              || (case when p_app is not null then jsonb_build_object('app', p_app) else '{}'::jsonb end)
              || (case when p_buc is not null then jsonb_build_object('buc', p_buc) else '{}'::jsonb end),
      usage_at = now()
    where id = (select id from fb_private.config where id = 1 for update skip locked);
  end if;
  if fb_private.is_busy(jsonb_build_object('body', p_body)) then
    update fb_private.config set busy_until = now() + interval '5 minutes'
     where id = (select id from fb_private.config where id = 1 for update skip locked);
  end if;
exception when others then
  null;
end;
$$;

create or replace function fb_private.run_after(p_after text, p_ctx jsonb, p_r jsonb)
returns void
language plpgsql
set search_path to 'fb_private', 'public'
as $$
begin
  if p_after is null then
    return;
  end if;
  if p_after !~ '^[a-z_]+$' then
    raise exception 'bad handler %', p_after;
  end if;
  execute format('select fb_private.%I($1, $2)', 'after_' || p_after) using p_ctx, p_r;
end;
$$;

-- One call to Facebook for a club's page. Queued for the accounts service
-- when it's running; otherwise made now. Either way p_after, if given,
-- finishes the step with Facebook's answer ({status, body}).
create or replace function fb_private.call(p_club uuid, p_page text, p_method text, p_path text, p_params jsonb,
                                           p_after text default null, p_ctx jsonb default '{}'::jsonb,
                                           p_key text default null)
returns void
language plpgsql
set search_path to 'fb_private', 'public'
as $$
declare
  tok text;
  r jsonb;
begin
  if fb_private.accounts_on() then
    insert into fb_private.jobs (key, club_id, page_id, method, path, params, after, ctx)
    values (p_key, p_club, p_page, p_method, p_path, coalesce(p_params, '{}'::jsonb), p_after, coalesce(p_ctx, '{}'::jsonb))
    on conflict (key) where state <> 'done' and key is not null do nothing;
    return;
  end if;
  select token into tok from fb_private.pages where club_id = p_club and page_id = p_page;
  if tok is null then
    r := jsonb_build_object('status', 400, 'body', jsonb_build_object('error', jsonb_build_object(
           'code', 190, 'message', 'The Facebook page isn''t connected any more.')));
  else
    begin
      r := fb_private.graph(p_method, p_path, coalesce(p_params, '{}'::jsonb) || jsonb_build_object('access_token', tok));
    exception when others then
      r := jsonb_build_object('status', 0, 'body', jsonb_build_object('error', jsonb_build_object(
             'message', 'Facebook didn''t answer: ' || left(sqlerrm, 120))));
    end;
  end if;
  perform fb_private.run_after(p_after, p_ctx, r);
end;
$$;

-- A job's answer: stored, then its handler run. A handler that fails is
-- noted on the job and never undoes the answer.
create or replace function fb_private.finish(p_id bigint, p_status integer, p_body jsonb)
returns void
language plpgsql
set search_path to 'fb_private', 'public'
as $$
declare
  j fb_private.jobs;
begin
  update fb_private.jobs
     set state = 'done', status = p_status, body = p_body, done_at = now()
   where id = p_id and state = 'running'
  returning * into j;
  if j.id is null then
    return;
  end if;
  begin
    perform fb_private.run_after(j.after, j.ctx, jsonb_build_object('status', p_status, 'body', p_body));
  exception when others then
    update fb_private.jobs set note = left(sqlerrm, 300) where id = j.id;
  end;
end;
$$;

-- For the accounts service: up to p_max jobs, each with the page's token.
create or replace function public.accounts_claim(p_secret text, p_max integer default 10)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
set statement_timeout to '15s'
as $$
declare
  base text;
  out jsonb := '[]'::jsonb;
  j record;
begin
  if not relay_private.secret_ok(p_secret) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  update relay_private.config set accounts_seen_at = now() where id = 1;
  select graph into base from fb_private.config where id = 1;

  -- Given up on: tried three times with no answer.
  for j in select id from fb_private.jobs
            where state = 'running' and claimed_at < now() - interval '60 seconds' and attempts >= 3
            limit 20 loop
    perform fb_private.finish(j.id, 0, jsonb_build_object('error', jsonb_build_object('message', 'Facebook didn''t answer')));
  end loop;
  delete from fb_private.jobs where id in (
    select id from fb_private.jobs where state = 'done' and done_at < now() - interval '1 day' limit 200);

  for j in
    with picked as (
      select id from fb_private.jobs
       where state = 'queued' or (state = 'running' and claimed_at < now() - interval '60 seconds')
       order by id
       limit least(greatest(coalesce(p_max, 10), 1), 50)
       for update skip locked
    )
    update fb_private.jobs x set state = 'running', claimed_at = now(), attempts = x.attempts + 1
      from picked where x.id = picked.id
    returning x.id, x.club_id, x.page_id, x.method, x.path, x.params
  loop
    if not exists (select 1 from fb_private.pages p where p.club_id = j.club_id and p.page_id = j.page_id) then
      perform fb_private.finish(j.id, 400, jsonb_build_object('error', jsonb_build_object(
        'code', 190, 'message', 'The Facebook page isn''t connected any more.')));
      continue;
    end if;
    out := out || jsonb_build_array(jsonb_build_object(
      'id', j.id, 'method', j.method, 'path', j.path,
      'params', j.params || jsonb_build_object('access_token',
                 (select token from fb_private.pages p where p.club_id = j.club_id and p.page_id = j.page_id))));
  end loop;
  return jsonb_build_object('graph', base, 'jobs', out);
end;
$$;

-- For the accounts service: Facebook's answer to one job, and the usage
-- headers it came with.
create or replace function public.accounts_done(p_secret text, p_id bigint, p_status integer, p_body jsonb,
                                                p_usage jsonb default null)
returns void
language plpgsql
security definer
set search_path to 'public'
set statement_timeout to '15s'
as $$
begin
  if not relay_private.secret_ok(p_secret) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  update relay_private.config set accounts_seen_at = now() where id = 1;
  perform fb_private.note_usage(p_usage->'app', p_usage->'buc', p_body);
  perform fb_private.finish(p_id, p_status, p_body);
end;
$$;

revoke all on function public.accounts_claim(text, integer) from public, anon, authenticated;
revoke all on function public.accounts_done(text, bigint, integer, jsonb, jsonb) from public, anon, authenticated;
grant execute on function public.accounts_claim(text, integer) to service_role;
grant execute on function public.accounts_done(text, bigint, integer, jsonb, jsonb) to service_role;

-- --------------------------------------------------------- making a video

-- What a new live video is asked for with, as new_live built it.
create or replace function fb_private.live_params(p_club uuid, p_page text, p_title text, p_description text)
returns jsonb
language plpgsql
stable
set search_path to 'fb_private', 'public'
as $$
declare
  k text;
  aud text;
  params jsonb;
begin
  select p.kind, coalesce(d.audience, 'public') into k, aud
    from fb_private.pages p
    left join live_destinations d on d.club_id = p.club_id and d.fb_page_id = p.page_id
   where p.club_id = p_club and p.page_id = p_page
   limit 1;
  aud := coalesce(aud, 'public');
  params := jsonb_build_object(
    'status', 'LIVE_NOW',
    'title', left(coalesce(nullif(p_title, ''), 'Cricket live'), 250),
    'description', left(coalesce(p_description, ''), 1000));
  if k = 'profile' then
    params := params || jsonb_build_object('privacy', fb_private.profile_privacy(aud));
  elsif aud = 'only_me' then
    params := params || jsonb_build_object('status', 'UNPUBLISHED');
  end if;
  return params;
end;
$$;

create or replace function fb_private.profile_privacy(p_aud text)
returns text
language sql
immutable
set search_path to ''
as $$
  select case p_aud
    when 'friends' then '{"value":"ALL_FRIENDS"}'
    when 'only_me' then '{"value":"SELF"}'
    else '{"value":"EVERYONE"}' end;
$$;

-- After a new video: kept on the camera (main place) or in extra_lives.
-- ctx: camera, page, dest, main.
create or replace function fb_private.after_live_made(p_ctx jsonb, r jsonb)
returns void
language plpgsql
set search_path to 'fb_private', 'public'
as $$
declare
  c public.live_cameras;
  v jsonb;
  err text;
  n integer := 0;
  pg text := p_ctx->>'page';
  dest uuid := (p_ctx->>'dest')::uuid;
  main boolean := coalesce((p_ctx->>'main')::boolean, true);
  vid text := r->'body'->>'id';
  k text;
  aud text;
begin
  select * into c from public.live_cameras where id = (p_ctx->>'camera')::uuid;
  if c.id is null then
    return;
  end if;
  v := fb_private.live_verdict(r);
  perform fb_private.record_check(c.club_id, pg, v);
  if coalesce((r->>'status')::int, 0) <> 200 or r->'body'->>'secure_stream_url' is null then
    err := fb_private.error_text(r);
    if fb_private.is_busy(r) and err !~ '^\(#' then
      err := '(#' || (r->'body'->'error'->>'code') || ') ' || err;
    end if;
    if main then
      perform fb_private.note(c.id, err);
      if fb_private.is_busy(r) then
        update fb_private.lives set busy_count = busy_count + 1 where camera_id = c.id returning busy_count into n;
      else
        update fb_private.lives set busy_count = 0 where camera_id = c.id;
      end if;
      perform fb_private.place(c.id, dest, jsonb_build_object(
        'state', 'failed', 'error', left(case when n > 0 then fb_private.busy_text(n) else err end, 200),
        'reason', v->>'reason', 'at', now()));
    else
      perform fb_private.extra_note(c.id, dest, pg, err, case when v->>'ok' = 'false' then 'eligibility' end);
      if fb_private.is_busy(r) then
        update fb_private.extra_lives set busy_count = busy_count + 1
         where camera_id = c.id and page_id = pg returning busy_count into n;
        perform fb_private.place(c.id, dest, jsonb_build_object('error', left(fb_private.busy_text(n), 200)));
      else
        update fb_private.extra_lives set busy_count = 0 where camera_id = c.id and page_id = pg;
      end if;
      if v->>'reason' is not null then
        perform fb_private.place(c.id, dest, jsonb_build_object('reason', v->>'reason'));
      end if;
    end if;
    return;
  end if;

  if main then
    insert into fb_private.lives (camera_id, page_id, live_id, stream_url, created_at, ended_at, error, error_at,
                                  permalink, comment_id, checked_at, busy_count)
    values (c.id, pg, vid, r->'body'->>'secure_stream_url', now(), null, null, null, null, null, now(), 0)
    on conflict (camera_id) do update set
      page_id = excluded.page_id, live_id = excluded.live_id, stream_url = excluded.stream_url,
      created_at = now(), ended_at = null, error = null, error_at = null, permalink = null, comment_id = null,
      checked_at = now(), busy_count = 0;
  else
    insert into fb_private.extra_lives (camera_id, destination_id, page_id, live_id, stream_url, permalink, comment_id,
                                        created_at, checked_at, ended_at, error, error_at, error_kind, busy_count)
    values (c.id, dest, pg, vid, r->'body'->>'secure_stream_url', null, null, now(), now(), null, null, null, null, 0)
    on conflict (camera_id, page_id) do update set
      destination_id = excluded.destination_id, live_id = excluded.live_id, stream_url = excluded.stream_url,
      permalink = null, comment_id = null, created_at = now(), checked_at = now(), ended_at = null,
      error = null, error_at = null, error_kind = null, busy_count = 0;
  end if;
  perform fb_private.place(c.id, dest, jsonb_build_object(
    'state', 'made', 'error', null, 'reason', null, 'url', null, 'since', now(), 'at', now()));

  select p.kind, coalesce(d.audience, 'public') into k, aud
    from fb_private.pages p
    left join live_destinations d on d.club_id = p.club_id and d.fb_page_id = p.page_id
   where p.club_id = c.club_id and p.page_id = pg
   limit 1;
  if k = 'profile' then
    -- If this fails the live still runs (as Only me), so don't wait for it.
    perform fb_private.call(c.club_id, pg, 'POST', vid,
      jsonb_build_object('privacy', fb_private.profile_privacy(aud)), null, '{}'::jsonb, 'privacy:' || vid);
    if aud = 'public' then
      perform fb_private.call(c.club_id, pg, 'GET', vid, jsonb_build_object('fields', 'video{privacy}'),
        'cap', jsonb_build_object('club', c.club_id, 'page', pg), 'cap:' || vid);
    end if;
  end if;

  -- The link ended while Facebook was making the video: end it now, or it
  -- stays "LIVE" on Facebook with nothing on it.
  if not exists (select 1 from public.live_cameras x
                  where x.id = c.id and public.camera_usable(x) for update) then
    perform fb_private.end_live(c.id);
  end if;
end;
$$;

-- What a profile's video can really be seen by (Facebook can cap it).
create or replace function fb_private.after_cap(p_ctx jsonb, r jsonb)
returns void
language plpgsql
set search_path to 'fb_private', 'public'
as $$
declare
  v text;
begin
  if coalesce((r->>'status')::int, 0) <> 200 then
    return;
  end if;
  v := case r->'body'->'video'->'privacy'->>'value'
         when 'ALL_FRIENDS' then 'friends'
         when 'FRIENDS_OF_FRIENDS' then 'friends'
         when 'SELF' then 'only_me'
         when 'EVERYONE' then ''
       end;
  if v is not null then
    update public.live_destinations set cap = nullif(v, '')
     where club_id = (p_ctx->>'club')::uuid and fb_page_id = p_ctx->>'page';
  end if;
end;
$$;

-- After checking a video still takes the stream. ctx: camera, page, live_id, main.
create or replace function fb_private.after_live_status(p_ctx jsonb, r jsonb)
returns void
language plpgsql
set search_path to 'fb_private', 'public'
as $$
declare
  st integer := coalesce((r->>'status')::int, 0);
  cam uuid := (p_ctx->>'camera')::uuid;
  pg text := p_ctx->>'page';
  vid text := p_ctx->>'live_id';
  main boolean := coalesce((p_ctx->>'main')::boolean, true);
  ok boolean := st = 200 and r->'body'->>'status' in
                ('LIVE', 'LIVE_STOPPED', 'UNPUBLISHED', 'SCHEDULED_LIVE', 'SCHEDULED_UNPUBLISHED');
  gone boolean := not ok and not fb_private.is_busy(r) and st in (200, 400, 404);
begin
  if main then
    update fb_private.lives
       set checked_at = now(),
           stream_url = case when ok then coalesce(r->'body'->>'secure_stream_url', stream_url) else stream_url end,
           ended_at = case when gone then now() else ended_at end
     where camera_id = cam and live_id = vid and ended_at is null;
  else
    update fb_private.extra_lives
       set checked_at = now(),
           stream_url = case when ok then coalesce(r->'body'->>'secure_stream_url', stream_url) else stream_url end,
           ended_at = case when gone then now() else ended_at end
     where camera_id = cam and page_id = pg and live_id = vid and ended_at is null;
  end if;
end;
$$;

-- The camera's main place: the stream address to send to, or null while
-- there's none yet. Checked with Facebook at most every 90 s.
create or replace function fb_private.live_target(c public.live_cameras, p_page text)
returns text
language plpgsql
set search_path to 'fb_private', 'public'
as $$
declare
  l fb_private.lives;
  err text;
begin
  if not exists (select 1 from fb_private.pages where club_id = c.club_id and page_id = p_page) then
    err := 'The Facebook page isn''t connected any more. Connect it again in More › Facebook live.';
    perform fb_private.note(c.id, err);
    perform fb_private.place(c.id, c.destination_id, jsonb_build_object('state', 'failed', 'error', err, 'at', now()));
    return null;
  end if;
  select * into l from fb_private.lives where camera_id = c.id;
  if l.live_id is not null and l.ended_at is null and l.page_id = p_page then
    if l.checked_at > now() - interval '90 seconds' and l.stream_url is not null then
      return l.stream_url;
    end if;
    perform fb_private.call(c.club_id, p_page, 'GET', l.live_id,
      jsonb_build_object('fields', 'status,secure_stream_url'), 'live_status',
      jsonb_build_object('camera', c.id, 'page', p_page, 'live_id', l.live_id, 'main', true),
      'status:' || c.id);
    select * into l from fb_private.lives where camera_id = c.id;
    if l.ended_at is null then
      -- Still taking it, or not checked yet: keep sending where we were.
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
  perform fb_private.call(c.club_id, p_page, 'POST', p_page || '/live_videos',
    fb_private.live_params(c.club_id, p_page, c.title, fb_private.post_text(c)), 'live_made',
    jsonb_build_object('camera', c.id, 'page', p_page, 'dest', c.destination_id, 'main', true),
    'make:' || c.id);
  select * into l from fb_private.lives where camera_id = c.id;
  if l.live_id is not null and l.ended_at is null and l.page_id = p_page then
    return l.stream_url;
  end if;
  return null; -- on its way: the next poll picks it up
end;
$$;

-- Another place of the camera, as live_target.
create or replace function fb_private.extra_target(c public.live_cameras, p_dest uuid, p_page text)
returns text
language plpgsql
set search_path to 'fb_private', 'public'
as $$
declare
  l fb_private.extra_lives;
begin
  if not exists (select 1 from fb_private.pages where club_id = c.club_id and page_id = p_page) then
    perform fb_private.extra_note(c.id, p_dest, p_page,
      'This page isn''t connected any more. Connect it again in More › Facebook live.');
    return null;
  end if;
  select * into l from fb_private.extra_lives where camera_id = c.id and page_id = p_page;
  if l.live_id is not null and l.ended_at is null then
    if l.checked_at > now() - interval '90 seconds' then
      return l.stream_url;
    end if;
    perform fb_private.call(c.club_id, p_page, 'GET', l.live_id,
      jsonb_build_object('fields', 'status,secure_stream_url'), 'live_status',
      jsonb_build_object('camera', c.id, 'page', p_page, 'live_id', l.live_id, 'main', false),
      'status:' || c.id || ':' || p_page);
    select * into l from fb_private.extra_lives where camera_id = c.id and page_id = p_page;
    if l.ended_at is null then
      return l.stream_url;
    end if;
  end if;
  if l.error_at is not null and l.error_at > now() - (case
       when l.error_kind = 'eligibility' then interval '10 minutes'
       when l.error ~ '^\(#(4|17|32|613|80001)\)' then fb_private.busy_wait(l.busy_count)
       else interval '30 seconds' end) then
    return null;
  end if;
  perform fb_private.call(c.club_id, p_page, 'POST', p_page || '/live_videos',
    fb_private.live_params(c.club_id, p_page, c.title, fb_private.post_text(c)), 'live_made',
    jsonb_build_object('camera', c.id, 'page', p_page, 'dest', p_dest, 'main', false),
    'make:' || c.id || ':' || p_page);
  select * into l from fb_private.extra_lives where camera_id = c.id and page_id = p_page;
  if l.live_id is not null and l.ended_at is null then
    return l.stream_url;
  end if;
  return null;
end;
$$;

-- ------------------------------------------------------------- ending

create or replace function fb_private.end_live(p_camera uuid)
returns void
language plpgsql
set search_path to 'fb_private', 'public'
as $$
declare
  l fb_private.lives;
  e fb_private.extra_lives;
  c public.live_cameras;
begin
  select * into c from live_cameras where id = p_camera;
  for e in select * from fb_private.extra_lives where camera_id = p_camera and live_id is not null and ended_at is null loop
    update fb_private.extra_lives set ended_at = now() where camera_id = p_camera and page_id = e.page_id;
    perform fb_private.place(p_camera, e.destination_id, jsonb_build_object('ended', now()));
    begin
      perform fb_private.call(c.club_id, e.page_id, 'POST', e.live_id,
        jsonb_build_object('end_live_video', 'true'), null, '{}'::jsonb, 'end:' || e.live_id);
    exception when others then
      null;
    end;
  end loop;
  select * into l from fb_private.lives where camera_id = p_camera;
  if l.live_id is null or l.ended_at is not null then
    return;
  end if;
  update fb_private.lives set ended_at = now() where camera_id = p_camera;
  perform fb_private.place(p_camera, c.destination_id, jsonb_build_object('ended', now()));
  perform fb_private.call(c.club_id, l.page_id, 'POST', l.live_id,
    jsonb_build_object('end_live_video', 'true'), null, '{}'::jsonb, 'end:' || l.live_id);
exception when others then
  null; -- Facebook ends it by itself a few minutes after the video stops
end;
$$;

create or replace function fb_private.end_phone_live(p_live text, p_note text)
returns void
language plpgsql
set search_path to 'fb_private', 'public'
as $$
declare
  o fb_private.phone_lives;
begin
  update fb_private.phone_lives set ended_at = now(), note = left(p_note, 200)
   where live_id = p_live and ended_at is null
  returning * into o;
  if o.live_id is null then
    return;
  end if;
  begin
    perform fb_private.call(o.club_id, o.page_id, 'POST', o.live_id,
      jsonb_build_object('end_live_video', 'true'), null, '{}'::jsonb, 'end:' || o.live_id);
  exception when others then
    null; -- Facebook ends it by itself in time
  end;
end;
$$;

-- ------------------------------------------------------- on air: link, post

-- ctx: camera, page, dest, main.
create or replace function fb_private.after_permalink(p_ctx jsonb, r jsonb)
returns void
language plpgsql
set search_path to 'fb_private', 'public'
as $$
declare
  url text := r->'body'->>'permalink_url';
  cam uuid := (p_ctx->>'camera')::uuid;
begin
  if coalesce(url, '') = '' then
    return;
  end if;
  if url !~ '^https://' then
    url := 'https://www.facebook.com' || case when left(url, 1) = '/' then '' else '/' end || url;
  end if;
  if coalesce((p_ctx->>'main')::boolean, true) then
    update fb_private.lives set permalink = url where camera_id = cam;
  else
    update fb_private.extra_lives set permalink = url where camera_id = cam and page_id = p_ctx->>'page';
  end if;
  perform fb_private.place(cam, (p_ctx->>'dest')::uuid, jsonb_build_object('url', url));
end;
$$;

-- ctx: camera, page, main, message.
create or replace function fb_private.after_first_comment(p_ctx jsonb, r jsonb)
returns void
language plpgsql
set search_path to 'fb_private', 'public'
as $$
declare
  cid text := r->'body'->>'id';
  cam uuid := (p_ctx->>'camera')::uuid;
  main boolean := coalesce((p_ctx->>'main')::boolean, true);
  club_name text;
begin
  -- '-': tried, and Facebook didn't take it; not asked again.
  if main then
    update fb_private.lives set comment_id = coalesce(cid, '-') where camera_id = cam;
  else
    update fb_private.extra_lives set comment_id = coalesce(cid, '-') where camera_id = cam and page_id = p_ctx->>'page';
  end if;
  if cid is not null then
    select k.name into club_name from public.live_cameras c join public.clubs k on k.id = c.club_id where c.id = cam;
    insert into fb_private.live_comments (camera_id, id, name, message, at, mine, page_id)
    values (cam, cid, left(coalesce(club_name, ''), 80), left(p_ctx->>'message', 500), now(), true,
            case when main then null else p_ctx->>'page' end)
    on conflict (camera_id, id) do nothing;
  end if;
end;
$$;

create or replace function fb_private.on_air(p_camera uuid)
returns void
language plpgsql
set search_path to 'fb_private', 'public'
as $$
declare
  c public.live_cameras;
  x record;
  k text;
  msg text;
begin
  select * into c from public.live_cameras where id = p_camera;
  if c.id is null then
    return;
  end if;
  msg := left(trim(coalesce(c.post->>'comment', '')), 1000);
  for x in
    select true as main, l.page_id, l.live_id, l.permalink, l.comment_id, c.destination_id as dest
      from fb_private.lives l
     where l.camera_id = p_camera and l.live_id is not null and l.ended_at is null
    union all
    select false, e.page_id, e.live_id, e.permalink, e.comment_id, e.destination_id
      from fb_private.extra_lives e
     where e.camera_id = p_camera and e.live_id is not null and e.ended_at is null
  loop
    select kind into k from fb_private.pages where club_id = c.club_id and page_id = x.page_id;
    continue when not found;
    if x.permalink is null then
      perform fb_private.call(c.club_id, x.page_id, 'GET', x.live_id, jsonb_build_object('fields', 'permalink_url'),
        'permalink', jsonb_build_object('camera', c.id, 'page', x.page_id, 'dest', x.dest, 'main', x.main),
        'link:' || x.live_id);
    end if;
    if msg <> '' and x.comment_id is null and k = 'page' then
      perform fb_private.call(c.club_id, x.page_id, 'POST', x.live_id || '/comments', jsonb_build_object('message', msg),
        'first_comment', jsonb_build_object('camera', c.id, 'page', x.page_id, 'main', x.main, 'message', msg),
        'first:' || x.live_id);
    end if;
  end loop;
exception when others then
  null; -- the live goes on without them
end;
$$;

-- ------------------------------------------------- viewers and comments

-- The camera's fans summary from what's stored. p_main is Facebook's answer
-- for the main place when one just came in.
create or replace function fb_private.fans_compute(p_camera uuid, p_main jsonb default null)
returns jsonb
language plpgsql
set search_path to 'fb_private', 'public'
as $$
declare
  c public.live_cameras;
  f jsonb;
  p jsonb;
  b jsonb := p_main;
  n_opts integer;
  p_since timestamptz;
  p_until timestamptz;
  counts jsonb;
  votes integer;
  viewers integer;
  reactions integer;
  ncomments integer;
  all_viewers integer;
begin
  select * into c from public.live_cameras where id = p_camera;
  if c.id is null then
    return null;
  end if;
  f := coalesce(c.fans, '{}'::jsonb);
  p := c.overlay->'poll';
  if b is not null then
    viewers := case when b->>'live_views' ~ '^[0-9]+$' then (b->>'live_views')::int end;
    reactions := (b->'reactions'->'summary'->>'total_count')::int;
    ncomments := coalesce((b->'comments'->'summary'->>'total_count')::int,
                          (select count(*)::int from fb_private.live_comments where camera_id = c.id and page_id is null));
  else
    viewers := case when f->>'viewers' ~ '^[0-9]+$' then (f->>'viewers')::int end;
    reactions := case when f->>'reactions' ~ '^[0-9]+$' then (f->>'reactions')::int end;
    ncomments := case when f->>'comments' ~ '^[0-9]+$' then (f->>'comments')::int end;
  end if;
  select sum((v->>'viewers')::int)::int into all_viewers
    from jsonb_each(coalesce(c.lives, '{}'::jsonb)) as e(k, v)
   where jsonb_typeof(v) = 'object' and v->>'viewers' ~ '^[0-9]+$' and not v ? 'ended';

  -- Votes for the poll on the strip, from every place (replies don't vote).
  if jsonb_typeof(p) = 'object' and jsonb_typeof(p->'options') = 'array' and p->>'since' ~ '^[0-9]+$' then
    n_opts := least(jsonb_array_length(p->'options'), 9);
    p_since := to_timestamp((p->>'since')::numeric / 1000);
    p_until := case when p->>'until' ~ '^[0-9]+$' then to_timestamp((p->>'until')::numeric / 1000) end;
    with v as (
      select distinct on (coalesce(lc.from_id, nullif(lc.name, ''), lc.id))
             substring(lc.message from '^\s*([1-9])')::int as pick
        from fb_private.live_comments lc
       where lc.camera_id = c.id and lc.at >= p_since and (p_until is null or lc.at <= p_until)
         and lc.parent is null and not lc.mine
         and lc.message ~ '^\s*[1-9](\D|$)'
       order by coalesce(lc.from_id, nullif(lc.name, ''), lc.id), lc.at
    )
    select coalesce(jsonb_agg(coalesce(t.cnt, 0) order by i), '[]'::jsonb), coalesce(sum(t.cnt), 0)
      into counts, votes
      from generate_series(1, n_opts) as i
      left join (select pick, count(*)::int as cnt from v where pick <= n_opts group by pick) t on t.pick = i;
  end if;

  f := jsonb_strip_nulls(jsonb_build_object(
    'viewers', viewers,
    'all_viewers', case when all_viewers is distinct from viewers then all_viewers end,
    'peak', nullif(greatest(coalesce((f->>'peak')::int, 0), coalesce(viewers, 0)), 0),
    'reactions', reactions,
    'comments', ncomments,
    'latest', fb_private.fans_latest(c.id),
    'top', (select coalesce(jsonb_agg(jsonb_build_object('name', t.nm, 'n', t.n) order by t.n desc, t.last desc), '[]'::jsonb)
              from (select max(name) as nm, count(*)::int as n, max(at) as last
                      from fb_private.live_comments
                     where camera_id = c.id and name <> '' and not mine
                     group by coalesce(from_id, name)
                     order by count(*) desc, max(at) desc limit 3) t),
    'poll', case when counts is not null then jsonb_build_object('counts', counts, 'votes', votes) end,
    'at', now()));
  update public.live_cameras set fans = f where id = c.id;
  return f;
end;
$$;

create or replace function fb_private.fans_fields(p_full boolean)
returns text
language sql
immutable
set search_path to ''
as $$
  select case when p_full then
    'live_views,reactions.limit(0).summary(total_count),'
    'comments.filter(stream).order(reverse_chronological).limit(50).summary(total_count)'
    '{id,message,created_time,like_count,parent{id},from{id,name}}'
  else
    'live_views,reactions.limit(0).summary(total_count),'
    'comments.order(reverse_chronological).limit(50).summary(total_count)'
    '{id,message,created_time,from{id,name}}'
  end;
$$;

-- One place's viewers, reactions and latest comments.
-- ctx: camera, club, page, live_id, dest, main, full.
create or replace function fb_private.after_fans_read(p_ctx jsonb, r jsonb)
returns void
language plpgsql
set search_path to 'fb_private', 'public'
as $$
declare
  cam uuid := (p_ctx->>'camera')::uuid;
  main boolean := coalesce((p_ctx->>'main')::boolean, true);
  dest uuid := (p_ctx->>'dest')::uuid;
  b jsonb;
  views integer;
  places jsonb;
begin
  if coalesce((r->>'status')::int, 0) <> 200 then
    if coalesce((p_ctx->>'full')::boolean, true) then
      -- The read as it was before, should Facebook refuse the new fields.
      perform fb_private.call((p_ctx->>'club')::uuid, p_ctx->>'page', 'GET', p_ctx->>'live_id',
        jsonb_build_object('fields', fb_private.fans_fields(false)), 'fans_read',
        p_ctx || jsonb_build_object('full', false), 'fans2:' || (p_ctx->>'live_id'));
    elsif main then
      update public.live_cameras
         set fans = coalesce(fans, '{}'::jsonb) || jsonb_build_object('error', left(fb_private.error_text(r), 160), 'at', now())
       where id = cam;
    end if;
    return;
  end if;
  b := r->'body';
  insert into fb_private.live_comments as lc (camera_id, id, name, from_id, message, at, like_count, parent, page_id)
  select cam, x->>'id', left(coalesce(x->'from'->>'name', ''), 80), x->'from'->>'id',
         left(coalesce(x->>'message', ''), 500), (x->>'created_time')::timestamptz,
         case when x->>'like_count' ~ '^[0-9]+$' then (x->>'like_count')::int else 0 end,
         nullif(x->'parent'->>'id', ''), case when main then null else p_ctx->>'page' end
    from jsonb_array_elements(case when jsonb_typeof(b->'comments'->'data') = 'array'
                                   then b->'comments'->'data' else '[]'::jsonb end) as x
   where x->>'id' is not null
  on conflict (camera_id, id) do update
    set message = excluded.message,
        name = excluded.name,
        like_count = greatest(lc.like_count, excluded.like_count),
        parent = coalesce(lc.parent, excluded.parent);
  views := case when b->>'live_views' ~ '^[0-9]+$' then (b->>'live_views')::int end;
  select lives into places from public.live_cameras where id = cam;
  perform fb_private.place(cam, dest, jsonb_build_object(
    'viewers', views,
    'peak', nullif(greatest(coalesce((places->(dest::text)->>'peak')::int, 0), coalesce(views, 0)), 0),
    'reactions', (b->'reactions'->'summary'->>'total_count')::int,
    'comments', (b->'comments'->'summary'->>'total_count')::int));
  perform fb_private.fans_compute(cam, case when main then b end);
end;
$$;

create or replace function fb_private.refresh_fans(c public.live_cameras)
returns jsonb
language plpgsql
set search_path to 'fb_private', 'public'
as $$
declare
  pct integer := fb_private.usage_pct();
  l fb_private.lives;
  e fb_private.extra_lives;
  k integer;
begin
  if pct >= 75 then
    return c.fans;
  end if;
  select * into l from fb_private.lives where camera_id = c.id;
  if l.live_id is null or l.ended_at is not null then
    return c.fans;
  end if;
  insert into fb_private.fan_reads as fr (camera_id, at) values (c.id, now())
  on conflict (camera_id) do update set at = now()
    where fr.at < now() - (case when pct >= 50 then interval '115 seconds' else interval '55 seconds' end);
  get diagnostics k = row_count;
  if k = 0 then
    return c.fans;
  end if;
  perform fb_private.call(c.club_id, l.page_id, 'GET', l.live_id,
    jsonb_build_object('fields', fb_private.fans_fields(true)), 'fans_read',
    jsonb_build_object('camera', c.id, 'club', c.club_id, 'page', l.page_id, 'live_id', l.live_id,
                       'dest', c.destination_id, 'main', true, 'full', true),
    'fans:' || l.live_id);
  -- The other places, while the app has calls to spare.
  if pct < 50 then
    for e in select * from fb_private.extra_lives
              where camera_id = c.id and live_id is not null and ended_at is null loop
      perform fb_private.call(c.club_id, e.page_id, 'GET', e.live_id,
        jsonb_build_object('fields', fb_private.fans_fields(true)), 'fans_read',
        jsonb_build_object('camera', c.id, 'club', c.club_id, 'page', e.page_id, 'live_id', e.live_id,
                           'dest', e.destination_id, 'main', false, 'full', true),
        'fans:' || e.live_id);
    end loop;
  end if;
  return (select fans from public.live_cameras where id = c.id);
end;
$$;

-- ------------------------------------------------ the studio's comment feed

-- As in 20261223000000_fan_actions.sql, but not for a personal profile:
-- Facebook streams comments only for Pages, and answers a profile with 400
-- on every try.
create or replace function public.studio_comment_source(p_token text, p_secret text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  c public.live_cameras;
  l fb_private.lives;
  p fb_private.pages;
begin
  if not relay_private.secret_ok(p_secret) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  select * into c from live_cameras where token = upper(trim(p_token));
  if not found or not camera_usable(c) then
    return null;
  end if;
  select * into l from fb_private.lives where camera_id = c.id;
  if l.live_id is null or l.ended_at is not null then
    return null;
  end if;
  select * into p from fb_private.pages where club_id = c.club_id and page_id = l.page_id;
  if p.token is null or coalesce(p.kind, 'page') = 'profile' then
    return null;
  end if;
  return jsonb_build_object('live_id', l.live_id, 'access_token', p.token);
end;
$$;
revoke execute on function public.studio_comment_source(text, text) from public, anon, authenticated;
grant execute on function public.studio_comment_source(text, text) to service_role;

revoke all on function fb_private.call(uuid, text, text, text, jsonb, text, jsonb, text) from public;
