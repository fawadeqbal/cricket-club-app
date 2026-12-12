-- Go live without Facebook: a live can go to the club's website only.
--
-- * club_live.website_only: the club's last choice was the website alone,
--   so the next match doesn't pick its Facebook page again by itself.
-- * studio_links: a camera link with no Facebook place is a studio live
--   too (the studio always sends the club's live page first).
-- * studio_feed: 'places' is 0 for a website-only link, so the studio
--   doesn't keep asking for Facebook addresses that will never come.

alter table public.club_live add column if not exists website_only boolean not null default false;

-- studio_feed sends drone_cut_at (added live by the drone states work,
-- 20270116000000_drone_states.sql); kept here too so either order works.
alter table public.live_cameras add column if not exists drone_cut_at timestamptz;

create or replace function public.studio_links(p_secret text)
returns setof text
language plpgsql security definer
set search_path to 'public'
as $$
begin
  if not relay_private.secret_ok(p_secret) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  update relay_private.config set studio_seen_at = now()
   where id = 1 and (studio_seen_at is null or studio_seen_at < now() - interval '60 seconds');
  if not coalesce((select studio from relay_private.config where id = 1), false) then
    return;
  end if;
  return query
    select c.token from live_cameras c
     where camera_usable(c) and (c.on_air_at is not null or c.live_since is not null);
end;
$$;
revoke execute on function public.studio_links(text) from public, anon, authenticated;
grant execute on function public.studio_links(text) to service_role;

create or replace function public.studio_feed(p_token text, p_secret text)
returns jsonb
language plpgsql stable security definer
set search_path to 'public'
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
    -- Facebook places only: the club's website is always on.
    'places', case when c.destination_id is null then 0 else 1 + cardinality(c.extra_destinations) end,
    'retry_at', c.retry_at,
    'drone_key', c.drone_key,
    'drone_show', c.drone_show,
    'drone_cut_at', c.drone_cut_at,
    'drone_left', case when c.drone_until is null then null
                       else greatest(0, extract(epoch from c.drone_until - now()))::int end);
end;
$$;
revoke execute on function public.studio_feed(text, text) from public, anon, authenticated;
grant execute on function public.studio_feed(text, text) to service_role;
