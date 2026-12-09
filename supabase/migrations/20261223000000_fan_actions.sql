-- Fans, both ways: the scorer likes, replies to and hides comments on the
-- live video, and comments as the club, from the app. And comments arrive
-- as they're written: the relay's studio follows Facebook's live comment
-- stream and hands each one over (studio_comments), instead of waiting for
-- the once-a-minute read.
--
-- * Writing to Facebook needs the page's pages_manage_engagement
--   permission: the club connects Facebook again once after this.
-- * fans.latest now also says, for each comment: liked, hidden (by the
--   scorer, then off the video too), mine (written by the club) and parent
--   (the comment it answers).
-- * Each action is one Graph call; none past 90% of the app's hourly
--   allowance, so a live always has calls to spare.

alter table fb_private.live_comments add column if not exists liked boolean not null default false;
alter table fb_private.live_comments add column if not exists hidden boolean not null default false;
alter table fb_private.live_comments add column if not exists mine boolean not null default false;
alter table fb_private.live_comments add column if not exists parent text;

create or replace function fb_private.fans_latest(p_camera uuid)
returns jsonb
language sql stable
set search_path = fb_private, public
as $$
  select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
           'id', z.id, 'name', z.name, 'text', z.message, 'at', z.at,
           'liked', nullif(z.liked, false), 'hidden', nullif(z.hidden, false),
           'mine', nullif(z.mine, false), 'parent', z.parent)) order by z.at desc), '[]'::jsonb)
    from (select * from fb_private.live_comments
           where camera_id = p_camera order by at desc nulls last limit 30) z;
$$;

-- Writes the latest comments into live_cameras.fans, keeping the numbers.
create or replace function fb_private.fans_touch(p_camera uuid)
returns jsonb
language plpgsql
set search_path = fb_private, public
as $$
declare
  f jsonb;
begin
  update public.live_cameras
     set fans = coalesce(fans, '{}'::jsonb) || jsonb_build_object(
           'latest', fb_private.fans_latest(p_camera),
           'comments', greatest(coalesce((fans->>'comments')::int, 0),
                                (select count(*)::int from fb_private.live_comments where camera_id = p_camera)))
   where id = p_camera
  returning fans into f;
  return f;
end;
$$;

-- The camera page's fans call, as before, with the latest list that knows
-- about likes, hides and replies.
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
  perform fb_private.refresh_fans(c);
  return fb_private.fans_touch(c.id);
exception when others then
  return c.fans;
end;
$$;

-- For the relay's studio, every 20 s: viewers and reactions (once a minute
-- at most, as for the camera page), whether or not a camera is on.
create or replace function public.studio_fans(p_token text, p_secret text)
returns jsonb
language plpgsql security definer
set search_path = public
set statement_timeout = '10s'
as $$
declare
  c public.live_cameras;
begin
  if not relay_private.secret_ok(p_secret) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  select * into c from live_cameras where token = upper(trim(p_token));
  if not found or not camera_usable(c) then
    return null;
  end if;
  perform fb_private.refresh_fans(c);
  return fb_private.fans_touch(c.id);
exception when others then
  return c.fans;
end;
$$;

-- For the relay's studio: the live video to follow comments on, and the
-- page's token to read them with. Null while there's none.
create or replace function public.studio_comment_source(p_token text, p_secret text)
returns jsonb
language plpgsql security definer
set search_path = public
as $$
declare
  c public.live_cameras;
  l fb_private.lives;
  tok text;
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
  select token into tok from fb_private.pages where club_id = c.club_id and page_id = l.page_id;
  if tok is null then
    return null;
  end if;
  return jsonb_build_object('live_id', l.live_id, 'access_token', tok);
end;
$$;

-- For the relay's studio: comments as Facebook streams them,
-- [{id, message, created_time, from: {id, name}}].
create or replace function public.studio_comments(p_token text, p_secret text, p_items jsonb)
returns void
language plpgsql security definer
set search_path = public
as $$
declare
  c public.live_cameras;
begin
  if not relay_private.secret_ok(p_secret) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  if jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) > 200 then
    return;
  end if;
  select * into c from live_cameras where token = upper(trim(p_token));
  if not found then
    return;
  end if;
  insert into fb_private.live_comments (camera_id, id, name, from_id, message, at)
  select c.id, x->>'id', left(coalesce(x->'from'->>'name', ''), 80), x->'from'->>'id',
         left(coalesce(x->>'message', ''), 500), coalesce((x->>'created_time')::timestamptz, now())
    from jsonb_array_elements(p_items) x
   where coalesce(x->>'id', '') <> ''
  on conflict (camera_id, id) do update set message = excluded.message, name = excluded.name;
  perform fb_private.fans_touch(c.id);
end;
$$;

-- The scorer's actions on comments: like, unlike, hide, unhide, reply, and
-- post (a comment from the club on the live video).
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
begin
  select * into c from live_cameras where id = p_camera;
  if c.id is null or not has_club_role(c.club_id, array['owner', 'admin', 'scorer']) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  if p_action not in ('like', 'unlike', 'hide', 'unhide', 'reply', 'post') then
    raise exception 'bad action' using errcode = '22023';
  end if;
  if p_action <> 'post' and (p_comment is null or not exists (
       select 1 from fb_private.live_comments where camera_id = c.id and id = p_comment)) then
    raise exception 'no such comment' using errcode = '22023';
  end if;
  if p_action in ('reply', 'post') and msg = '' then
    raise exception 'empty message' using errcode = '22023';
  end if;
  if fb_private.usage_pct() >= 90 then
    return jsonb_build_object('ok', false, 'error', 'Facebook is busy. Try again in a few minutes.');
  end if;
  select * into l from fb_private.lives where camera_id = c.id;
  select token into tok from fb_private.pages where club_id = c.club_id and page_id = l.page_id;
  if l.live_id is null or tok is null then
    return jsonb_build_object('ok', false, 'error', 'This live isn''t on a connected Facebook page.');
  end if;

  r := case p_action
    when 'like' then fb_private.graph('POST', p_comment || '/likes', jsonb_build_object('access_token', tok))
    when 'unlike' then fb_private.graph('POST', p_comment || '/likes', jsonb_build_object('method', 'delete', 'access_token', tok))
    when 'hide' then fb_private.graph('POST', p_comment, jsonb_build_object('is_hidden', 'true', 'access_token', tok))
    when 'unhide' then fb_private.graph('POST', p_comment, jsonb_build_object('is_hidden', 'false', 'access_token', tok))
    when 'reply' then fb_private.graph('POST', p_comment || '/comments', jsonb_build_object('message', msg, 'access_token', tok))
    else fb_private.graph('POST', l.live_id || '/comments', jsonb_build_object('message', msg, 'access_token', tok))
  end;
  if coalesce((r->>'status')::int, 0) <> 200 then
    return jsonb_build_object('ok', false, 'error', left(fb_private.error_text(r), 200));
  end if;

  if p_action in ('like', 'unlike') then
    update fb_private.live_comments set liked = (p_action = 'like') where camera_id = c.id and id = p_comment;
  elsif p_action in ('hide', 'unhide') then
    update fb_private.live_comments set hidden = (p_action = 'hide') where camera_id = c.id and id = p_comment;
  else
    new_id := r->'body'->>'id';
    select name into club_name from clubs where id = c.club_id;
    if new_id is not null then
      insert into fb_private.live_comments (camera_id, id, name, message, at, mine, parent)
      values (c.id, new_id, left(coalesce(club_name, ''), 80), msg, now(), true,
              case when p_action = 'reply' then p_comment end)
      on conflict (camera_id, id) do update set mine = true, parent = excluded.parent;
    end if;
  end if;
  perform fb_private.fans_touch(c.id);
  return jsonb_build_object('ok', true, 'id', new_id);
end;
$$;

revoke all on function fb_private.fans_latest(uuid) from public;
revoke all on function fb_private.fans_touch(uuid) from public;
revoke all on function public.studio_fans(text, text) from public;
revoke all on function public.studio_comment_source(text, text) from public;
revoke all on function public.studio_comments(text, text, jsonb) from public;
revoke all on function public.fan_act(uuid, text, text, text) from public, anon;
grant execute on function public.studio_fans(text, text) to anon, authenticated;
grant execute on function public.studio_comment_source(text, text) to anon, authenticated;
grant execute on function public.studio_comments(text, text, jsonb) to anon, authenticated;
grant execute on function public.fan_act(uuid, text, text, text) to authenticated;

notify pgrst, 'reload schema';
