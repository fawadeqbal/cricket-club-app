-- Profile lives come out "Only me" even when the audience is Public.
--
-- Facebook ignores the privacy sent when a live video is created on a
-- person's profile and saves it as SELF (Only me). Setting the same privacy
-- on the live video straight after creating it works. So new_live now sends
-- the privacy again as an update, right after Facebook creates the live.
--
-- Pages are unchanged: their lives are public unless the audience is
-- only_me (status UNPUBLISHED).

create or replace function fb_private.new_live(p_page text, p_token text, p_title text, p_description text)
returns jsonb
language plpgsql
set search_path = fb_private, public
as $$
declare
  k text;
  aud text;
  priv text;
  params jsonb;
  r jsonb;
begin
  select p.kind, coalesce(d.audience, 'public') into k, aud
    from fb_private.pages p
    left join live_destinations d on d.club_id = p.club_id and d.fb_page_id = p.page_id
   where p.page_id = p_page and p.token = p_token
   limit 1;
  aud := coalesce(aud, 'public');
  params := jsonb_build_object(
    'status', 'LIVE_NOW',
    'title', left(coalesce(nullif(p_title, ''), 'Cricket live'), 250),
    'description', left(coalesce(p_description, ''), 1000),
    'access_token', p_token);
  if k = 'profile' then
    priv := case aud
      when 'friends' then '{"value":"ALL_FRIENDS"}'
      when 'only_me' then '{"value":"SELF"}'
      else '{"value":"EVERYONE"}' end;
    params := params || jsonb_build_object('privacy', priv);
  elsif aud = 'only_me' then
    -- Only the page's admins see it, in Live Producer and the page's videos.
    params := params || jsonb_build_object('status', 'UNPUBLISHED');
  end if;
  r := fb_private.graph('POST', p_page || '/live_videos', params);
  if k = 'profile' and (r->>'status')::int = 200 and r->'body'->>'id' is not null then
    -- If this fails the live still runs (as Only me), so don't stop for it.
    perform fb_private.graph('POST', r->'body'->>'id',
      jsonb_build_object('privacy', priv, 'access_token', p_token));
  end if;
  return r;
end;
$$;

revoke all on function fb_private.new_live(text, text, text, text) from public;

notify pgrst, 'reload schema';
