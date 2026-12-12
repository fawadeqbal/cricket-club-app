-- The drone's states (see relay/README.md, Drone).
--
-- * drone_cut_at: when the scorer started the cut on screen now. The app sets
--   it with each new cut (a swap between full and corner keeps it). The
--   studio ends a cut whose drone was lost on screen, and says which in
--   studio.drone_cut_lost, so a drone that reconnects doesn't come back on
--   by itself: the scorer starts a new cut.
-- * The studio reports the connection in studio.drone_state (none,
--   connecting, nopicture, ready, weak, lost, gone), with drone_fps,
--   drone_size and drone_seen. No change here: studio is free-form jsonb.

alter table public.live_cameras add column if not exists drone_cut_at timestamptz;

-- As in 20270113000000_live_website_choice.sql, with drone_cut_at.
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
    -- Seconds left, so the studio's clock and the database's needn't agree.
    'drone_left', case when c.drone_until is null then null
                       else greatest(0, extract(epoch from c.drone_until - now()))::int end);
end;
$$;
revoke execute on function public.studio_feed(text, text) from public, anon, authenticated;
grant execute on function public.studio_feed(text, text) to service_role;

notify pgrst, 'reload schema';
