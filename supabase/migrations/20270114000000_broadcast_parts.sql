-- Live streaming split, stage 1: the four parts as their own read models.
--
-- The design ("Live streaming: separated design") splits one live into
--   broadcasts         the live session of a match
--   broadcast_sources  what feeds it: the camera link, the drone
--   studio_state       how the picture looks: title, strip, background
--   broadcast_outputs  where it goes: the club website, each Facebook place
--   live_accounts()    the connected Facebook accounts and when their
--                      login ends
--
-- Today all of it lives in one live_cameras row. This stage puts each part
-- behind its own view, with the same row-level rules as live_cameras
-- (security_invoker), so the app, the studio and the website can move to
-- the parts one at a time. Nothing is copied and nothing writes here, so a
-- match that is live while this lands carries on as before. A later stage
-- turns the views into tables and keeps live_cameras as the view instead.

-- --------------------------------------------------------------- broadcasts
create or replace view public.broadcasts with (security_invoker = true) as
select c.id,
       c.club_id,
       c.match_id,
       case when c.state = 'ended' or c.ended_at is not null then 'ended'
            when c.stop_requested then 'ending'
            when c.live_since is not null or c.on_air_at is not null then 'live'
            else 'setup' end as state,
       c.created_at,
       c.on_air_at,
       c.live_since,
       c.ended_at,
       c.end_at,
       c.auto,
       c.created_by,
       c.stop_requested,
       c.updated_at
  from public.live_cameras c;
comment on view public.broadcasts is 'One live session of a match (stage 1: a view over live_cameras).';

-- -------------------------------------------------------- broadcast_sources
create or replace view public.broadcast_sources with (security_invoker = true) as
select c.id as broadcast_id,
       c.club_id,
       'camera_link'::text as kind,
       c.token,
       c.state,
       c.camera as device,
       c.camera_seen_at as seen_at,
       c.secure,
       c.approval,
       c.join_until,
       c.pair_code,
       c.pair_until,
       null::text as show,
       null::timestamptz as show_until
  from public.live_cameras c
union all
select c.id,
       c.club_id,
       'drone',
       null,
       case when c.drone_show = 'off' then 'standby' else 'on_screen' end,
       null,
       null,
       null,
       null,
       null,
       null,
       null,
       c.drone_show,
       c.drone_until
  from public.live_cameras c;
comment on view public.broadcast_sources is 'What feeds a broadcast: the camera link and the drone.';

-- ------------------------------------------------------------- studio_state
create or replace view public.studio_state with (security_invoker = true) as
select c.id as broadcast_id,
       c.club_id,
       c.title,
       c.subtitle,
       c.overlay,
       c.overlay_seq,
       c.show_strip,
       c.show_popups,
       c.background,
       c.note,
       c.director,
       c.director_name,
       c.director_seen_at,
       c.studio->>'background' as showing,
       case when (c.studio->>'at')::timestamptz > now() - interval '45 seconds' then true else false end as studio_heard
  from public.live_cameras c;
comment on view public.studio_state is 'How the picture of a broadcast looks.';

-- -------------------------------------------------------- broadcast_outputs
-- One place's state, as the app works it out (CameraLink.place):
-- ended, failed, live (sending), made (Facebook made the video) or waiting.
create or replace function public.output_state(c public.live_cameras, p_dest uuid)
returns text
language sql
stable
set search_path to 'public'
as $$
  with x as (
    select coalesce(c.lives->(p_dest::text), '{}'::jsonb) as p,
           c.studio->'targets'->>(p_dest::text) as target,
           p_dest = c.destination_id as main,
           c.state = 'ended' or c.ended_at is not null as gone
  ), y as (
    select x.*,
           x.target = 'sending'
             or (x.main and x.target is null
                 and ((c.relay->>'state') = 'sending' or (c.studio->>'output') = 'sending')) as sending
      from x
  )
  select case
           when y.p ? 'ended' or y.gone then 'ended'
           when y.target = 'failed' or (y.p->>'state' = 'failed' and not y.sending) then 'failed'
           when y.sending and (y.p->>'state' = 'made' or y.main) then 'live'
           when y.p->>'state' = 'made' then 'made'
           else 'waiting'
         end
    from y;
$$;

create or replace view public.broadcast_outputs with (security_invoker = true) as
select c.id as broadcast_id,
       c.club_id,
       0 as position,
       'website'::text as kind,
       null::uuid as destination_id,
       case when c.state = 'ended' or c.ended_at is not null then 'ended'
            when coalesce(c.studio->>'web', c.studio->>'output') = 'sending'
                 and (c.studio->>'at')::timestamptz > now() - interval '45 seconds' then 'live'
            when c.studio->>'web' = 'retrying' then 'retrying'
            else 'waiting' end as state,
       null::text as error,
       null::text as url,
       null::int as viewers,
       null::int as peak,
       null::timestamptz as since,
       null::timestamptz as ended
  from public.live_cameras c
union all
select c.id,
       c.club_id,
       d.n::int,
       'facebook',
       d.dest,
       public.output_state(c, d.dest),
       nullif(c.lives->(d.dest::text)->>'error', ''),
       c.lives->(d.dest::text)->>'url',
       (c.lives->(d.dest::text)->>'viewers')::int,
       (c.lives->(d.dest::text)->>'peak')::int,
       (c.lives->(d.dest::text)->>'since')::timestamptz,
       (c.lives->(d.dest::text)->>'ended')::timestamptz
  from public.live_cameras c
  cross join lateral (
    select dest, min(n) as n
      from unnest(array[c.destination_id] || coalesce(c.extra_destinations, '{}'::uuid[])) with ordinality as u(dest, n)
     where dest is not null
     group by dest
  ) d;
comment on view public.broadcast_outputs is 'Where a broadcast goes: the club website (always) and each Facebook place.';

-- ------------------------------------------------------------ live_accounts
-- The connected Facebook accounts of a club, with the places each one
-- holds and when its login ends. Tokens stay in fb_private.
create or replace function public.live_accounts(p_club uuid)
returns table (provider text, account_id text, name text, places int, login_ends timestamptz)
language sql
stable
security definer
set search_path to 'public', 'fb_private'
as $$
  select 'facebook',
         coalesce(d.fb_account_id, d.fb_page_id, d.id::text),
         max(coalesce(d.fb_account_name, d.name)),
         count(*)::int,
         min(p.expires_at)
    from live_destinations d
    left join fb_private.pages p on p.club_id = d.club_id and p.page_id = d.fb_page_id
   where d.club_id = p_club
     and has_club_role(p_club, array['owner', 'admin', 'scorer'])
   group by coalesce(d.fb_account_id, d.fb_page_id, d.id::text)
   order by 3;
$$;
revoke execute on function public.live_accounts(uuid) from public, anon;
grant execute on function public.live_accounts(uuid) to authenticated, service_role;

revoke all on public.broadcasts, public.broadcast_sources, public.studio_state, public.broadcast_outputs from anon;
grant select on public.broadcasts, public.broadcast_sources, public.studio_state, public.broadcast_outputs to authenticated, service_role;
revoke execute on function public.output_state(public.live_cameras, uuid) from public, anon;
grant execute on function public.output_state(public.live_cameras, uuid) to authenticated, service_role;
