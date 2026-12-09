-- Facebook live on a personal profile, with no button to press.
--
-- Same as a connected page (20261211000000_fb_connect.sql), but the person
-- logs in with the publish_video permission and the server keeps their own
-- long-lived login (about 60 days) instead of a page's token. Each match then
-- gets a live video on their profile, public as soon as the video arrives.
--
-- * fb_private.pages also holds profiles: kind = 'profile', page_id = the
--   person's Facebook user id, expires_at = when Facebook's login runs out.
-- * A connected profile is a live_destinations row with kind 'profile' and
--   fb_page_id set to that user id, so everything that already goes live on
--   a connected page (relay_target, fb_stream_url, end_live) works unchanged.
-- * fb_connect_start(club, 'profile') makes the one-time code for it.
--
-- Facebook only lets this work for people with a role on the Meta app (admins,
-- developers, testers) until the app passes App Review for publish_video and
-- the Live Video API feature, with Business Verification. See
-- docs/facebook-profile-live.md.

alter table fb_private.oauth_states add column if not exists kind text not null default 'page';
alter table fb_private.pages add column if not exists kind text not null default 'page';
alter table fb_private.pages add column if not exists expires_at timestamptz;

-- Facebook's own words for a failed call; an expired login says what to do.
create or replace function fb_private.error_text(r jsonb)
returns text
language sql immutable
as $$
  select case
    when r->'body'->'error'->>'code' = '190'
      then 'The Facebook login has expired. Connect it again in More › Facebook live.'
    else coalesce(r->'body'->'error'->>'error_user_msg', r->'body'->'error'->>'message',
                  'Facebook answered ' || coalesce(r->>'status', '?'))
  end;
$$;

-- Starts a live video on the page or profile: public as soon as the video
-- arrives. A profile's video is posted for everyone (Public); Facebook still
-- caps it at the audience the person allowed the app when they logged in.
create or replace function fb_private.new_live(p_page text, p_token text, p_title text, p_description text)
returns jsonb
language plpgsql
set search_path = fb_private, public
as $$
declare
  k text;
  params jsonb;
begin
  select kind into k from fb_private.pages where page_id = p_page and token = p_token limit 1;
  params := jsonb_build_object(
    'status', 'LIVE_NOW',
    'title', left(coalesce(nullif(p_title, ''), 'Cricket live'), 250),
    'description', left(coalesce(p_description, ''), 1000),
    'access_token', p_token);
  if k = 'profile' then
    params := params || jsonb_build_object('privacy', '{"value":"EVERYONE"}');
  end if;
  return fb_private.graph('POST', p_page || '/live_videos', params);
end;
$$;

-- The app opens the fb-oauth Edge Function with this code. p_kind 'profile'
-- connects the person's own profile instead of their pages.
drop function if exists public.fb_connect_start(uuid);
create or replace function public.fb_connect_start(p_club_id uuid, p_kind text default 'page')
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
  if coalesce(p_kind, 'page') not in ('page', 'profile') then
    raise exception 'bad kind';
  end if;
  delete from fb_private.oauth_states where created_at < now() - interval '1 hour';
  s := encode(gen_random_bytes(24), 'hex');
  insert into fb_private.oauth_states (state, club_id, user_id, kind)
  values (s, p_club_id, auth.uid(), coalesce(p_kind, 'page'));
  return s;
end;
$$;

-- Called only by the fb-oauth Edge Function (service role) after Facebook
-- Login: saves each page the person manages, or their profile, and lists it
-- for the club. Each item: {id, name, token, kind?, expires_at?}.
create or replace function public.fb_connect_save(p_state text, p_user text, p_pages jsonb)
returns jsonb
language plpgsql security definer
set search_path = public
as $$
declare
  st fb_private.oauth_states;
  p jsonb;
  k text;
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
    k := coalesce(p->>'kind', 'page');
    -- A login started for pages saves pages; one for a profile, the profile.
    continue when k <> st.kind;
    insert into fb_private.pages (club_id, page_id, token, connected_by, connected_at, kind, expires_at)
    values (st.club_id, p->>'id', p->>'token', left(p_user, 120), now(), k,
            nullif(p->>'expires_at', '')::timestamptz)
    on conflict (club_id, page_id) do update set token = excluded.token, connected_by = excluded.connected_by,
      connected_at = now(), kind = excluded.kind, expires_at = excluded.expires_at;
    select id into dest from live_destinations where club_id = st.club_id and fb_page_id = p->>'id';
    if dest is null then
      dest := gen_random_uuid();
      insert into live_destinations (id, club_id, name, kind, stream_key, fb_page_id, created_by)
      values (dest, st.club_id, left(coalesce(p->>'name', ''), 80), k, '', p->>'id', st.user_id);
    else
      update live_destinations set name = left(coalesce(p->>'name', name), 80), kind = k where id = dest;
    end if;
    first_dest := coalesce(first_dest, dest);
    names := names || (p->>'name');
  end loop;
  if first_dest is null then
    return jsonb_build_object('state', 'no_pages');
  end if;
  -- The connected page or profile becomes the default unless a connected one
  -- already is.
  select destination_id into cur from club_live where club_id = st.club_id;
  select fb_page_id is null into cur_is_key from live_destinations where id = cur;
  insert into club_live (club_id, destination_id) values (st.club_id, first_dest)
  on conflict (club_id) do update set destination_id = first_dest
    where club_live.destination_id is null or coalesce(cur_is_key, true);
  return jsonb_build_object('state', 'ok', 'pages', to_jsonb(names));
end;
$$;

revoke all on all functions in schema fb_private from public;
revoke all on function public.fb_connect_start(uuid, text) from public, anon;
revoke all on function public.fb_connect_save(text, text, jsonb) from public, anon, authenticated;
grant execute on function public.fb_connect_start(uuid, text) to authenticated;
grant execute on function public.fb_connect_save(text, text, jsonb) to service_role;

notify pgrst, 'reload schema';
