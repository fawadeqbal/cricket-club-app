-- The studio's director: one scorer's phone at a time sends the score and
-- the cards for a camera link (outcomes S1 to S7 in the live studio doc).
--
-- * camera_direct() is how the scoring app writes the strip now. The first
--   phone to write becomes the director. Another scorer's phone gets
--   {ok: false, director_name} and shows the stream as view only, with Take
--   over. A director not heard from for 60 s (app closed, phone dead) frees
--   the link for the next phone without asking.
-- * The app calls it every 20 s with no strip, so a quiet over doesn't look
--   like a gone scorer.
-- * director_log keeps the last 20 changes of director (who, when, how).
-- * note is a one-line message for viewers on the score screen ("Rain
--   delay, back at 4:30").

alter table public.live_cameras add column if not exists director text;
alter table public.live_cameras add column if not exists director_user uuid;
alter table public.live_cameras add column if not exists director_name text;
alter table public.live_cameras add column if not exists director_seen_at timestamptz;
alter table public.live_cameras add column if not exists director_log jsonb not null default '[]'::jsonb;
alter table public.live_cameras add column if not exists note text not null default '';
alter table public.live_cameras drop constraint if exists live_cameras_note_check;
alter table public.live_cameras add constraint live_cameras_note_check check (char_length(note) <= 80);

create or replace function public.camera_direct(
  p_id uuid,
  p_device text,
  p_overlay jsonb default null,
  p_seq int default null,
  p_take boolean default false)
returns jsonb
language plpgsql security definer
set search_path = public
as $$
declare
  c live_cameras;
  me text;
  how text;
  fresh boolean := false; -- this phone just became the director
begin
  if p_device is null or length(p_device) < 8 or length(p_device) > 64 then
    raise exception 'bad device' using errcode = '22023';
  end if;
  select * into c from live_cameras where id = p_id for update;
  if c.id is null or not has_club_role(c.club_id, array['owner', 'admin', 'scorer']) then
    raise exception 'not allowed' using errcode = '42501';
  end if;

  if c.director is distinct from p_device then
    if c.director is null then how := 'first';
    elsif p_take then how := 'took over';
    elsif c.director_seen_at is null or c.director_seen_at < now() - interval '60 seconds' then how := 'after a quiet minute';
    else
      return jsonb_build_object('ok', false, 'director_name', c.director_name,
                                'director_seen_at', c.director_seen_at, 'seq', c.overlay_seq);
    end if;
    select coalesce(nullif(trim(cm.name), ''), nullif(trim(p.name), ''), 'A scorer') into me
      from (select 1) one
      left join profiles p on p.id = auth.uid()
      left join club_members cm on cm.club_id = c.club_id and cm.profile_id = auth.uid() and cm.status = 'active';
    fresh := true;
    c.director := p_device;
    c.director_user := auth.uid();
    c.director_name := me;
    c.director_log := (jsonb_build_array(jsonb_build_object('name', me, 'at', now(), 'how', how))
                       || coalesce(c.director_log, '[]'::jsonb));
    if jsonb_array_length(c.director_log) > 20 then
      c.director_log := (select jsonb_agg(e order by i)
                           from jsonb_array_elements(c.director_log) with ordinality t(e, i) where i <= 20);
    end if;
  end if;

  update live_cameras set
    director = c.director,
    director_user = c.director_user,
    director_name = c.director_name,
    director_log = c.director_log,
    director_seen_at = now(),
    -- The newest strip wins: an older one arriving late (offline queue) is
    -- dropped. A new director's strip always goes, whatever its number.
    overlay = case when p_overlay is not null and (fresh or coalesce(p_seq, 0) > overlay_seq)
                   then p_overlay else overlay end,
    overlay_seq = case when p_overlay is not null and fresh then overlay_seq + 1
                       when p_overlay is not null and coalesce(p_seq, 0) > overlay_seq then p_seq
                       else overlay_seq end
  where id = p_id
  returning overlay_seq into c.overlay_seq;

  return jsonb_build_object('ok', true, 'director_name', c.director_name, 'seq', c.overlay_seq);
end;
$$;

revoke all on function public.camera_direct(uuid, text, jsonb, int, boolean) from public, anon;
grant execute on function public.camera_direct(uuid, text, jsonb, int, boolean) to authenticated;
alter function public.camera_direct(uuid, text, jsonb, int, boolean) set statement_timeout = '10s';

-- The studio also draws the scorer's note for viewers.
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
    'director_seen_at', c.director_seen_at);
end;
$$;

notify pgrst, 'reload schema';
