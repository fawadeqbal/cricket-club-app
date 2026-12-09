-- The club's own live page: the public match page plays the studio's
-- picture over WebRTC, under a second behind the ground, while Facebook is
-- 8 to 15 seconds behind.
--
-- public_watch(code) gives the page the relay's WHEP address for a public
-- match whose camera link the studio is sending right now (it reports at
-- least every 20 s), or null. The address names watch_<id>, where id is the
-- start of the SHA-256 of the link's token: the page never learns the token,
-- which lets a camera in.

create or replace function public.public_watch(code text)
returns jsonb
language plpgsql stable security definer
set search_path = public, extensions
as $$
declare
  m record;
  c live_cameras;
  v_relay text;
begin
  select x.id, x.is_public into m
    from matches x
   where x.short_id = lower(left(replace(code, '-', ''), 8))
     and (length(code) < 36 or x.id::text = lower(code))
   order by x.created_at
   limit 1;
  if not found or not m.is_public then
    return null;
  end if;
  select url into v_relay from relay_private.config where id = 1 and studio;
  if coalesce(v_relay, '') = '' then
    return null;
  end if;
  select * into c from live_cameras l
   where l.match_id = m.id::text and camera_usable(l)
     and l.studio->>'output' = 'sending'
     and (l.studio->>'at')::timestamptz > now() - interval '45 seconds'
   order by l.created_at desc
   limit 1;
  if c.id is null then
    return null;
  end if;
  return jsonb_build_object(
    'whep', rtrim(v_relay, '/') || '/watch_' || left(encode(digest(c.token, 'sha256'), 'hex'), 16) || '/whep',
    'showing', c.studio->>'background');
end;
$$;

revoke all on function public.public_watch(text) from public;
grant execute on function public.public_watch(text) to anon, authenticated;
alter function public.public_watch(text) set statement_timeout = '5s';

notify pgrst, 'reload schema';
