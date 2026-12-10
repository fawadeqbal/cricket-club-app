-- Facebook Login on another device.
--
-- On mobile data, some networks open Facebook in their own "Data mode" or
-- "Free mode", and the login page in the app's tab can stay blank. The
-- owner can then open the login link on another phone or a computer (on
-- Wi-Fi): fb-oauth runs the same login there with the state "<code>.r",
-- keeps the result aside under the same code, and shows a page that says to
-- go back to the app. The app asks fb_connect_result(code) every few
-- seconds and carries on with the choice, as if the tab had come back.

alter table fb_private.choices add column if not exists state text;
create index if not exists choices_state_idx on fb_private.choices (state);

-- As in 20261218000000_fb_accounts.sql, plus the login's code.
create or replace function public.fb_connect_offer(p_state text, p_account jsonb, p_items jsonb)
returns jsonb
language plpgsql security definer
set search_path = public, extensions
as $$
declare
  st fb_private.oauth_states;
  c text;
begin
  delete from fb_private.oauth_states where state = p_state and created_at > now() - interval '30 minutes'
  returning * into st;
  if st.club_id is null then
    return jsonb_build_object('state', 'expired');
  end if;
  if coalesce(p_account->>'id', '') = '' or jsonb_array_length(coalesce(p_items, '[]'::jsonb)) = 0 then
    return jsonb_build_object('state', 'nothing');
  end if;
  delete from fb_private.choices where created_at < now() - interval '1 hour';
  c := encode(gen_random_bytes(24), 'hex');
  insert into fb_private.choices (id, club_id, user_id, account_id, account_name, items, state)
  values (c, st.club_id, st.user_id, p_account->>'id', left(coalesce(p_account->>'name', ''), 120), p_items, p_state);
  return jsonb_build_object('state', 'ok', 'choice', c);
end;
$$;
revoke all on function public.fb_connect_offer(text, jsonb, jsonb) from public, anon, authenticated;
grant execute on function public.fb_connect_offer(text, jsonb, jsonb) to service_role;

-- For the app while the login happens on another device: {state: ok,
-- choice} once Facebook is done, {state: waiting} until then, {state:
-- expired} after 30 minutes or when it was never started.
create or replace function public.fb_connect_result(p_state text)
returns jsonb
language plpgsql stable security definer
set search_path = public
as $$
declare
  ch fb_private.choices;
  st fb_private.oauth_states;
begin
  select * into ch from fb_private.choices
   where state = p_state and created_at > now() - interval '30 minutes'
   order by created_at desc limit 1;
  if ch.id is not null then
    if not has_club_role(ch.club_id, array['owner', 'admin']) then
      raise exception 'not allowed' using errcode = '42501';
    end if;
    return jsonb_build_object('state', 'ok', 'choice', ch.id);
  end if;
  select * into st from fb_private.oauth_states
   where state = p_state and created_at > now() - interval '30 minutes';
  if st.club_id is null then
    return jsonb_build_object('state', 'expired');
  end if;
  if not has_club_role(st.club_id, array['owner', 'admin']) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  return jsonb_build_object('state', 'waiting');
end;
$$;
revoke all on function public.fb_connect_result(text) from public, anon;
grant execute on function public.fb_connect_result(text) to authenticated;

notify pgrst, 'reload schema';
