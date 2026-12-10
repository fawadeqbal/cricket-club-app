-- Fans in the commentary, and the live shown like a Facebook post.
--
-- * matches.fan_notes: the fans' comments the scorer's phone put in the
--   match commentary (picked there: questions, comments the club liked or
--   answered, ones several fans liked, and ones the scorer pinned). The app
--   leaves the column out until it exists, so this can go in after the app.
-- * live_comments.like_count: how many people liked each comment, read with
--   the comments once a minute. fans.latest gives it as likes.
-- * Facebook's comments now come with their replies (filter stream) and the
--   comment each reply answers (parent), so the app can thread them the way
--   Facebook does. Should Facebook turn the new fields down, the read falls
--   back to the old one.
-- * fan_act: edit and delete, for the club's own comments and replies.
-- * fan_live_url(camera): the live video's address on Facebook, for Open in
--   Facebook (a profile live, where Facebook doesn't share comments).

alter table public.matches add column if not exists fan_notes jsonb;

alter table fb_private.live_comments add column if not exists like_count integer not null default 0;
alter table fb_private.lives add column if not exists permalink text;

create or replace function fb_private.fans_latest(p_camera uuid)
returns jsonb
language sql stable
set search_path = fb_private, public
as $$
  select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
           'id', z.id, 'name', z.name, 'text', z.message, 'at', z.at,
           'liked', nullif(z.liked, false), 'hidden', nullif(z.hidden, false),
           'mine', nullif(z.mine, false), 'parent', z.parent,
           'likes', nullif(z.like_count, 0))) order by z.at desc), '[]'::jsonb)
    from (select * from fb_private.live_comments
           where camera_id = p_camera order by at desc nulls last limit 30) z;
$$;

-- As in 20261216000000_fb_fans.sql, with like counts and replies.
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
                   'comments.filter(stream).order(reverse_chronological).limit(50).summary(total_count)'
                   '{id,message,created_time,like_count,parent{id},from{id,name}}',
         'access_token', tok));
  if coalesce((r->>'status')::int, 0) <> 200 then
    -- The read as it was before, should Facebook refuse the new fields.
    r := fb_private.graph('GET', l.live_id, jsonb_build_object(
           'fields', 'live_views,reactions.limit(0).summary(total_count),'
                     'comments.order(reverse_chronological).limit(50).summary(total_count)'
                     '{id,message,created_time,from{id,name}}',
           'access_token', tok));
  end if;
  b := r->'body';
  if coalesce((r->>'status')::int, 0) <> 200 then
    f := f || jsonb_build_object('error', left(fb_private.error_text(r), 160), 'at', now());
    update public.live_cameras set fans = f where id = c.id;
    return f;
  end if;

  insert into fb_private.live_comments as lc (camera_id, id, name, from_id, message, at, like_count, parent)
  select c.id, x->>'id', left(coalesce(x->'from'->>'name', ''), 80), x->'from'->>'id',
         left(coalesce(x->>'message', ''), 500), (x->>'created_time')::timestamptz,
         case when x->>'like_count' ~ '^[0-9]+$' then (x->>'like_count')::int else 0 end,
         nullif(x->'parent'->>'id', '')
    from jsonb_array_elements(case when jsonb_typeof(b->'comments'->'data') = 'array'
                                   then b->'comments'->'data' else '[]'::jsonb end) as x
   where x->>'id' is not null
  on conflict (camera_id, id) do update
    set message = excluded.message,
        name = excluded.name,
        like_count = greatest(lc.like_count, excluded.like_count),
        parent = coalesce(lc.parent, excluded.parent);

  -- Votes for the poll on the strip (replies don't vote).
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

  viewers := case when b->>'live_views' ~ '^[0-9]+$' then (b->>'live_views')::int end;
  f := jsonb_strip_nulls(jsonb_build_object(
    'viewers', viewers,
    'peak', nullif(greatest(coalesce((f->>'peak')::int, 0), coalesce(viewers, 0)), 0),
    'reactions', (b->'reactions'->'summary'->>'total_count')::int,
    'comments', coalesce((b->'comments'->'summary'->>'total_count')::int,
                         (select count(*)::int from fb_private.live_comments where camera_id = c.id)),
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

-- The scorer's actions on comments: like, unlike, hide, unhide, reply and
-- post as before; edit and delete for the club's own.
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
      insert into fb_private.live_comments (camera_id, id, name, message, at, mine, parent)
      values (c.id, new_id, left(coalesce(club_name, ''), 80), left(msg, 500), now(), true,
              case when p_action = 'reply' then p_comment end)
      on conflict (camera_id, id) do update set mine = true, parent = excluded.parent;
    end if;
  end if;
  perform fb_private.fans_touch(c.id);
  return jsonb_build_object('ok', true, 'id', new_id);
end;
$$;

-- The live video's address on Facebook, asked once and kept. Null when
-- Facebook doesn't say.
create or replace function public.fan_live_url(p_camera uuid)
returns text
language plpgsql security definer
set search_path = public
set statement_timeout = '10s'
as $$
declare
  c public.live_cameras;
  l fb_private.lives;
  tok text;
  r jsonb;
  url text;
begin
  select * into c from live_cameras where id = p_camera;
  if c.id is null or not has_club_role(c.club_id, array['owner', 'admin', 'scorer']) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  select * into l from fb_private.lives where camera_id = c.id;
  if l.live_id is null then
    return null;
  end if;
  if l.permalink is not null then
    return l.permalink;
  end if;
  select token into tok from fb_private.pages where club_id = c.club_id and page_id = l.page_id;
  if tok is null then
    return null;
  end if;
  begin
    r := fb_private.graph('GET', l.live_id, jsonb_build_object('fields', 'permalink_url', 'access_token', tok));
    url := r->'body'->>'permalink_url';
  exception when others then
    return null;
  end;
  if coalesce(url, '') = '' then
    return null;
  end if;
  if url !~ '^https://' then
    url := 'https://www.facebook.com' || case when left(url, 1) = '/' then '' else '/' end || url;
  end if;
  update fb_private.lives set permalink = url where camera_id = c.id;
  return url;
end;
$$;

revoke all on function fb_private.fans_latest(uuid) from public;
revoke all on function fb_private.refresh_fans(public.live_cameras) from public;
revoke all on function public.fan_act(uuid, text, text, text) from public, anon;
revoke all on function public.fan_live_url(uuid) from public, anon;
grant execute on function public.fan_act(uuid, text, text, text) to authenticated;
grant execute on function public.fan_live_url(uuid) to authenticated;

notify pgrst, 'reload schema';
