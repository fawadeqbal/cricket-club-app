-- Who can watch a connected page's or profile's live video.
--
-- live_destinations.audience, set in the app for each connected page or
-- profile, is used when the server starts a match's live video:
--
--   audience   profile                    page
--   public     privacy EVERYONE           status LIVE_NOW (public)
--   friends    privacy ALL_FRIENDS        (not for pages: public)
--   only_me    privacy SELF               status UNPUBLISHED (page admins only)
--
-- A stream key's audience is set in Facebook Live Producer instead.

alter table public.live_destinations add column if not exists audience text not null default 'public';
alter table public.live_destinations drop constraint if exists live_destinations_audience_check;
alter table public.live_destinations add constraint live_destinations_audience_check
  check (audience in ('public', 'friends', 'only_me'));

create or replace function fb_private.new_live(p_page text, p_token text, p_title text, p_description text)
returns jsonb
language plpgsql
set search_path = fb_private, public
as $$
declare
  k text;
  aud text;
  params jsonb;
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
    params := params || jsonb_build_object('privacy', case aud
      when 'friends' then '{"value":"ALL_FRIENDS"}'
      when 'only_me' then '{"value":"SELF"}'
      else '{"value":"EVERYONE"}' end);
  elsif aud = 'only_me' then
    -- Only the page's admins see it, in Live Producer and the page's videos.
    params := params || jsonb_build_object('status', 'UNPUBLISHED');
  end if;
  return fb_private.graph('POST', p_page || '/live_videos', params);
end;
$$;

revoke all on function fb_private.new_live(text, text, text, text) from public;

notify pgrst, 'reload schema';
