-- Fans on the stream: viewers, reactions and comments from Facebook.
--
-- While a camera link is on air, the camera page calls camera_fans() every
-- 20 seconds. At most once a minute it reads the match's live video from
-- Facebook in one call: viewers now, reactions, and the newest comments.
-- Every two minutes once the app has used half of its hourly Facebook
-- allowance, and not at all past three quarters, so starting a live always
-- has calls to spare. The result goes into live_cameras.fans, where the
-- scorer's app reads it too:
--
--   {viewers, peak, reactions, comments,
--    latest: [{id, name, text, at}],   newest first, up to 20
--    top: [{name, n}],                 who commented most, up to 3
--    poll: {counts: [..], votes},      votes for the poll on the strip
--    at, error}
--
-- Poll votes are comments that start with a number from 1 to the number of
-- answers, written while the poll was open (overlay->poll since/until, in
-- ms), one vote a person (their first). When Facebook doesn't say who wrote
-- a comment, each comment counts.
--
-- graph() now also keeps what Facebook says about the app's usage
-- (x-app-usage, x-business-use-case-usage) in fb_private.config.

alter table public.live_cameras add column if not exists fans jsonb;

create table if not exists fb_private.live_comments (
  camera_id uuid not null references public.live_cameras(id) on delete cascade,
  id text not null,
  name text not null default '',
  from_id text,
  message text not null default '',
  at timestamptz,
  primary key (camera_id, id)
);
create index if not exists live_comments_at on fb_private.live_comments (camera_id, at desc);

-- When the fans were last read for a camera link: one read at a time.
create table if not exists fb_private.fan_reads (
  camera_id uuid primary key references public.live_cameras(id) on delete cascade,
  at timestamptz not null default now()
);

alter table fb_private.config add column if not exists usage jsonb;
alter table fb_private.config add column if not exists usage_at timestamptz;

-- ------------------------------------------------------------------ Graph API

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
  exception when others then
    null;
  end;
  return jsonb_build_object('status', r.status, 'body', body);
end;
$$;

-- The highest share (percent) of any of the app's Facebook allowances used,
-- from the last 15 minutes. 0 when Facebook hasn't said lately.
create or replace function fb_private.usage_pct()
returns integer
language plpgsql stable
set search_path = fb_private, public
as $$
declare
  u jsonb;
  pct numeric := 0;
begin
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

-- ---------------------------------------------------------------- The fans

-- Reads the fans of camera link [c] from Facebook when it's time, and saves
-- them in live_cameras.fans. Returns the fans as they stand.
create or replace function fb_private.refresh_fans(c public.live_cameras)
returns jsonb
language plpgsql
set search_path = fb_private, public
as $$
declare
  pct integer := fb_private.usage_pct();
  l fb_private.lives;
  tok text;
  r jsonb;
  b jsonb;
  f jsonb := coalesce(c.fans, '{}'::jsonb);
  p jsonb := c.overlay->'poll';
  k integer;
  n_opts integer;
  p_since timestamptz;
  p_until timestamptz;
  counts jsonb;
  votes integer;
  viewers integer;
begin
  if pct >= 75 then
    return f;
  end if;
  select * into l from fb_private.lives where camera_id = c.id;
  if l.live_id is null or l.ended_at is not null then
    return f;
  end if;
  -- Once a minute (every two when the app is busy); a second caller waits
  -- for the first and then finds it done.
  insert into fb_private.fan_reads as fr (camera_id, at) values (c.id, now())
  on conflict (camera_id) do update set at = now()
    where fr.at < now() - (case when pct >= 50 then interval '115 seconds' else interval '55 seconds' end);
  get diagnostics k = row_count;
  if k = 0 then
    return f;
  end if;
  select token into tok from fb_private.pages where club_id = c.club_id and page_id = l.page_id;
  if tok is null then
    return f;
  end if;

  r := fb_private.graph('GET', l.live_id, jsonb_build_object(
         'fields', 'live_views,reactions.limit(0).summary(total_count),'
                   'comments.order(reverse_chronological).limit(50).summary(total_count)'
                   '{id,message,created_time,from{id,name}}',
         'access_token', tok));
  b := r->'body';
  if coalesce((r->>'status')::int, 0) <> 200 then
    f := f || jsonb_build_object('error', left(fb_private.error_text(r), 160), 'at', now());
    update public.live_cameras set fans = f where id = c.id;
    return f;
  end if;

  insert into fb_private.live_comments (camera_id, id, name, from_id, message, at)
  select c.id, x->>'id', left(coalesce(x->'from'->>'name', ''), 80), x->'from'->>'id',
         left(coalesce(x->>'message', ''), 500), (x->>'created_time')::timestamptz
    from jsonb_array_elements(case when jsonb_typeof(b->'comments'->'data') = 'array'
                                   then b->'comments'->'data' else '[]'::jsonb end) as x
   where x->>'id' is not null
  on conflict (camera_id, id) do update set message = excluded.message, name = excluded.name;

  -- Votes for the poll on the strip.
  if jsonb_typeof(p) = 'object' and jsonb_typeof(p->'options') = 'array' and p->>'since' ~ '^[0-9]+$' then
    n_opts := least(jsonb_array_length(p->'options'), 9);
    p_since := to_timestamp((p->>'since')::numeric / 1000);
    p_until := case when p->>'until' ~ '^[0-9]+$' then to_timestamp((p->>'until')::numeric / 1000) end;
    with v as (
      select distinct on (coalesce(lc.from_id, nullif(lc.name, ''), lc.id))
             substring(lc.message from '^\s*([1-9])')::int as pick
        from fb_private.live_comments lc
       where lc.camera_id = c.id and lc.at >= p_since and (p_until is null or lc.at <= p_until)
         and lc.message ~ '^\s*[1-9](\D|$)'
       order by coalesce(lc.from_id, nullif(lc.name, ''), lc.id), lc.at
    )
    select coalesce(jsonb_agg(coalesce(t.cnt, 0) order by i), '[]'::jsonb), coalesce(sum(t.cnt), 0)
      into counts, votes
      from generate_series(1, n_opts) as i
      left join (select pick, count(*)::int as cnt from v where pick <= n_opts group by pick) t on t.pick = i;
  end if;

  viewers := case when b->>'live_views' ~ '^[0-9]+$' then (b->>'live_views')::int end;
  f := jsonb_strip_nulls(jsonb_build_object(
    'viewers', viewers,
    'peak', nullif(greatest(coalesce((f->>'peak')::int, 0), coalesce(viewers, 0)), 0),
    'reactions', (b->'reactions'->'summary'->>'total_count')::int,
    'comments', coalesce((b->'comments'->'summary'->>'total_count')::int,
                         (select count(*)::int from fb_private.live_comments where camera_id = c.id)),
    'latest', (select coalesce(jsonb_agg(jsonb_build_object('id', z.id, 'name', z.name, 'text', z.message, 'at', z.at)
                                         order by z.at desc), '[]'::jsonb)
                 from (select * from fb_private.live_comments
                        where camera_id = c.id order by at desc nulls last limit 20) z),
    'top', (select coalesce(jsonb_agg(jsonb_build_object('name', t.nm, 'n', t.n) order by t.n desc, t.last desc), '[]'::jsonb)
              from (select max(name) as nm, count(*)::int as n, max(at) as last
                      from fb_private.live_comments
                     where camera_id = c.id and name <> ''
                     group by coalesce(from_id, name)
                     order by count(*) desc, max(at) desc limit 3) t),
    'poll', case when counts is not null then jsonb_build_object('counts', counts, 'votes', votes) end,
    'at', now()));
  update public.live_cameras set fans = f where id = c.id;
  return f;
end;
$$;

revoke all on function fb_private.refresh_fans(public.live_cameras) from public;

-- For the camera page, every 20 seconds while on air: the fans, read from
-- Facebook again when it's time. Never fails: gives the last numbers instead.
create or replace function public.camera_fans(p_token text)
returns jsonb
language plpgsql security definer
set search_path = public
set statement_timeout = '10s'
as $$
declare
  c public.live_cameras;
begin
  select * into c from live_cameras where token = upper(trim(p_token));
  if not found then
    return null;
  end if;
  if not camera_usable(c) or c.state <> 'live' then
    return c.fans;
  end if;
  return fb_private.refresh_fans(c);
exception when others then
  return c.fans;
end;
$$;

revoke all on function public.camera_fans(text) from public;
grant execute on function public.camera_fans(text) to anon, authenticated;

notify pgrst, 'reload schema';
