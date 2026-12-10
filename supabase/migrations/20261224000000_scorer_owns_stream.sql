-- Only the scorer starts and ends a live stream. A camera phone (a guest
-- with the camera link) sends its picture and nothing more:
--
-- * A camera that says it ended, while the scorer hasn't stopped the link,
--   only leaves: the link goes back to waiting for a camera and the studio
--   carries on with the score screen. Before, it ended the whole stream.
-- * With the studio on, a camera that says it is live before the scorer
--   tapped Go live counts as waiting, so live_since stays empty and the
--   link doesn't go on air (studio_links() puts a link on air from on_air_at
--   or live_since).
-- * The answer tells the camera page whether the studio is on and whether
--   the scorer has gone live, so the page sends its picture from then on by
--   itself, with no Go live button of its own.

create or replace function relay_private.camera_report_any(p_token text, p_state text, p_camera jsonb, p_seq integer)
returns jsonb
language plpgsql security definer
set search_path = public
as $$
declare
  c public.live_cameras;
  st text := p_state;
  studio_on boolean := coalesce((select studio from relay_private.config where id = 1), false);
begin
  if p_state not in ('waiting', 'live', 'reconnecting', 'ended') then
    raise exception 'bad state';
  end if;
  if p_camera is not null and length(p_camera::text) > 2000 then
    raise exception 'camera info too long';
  end if;
  select * into c from live_cameras where token = upper(trim(p_token)) for update;
  if not found then
    return jsonb_build_object('state', 'missing');
  end if;
  if c.state = 'ended' then
    return jsonb_build_object('state', 'ended', 'stop', true);
  end if;
  if not camera_usable(c) and p_state <> 'ended' then
    return jsonb_build_object('state', 'ok', 'stop', true);
  end if;
  if p_state = 'ended' and camera_usable(c) then
    st := 'waiting';
  elsif studio_on and c.on_air_at is null and c.live_since is null and p_state in ('live', 'reconnecting') then
    st := 'waiting';
  end if;
  update live_cameras set
    state = st,
    camera = coalesce(p_camera, camera),
    camera_seen_at = now(),
    live_since = case when st = 'live' and live_since is null then now() else live_since end,
    ended_at = case when st = 'ended' then now() else ended_at end
  where id = c.id;
  return jsonb_build_object(
    'state', 'ok', 'stop', c.stop_requested or p_state = 'ended',
    'overlay', case when c.overlay_seq <> coalesce(p_seq, -1) then c.overlay end,
    'overlay_seq', c.overlay_seq,
    'show_strip', c.show_strip, 'show_popups', c.show_popups,
    'relay', c.relay,
    'studio', studio_on,
    'on_air', c.on_air_at is not null or (c.live_since is not null and studio_on));
end;
$$;
revoke all on function relay_private.camera_report_any(text, text, jsonb, integer) from public, anon, authenticated;

notify pgrst, 'reload schema';
