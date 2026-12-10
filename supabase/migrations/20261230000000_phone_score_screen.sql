-- The score screen for This phone lives.
--
-- This phone streams straight to Facebook. When it stops sending (the app
-- closed or went to the background, no internet) or the scorer turns the
-- camera off, the club's relay takes over the same Facebook live with the
-- studio's score screen (the picture it shows when a camera link drops), and
-- hands it back when the phone sends again. Facebook takes a stream back on
-- the same live for 2 to 3 minutes after it drops, so the relay steps in
-- within about 20 s, and at once when the app says it is going away.
--
-- * fb_phone_seen(p_live, p_away, p_overlay): the app is open and wants the
--   live (every 8 s), with the score after each ball; or the app is going
--   away (p_away). Only apps that say p_away (this version on) hand the live
--   to the relay when they go quiet. Older apps call fb_phone_seen(p_live)
--   from 20261229000000_lives_kept.sql once a minute: it stays as it was
--   (it only notes the time), and the relay never takes their live. p_away
--   has no default so the two never match the same call.
-- * fb_phone_mode: the scorer's choice, auto (the phone's camera) or score
--   (camera off: the score screen only). A live can start with the camera off.
-- * studio_stand_ins / studio_stand_in_report: what the relay sends now.
-- * A phone live nothing has been seen from for 30 minutes is ended (was 20).

alter table fb_private.phone_lives
  add column if not exists overlay jsonb, -- the score as the phone last drew it (OverlayData)
  add column if not exists mode text not null default 'auto',
  add column if not exists stand_in_at timestamptz, -- the relay last said it was sending the score screen
  add column if not exists stand_in_state text, -- the relay's last word: starting | sending | retrying | idle
  add column if not exists away boolean not null default false, -- the app said it went to the background
  add column if not exists hands_over boolean not null default false; -- the app lets the relay step in when it goes quiet

do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'phone_lives_mode_check') then
    alter table fb_private.phone_lives add constraint phone_lives_mode_check check (mode in ('auto', 'score'));
  end if;
end;
$$;

-- What the relay is doing for this phone live, for the scorer's phone.
create or replace function fb_private.stand_in_of(o fb_private.phone_lives)
returns text
language sql stable
as $$
  select case
    when o.stand_in_state = 'sending' and o.stand_in_at > now() - interval '30 seconds' then 'sending'
    when o.stand_in_state in ('starting', 'retrying') and o.stand_in_at > now() - interval '30 seconds' then 'starting'
    else null end;
$$;

-- The app is open and wants this live: every 8 s, and with the score after
-- each ball. [p_away]: true when the app is going to the background, so the
-- relay steps in now rather than after 20 s; an app that sends it (true or
-- false) hands the live to the relay whenever it goes quiet. Says what the
-- relay is doing: {stand_in: sending | starting | null, mode}.
create or replace function public.fb_phone_seen(p_live text, p_away boolean, p_overlay jsonb default null)
returns jsonb
language plpgsql security definer
set search_path = public
as $$
declare
  o fb_private.phone_lives;
begin
  select * into o from fb_private.phone_lives where live_id = p_live;
  if o.live_id is null or not has_club_role(o.club_id, array['owner', 'admin', 'scorer']) then
    return null;
  end if;
  update fb_private.phone_lives
     set seen_at = now(), away = coalesce(p_away, false), hands_over = hands_over or p_away is not null,
         overlay = coalesce(p_overlay, overlay)
   where live_id = p_live and ended_at is null
  returning * into o;
  if o.live_id is null then
    return jsonb_build_object('ended', true);
  end if;
  return jsonb_build_object('stand_in', fb_private.stand_in_of(o), 'mode', o.mode);
end;
$$;

-- The scorer's choice for viewers: 'auto' (camera on: the phone's picture,
-- and the score screen while the phone isn't sending) or 'score' (camera
-- off: the score screen only). {wait}: the relay is sending, so the phone
-- waits until it has let go before taking the live back.
create or replace function public.fb_phone_mode(p_live text, p_mode text, p_overlay jsonb default null)
returns jsonb
language plpgsql security definer
set search_path = public
as $$
declare
  o fb_private.phone_lives;
begin
  if p_mode not in ('auto', 'score') then
    raise exception 'unknown mode %', p_mode;
  end if;
  select * into o from fb_private.phone_lives where live_id = p_live;
  if o.live_id is null then
    return jsonb_build_object('ended', true);
  end if;
  if not has_club_role(o.club_id, array['owner', 'admin', 'scorer']) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  update fb_private.phone_lives
     set mode = p_mode, seen_at = now(), away = false, hands_over = true, overlay = coalesce(p_overlay, overlay)
   where live_id = p_live and ended_at is null
  returning * into o;
  if o.live_id is null then
    return jsonb_build_object('ended', true);
  end if;
  return jsonb_build_object('mode', o.mode, 'stand_in', fb_private.stand_in_of(o),
                            'wait', fb_private.stand_in_of(o) is not null);
end;
$$;

-- As in 20261229000000_lives_kept.sql, and coming back also says the
-- scorer's choice and whether the relay was sending (the phone waits a few
-- seconds before taking the live back). {url, live_id, resumed, mode, wait}.
create or replace function public.fb_phone_live(p_destination uuid, p_match uuid, p_title text, p_description text)
returns jsonb
language plpgsql security definer
set search_path = public
set statement_timeout = '30s'
as $$
declare
  d live_destinations;
  tok text;
  o fb_private.phone_lives;
  r jsonb;
  st integer;
  was text;
begin
  select * into d from live_destinations where id = p_destination;
  if d.id is null or not has_club_role(d.club_id, array['owner', 'admin', 'scorer']) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  if not club_has(d.club_id, 'live_stream') then
    raise exception 'Live streaming is a Pro feature. Start the free trial or upgrade to Pro.' using errcode = '42501';
  end if;
  select token into tok from fb_private.pages where club_id = d.club_id and page_id = d.fb_page_id;
  if tok is null then
    raise exception 'The Facebook page isn''t connected. Connect it in More › Facebook live.';
  end if;

  if p_match is not null then
    select * into o from fb_private.phone_lives
     where club_id = d.club_id and match_id = p_match and page_id = d.fb_page_id and ended_at is null
     order by created_at desc
     limit 1;
    if o.live_id is not null then
      was := fb_private.stand_in_of(o);
      r := fb_private.graph('GET', o.live_id, jsonb_build_object('fields', 'status,secure_stream_url', 'access_token', tok));
      st := coalesce((r->>'status')::int, 0);
      if st = 200 and r->'body'->>'status' in ('LIVE', 'LIVE_STOPPED', 'UNPUBLISHED') then
        update fb_private.phone_lives
           set stream_url = coalesce(r->'body'->>'secure_stream_url', stream_url), seen_at = now(), away = false
         where live_id = o.live_id;
        return jsonb_build_object('url', coalesce(r->'body'->>'secure_stream_url', o.stream_url),
                                  'live_id', o.live_id, 'resumed', true, 'mode', o.mode, 'wait', was is not null);
      elsif st not in (200, 400, 404) and o.stream_url is not null then
        -- Facebook out of reach: try the same address.
        update fb_private.phone_lives set seen_at = now(), away = false where live_id = o.live_id;
        return jsonb_build_object('url', o.stream_url, 'live_id', o.live_id, 'resumed', true,
                                  'mode', o.mode, 'wait', was is not null);
      end if;
      -- Facebook has ended it.
      update fb_private.phone_lives set ended_at = now(), note = 'Facebook had ended it' where live_id = o.live_id;
    end if;
  end if;

  r := fb_private.new_live(d.fb_page_id, tok, p_title, p_description);
  if (r->>'status')::int <> 200 or r->'body'->>'secure_stream_url' is null then
    raise exception 'Facebook said: %', fb_private.error_text(r);
  end if;
  insert into fb_private.phone_lives (live_id, club_id, destination_id, page_id, match_id, user_id, stream_url)
  values (r->'body'->>'id', d.club_id, d.id, d.fb_page_id, p_match, auth.uid(), r->'body'->>'secure_stream_url')
  on conflict (live_id) do nothing;
  return jsonb_build_object('url', r->'body'->>'secure_stream_url', 'live_id', r->'body'->>'id', 'resumed', false,
                            'mode', 'auto', 'wait', false);
end;
$$;

-- --------------------------------------------------------- the relay

-- For the relay: the phone lives it sends the score screen to now. A phone
-- live is listed while the scorer has the camera off, while the app is in
-- the background, or while nothing has been heard from the app for 20 s
-- (closed, or no internet), for apps that hand over. It drops off the list
-- as soon as the app is back, so the relay stops and the phone takes the
-- live back. [{id, url, overlay, mode}]
create or replace function public.studio_stand_ins(p_secret text)
returns jsonb
language plpgsql stable security definer
set search_path = public
as $$
begin
  if not relay_private.secret_ok(p_secret) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  if not coalesce((select studio from relay_private.config where id = 1), false) then
    return '[]'::jsonb;
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object('id', o.live_id, 'url', o.stream_url, 'overlay', o.overlay, 'mode', o.mode)
                     order by o.created_at)
      from fb_private.phone_lives o
     where o.ended_at is null
       and o.stream_url is not null
       and o.created_at > now() - interval '12 hours'
       and o.seen_at is not null
       and (o.mode = 'score' or (o.hands_over and (o.away or o.seen_at < now() - interval '20 seconds')))
       and club_has(o.club_id, 'live_stream')
  ), '[]'::jsonb);
end;
$$;

-- For the relay: what it is doing for a phone live (starting, sending,
-- retrying, idle), every 10 s while it sends.
create or replace function public.studio_stand_in_report(p_secret text, p_live text, p_state text, p_note text default '')
returns void
language plpgsql security definer
set search_path = public
as $$
begin
  if not relay_private.secret_ok(p_secret) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  update fb_private.phone_lives
     set stand_in_state = left(p_state, 20),
         stand_in_at = now(),
         note = case when p_state = 'retrying' and coalesce(p_note, '') <> '' then left('Relay: ' || p_note, 200) else note end
   where live_id = p_live;
end;
$$;

-- ---------------------------------------------------------- the sweep

-- As in 20261229000000_lives_kept.sql, with 30 minutes for phone lives: the
-- relay keeps the score screen on while the app is away.
create or replace function fb_private.sweep_lives()
returns integer
language plpgsql
set search_path = fb_private, public
set statement_timeout = '50s'
as $$
declare
  x record;
  n integer := 0;
begin
  for x in
    select distinct l.camera_id
      from (select camera_id, created_at from fb_private.lives where live_id is not null and ended_at is null
            union all
            select camera_id, created_at from fb_private.extra_lives where live_id is not null and ended_at is null) l
      join public.live_cameras c on c.id = l.camera_id
     where l.created_at > now() - interval '12 hours'
       and not public.camera_usable(c)
     limit 5
  loop
    perform fb_private.end_live(x.camera_id);
    n := n + 1;
  end loop;
  for x in
    select live_id from fb_private.phone_lives
     where ended_at is null
       and ((seen_at is null and created_at < now() - interval '5 minutes')
            or seen_at < now() - interval '30 minutes')
     order by created_at
     limit 5
  loop
    perform fb_private.end_phone_live(x.live_id, 'Nothing was sent to it for a while');
    n := n + 1;
  end loop;
  return n;
end;
$$;

revoke all on function fb_private.stand_in_of(fb_private.phone_lives) from public;
revoke all on function fb_private.sweep_lives() from public;
revoke all on function public.fb_phone_seen(text, boolean, jsonb) from public, anon;
revoke all on function public.fb_phone_mode(text, text, jsonb) from public, anon;
revoke all on function public.fb_phone_live(uuid, uuid, text, text) from public, anon;
revoke all on function public.studio_stand_ins(text) from public;
revoke all on function public.studio_stand_in_report(text, text, text, text) from public;
grant execute on function public.fb_phone_seen(text, boolean, jsonb) to authenticated;
grant execute on function public.fb_phone_mode(text, text, jsonb) to authenticated;
grant execute on function public.fb_phone_live(uuid, uuid, text, text) to authenticated;
grant execute on function public.studio_stand_ins(text) to anon, authenticated;
grant execute on function public.studio_stand_in_report(text, text, text, text) to anon, authenticated;

notify pgrst, 'reload schema';
