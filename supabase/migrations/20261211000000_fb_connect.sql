-- Facebook live with no button to press.
--
-- With only a stream key, Facebook holds the video as a preview until someone
-- presses Go live. Instead the club owner connects the Facebook page once
-- (Facebook Login, through the fb-oauth Edge Function), and for each match
-- the server creates a live video on the page with status LIVE_NOW: it is
-- public the moment the video arrives.
--
-- * fb_private.pages keeps each connected page's access token. Nothing that
--   phones or camera pages can call returns it.
-- * A connected page is a live_destinations row with fb_page_id set and no
--   stream key, so the app lists it with the other pages.
-- * relay_target() (called by the relay when a camera goes on air) creates
--   the match's live video, or reuses it after a reconnect, and returns its
--   stream address. relay_report('idle') ends it once the link has ended.
-- * fb_stream_url() does the same for a phone streaming from the app.

create extension if not exists http with schema extensions;

create schema if not exists fb_private;
revoke all on schema fb_private from public, anon, authenticated;

create table if not exists fb_private.config (
  id integer primary key default 1 check (id = 1),
  graph text not null default 'https://graph.facebook.com/v26.0'
);
insert into fb_private.config (id) values (1) on conflict (id) do nothing;

-- One-time codes for the Facebook login, made by fb_connect_start().
create table if not exists fb_private.oauth_states (
  state text primary key,
  club_id uuid not null references public.clubs(id) on delete cascade,
  user_id uuid,
  created_at timestamptz not null default now()
);

create table if not exists fb_private.pages (
  club_id uuid not null references public.clubs(id) on delete cascade,
  page_id text not null,
  token text not null,
  connected_by text,
  connected_at timestamptz not null default now(),
  primary key (club_id, page_id)
);

-- The Facebook live video of each camera link, and the last error.
create table if not exists fb_private.lives (
  camera_id uuid primary key references public.live_cameras(id) on delete cascade,
  page_id text,
  live_id text,
  stream_url text,
  created_at timestamptz not null default now(),
  ended_at timestamptz,
  error text,
  error_at timestamptz
);

alter table public.live_destinations add column if not exists fb_page_id text;
alter table public.live_destinations drop constraint if exists live_destinations_stream_key_check;
alter table public.live_destinations add constraint live_destinations_stream_key_check
  check (length(stream_key) <= 500 and (fb_page_id is not null or length(stream_key) >= 1));
create unique index if not exists live_destinations_fb_page
  on public.live_destinations (club_id, fb_page_id) where fb_page_id is not null;

-- ------------------------------------------------------------------ Graph API

-- One call to Facebook's Graph API. Returns {status, body}.
create or replace function fb_private.graph(p_method text, p_path text, p_params jsonb)
returns jsonb
language plpgsql
set search_path = fb_private, extensions, public
as $$
declare
  base text;
  r extensions.http_response;
  body jsonb;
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
  return jsonb_build_object('status', r.status, 'body', body);
end;
$$;

-- Facebook's own words for a failed call.
create or replace function fb_private.error_text(r jsonb)
returns text
language sql immutable
as $$
  select coalesce(r->'body'->'error'->>'error_user_msg', r->'body'->'error'->>'message',
                  'Facebook answered ' || coalesce(r->>'status', '?'));
$$;

create or replace function fb_private.note(p_camera uuid, p_error text)
returns void
language sql
as $$
  insert into fb_private.lives (camera_id, error, error_at) values (p_camera, left(p_error, 200), now())
  on conflict (camera_id) do update set error = excluded.error, error_at = excluded.error_at;
$$;

-- Starts a live video on the page: public as soon as the video arrives.
create or replace function fb_private.new_live(p_page text, p_token text, p_title text, p_description text)
returns jsonb
language sql
as $$
  select fb_private.graph('POST', p_page || '/live_videos', jsonb_build_object(
    'status', 'LIVE_NOW',
    'title', left(coalesce(nullif(p_title, ''), 'Cricket live'), 250),
    'description', left(coalesce(p_description, ''), 1000),
    'access_token', p_token));
$$;

-- The stream address for a camera link on a connected page: the match's
-- live video, made now or the one made before if Facebook still has it open.
create or replace function fb_private.live_target(c public.live_cameras, p_page text)
returns text
language plpgsql
set search_path = fb_private, public
as $$
declare
  tok text;
  l fb_private.lives;
  r jsonb;
  club_name text;
begin
  select token into tok from fb_private.pages where club_id = c.club_id and page_id = p_page;
  if tok is null then
    perform fb_private.note(c.id, 'The Facebook page isn''t connected any more. Connect it again in More › Facebook live.');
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
  select name into club_name from clubs where id = c.club_id;
  r := fb_private.new_live(p_page, tok, c.title,
         concat_ws(' · ', nullif(c.subtitle, ''), club_name));
  if (r->>'status')::int <> 200 or r->'body'->>'secure_stream_url' is null then
    perform fb_private.note(c.id, fb_private.error_text(r));
    return null;
  end if;
  insert into fb_private.lives (camera_id, page_id, live_id, stream_url, created_at, ended_at, error, error_at)
  values (c.id, p_page, r->'body'->>'id', r->'body'->>'secure_stream_url', now(), null, null, null)
  on conflict (camera_id) do update set
    page_id = excluded.page_id, live_id = excluded.live_id, stream_url = excluded.stream_url,
    created_at = now(), ended_at = null, error = null, error_at = null;
  return r->'body'->>'secure_stream_url';
end;
$$;

-- Ends a camera link's live video on Facebook (saved on the page as a video).
create or replace function fb_private.end_live(p_camera uuid)
returns void
language plpgsql
set search_path = fb_private, public
as $$
declare
  l fb_private.lives;
  tok text;
  c public.live_cameras;
begin
  select * into l from fb_private.lives where camera_id = p_camera;
  if l.live_id is null or l.ended_at is not null then
    return;
  end if;
  select * into c from live_cameras where id = p_camera;
  select token into tok from fb_private.pages where club_id = c.club_id and page_id = l.page_id;
  update fb_private.lives set ended_at = now() where camera_id = p_camera;
  if tok is not null then
    perform fb_private.graph('POST', l.live_id, jsonb_build_object('end_live_video', 'true', 'access_token', tok));
  end if;
exception when others then
  null; -- Facebook ends it by itself a few minutes after the video stops
end;
$$;

-- ------------------------------------------------------------------ connecting

-- The app opens the fb-oauth Edge Function with this code; Facebook sends
-- it back, and the function saves the club's pages with it.
create or replace function public.fb_connect_start(p_club_id uuid)
returns text
language plpgsql security definer
set search_path = public, extensions
as $$
declare
  s text;
begin
  if not has_club_role(p_club_id, array['owner', 'admin']) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  delete from fb_private.oauth_states where created_at < now() - interval '1 hour';
  s := encode(gen_random_bytes(24), 'hex');
  insert into fb_private.oauth_states (state, club_id, user_id) values (s, p_club_id, auth.uid());
  return s;
end;
$$;

-- Called only by the fb-oauth Edge Function (service role) after Facebook
-- Login: saves each page the person manages and lists it for the club.
create or replace function public.fb_connect_save(p_state text, p_user text, p_pages jsonb)
returns jsonb
language plpgsql security definer
set search_path = public
as $$
declare
  st fb_private.oauth_states;
  p jsonb;
  dest uuid;
  first_dest uuid;
  names text[] := '{}';
  cur uuid;
  cur_is_key boolean;
begin
  delete from fb_private.oauth_states where state = p_state and created_at > now() - interval '30 minutes'
  returning * into st;
  if st.club_id is null then
    return jsonb_build_object('state', 'expired');
  end if;
  for p in select * from jsonb_array_elements(coalesce(p_pages, '[]'::jsonb)) loop
    continue when coalesce(p->>'id', '') = '' or coalesce(p->>'token', '') = '';
    insert into fb_private.pages (club_id, page_id, token, connected_by, connected_at)
    values (st.club_id, p->>'id', p->>'token', left(p_user, 120), now())
    on conflict (club_id, page_id) do update set token = excluded.token, connected_by = excluded.connected_by,
      connected_at = now();
    select id into dest from live_destinations where club_id = st.club_id and fb_page_id = p->>'id';
    if dest is null then
      dest := gen_random_uuid();
      insert into live_destinations (id, club_id, name, kind, stream_key, fb_page_id, created_by)
      values (dest, st.club_id, left(coalesce(p->>'name', ''), 80), 'page', '', p->>'id', st.user_id);
    else
      update live_destinations set name = left(coalesce(p->>'name', name), 80) where id = dest;
    end if;
    first_dest := coalesce(first_dest, dest);
    names := names || (p->>'name');
  end loop;
  if first_dest is null then
    return jsonb_build_object('state', 'no_pages');
  end if;
  -- The connected page becomes the default unless one already is.
  select destination_id into cur from club_live where club_id = st.club_id;
  select fb_page_id is null into cur_is_key from live_destinations where id = cur;
  insert into club_live (club_id, destination_id) values (st.club_id, first_dest)
  on conflict (club_id) do update set destination_id = first_dest
    where club_live.destination_id is null or coalesce(cur_is_key, true);
  return jsonb_build_object('state', 'ok', 'pages', to_jsonb(names));
end;
$$;

-- Removing a connected page in the app forgets its token too.
create or replace function fb_private.forget_page()
returns trigger
language plpgsql security definer
set search_path = public
as $$
begin
  if old.fb_page_id is not null then
    delete from fb_private.pages where club_id = old.club_id and page_id = old.fb_page_id;
  end if;
  return old;
end;
$$;

drop trigger if exists t_forget_fb_page on public.live_destinations;
create trigger t_forget_fb_page after delete on public.live_destinations
  for each row execute function fb_private.forget_page();

-- ------------------------------------------------------------------ going live

-- For the relay: the address to send this link's video to. A connected page
-- gets the match's own live video; a stream key goes to Facebook's server.
create or replace function public.relay_target(p_token text, p_secret text)
returns text
language plpgsql security definer
set search_path = public, extensions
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
  select d.stream_key, d.fb_page_id into k, page from live_destinations d where d.id = c.destination_id;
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

-- For the relay: says whether Facebook is taking the video. When the relay
-- couldn't get an address, Facebook's own reason is shown instead. When it
-- stops and the link has ended, the Facebook live video is ended too.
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
  if p_state = 'idle' and not camera_usable(c) then
    perform fb_private.end_live(c.id);
  end if;
end;
$$;

-- For a phone streaming from the app to a connected page: a new live video
-- for this match, public as soon as the phone's video arrives.
create or replace function public.fb_stream_url(p_destination_id uuid, p_title text, p_description text)
returns text
language plpgsql security definer
set search_path = public
as $$
declare
  d live_destinations;
  tok text;
  r jsonb;
begin
  select * into d from live_destinations where id = p_destination_id;
  if d.id is null or not has_club_role(d.club_id, array['owner', 'admin', 'scorer']) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  select token into tok from fb_private.pages where club_id = d.club_id and page_id = d.fb_page_id;
  if tok is null then
    raise exception 'The Facebook page isn''t connected. Connect it in More › Facebook live.';
  end if;
  r := fb_private.new_live(d.fb_page_id, tok, p_title, p_description);
  if (r->>'status')::int <> 200 or r->'body'->>'secure_stream_url' is null then
    raise exception 'Facebook said: %', fb_private.error_text(r);
  end if;
  return r->'body'->>'secure_stream_url';
end;
$$;

revoke all on all functions in schema fb_private from public;
revoke all on function public.fb_connect_start(uuid) from public, anon;
revoke all on function public.fb_connect_save(text, text, jsonb) from public, anon, authenticated;
revoke all on function public.fb_stream_url(uuid, text, text) from public, anon;
revoke all on function public.relay_target(text, text) from public;
revoke all on function public.relay_report(text, text, text, text) from public;
grant execute on function public.fb_connect_start(uuid) to authenticated;
grant execute on function public.fb_connect_save(text, text, jsonb) to service_role;
grant execute on function public.fb_stream_url(uuid, text, text) to authenticated;
grant execute on function public.relay_target(text, text) to anon, authenticated;
grant execute on function public.relay_report(text, text, text, text) to anon, authenticated;
