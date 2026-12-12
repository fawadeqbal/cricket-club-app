-- Follow a live match: the score for anyone with the shared link.
--
-- Someone who opens a public scorecard (/m/<code>) can tap Follow, in the
-- app or on the web page. In the app the score is pinned to the phone's
-- notifications and keeps itself up to date; in Chrome on Android (or on an
-- iPhone with the page on the home screen) the page's service worker shows
-- one alert that replaces itself. No sign-in needed: a follow is a phone's
-- Firebase token (app) or a browser's push address (web) for one match.
--
-- Every time the scorer's app saves the match (each ball) it rebuilds the
-- public card. The trigger here reads what changed (wicket, fifty, innings
-- break, result, or just the next ball) and hands it, with the followers,
-- to the push-send Edge Function. Big moments buzz; other balls update the
-- same alert quietly. At the end the alert becomes the result and the
-- follows are dropped.

create table if not exists notify_private.match_follows (
  match_id uuid not null references public.matches on delete cascade,
  token text not null,
  platform text not null check (platform in ('android', 'web')),
  user_id uuid references auth.users on delete set null,
  created_at timestamptz not null default now(),
  primary key (match_id, token)
);
create index if not exists match_follows_token_idx on notify_private.match_follows (token);

-- When each match last went out, so quiet updates aren't sent faster than
-- one every few seconds.
create table if not exists notify_private.live_sent (
  match_id uuid primary key references public.matches on delete cascade,
  at timestamptz not null default now()
);

-- The web push key pair (VAPID). push-send makes it the first time it is
-- needed; the public half goes to the web page.
alter table notify_private.config
  add column if not exists vapid_public text not null default '',
  add column if not exists vapid_private text not null default '';

-- Browsers' push services only, so nobody can make push-send call
-- anywhere else.
create or replace function notify_private.web_push_ok(p text)
returns boolean language sql immutable as $$
  select coalesce(p, '') ~ '^https://(fcm\.googleapis\.com|updates\.push\.services\.mozilla\.com|[a-z0-9.-]+\.push\.apple\.com|[a-z0-9.-]+\.notify\.windows\.com)/'
     and length(p) <= 1000;
$$;

create or replace function notify_private.code_of(p text)
returns text language sql immutable as $$ select lower(left(replace(coalesce(p, ''), '-', ''), 8)); $$;

-- ------------------------------------------------------- app and web page
-- Follow a public match that hasn't ended. A phone or browser follows at
-- most 10 matches at once; the oldest goes.
create or replace function public.follow_match(p_code text, p_token text, p_platform text default 'android')
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  m record;
  tok text := trim(coalesce(p_token, ''));
begin
  if p_platform = 'android' then
    if tok !~ '^[A-Za-z0-9_:.-]{20,}$' or length(tok) > 4096 then return jsonb_build_object('ok', false, 'why', 'token'); end if;
  elsif p_platform = 'web' then
    if not notify_private.web_push_ok(tok) then return jsonb_build_object('ok', false, 'why', 'token'); end if;
  else
    return jsonb_build_object('ok', false, 'why', 'platform');
  end if;
  select x.id, x.status, x.is_public, x.short_id into m
    from matches x where x.short_id = notify_private.code_of(p_code)
   order by x.created_at limit 1;
  if not found or not m.is_public then return jsonb_build_object('ok', false, 'why', 'missing'); end if;
  if m.status not in ('upcoming', 'live') then return jsonb_build_object('ok', false, 'why', 'ended'); end if;
  if (select count(*) from notify_private.match_follows where match_id = m.id) >= 20000 then
    return jsonb_build_object('ok', false, 'why', 'full');
  end if;
  delete from notify_private.match_follows f
   where f.token = tok and f.match_id <> m.id
     and f.match_id not in (
       select g.match_id from notify_private.match_follows g
        where g.token = tok and g.match_id <> m.id
        order by g.created_at desc limit 9);
  insert into notify_private.match_follows (match_id, token, platform, user_id, created_at)
  values (m.id, tok, p_platform, auth.uid(), clock_timestamp())
  on conflict (match_id, token) do update
    set created_at = clock_timestamp(), user_id = coalesce(excluded.user_id, notify_private.match_follows.user_id);
  return jsonb_build_object('ok', true, 'id', m.id, 'code', m.short_id, 'status', m.status);
end $$;

create or replace function public.unfollow_match(p_code text, p_token text)
returns void language sql security definer set search_path = public as $$
  delete from notify_private.match_follows f
   using matches m
   where f.match_id = m.id and m.short_id = notify_private.code_of(p_code)
     and f.token = trim(coalesce(p_token, ''));
$$;

-- The matches this phone or browser follows (short codes), to show the
-- Follow buttons right after a reinstall or on another page.
create or replace function public.match_following(p_token text)
returns text[] language sql stable security definer set search_path = public as $$
  select coalesce(array_agg(m.short_id order by f.created_at desc), '{}')
    from notify_private.match_follows f join matches m on m.id = f.match_id
   where f.token = trim(coalesce(p_token, ''));
$$;

-- The public half of the web push key, for the web page.
create or replace function public.web_push_key()
returns text language sql stable security definer set search_path = public as $$
  select nullif(vapid_public, '') from notify_private.config where id = 1;
$$;

revoke all on function public.follow_match(text, text, text), public.unfollow_match(text, text),
  public.match_following(text), public.web_push_key() from public;
grant execute on function public.follow_match(text, text, text), public.unfollow_match(text, text),
  public.match_following(text), public.web_push_key() to anon, authenticated;

-- ------------------------------------------------------ push-send only
create or replace function public.push_vapid()
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object('public', nullif(vapid_public, ''), 'private', nullif(vapid_private, ''))
    from notify_private.config where id = 1;
$$;

-- Keeps the first pair ever saved, so two runs at once agree.
create or replace function public.push_vapid_set(p_public text, p_private text)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  update notify_private.config set vapid_public = p_public, vapid_private = p_private
   where id = 1 and vapid_public = '' and coalesce(p_public, '') <> '' and coalesce(p_private, '') <> '';
  return public.push_vapid();
end $$;

-- Followers whose phone or browser is gone.
create or replace function public.live_drop_tokens(p_tokens text[])
returns void language sql security definer set search_path = public as $$
  delete from notify_private.match_follows where token = any(p_tokens);
$$;

revoke all on function public.push_vapid(), public.push_vapid_set(text, text),
  public.live_drop_tokens(text[]) from public, anon, authenticated;
do $$
begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.push_vapid(), public.push_vapid_set(text, text),
      public.live_drop_tokens(text[]) to service_role;
  end if;
end $$;

-- -------------------------------------------------------- what happened
-- Compares the new public card with the one before and says what to show:
--   kind   start, ball, wicket, milestone, innings, result
--   big    buzz the phone (otherwise the alert updates quietly)
--   final  the match is over: the alert can be swiped away now
--   title, body, lines (the last three balls, newest first), teams,
--   progress / max (runs of the target in a chase, else balls of the
--   innings).
-- Null when there is nothing new to show.
create or replace function notify_private.live_event(c jsonb, o jsonb)
returns jsonb language plpgsql immutable as $$
declare
  st text := coalesce(c ->> 'status', '');
  was text := coalesce(o ->> 'status', '');
  inns jsonb := case when jsonb_typeof(c -> 'innings') = 'array' then c -> 'innings' else '[]' end;
  oinns jsonb := case when jsonb_typeof(o -> 'innings') = 'array' then o -> 'innings' else '[]' end;
  com jsonb := case when jsonb_typeof(c -> 'commentary') = 'array' then c -> 'commentary' else '[]' end;
  ocom jsonb := case when jsonb_typeof(o -> 'commentary') = 'array' then o -> 'commentary' else '[]' end;
  n int;
  cur jsonb;
  prev jsonb;
  teams text;
  wk int; owk int; balls int; oballs int;
  top jsonb; otop jsonb;
  score text := '';
  need text;
  kind text;
  title text;
  body text;
  lines text[] := '{}';
  e jsonb;
  prog int := 0;
  mx int := 0;
  side_a text; side_b text;
begin
  if c is null or st not in ('live', 'completed') then return null; end if;
  n := jsonb_array_length(inns);
  cur := case when n > 0 then inns -> (n - 1) end;
  prev := case when n > 1 then inns -> (n - 2) end;
  teams := coalesce(nullif(c #>> '{summary,a,name}', ''), nullif(c #>> '{teams,A,name}', ''), 'Team A')
        || ' vs ' || coalesce(nullif(c #>> '{summary,b,name}', ''), nullif(c #>> '{teams,B,name}', ''), 'Team B');
  select coalesce(sum((value ->> 'wkts')::int), 0), coalesce(sum((value ->> 'balls')::int), 0)
    into wk, balls from jsonb_array_elements(inns);
  select coalesce(sum((value ->> 'wkts')::int), 0), coalesce(sum((value ->> 'balls')::int), 0)
    into owk, oballs from jsonb_array_elements(oinns);
  select value into top from jsonb_array_elements(com) where coalesce(value ->> 'kind', '') <> 'fan' limit 1;
  select value into otop from jsonb_array_elements(ocom) where coalesce(value ->> 'kind', '') <> 'fan' limit 1;

  if cur is not null then
    score := (cur ->> 'team') || ' ' || (cur ->> 'score') || '/' || (cur ->> 'wkts') || ' (' || (cur ->> 'overs') || ' ov)';
  end if;
  need := coalesce(nullif(c #>> '{live,need}', ''),
                   case when (c #>> '{live,crr}') is not null then 'Run rate ' || (c #>> '{live,crr}') end, '');
  for e in
    select value from jsonb_array_elements(com)
     where coalesce(value ->> 'kind', '') <> 'fan' and value ? 'over' limit 3
  loop
    lines := lines || (concat_ws('  ', e ->> 'over', nullif(e ->> 'label', '')) || ' · ' || coalesce(e ->> 'dis', e ->> 'text', ''));
  end loop;
  if cur is not null and (c #>> '{live,target}') is not null then
    prog := coalesce((cur ->> 'score')::int, 0);
    mx := (c #>> '{live,target}')::int;
  elsif cur is not null and coalesce((cur ->> 'max_overs')::int, 0) > 0 then
    prog := coalesce((cur ->> 'balls')::int, 0);
    mx := (cur ->> 'max_overs')::int * coalesce(nullif((c ->> 'bpo')::int, 0), 6);
  end if;

  if st = 'completed' then
    if was = 'completed' then return null; end if;
    kind := 'result';
    title := coalesce(nullif(c ->> 'result', ''), 'Match over');
    side_a := nullif(c #>> '{summary,a,score}', '');
    side_b := nullif(c #>> '{summary,b,score}', '');
    body := concat_ws(' · ',
      case when side_a is not null then (c #>> '{summary,a,name}') || ' ' || side_a
        || coalesce(' (' || nullif(c #>> '{summary,a,overs}', '') || ')', '') end,
      case when side_b is not null then (c #>> '{summary,b,name}') || ' ' || side_b
        || coalesce(' (' || nullif(c #>> '{summary,b,overs}', '') || ')', '') end);
    lines := case when (c #>> '{pom,name}') is not null
                  then array['Player of the match: ' || (c #>> '{pom,name}')] else '{}' end;
    prog := 0;
    mx := 0;
  elsif was <> 'live' then
    kind := 'start';
    title := teams || ' has started';
    body := coalesce(nullif(c ->> 'toss', ''), nullif(score, ''), 'Tap to follow the score');
  elsif n > jsonb_array_length(oinns) and prev is not null then
    kind := 'innings';
    title := 'Innings break';
    body := concat_ws(' · ',
      (prev ->> 'team') || ' ' || (prev ->> 'score') || '/' || (prev ->> 'wkts') || ' (' || (prev ->> 'overs') || ' ov)',
      nullif(need, ''));
  elsif wk > owk then
    kind := 'wicket';
    title := 'Wicket! ' || coalesce(top ->> 'dis', nullif(split_part(c #>> '{live,last_wicket}', ',', 1), ''), score);
    body := concat_ws(' · ', nullif(score, ''), nullif(need, ''));
  elsif top is not null and jsonb_typeof(top -> 'ms') = 'array' and jsonb_array_length(top -> 'ms') > 0
        and top is distinct from otop then
    kind := 'milestone';
    title := top -> 'ms' ->> 0;
    body := concat_ws(' · ', nullif(score, ''), nullif(need, ''));
  elsif balls <> oballs or wk <> owk or top is distinct from otop
        or (cur ->> 'score') is distinct from (case when jsonb_array_length(oinns) > 0
                                                    then oinns -> (jsonb_array_length(oinns) - 1) ->> 'score' end) then
    kind := 'ball';
    title := coalesce(nullif(score, ''), teams);
    body := need;
  else
    return null;
  end if;

  return jsonb_build_object(
    'kind', kind,
    'big', kind <> 'ball',
    'final', kind = 'result',
    'title', title,
    'body', coalesce(body, ''),
    'teams', teams,
    'lines', to_jsonb(lines),
    'progress', prog,
    'max', mx);
end $$;

-- Each save of a public match that someone follows.
create or replace function notify_private.on_match_card()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  cfg notify_private.config;
  ev jsonb;
  tos jsonb;
begin
  if not new.is_public or new.public_card is null or new.public_card is not distinct from old.public_card then
    return null;
  end if;
  if not exists (select 1 from notify_private.match_follows where match_id = new.id) then return null; end if;
  ev := notify_private.live_event(new.public_card, old.public_card);
  if ev is null then return null; end if;
  -- Quiet updates at most one every 5 seconds; big moments always go.
  if not (ev ->> 'big')::boolean
     and exists (select 1 from notify_private.live_sent where match_id = new.id and at > now() - interval '5 seconds') then
    return null;
  end if;
  insert into notify_private.live_sent (match_id, at) values (new.id, now())
  on conflict (match_id) do update set at = now();

  select * into cfg from notify_private.config where id = 1;
  if coalesce(cfg.push_url, '') <> '' and to_regnamespace('net') is not null then
    ev := ev || jsonb_build_object(
      'match', new.id, 'code', new.short_id,
      -- Newer beats older if they arrive out of order.
      'seq', (extract(epoch from clock_timestamp()) * 1000)::bigint);
    for tos in
      select jsonb_agg(jsonb_build_object('t', token, 'p', platform))
        from (select token, platform, (row_number() over () - 1) / 400 as chunk
                from notify_private.match_follows where match_id = new.id) x
       group by chunk
    loop
      perform net.http_post(
        url := cfg.push_url,
        body := jsonb_build_object('live', ev, 'to', tos),
        headers := jsonb_build_object('Content-Type', 'application/json', 'x-push-secret', cfg.push_secret),
        timeout_milliseconds := 10000);
    end loop;
  end if;

  if (ev ->> 'final')::boolean then
    delete from notify_private.match_follows where match_id = new.id;
    delete from notify_private.live_sent where match_id = new.id;
  end if;
  return null;
exception when others then
  -- A push problem never stops the scorer saving.
  return null;
end $$;

drop trigger if exists matches_live_push on public.matches;
create trigger matches_live_push after update of public_card on public.matches
  for each row execute function notify_private.on_match_card();

-- Follows of matches that never finished (abandoned, forgotten) go after
-- three days.
do $$
begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    create extension if not exists pg_cron with schema pg_catalog;
    perform cron.schedule('live-follow-cleanup', '17 3 * * *',
      $q$delete from notify_private.match_follows where created_at < now() - interval '3 days'$q$);
  end if;
end $$;
