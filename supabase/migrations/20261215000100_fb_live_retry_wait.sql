-- Wait before asking Facebook for a new live again after it said no.
--
-- The relay asks for the Facebook address every few seconds while a camera
-- is on air and has none. Each ask that gets as far as Facebook creates a
-- live there, which costs the app part of its hourly allowance. When starts
-- were failing, the retries used it all up and Facebook answered
-- "(#4) Application request limit reached" for the rest of the hour.
--
-- Now, after Facebook gave an error for a camera link, live_target doesn't
-- call Facebook again for that link for a while: 2 minutes when Facebook
-- says the app is over its limit (#4, #17, #32, #613), 30 seconds for any
-- other error. The relay keeps showing the saved error meanwhile, since
-- relay_report shows errors from the last 2 minutes.
--
-- The rest of live_target is as in 20261211000000_fb_connect.sql.

create or replace function fb_private.live_target(c public.live_cameras, p_page text)
returns text
language plpgsql
set search_path = fb_private, public
as $$
declare
  tok text;
  l fb_private.lives;
  r jsonb;
  club_name text;
begin
  select token into tok from fb_private.pages where club_id = c.club_id and page_id = p_page;
  if tok is null then
    perform fb_private.note(c.id, 'The Facebook page isn''t connected any more. Connect it again in More › Facebook live.');
    return null;
  end if;
  select * into l from fb_private.lives where camera_id = c.id;
  if l.live_id is not null and l.ended_at is null and l.page_id = p_page then
    r := fb_private.graph('GET', l.live_id, jsonb_build_object('fields', 'status,secure_stream_url', 'access_token', tok));
    if (r->>'status')::int = 200
       and r->'body'->>'status' in ('LIVE', 'LIVE_STOPPED', 'UNPUBLISHED', 'SCHEDULED_LIVE', 'SCHEDULED_UNPUBLISHED') then
      return coalesce(r->'body'->>'secure_stream_url', l.stream_url);
    end if;
    -- Facebook ended it (the camera was away too long): start another.
  end if;
  -- Facebook said no a moment ago: don't spend another call on it yet.
  if l.error_at is not null and l.error_at > now() - (case
       when l.error ~ '^\(#(4|17|32|613)\)' then interval '2 minutes'
       else interval '30 seconds' end) then
    return null;
  end if;
  select name into club_name from clubs where id = c.club_id;
  r := fb_private.new_live(p_page, tok, c.title,
         concat_ws(' · ', nullif(c.subtitle, ''), club_name));
  if (r->>'status')::int <> 200 or r->'body'->>'secure_stream_url' is null then
    perform fb_private.note(c.id, fb_private.error_text(r));
    return null;
  end if;
  insert into fb_private.lives (camera_id, page_id, live_id, stream_url, created_at, ended_at, error, error_at)
  values (c.id, p_page, r->'body'->>'id', r->'body'->>'secure_stream_url', now(), null, null, null)
  on conflict (camera_id) do update set
    page_id = excluded.page_id, live_id = excluded.live_id, stream_url = excluded.stream_url,
    created_at = now(), ended_at = null, error = null, error_at = null;
  return r->'body'->>'secure_stream_url';
end;
$$;

revoke all on function fb_private.live_target(public.live_cameras, text) from public;

notify pgrst, 'reload schema';
