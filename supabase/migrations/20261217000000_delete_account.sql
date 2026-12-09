-- Delete my account, from inside the app (a Google Play requirement for apps
-- with sign-in: https://support.google.com/googleplay/android-developer/answer/13327111).
--
-- What delete_my_account() removes for the signed-in person:
--   * every club where they are the only owner, with all of its data
--     (members, money, matches, tournaments, live streams, Facebook tokens);
--   * their Facebook profile connection in clubs that stay;
--   * their sign-in (auth.users), profile and platform admin row.
-- In clubs that stay (another owner runs them) their roster row stays as part
-- of that club's records, unlinked from the deleted sign-in.

-- Money rows are never deleted by people, but a club that is deleted takes its
-- money rows with it. delete_my_account() sets this flag for its own
-- transaction only; the API has no way to set it.
create or replace function public.forbid_delete()
returns trigger language plpgsql set search_path = public as $$
begin
  if current_setting('app.deleting_club', true) = 'on' then
    return old;
  end if;
  raise exception 'Entries cannot be deleted. Void them instead.';
end $$;

create or replace function public.delete_my_account()
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  uid uuid := auth.uid();
  gone uuid[];
begin
  if uid is null then
    raise exception 'Sign in first';
  end if;

  -- Clubs this person owns with no other owner who has a sign-in.
  select coalesce(array_agg(distinct cm.club_id), '{}') into gone
  from club_members cm
  where cm.profile_id = uid and cm.role = 'owner' and cm.status = 'active'
    and not exists (
      select 1 from club_members o
      where o.club_id = cm.club_id and o.role = 'owner' and o.status = 'active'
        and o.profile_id is not null and o.profile_id <> uid);

  if cardinality(gone) > 0 then
    perform set_config('app.deleting_club', 'on', true);
    delete from clubs where id = any(gone);
    perform set_config('app.deleting_club', 'off', true);
    delete from audit_log where club_id = any(gone);
  end if;

  -- Their own Facebook profile in clubs that stay.
  delete from fb_private.pages p
  using live_destinations d
  where d.created_by = uid and d.kind = 'profile'
    and p.club_id = d.club_id and p.page_id = d.fb_page_id;
  delete from live_destinations where created_by = uid and kind = 'profile';
  delete from fb_private.oauth_states where user_id = uid;

  -- Unlink records they made in clubs that stay, so the sign-in can go.
  update clubs set created_by = null where created_by = uid;
  update transactions set created_by = null where created_by = uid;
  update matches set scorer_id = null where scorer_id = uid;
  update ball_events set created_by = null where created_by = uid;
  update live_destinations set created_by = null where created_by = uid;
  update live_cameras set created_by = null where created_by = uid;

  -- profiles, platform_admins (cascade) and club_members.profile_id (set null)
  -- follow the sign-in.
  delete from auth.users where id = uid;
end;
$$;

revoke all on function public.delete_my_account() from public, anon;
grant execute on function public.delete_my_account() to authenticated;

notify pgrst, 'reload schema';
