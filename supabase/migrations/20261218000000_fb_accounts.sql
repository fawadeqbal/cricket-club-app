-- One Facebook login for pages and the profile, then the owner picks what
-- to use, grouped under each Facebook account. Several accounts can be added.
--
-- 1. fb_connect_start(club, 'all') gives the one-time code. The app opens
--    fb-oauth with it in a tab that closes by itself when Facebook is done.
-- 2. fb-oauth asks Facebook for page and profile permissions at once, then
--    hands the person's profile and every page they manage, with tokens, to
--    fb_connect_offer(). That keeps them aside for 30 minutes under a new
--    code and sends the tab back to the app with it.
-- 3. The app shows fb_connect_options(code): the account and its profile and
--    pages, without tokens, ticked when already in use.
-- 4. fb_connect_choose(code, ids) keeps the ticked ones as places to go live
--    and drops the account's others. Tokens of pages not picked are never kept.

alter table public.live_destinations add column if not exists fb_account_id text;
alter table public.live_destinations add column if not exists fb_account_name text;

-- Connected before: the profile is its own account; a page was connected by
-- someone whose name was kept.
update public.live_destinations d
   set fb_account_id = case when d.kind = 'profile' then d.fb_page_id else d.fb_account_id end,
       fb_account_name = coalesce(d.fb_account_name, nullif(p.connected_by, ''))
  from fb_private.pages p
 where p.club_id = d.club_id and p.page_id = d.fb_page_id and d.fb_page_id is not null;

create table if not exists fb_private.choices (
  id text primary key,
  club_id uuid not null references public.clubs(id) on delete cascade,
  user_id uuid,
  account_id text not null,
  account_name text not null default '',
  items jsonb not null default '[]'::jsonb, -- [{id, name, kind, category, token, expires_at}]
  created_at timestamptz not null default now()
);

drop function if exists public.fb_connect_start(uuid, text);
create or replace function public.fb_connect_start(p_club_id uuid, p_kind text default 'page')
returns text
language plpgsql security definer
set search_path = public, extensions
as $$
declare
  s text;
begin
  if not has_club_role(p_club_id, array['owner', 'admin']) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  if coalesce(p_kind, 'page') not in ('page', 'profile', 'all') then
    raise exception 'bad kind';
  end if;
  delete from fb_private.oauth_states where created_at < now() - interval '1 hour';
  s := encode(gen_random_bytes(24), 'hex');
  insert into fb_private.oauth_states (state, club_id, user_id, kind)
  values (s, p_club_id, auth.uid(), coalesce(p_kind, 'page'));
  return s;
end;
$$;

-- The older apps' logins (pages only, or the profile only) note the account too.
create or replace function public.fb_connect_save(p_state text, p_user text, p_pages jsonb)
returns jsonb
language plpgsql security definer
set search_path = public
as $$
declare
  st fb_private.oauth_states;
  p jsonb;
  k text;
  dest uuid;
  first_dest uuid;
  names text[] := '{}';
  cur uuid;
  cur_is_key boolean;
begin
  delete from fb_private.oauth_states where state = p_state and created_at > now() - interval '30 minutes'
  returning * into st;
  if st.club_id is null then
    return jsonb_build_object('state', 'expired');
  end if;
  for p in select * from jsonb_array_elements(coalesce(p_pages, '[]'::jsonb)) loop
    continue when coalesce(p->>'id', '') = '' or coalesce(p->>'token', '') = '';
    k := coalesce(p->>'kind', 'page');
    -- A login started for pages saves pages; one for a profile, the profile.
    continue when k <> st.kind;
    insert into fb_private.pages (club_id, page_id, token, connected_by, connected_at, kind, expires_at)
    values (st.club_id, p->>'id', p->>'token', left(p_user, 120), now(), k,
            nullif(p->>'expires_at', '')::timestamptz)
    on conflict (club_id, page_id) do update set token = excluded.token, connected_by = excluded.connected_by,
      connected_at = now(), kind = excluded.kind, expires_at = excluded.expires_at;
    select id into dest from live_destinations where club_id = st.club_id and fb_page_id = p->>'id';
    if dest is null then
      dest := gen_random_uuid();
      insert into live_destinations (id, club_id, name, kind, stream_key, fb_page_id, created_by,
                                     fb_account_id, fb_account_name)
      values (dest, st.club_id, left(coalesce(p->>'name', ''), 80), k, '', p->>'id', st.user_id,
              case when k = 'profile' then p->>'id' end, nullif(left(p_user, 120), ''));
    else
      update live_destinations set name = left(coalesce(p->>'name', name), 80), kind = k,
             fb_account_name = coalesce(nullif(left(p_user, 120), ''), fb_account_name)
       where id = dest;
    end if;
    first_dest := coalesce(first_dest, dest);
    names := names || (p->>'name');
  end loop;
  if first_dest is null then
    return jsonb_build_object('state', 'no_pages');
  end if;
  -- The connected page or profile becomes the default unless a connected one
  -- already is.
  select destination_id into cur from club_live where club_id = st.club_id;
  select fb_page_id is null into cur_is_key from live_destinations where id = cur;
  insert into club_live (club_id, destination_id) values (st.club_id, first_dest)
  on conflict (club_id) do update set destination_id = first_dest
    where club_live.destination_id is null or coalesce(cur_is_key, true);
  return jsonb_build_object('state', 'ok', 'pages', to_jsonb(names));
end;
$$;

-- Called only by fb-oauth (service role) after Facebook Login with kind
-- 'all': keeps the account's profile and pages for the owner to pick from.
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
  insert into fb_private.choices (id, club_id, user_id, account_id, account_name, items)
  values (c, st.club_id, st.user_id, p_account->>'id', left(coalesce(p_account->>'name', ''), 120), p_items);
  return jsonb_build_object('state', 'ok', 'choice', c);
end;
$$;

-- What the owner can pick from after logging in: no tokens.
create or replace function public.fb_connect_options(p_choice text)
returns jsonb
language plpgsql security definer
set search_path = public
as $$
declare
  ch fb_private.choices;
begin
  select * into ch from fb_private.choices where id = p_choice and created_at > now() - interval '30 minutes';
  if ch.id is null then
    return jsonb_build_object('state', 'expired');
  end if;
  if not has_club_role(ch.club_id, array['owner', 'admin']) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'state', 'ok',
    'account', jsonb_build_object('id', ch.account_id, 'name', ch.account_name),
    'items', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', i->>'id',
               'name', i->>'name',
               'kind', coalesce(i->>'kind', 'page'),
               'category', coalesce(i->>'category', ''),
               'on', exists (select 1 from live_destinations d
                              where d.club_id = ch.club_id and d.fb_page_id = i->>'id'))
             order by (i->>'kind') = 'page', i->>'name')
        from jsonb_array_elements(ch.items) i), '[]'::jsonb));
end;
$$;

-- Keeps the picked ones (ids) as places to go live, and drops the account's
-- others. The first one picked becomes the default unless one already is.
create or replace function public.fb_connect_choose(p_choice text, p_ids text[])
returns jsonb
language plpgsql security definer
set search_path = public
as $$
declare
  ch fb_private.choices;
  i jsonb;
  k text;
  dest uuid;
  first_dest uuid;
  names text[] := '{}';
  cur uuid;
  cur_ok boolean;
begin
  select * into ch from fb_private.choices where id = p_choice and created_at > now() - interval '30 minutes';
  if ch.id is null then
    return jsonb_build_object('state', 'expired');
  end if;
  if not has_club_role(ch.club_id, array['owner', 'admin']) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  delete from fb_private.choices where id = p_choice;

  for i in select * from jsonb_array_elements(ch.items) loop
    continue when coalesce(i->>'id', '') = '' or coalesce(i->>'token', '') = '';
    k := coalesce(i->>'kind', 'page');
    if not (i->>'id' = any(coalesce(p_ids, '{}'))) then
      -- Not picked: forget it if it was in use (the trigger drops its token).
      delete from live_destinations where club_id = ch.club_id and fb_page_id = i->>'id';
      continue;
    end if;
    insert into fb_private.pages (club_id, page_id, token, connected_by, connected_at, kind, expires_at)
    values (ch.club_id, i->>'id', i->>'token', left(ch.account_name, 120), now(), k,
            nullif(i->>'expires_at', '')::timestamptz)
    on conflict (club_id, page_id) do update set token = excluded.token, connected_by = excluded.connected_by,
      connected_at = now(), kind = excluded.kind, expires_at = excluded.expires_at;
    select id into dest from live_destinations where club_id = ch.club_id and fb_page_id = i->>'id';
    if dest is null then
      dest := gen_random_uuid();
      insert into live_destinations (id, club_id, name, kind, stream_key, fb_page_id, created_by,
                                     fb_account_id, fb_account_name)
      values (dest, ch.club_id, left(coalesce(i->>'name', ''), 80), k, '', i->>'id', ch.user_id,
              ch.account_id, left(ch.account_name, 120));
    else
      update live_destinations
         set name = left(coalesce(i->>'name', name), 80), kind = k,
             fb_account_id = ch.account_id, fb_account_name = left(ch.account_name, 120)
       where id = dest;
    end if;
    first_dest := coalesce(first_dest, dest);
    names := names || (i->>'name');
  end loop;

  -- The default: keep a connected one that is still there, else the first picked.
  select destination_id into cur from club_live where club_id = ch.club_id;
  select fb_page_id is not null into cur_ok from live_destinations where id = cur;
  if first_dest is not null then
    insert into club_live (club_id, destination_id) values (ch.club_id, first_dest)
    on conflict (club_id) do update set destination_id = first_dest
      where club_live.destination_id is null or not coalesce(cur_ok, false);
  end if;
  return jsonb_build_object('state', 'ok', 'names', to_jsonb(names));
end;
$$;

revoke all on function public.fb_connect_start(uuid, text) from public, anon;
grant execute on function public.fb_connect_start(uuid, text) to authenticated;
revoke all on function public.fb_connect_offer(text, jsonb, jsonb) from public, anon, authenticated;
grant execute on function public.fb_connect_offer(text, jsonb, jsonb) to service_role;
revoke all on function public.fb_connect_options(text) from public, anon;
grant execute on function public.fb_connect_options(text) to authenticated;
revoke all on function public.fb_connect_choose(text, text[]) from public, anon;
grant execute on function public.fb_connect_choose(text, text[]) to authenticated;
revoke all on all tables in schema fb_private from public, anon, authenticated;

notify pgrst, 'reload schema';
