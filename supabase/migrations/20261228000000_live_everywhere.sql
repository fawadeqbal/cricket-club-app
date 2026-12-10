-- One go-live flow everywhere, and one camera live on up to three pages and
-- profiles at once.
--
-- * live_cameras.extra_destinations: up to two more pages or profiles the
--   camera goes live on, besides destination_id (the main one). Each gets
--   its own live video on Facebook (fb_private.extra_lives). The relay's
--   studio sends the one picture to all of them (relay_targets).
-- * live_cameras.post: the Facebook post the scorer wrote: text (the
--   video's description) and comment (the scorecard link, which a page
--   posts as the first comment once the video is on air). The title stays
--   in live_cameras.title.
-- * live_cameras.lives: each place's state for the scorer's phone, keyed by
--   destination id: state (made | failed), error, reason, url (the video on
--   Facebook), since, viewers, peak, reactions, comments.
-- * live_cameras.retry_at: the scorer tapped Retry; the studio asks for the
--   Facebook addresses again straight away.
-- * live_destinations.live_check: whether Facebook lets the page or profile
--   go live through apps: {ok, reason (followers | age | expired | unknown),
--   n (followers), at}. Facebook asks for 100 followers and an account at
--   least 60 days old. Pages are checked from their follower count; a
--   profile from a hidden test video (fb_check_live) and from every real
--   attempt. followers: a page's count. cap: the most public a profile's
--   videos can be (friends | only_me) when Facebook shows that it lowered
--   "Public", which follows "Who can see posts this app makes for you".
-- * club_live.extra_destinations: the places a new match goes live on
--   besides the main page, as the scorer last picked them.
-- * live_comments.page_id: comments from another place's video (null: the
--   main one), merged into the Fans screen and the commentary.

alter table public.live_cameras add column if not exists extra_destinations uuid[] not null default '{}';
alter table public.live_cameras add column if not exists post jsonb;
alter table public.live_cameras add column if not exists lives jsonb;
alter table public.live_cameras add column if not exists retry_at timestamptz;
do $$
begin
  alter table public.live_cameras add constraint live_cameras_extra_max check (cardinality(extra_destinations) <= 2);
exception when duplicate_object then
  null;
end;
$$;

alter table public.live_destinations add column if not exists followers integer;
alter table public.live_destinations add column if not exists live_check jsonb;
alter table public.live_destinations add column if not exists cap text;

alter table public.club_live add column if not exists extra_destinations uuid[] not null default '{}';
do $$
begin
  alter table public.club_live add constraint club_live_extra_max check (cardinality(extra_destinations) <= 2);
exception when duplicate_object then
  null;
end;
$$;

alter table fb_private.lives add column if not exists comment_id text;
alter table fb_private.live_comments add column if not exists page_id text;

create table if not exists fb_private.extra_lives (
  camera_id uuid not null references public.live_cameras(id) on delete cascade,
  destination_id uuid,
  page_id text not null,
  live_id text,
  stream_url text,
  permalink text,
  comment_id text,
  created_at timestamptz,
  checked_at timestamptz,
  ended_at timestamptz,
  error text,
  error_at timestamptz,
  error_kind text, -- eligibility: Facebook won't let this place go live yet
  primary key (camera_id, page_id)
);
alter table fb_private.extra_lives enable row level security;
revoke all on fb_private.extra_lives from public, anon, authenticated;

-- ------------------------------------------------------------ helpers

-- Changes one place's state on the camera row, only when it changes. Keys
-- set to null are dropped.
create or replace function fb_private.place(p_camera uuid, p_dest uuid, p_patch jsonb)
returns void
language sql
set search_path = fb_private, public
as $$
  update public.live_cameras
     set lives = coalesce(lives, '{}'::jsonb)
                 || jsonb_build_object(p_dest::text,
                      jsonb_strip_nulls(coalesce(lives->(p_dest::text), '{}'::jsonb) || p_patch))
   where id = p_camera and p_dest is not null
     and coalesce(lives->(p_dest::text), '{}'::jsonb)
         is distinct from jsonb_strip_nulls(coalesce(lives->(p_dest::text), '{}'::jsonb) || p_patch);
$$;

-- What a Graph answer says about the place going live: ok, or the rule it
-- doesn't meet yet. Null when the answer says neither.
create or replace function fb_private.live_verdict(r jsonb)
returns jsonb
language sql immutable
as $$
  select case
    when coalesce((r->>'status')::int, 0) = 200 and r->'body'->>'id' is not null
      then jsonb_build_object('ok', true, 'at', now())
    when r->'body'->'error'->>'error_subcode' = '1363144'
         or concat(r->'body'->'error'->>'message', ' ', r->'body'->'error'->>'error_user_msg') ilike '%100 followers%'
      then jsonb_build_object('ok', false, 'reason', 'followers', 'at', now())
    when r->'body'->'error'->>'error_subcode' = '1363120'
         or concat(r->'body'->'error'->>'message', ' ', r->'body'->'error'->>'error_user_msg') ilike '%60 days%'
      then jsonb_build_object('ok', false, 'reason', 'age', 'at', now())
    when r->'body'->'error'->>'code' = '190'
      then jsonb_build_object('ok', false, 'reason', 'expired', 'at', now())
  end;
$$;

-- Keeps what Facebook just said about a place going live.
create or replace function fb_private.record_check(p_club uuid, p_page text, v jsonb)
returns void
language sql
set search_path = fb_private, public
as $$
  update public.live_destinations d
     set live_check = v || case when d.followers is not null and v->>'reason' = 'followers'
                                then jsonb_build_object('n', d.followers) else '{}'::jsonb end
   where v is not null and d.club_id = p_club and d.fb_page_id = p_page;
$$;

-- A profile's video: what Facebook made of "Public". The app's audience
-- (chosen at Facebook Login, changed in Facebook's settings) caps it.
create or replace function fb_private.read_cap(p_club uuid, p_page text, p_live text, p_token text)
returns text
language plpgsql
set search_path = fb_private, public
as $$
declare
  r jsonb;
  v text;
  k text;
  aud text;
begin
  select kind into k from fb_private.pages where club_id = p_club and page_id = p_page;
  select audience into aud from public.live_destinations where club_id = p_club and fb_page_id = p_page;
  if k is distinct from 'profile' or coalesce(aud, 'public') <> 'public' then
    return null;
  end if;
  r := fb_private.graph('GET', p_live, jsonb_build_object('fields', 'video{privacy}', 'access_token', p_token));
  if coalesce((r->>'status')::int, 0) <> 200 then
    return null; -- Facebook didn't say: keep what we knew
  end if;
  v := case r->'body'->'video'->'privacy'->>'value'
         when 'ALL_FRIENDS' then 'friends'
         when 'FRIENDS_OF_FRIENDS' then 'friends'
         when 'SELF' then 'only_me'
         when 'EVERYONE' then ''
       end;
  if v is not null then
    update public.live_destinations set cap = nullif(v, '') where club_id = p_club and fb_page_id = p_page;
  end if;
  return nullif(v, '');
exception when others then
  return null;
end;
$$;

-- The video's description: the scorer's post text, else as before.
create or replace function fb_private.post_text(c public.live_cameras)
returns text
language sql stable
set search_path = fb_private, public
as $$
  select coalesce(nullif(trim(c.post->>'text'), ''),
                  concat_ws(' · ', nullif(c.subtitle, ''), (select name from public.clubs where id = c.club_id)));
$$;

-- ------------------------------------------------------- the main video

-- As in 20261215000100_fb_live_retry_wait.sql, with the scorer's post text,
-- the place's state on the camera row and what Facebook says about the
-- page or profile going live.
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
  return r->'body'->>'secure_stream_url';
end;
$$;

-- ------------------------------------------------------ the other places

create or replace function fb_private.extra_note(p_camera uuid, p_dest uuid, p_page text, p_error text, p_kind text default null)
returns void
language plpgsql
set search_path = fb_private, public
as $$
begin
  insert into fb_private.extra_lives as x (camera_id, destination_id, page_id, error, error_at, error_kind)
  values (p_camera, p_dest, p_page, left(p_error, 200), now(), p_kind)
  on conflict (camera_id, page_id) do update
    set error = excluded.error, error_at = excluded.error_at, error_kind = excluded.error_kind;
  perform fb_private.place(p_camera, p_dest, jsonb_build_object('state', 'failed', 'error', left(p_error, 200), 'at', now()));
end;
$$;

-- Another place's live video for this camera: the one it has while
-- Facebook still takes it, else a new one.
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
  return r->'body'->>'secure_stream_url';
end;
$$;

-- Every Facebook address for a camera, the main one first:
-- [{dest, url, main}]. A place that can't go live now is left out (its
-- state on the camera row says why). Older relays call relay_target, which
-- gives the main one only.
create or replace function public.relay_targets(p_token text, p_secret text)
returns jsonb
language plpgsql security definer
set search_path = public, extensions
as $$
declare
  c live_cameras;
  main text;
  out jsonb := '[]'::jsonb;
  d record;
  u text;
begin
  if not relay_private.secret_ok(p_secret) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  select * into c from live_cameras where token = upper(trim(p_token)) and camera_usable(live_cameras);
  if c.id is null then
    return out;
  end if;
  main := public.relay_target(p_token, p_secret);
  if main is not null then
    out := out || jsonb_build_array(jsonb_build_object('dest', c.destination_id, 'url', main, 'main', true));
  end if;
  for d in
    select ld.id, ld.fb_page_id
      from unnest(c.extra_destinations) with ordinality as x(id, n)
      join live_destinations ld on ld.id = x.id and ld.club_id = c.club_id
     where ld.fb_page_id is not null and ld.id is distinct from c.destination_id
       and ld.fb_page_id is distinct from (select fb_page_id from live_destinations where id = c.destination_id)
     order by x.n
  loop
    begin
      u := fb_private.extra_target(c, d.id, d.fb_page_id);
    exception when others then
      perform fb_private.extra_note(c.id, d.id, d.fb_page_id, 'Couldn''t reach Facebook (' || left(sqlerrm, 120) || ')');
      u := null;
    end;
    if u is not null then
      out := out || jsonb_build_array(jsonb_build_object('dest', d.id, 'url', u, 'main', false));
    end if;
  end loop;
  return out;
end;
$$;

-- Once the video is on air: each place's link on Facebook, and the
-- scorer's first comment on pages (Facebook lets apps comment as a page,
-- not as a person). Each is asked once.
create or replace function fb_private.on_air(p_camera uuid)
returns void
language plpgsql
set search_path = fb_private, public
as $$
declare
  c public.live_cameras;
  x record;
  tok text;
  k text;
  r jsonb;
  url text;
  msg text;
  cid text;
  club_name text;
begin
  select * into c from public.live_cameras where id = p_camera;
  if c.id is null then
    return;
  end if;
  msg := left(trim(coalesce(c.post->>'comment', '')), 1000);
  select name into club_name from public.clubs where id = c.club_id;
  for x in
    select true as main, l.page_id, l.live_id, l.permalink, l.comment_id, c.destination_id as dest
      from fb_private.lives l
     where l.camera_id = p_camera and l.live_id is not null and l.ended_at is null
    union all
    select false, e.page_id, e.live_id, e.permalink, e.comment_id, e.destination_id
      from fb_private.extra_lives e
     where e.camera_id = p_camera and e.live_id is not null and e.ended_at is null
  loop
    select token, kind into tok, k from fb_private.pages where club_id = c.club_id and page_id = x.page_id;
    continue when tok is null;
    if x.permalink is null then
      r := fb_private.graph('GET', x.live_id, jsonb_build_object('fields', 'permalink_url', 'access_token', tok));
      url := r->'body'->>'permalink_url';
      if coalesce(url, '') <> '' then
        if url !~ '^https://' then
          url := 'https://www.facebook.com' || case when left(url, 1) = '/' then '' else '/' end || url;
        end if;
        if x.main then
          update fb_private.lives set permalink = url where camera_id = p_camera;
        else
          update fb_private.extra_lives set permalink = url where camera_id = p_camera and page_id = x.page_id;
        end if;
        perform fb_private.place(p_camera, x.dest, jsonb_build_object('url', url));
      end if;
    end if;
    if msg <> '' and x.comment_id is null and k = 'page' then
      r := fb_private.graph('POST', x.live_id || '/comments', jsonb_build_object('message', msg, 'access_token', tok));
      cid := r->'body'->>'id';
      -- '-': tried, and Facebook didn't take it; not asked again.
      if x.main then
        update fb_private.lives set comment_id = coalesce(cid, '-') where camera_id = p_camera;
      else
        update fb_private.extra_lives set comment_id = coalesce(cid, '-') where camera_id = p_camera and page_id = x.page_id;
      end if;
      if cid is not null then
        insert into fb_private.live_comments (camera_id, id, name, message, at, mine, page_id)
        values (p_camera, cid, left(coalesce(club_name, ''), 80), left(msg, 500), now(), true,
                case when x.main then null else x.page_id end)
        on conflict (camera_id, id) do nothing;
      end if;
    end if;
  end loop;
exception when others then
  null; -- the live goes on without them
end;
$$;

-- As in 20261211000000_fb_connect.sql, and on air: the links and the first
-- comment.
create or replace function public.relay_report(p_token text, p_secret text, p_state text, p_note text)
returns void
language plpgsql security definer
set search_path = public, extensions
as $$
declare
  want text;
  c live_cameras;
  why text;
begin
  select secret_hash into want from relay_private.config where id = 1;
  if want is null or want = '' or p_secret is null
     or encode(digest(p_secret, 'sha256'), 'hex') <> want then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  if p_state not in ('sending', 'retrying', 'idle') then
    raise exception 'bad state';
  end if;
  select * into c from live_cameras where token = upper(trim(p_token));
  if c.id is null then
    return;
  end if;
  if p_state = 'retrying' then
    select error into why from fb_private.lives where camera_id = c.id and error_at > now() - interval '2 minutes';
  elsif p_state = 'sending' then
    update fb_private.lives set error = null, error_at = null where camera_id = c.id and error is not null;
  end if;
  update live_cameras
     set relay = jsonb_build_object('state', p_state, 'note', left(coalesce(why, p_note, ''), 200), 'at', now())
   where id = c.id;
  if p_state = 'sending' then
    perform fb_private.on_air(c.id);
  end if;
  if p_state = 'idle' and not camera_usable(c) then
    perform fb_private.end_live(c.id);
  end if;
end;
$$;

-- As in 20261211000000_fb_connect.sql, for every place.
create or replace function fb_private.end_live(p_camera uuid)
returns void
language plpgsql
set search_path = fb_private, public
as $$
declare
  l fb_private.lives;
  e fb_private.extra_lives;
  tok text;
  c public.live_cameras;
begin
  select * into c from live_cameras where id = p_camera;
  for e in select * from fb_private.extra_lives where camera_id = p_camera and live_id is not null and ended_at is null loop
    update fb_private.extra_lives set ended_at = now() where camera_id = p_camera and page_id = e.page_id;
    perform fb_private.place(p_camera, e.destination_id, jsonb_build_object('ended', now()));
    select token into tok from fb_private.pages where club_id = c.club_id and page_id = e.page_id;
    if tok is not null then
      begin
        perform fb_private.graph('POST', e.live_id, jsonb_build_object('end_live_video', 'true', 'access_token', tok));
      exception when others then
        null;
      end;
    end if;
  end loop;
  select * into l from fb_private.lives where camera_id = p_camera;
  if l.live_id is null or l.ended_at is not null then
    return;
  end if;
  select token into tok from fb_private.pages where club_id = c.club_id and page_id = l.page_id;
  update fb_private.lives set ended_at = now() where camera_id = p_camera;
  perform fb_private.place(p_camera, c.destination_id, jsonb_build_object('ended', now()));
  if tok is not null then
    perform fb_private.graph('POST', l.live_id, jsonb_build_object('end_live_video', 'true', 'access_token', tok));
  end if;
exception when others then
  null; -- Facebook ends it by itself a few minutes after the video stops
end;
$$;

-- As in 20261220000000_director.sql, with the scorer's Retry.
create or replace function public.studio_feed(p_token text, p_secret text)
returns jsonb
language plpgsql stable security definer
set search_path = public
as $$
declare
  c live_cameras;
begin
  if not relay_private.secret_ok(p_secret) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  select * into c from live_cameras where token = upper(trim(p_token));
  if c.id is null then
    return jsonb_build_object('stop', true);
  end if;
  return jsonb_build_object(
    'stop', not camera_usable(c),
    'overlay', c.overlay,
    'overlay_seq', c.overlay_seq,
    'show_strip', c.show_strip,
    'show_popups', c.show_popups,
    'fans', c.fans,
    'background', c.background,
    'note', c.note,
    'on_air_at', c.on_air_at,
    'camera_state', c.state,
    'camera_seen_at', c.camera_seen_at,
    'director_seen_at', c.director_seen_at,
    'places', 1 + cardinality(c.extra_destinations),
    'retry_at', c.retry_at);
end;
$$;

-- The scorer's Retry: every place that failed is asked for again now.
create or replace function public.camera_retry(p_camera uuid)
returns void
language plpgsql security definer
set search_path = public
as $$
declare
  c live_cameras;
begin
  select * into c from live_cameras where id = p_camera;
  if c.id is null or not has_club_role(c.club_id, array['owner', 'admin', 'scorer']) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  update fb_private.lives set error_at = null where camera_id = c.id;
  update fb_private.extra_lives set error_at = null, error_kind = null where camera_id = c.id;
  update live_cameras set retry_at = now() where id = c.id;
end;
$$;

-- ----------------------------------------------------- who can go live

-- Whether Facebook lets a page or profile go live through apps now. A page:
-- its follower count (100 needed). A profile (Facebook doesn't give apps
-- its followers): with p_force, or when never checked, a hidden test video
-- that is deleted straight away; otherwise what the last real live said.
create or replace function public.fb_check_live(p_destination uuid, p_force boolean default false)
returns jsonb
language plpgsql security definer
set search_path = public
set statement_timeout = '20s'
as $$
declare
  d live_destinations;
  p fb_private.pages;
  r jsonb;
  v jsonb;
  n integer;
  vid text;
  v_cap text;
begin
  select * into d from live_destinations where id = p_destination;
  if d.id is null or not has_club_role(d.club_id, array['owner', 'admin', 'scorer']) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  select * into p from fb_private.pages where club_id = d.club_id and page_id = d.fb_page_id;
  if p.token is null then
    return jsonb_build_object('ok', false, 'reason', 'expired');
  end if;
  if fb_private.usage_pct() >= 75 then
    return coalesce(d.live_check, '{}'::jsonb);
  end if;
  if coalesce(p.kind, 'page') <> 'profile' then
    r := fb_private.graph('GET', d.fb_page_id, jsonb_build_object('fields', 'followers_count', 'access_token', p.token));
    if (r->>'status')::int = 200 and r->'body'->>'followers_count' ~ '^[0-9]+$' then
      n := (r->'body'->>'followers_count')::int;
      v := case when n >= 100 then jsonb_build_object('ok', true, 'n', n, 'at', now())
                else jsonb_build_object('ok', false, 'reason', 'followers', 'n', n, 'at', now()) end;
      -- A real refusal for the account's age stands until a live works.
      if v->>'ok' = 'true' and d.live_check->>'reason' = 'age' then
        v := d.live_check || jsonb_build_object('n', n);
      end if;
      update live_destinations set followers = n, live_check = v where id = d.id;
      return v;
    end if;
    v := fb_private.live_verdict(r);
    if v->>'reason' = 'expired' then
      update live_destinations set live_check = v where id = d.id;
      return v;
    end if;
    return coalesce(d.live_check, '{}'::jsonb);
  end if;

  if not p_force and d.live_check is not null then
    return d.live_check;
  end if;
  r := fb_private.graph('POST', d.fb_page_id || '/live_videos', jsonb_build_object(
         'status', 'UNPUBLISHED', 'title', 'Test', 'privacy', '{"value":"EVERYONE"}', 'access_token', p.token));
  v := fb_private.live_verdict(r);
  if (r->>'status')::int = 200 and r->'body'->>'id' is not null then
    vid := r->'body'->>'id';
    v_cap := fb_private.read_cap(d.club_id, d.fb_page_id, vid, p.token);
    perform fb_private.graph('POST', vid, jsonb_build_object('method', 'delete', 'access_token', p.token));
    update live_destinations set live_check = v where id = d.id;
    return v || jsonb_build_object('cap', v_cap);
  end if;
  -- Facebook said no for a reason it didn't name: don't grey the profile out.
  v := coalesce(v, jsonb_build_object('ok', null, 'reason', 'unknown',
                                      'message', left(fb_private.error_text(r), 160), 'at', now()));
  update live_destinations set live_check = v where id = d.id;
  return v;
end;
$$;

-- The club's pages checked when last checked over 12 hours ago (a few per
-- call). Profiles keep what their last check or live said.
create or replace function public.fb_check_lives(p_club uuid)
returns void
language plpgsql security definer
set search_path = public
set statement_timeout = '30s'
as $$
declare
  d record;
begin
  if not has_club_role(p_club, array['owner', 'admin', 'scorer']) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  if fb_private.usage_pct() >= 50 then
    return;
  end if;
  for d in
    select ld.id from live_destinations ld
      join fb_private.pages p on p.club_id = ld.club_id and p.page_id = ld.fb_page_id
     where ld.club_id = p_club and coalesce(p.kind, 'page') <> 'profile'
       and (ld.live_check is null or coalesce((ld.live_check->>'at')::timestamptz, 'epoch') < now() - interval '12 hours')
     order by ld.created_at
     limit 6
  loop
    begin
      perform public.fb_check_live(d.id, false);
    exception when others then
      null;
    end;
  end loop;
end;
$$;

-- ------------------------------------------------- fans from every place

-- As in 20261227000000_fan_commentary.sql, with which place each comment
-- came from (the page's name, for comments from another place's video).
create or replace function fb_private.fans_latest(p_camera uuid)
returns jsonb
language sql stable
set search_path = fb_private, public
as $$
  select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
           'id', z.id, 'name', z.name, 'text', z.message, 'at', z.at,
           'liked', nullif(z.liked, false), 'hidden', nullif(z.hidden, false),
           'mine', nullif(z.mine, false), 'parent', z.parent,
           'likes', nullif(z.like_count, 0),
           'page', case when z.page_id is not null then
                     (select coalesce(nullif(d.name, ''), z.page_id) from public.live_destinations d
                       where d.club_id = (select club_id from public.live_cameras where id = p_camera)
                         and d.fb_page_id = z.page_id limit 1) end)) order by z.at desc), '[]'::jsonb)
    from (select * from fb_private.live_comments
           where camera_id = p_camera order by at desc nulls last limit 30) z;
$$;

-- Reads one video's numbers and comments into live_comments. Returns the
-- Graph answer's body, or null when Facebook didn't answer.
create or replace function fb_private.read_video(p_camera uuid, p_live text, p_token text, p_page text)
returns jsonb
language plpgsql
set search_path = fb_private, public
as $$
declare
  r jsonb;
  b jsonb;
begin
  r := fb_private.graph('GET', p_live, jsonb_build_object(
         'fields', 'live_views,reactions.limit(0).summary(total_count),'
                   'comments.filter(stream).order(reverse_chronological).limit(50).summary(total_count)'
                   '{id,message,created_time,like_count,parent{id},from{id,name}}',
         'access_token', p_token));
  if coalesce((r->>'status')::int, 0) <> 200 then
    -- The read as it was before, should Facebook refuse the new fields.
    r := fb_private.graph('GET', p_live, jsonb_build_object(
           'fields', 'live_views,reactions.limit(0).summary(total_count),'
                     'comments.order(reverse_chronological).limit(50).summary(total_count)'
                     '{id,message,created_time,from{id,name}}',
           'access_token', p_token));
  end if;
  if coalesce((r->>'status')::int, 0) <> 200 then
    return jsonb_build_object('error', left(fb_private.error_text(r), 160));
  end if;
  b := r->'body';
  insert into fb_private.live_comments as lc (camera_id, id, name, from_id, message, at, like_count, parent, page_id)
  select p_camera, x->>'id', left(coalesce(x->'from'->>'name', ''), 80), x->'from'->>'id',
         left(coalesce(x->>'message', ''), 500), (x->>'created_time')::timestamptz,
         case when x->>'like_count' ~ '^[0-9]+$' then (x->>'like_count')::int else 0 end,
         nullif(x->'parent'->>'id', ''), p_page
    from jsonb_array_elements(case when jsonb_typeof(b->'comments'->'data') = 'array'
                                   then b->'comments'->'data' else '[]'::jsonb end) as x
   where x->>'id' is not null
  on conflict (camera_id, id) do update
    set message = excluded.message,
        name = excluded.name,
        like_count = greatest(lc.like_count, excluded.like_count),
        parent = coalesce(lc.parent, excluded.parent);
  return b;
end;
$$;

-- As in 20261227000000_fan_commentary.sql, reading every place's video:
-- comments from all of them, each place's numbers on the camera row, and
-- all_viewers (every place together) for the LIVE chip.
create or replace function fb_private.refresh_fans(c public.live_cameras)
returns jsonb
language plpgsql
set search_path = fb_private, public
as $$
declare
  pct integer := fb_private.usage_pct();
  l fb_private.lives;
  e fb_private.extra_lives;
  tok text;
  b jsonb;
  eb jsonb;
  f jsonb := coalesce(c.fans, '{}'::jsonb);
  p jsonb := c.overlay->'poll';
  k integer;
  n_opts integer;
  p_since timestamptz;
  p_until timestamptz;
  counts jsonb;
  votes integer;
  viewers integer;
  ev integer;
  all_viewers integer;
  places jsonb;
begin
  if pct >= 75 then
    return f;
  end if;
  select * into l from fb_private.lives where camera_id = c.id;
  if l.live_id is null or l.ended_at is not null then
    return f;
  end if;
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

  b := fb_private.read_video(c.id, l.live_id, tok, null);
  if b ? 'error' then
    f := f || jsonb_build_object('error', b->>'error', 'at', now());
    update public.live_cameras set fans = f where id = c.id;
    return f;
  end if;
  viewers := case when b->>'live_views' ~ '^[0-9]+$' then (b->>'live_views')::int end;
  all_viewers := viewers;
  places := coalesce(c.lives, '{}'::jsonb);
  perform fb_private.place(c.id, c.destination_id, jsonb_build_object(
    'viewers', viewers,
    'peak', nullif(greatest(coalesce((places->(c.destination_id::text)->>'peak')::int, 0), coalesce(viewers, 0)), 0),
    'reactions', (b->'reactions'->'summary'->>'total_count')::int,
    'comments', (b->'comments'->'summary'->>'total_count')::int));

  -- The other places, while the app has calls to spare.
  if pct < 50 then
    for e in select * from fb_private.extra_lives
              where camera_id = c.id and live_id is not null and ended_at is null loop
      select token into tok from fb_private.pages where club_id = c.club_id and page_id = e.page_id;
      continue when tok is null;
      eb := fb_private.read_video(c.id, e.live_id, tok, e.page_id);
      continue when eb ? 'error';
      ev := case when eb->>'live_views' ~ '^[0-9]+$' then (eb->>'live_views')::int end;
      all_viewers := coalesce(all_viewers, 0) + coalesce(ev, 0);
      perform fb_private.place(c.id, e.destination_id, jsonb_build_object(
        'viewers', ev,
        'peak', nullif(greatest(coalesce((places->(e.destination_id::text)->>'peak')::int, 0), coalesce(ev, 0)), 0),
        'reactions', (eb->'reactions'->'summary'->>'total_count')::int,
        'comments', (eb->'comments'->'summary'->>'total_count')::int));
    end loop;
  end if;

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
    'reactions', (b->'reactions'->'summary'->>'total_count')::int,
    'comments', coalesce((b->'comments'->'summary'->>'total_count')::int,
                         (select count(*)::int from fb_private.live_comments where camera_id = c.id and page_id is null)),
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

-- As in 20261227000000_fan_commentary.sql: a comment from another place is
-- liked, answered, hidden, edited or deleted with that place's page.
create or replace function public.fan_act(p_camera uuid, p_action text, p_comment text default null, p_message text default null)
returns jsonb
language plpgsql security definer
set search_path = public
set statement_timeout = '15s'
as $$
declare
  c public.live_cameras;
  l fb_private.lives;
  tok text;
  r jsonb;
  msg text := left(trim(coalesce(p_message, '')), 1000);
  new_id text;
  club_name text;
  cpage text;
begin
  select * into c from live_cameras where id = p_camera;
  if c.id is null or not has_club_role(c.club_id, array['owner', 'admin', 'scorer']) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  if p_action not in ('like', 'unlike', 'hide', 'unhide', 'reply', 'post', 'edit', 'delete') then
    raise exception 'bad action' using errcode = '22023';
  end if;
  if p_action <> 'post' and (p_comment is null or not exists (
       select 1 from fb_private.live_comments where camera_id = c.id and id = p_comment)) then
    raise exception 'no such comment' using errcode = '22023';
  end if;
  if p_action in ('edit', 'delete') and not exists (
       select 1 from fb_private.live_comments where camera_id = c.id and id = p_comment and mine) then
    raise exception 'not the club''s comment' using errcode = '42501';
  end if;
  if p_action in ('reply', 'post', 'edit') and msg = '' then
    raise exception 'empty message' using errcode = '22023';
  end if;
  if fb_private.usage_pct() >= 90 then
    return jsonb_build_object('ok', false, 'error', 'Facebook is busy. Try again in a few minutes.');
  end if;
  select * into l from fb_private.lives where camera_id = c.id;
  if p_action <> 'post' then
    select page_id into cpage from fb_private.live_comments where camera_id = c.id and id = p_comment;
  end if;
  select token into tok from fb_private.pages where club_id = c.club_id and page_id = coalesce(cpage, l.page_id);
  if l.live_id is null or tok is null then
    return jsonb_build_object('ok', false, 'error', 'This live isn''t on a connected Facebook page.');
  end if;

  r := case p_action
    when 'like' then fb_private.graph('POST', p_comment || '/likes', jsonb_build_object('access_token', tok))
    when 'unlike' then fb_private.graph('POST', p_comment || '/likes', jsonb_build_object('method', 'delete', 'access_token', tok))
    when 'hide' then fb_private.graph('POST', p_comment, jsonb_build_object('is_hidden', 'true', 'access_token', tok))
    when 'unhide' then fb_private.graph('POST', p_comment, jsonb_build_object('is_hidden', 'false', 'access_token', tok))
    when 'reply' then fb_private.graph('POST', p_comment || '/comments', jsonb_build_object('message', msg, 'access_token', tok))
    when 'edit' then fb_private.graph('POST', p_comment, jsonb_build_object('message', msg, 'access_token', tok))
    when 'delete' then fb_private.graph('POST', p_comment, jsonb_build_object('method', 'delete', 'access_token', tok))
    else fb_private.graph('POST', l.live_id || '/comments', jsonb_build_object('message', msg, 'access_token', tok))
  end;
  if coalesce((r->>'status')::int, 0) <> 200 then
    return jsonb_build_object('ok', false, 'error', left(fb_private.error_text(r), 200));
  end if;

  if p_action in ('like', 'unlike') then
    update fb_private.live_comments set liked = (p_action = 'like') where camera_id = c.id and id = p_comment;
  elsif p_action in ('hide', 'unhide') then
    update fb_private.live_comments set hidden = (p_action = 'hide') where camera_id = c.id and id = p_comment;
  elsif p_action = 'edit' then
    update fb_private.live_comments set message = left(msg, 500) where camera_id = c.id and id = p_comment;
  elsif p_action = 'delete' then
    delete from fb_private.live_comments where camera_id = c.id and id = p_comment;
  else
    new_id := r->'body'->>'id';
    select name into club_name from clubs where id = c.club_id;
    if new_id is not null then
      insert into fb_private.live_comments (camera_id, id, name, message, at, mine, parent, page_id)
      values (c.id, new_id, left(coalesce(club_name, ''), 80), left(msg, 500), now(), true,
              case when p_action = 'reply' then p_comment end, cpage)
      on conflict (camera_id, id) do update set mine = true, parent = excluded.parent;
    end if;
  end if;
  perform fb_private.fans_touch(c.id);
  return jsonb_build_object('ok', true, 'id', new_id);
end;
$$;

revoke all on function fb_private.place(uuid, uuid, jsonb) from public;
revoke all on function fb_private.live_verdict(jsonb) from public;
revoke all on function fb_private.record_check(uuid, text, jsonb) from public;
revoke all on function fb_private.read_cap(uuid, text, text, text) from public;
revoke all on function fb_private.post_text(public.live_cameras) from public;
revoke all on function fb_private.live_target(public.live_cameras, text) from public;
revoke all on function fb_private.extra_note(uuid, uuid, text, text, text) from public;
revoke all on function fb_private.extra_target(public.live_cameras, uuid, text) from public;
revoke all on function fb_private.on_air(uuid) from public;
revoke all on function fb_private.end_live(uuid) from public;
revoke all on function fb_private.fans_latest(uuid) from public;
revoke all on function fb_private.read_video(uuid, text, text, text) from public;
revoke all on function fb_private.refresh_fans(public.live_cameras) from public;
revoke all on function public.relay_targets(text, text) from public;
revoke all on function public.relay_report(text, text, text, text) from public;
revoke all on function public.studio_feed(text, text) from public;
revoke all on function public.camera_retry(uuid) from public, anon;
revoke all on function public.fb_check_live(uuid, boolean) from public, anon;
revoke all on function public.fb_check_lives(uuid) from public, anon;
revoke all on function public.fan_act(uuid, text, text, text) from public, anon;
grant execute on function public.relay_targets(text, text) to anon, authenticated;
grant execute on function public.relay_report(text, text, text, text) to anon, authenticated;
grant execute on function public.studio_feed(text, text) to anon, authenticated;
grant execute on function public.camera_retry(uuid) to authenticated;
grant execute on function public.fb_check_live(uuid, boolean) to authenticated;
grant execute on function public.fb_check_lives(uuid) to authenticated;
grant execute on function public.fan_act(uuid, text, text, text) to authenticated;

notify pgrst, 'reload schema';
