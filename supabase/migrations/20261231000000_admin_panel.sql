-- The new admin panel (admin_web/): everything in the app can be managed by
-- a platform admin.
--
-- * admin_actions: who did what in the panel (the panel's Audit log). The
--   admin_* functions below write it themselves; direct edits from the panel
--   add a row through admin_log().
-- * Platform admins with the owner or support role can edit clubs (name,
--   city, notes: the plan fields stay behind clubs_guard_billing and the
--   admin_* functions), members, matches, tournaments, teams and players.
--   Billing can void a club's money entries.
-- * admin_dashboard(days), admin_streams(), admin_stop_stream(),
--   admin_delete_club(), admin_team(), admin_add_admin(), admin_remove_admin().
-- * admin_decide_payment() no longer fails on a payment sent without a method.
-- * admin_actions.actor is set to null when that sign-in is deleted.

-- ------------------------------------------------------------ audit trail
create table if not exists public.admin_actions (
  id bigserial primary key,
  actor uuid default auth.uid() references auth.users on delete set null, -- null once that sign-in is deleted
  action text not null check (length(action) between 3 and 60),
  target_type text not null default '',
  target_id text not null default '',
  target_name text not null default '',
  summary text not null default '' check (length(summary) <= 500),
  at timestamptz not null default now()
);
create index if not exists admin_actions_at on public.admin_actions (at desc);
alter table public.admin_actions enable row level security;
drop policy if exists "admins read admin actions" on public.admin_actions;
create policy "admins read admin actions" on public.admin_actions for select using (is_platform_admin());

create or replace function public.admin_log(p_action text, p_target_type text default '', p_target_id text default '',
  p_target_name text default '', p_summary text default '')
returns void language plpgsql security definer set search_path = public as $$
begin
  if not is_platform_admin() then raise exception 'Not allowed' using errcode = '42501'; end if;
  insert into admin_actions (actor, action, target_type, target_id, target_name, summary)
    values (auth.uid(), p_action, coalesce(p_target_type, ''), coalesce(p_target_id, ''),
            coalesce(p_target_name, ''), left(coalesce(p_summary, ''), 500));
end $$;
revoke all on function public.admin_log(text, text, text, text, text) from public, anon;
grant execute on function public.admin_log(text, text, text, text, text) to authenticated;

-- ------------------------------------------------------- write policies
do $$
declare t text;
begin
  -- owner + support edit the cricket side of every club
  foreach t in array array['club_members', 'matches', 'tournaments', 'teams', 'players', 'fixtures', 'tournament_teams'] loop
    execute format('drop policy if exists "platform manages %1$s" on public.%1$I', t);
    execute format('create policy "platform manages %1$s" on public.%1$I for all
      using (is_platform_admin(array[''owner'', ''support''])) with check (is_platform_admin(array[''owner'', ''support'']))', t);
  end loop;
end $$;

drop policy if exists "platform edits clubs" on public.clubs;
create policy "platform edits clubs" on public.clubs for update
  using (is_platform_admin(array['owner', 'support'])) with check (is_platform_admin(array['owner', 'support']));

drop policy if exists "platform voids ledger" on public.transactions;
create policy "platform voids ledger" on public.transactions for update
  using (is_platform_admin(array['owner', 'billing'])) with check (is_platform_admin(array['owner', 'billing']));

drop policy if exists "platform reads goals" on public.fund_goals;
create policy "platform reads goals" on public.fund_goals for select using (is_platform_admin());
drop policy if exists "platform reads dues" on public.dues;
create policy "platform reads dues" on public.dues for select using (is_platform_admin());
drop policy if exists "platform reads fixtures" on public.fixtures;
create policy "platform reads fixtures" on public.fixtures for select using (is_platform_admin());
drop policy if exists "platform reads tournament teams" on public.tournament_teams;
create policy "platform reads tournament teams" on public.tournament_teams for select using (is_platform_admin());

-- ----------------------------------------------------------- dashboard
-- Numbers for the last p_days against the p_days before, one row per day,
-- the club mix and the queues that need someone. liveViewers adds up the
-- Facebook peak of each live that started in the window.
create or replace function public.admin_dashboard(p_days integer default 7)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  d integer := greatest(1, least(coalesce(p_days, 7), 365));
  t0 timestamptz := date_trunc('day', now()) - make_interval(days => d - 1);
  p0 timestamptz := t0 - make_interval(days => d);
  res jsonb;
begin
  if not is_platform_admin() then raise exception 'Not allowed' using errcode = '42501'; end if;

  with days as (
    select generate_series(p0, date_trunc('day', now()), interval '1 day') as day
  ), active as (
    select date_trunc('day', m.updated_at) as day, m.club_id from matches m where m.updated_at >= p0
    union select date_trunc('day', t.created_at), t.club_id from transactions t where t.created_at >= p0
    union select date_trunc('day', cm.updated_at), cm.club_id from club_members cm where cm.updated_at >= p0
  ), daily as (
    select days.day,
      (select count(*) from clubs c where c.created_at >= days.day and c.created_at < days.day + interval '1 day') as new_clubs,
      (select count(*) from matches m where m.status <> 'upcoming' and m.starts_at >= days.day and m.starts_at < days.day + interval '1 day') as matches,
      (select coalesce(sum(b.amount_pkr), 0) from billing_events b where b.kind = 'payment' and b.at >= days.day and b.at < days.day + interval '1 day') as revenue,
      (select count(distinct a.club_id) from active a where a.day = days.day) as active_clubs
    from days
  ), win as (
    select (day >= t0) as cur, sum(new_clubs) nc, sum(matches) m, sum(revenue) r, round(avg(active_clubs)) ac
    from daily group by 1
  ), viewers as (
    select (coalesce(l.live_since, l.created_at) >= t0) as cur,
           sum(case when l.fans->>'peak' ~ '^[0-9]+$' then (l.fans->>'peak')::bigint else 0 end) as v
    from live_cameras l
    where coalesce(l.live_since, l.created_at) >= p0
    group by 1
  ), mix as (
    select
      count(*) as total,
      count(*) filter (where plan = 'pro' and (plan_expires_at is null or plan_expires_at > now())) as pro,
      count(*) filter (where not (plan = 'pro' and (plan_expires_at is null or plan_expires_at > now())) and trial_ends_at > now()) as trial,
      count(*) filter (where status = 'suspended') as suspended
    from clubs
  )
  select jsonb_build_object(
    'generatedAt', now(),
    'clubs', (select jsonb_build_object('total', total, 'pro', pro, 'trial', trial, 'free', total - pro - trial, 'suspended', suspended) from mix),
    'current', (select jsonb_build_object('newClubs', coalesce(nc, 0), 'matches', coalesce(m, 0), 'revenue', coalesce(r, 0), 'activeClubs', coalesce(ac, 0),
                   'liveViewers', coalesce((select v from viewers where viewers.cur), 0)) from win where cur),
    'previous', (select jsonb_build_object('newClubs', coalesce(nc, 0), 'matches', coalesce(m, 0), 'revenue', coalesce(r, 0), 'activeClubs', coalesce(ac, 0),
                    'liveViewers', coalesce((select v from viewers where not viewers.cur), 0)) from win where not cur),
    'mrr', (select pro from mix) * coalesce((select price_month_pkr from plans where id = 'pro'), 0),
    'queues', jsonb_build_object(
      'paymentsToCheck', (select count(*) from payment_requests where status = 'pending'),
      'trialsEndingSoon', (select count(*) from clubs where plan = 'free' and trial_ends_at > now() and trial_ends_at < now() + interval '3 days'),
      'proExpiringSoon', (select count(*) from clubs where plan = 'pro' and plan_expires_at < now() + interval '7 days'),
      'liveNow', (select count(*) from matches where status = 'live')),
    'daily', (select coalesce(jsonb_agg(jsonb_build_object('day', to_char(day, 'YYYY-MM-DD'), 'newClubs', new_clubs, 'matches', matches,
                'revenue', revenue, 'activeClubs', active_clubs) order by day), '[]') from daily where day >= t0),
    'topCities', (select coalesce(jsonb_agg(jsonb_build_object('label', city, 'value', n) order by n desc), '[]')
                  from (select coalesce(nullif(city, ''), 'No city') city, count(*) n from clubs group by 1 order by 2 desc limit 6) x)
  ) into res;
  return res;
end $$;
revoke all on function public.admin_dashboard(integer) from public, anon;
grant execute on function public.admin_dashboard(integer) to authenticated;

-- --------------------------------------------------------------- streams
-- Camera links across all clubs, without tokens or stream keys.
create or replace function public.admin_streams()
returns table (
  id uuid, club_id uuid, club_name text, match_id text, title text, subtitle text, state text,
  destination text, destination_kind text, camera jsonb, camera_seen_at timestamptz, relay jsonb,
  live_since timestamptz, stop_requested boolean, created_at timestamptz, ended_at timestamptz, fans jsonb
) language sql stable security definer set search_path = public as $$
  select l.id, l.club_id, c.name, l.match_id, l.title, l.subtitle, l.state,
         d.name, d.kind, l.camera, l.camera_seen_at, l.relay, l.live_since, l.stop_requested, l.created_at, l.ended_at,
         l.fans - 'comments'
  from live_cameras l
  join clubs c on c.id = l.club_id
  left join live_destinations d on d.id = l.destination_id
  where is_platform_admin()
  order by (l.state = 'ended'), coalesce(l.live_since, l.created_at) desc
  limit 300;
$$;
revoke all on function public.admin_streams() from public, anon;
grant execute on function public.admin_streams() to authenticated;

create or replace function public.admin_stop_stream(p_id uuid)
returns void language plpgsql security definer set search_path = public as $$
declare n text;
begin
  if not is_platform_admin(array['owner', 'support']) then raise exception 'Not allowed' using errcode = '42501'; end if;
  update live_cameras set stop_requested = true where id = p_id returning title into n;
  insert into admin_actions (action, target_type, target_id, target_name, summary)
    values ('stream.stop', 'stream', p_id::text, coalesce(n, ''), 'Asked the camera to stop streaming');
end $$;
revoke all on function public.admin_stop_stream(uuid) from public, anon;
grant execute on function public.admin_stop_stream(uuid) to authenticated;

-- ------------------------------------------------------------ club life
create or replace function public.admin_delete_club(p_club uuid)
returns void language plpgsql security definer set search_path = public as $$
declare n text;
begin
  if not is_platform_admin(array['owner']) then raise exception 'Only an owner can delete a club' using errcode = '42501'; end if;
  select name into n from clubs where id = p_club;
  if n is null then raise exception 'Club not found'; end if;
  -- the ledger refuses deletes on its own; a club going away takes it along
  perform set_config('app.deleting_club', 'on', true);  -- same flag delete_my_account() uses
  delete from clubs where id = p_club;
  perform set_config('app.deleting_club', 'off', true);
  delete from audit_log where club_id = p_club;  -- the club's own change log has no foreign key
  insert into admin_actions (action, target_type, target_id, target_name, summary)
    values ('club.delete', 'club', p_club::text, n, 'Deleted the club and everything in it');
end $$;
revoke all on function public.admin_delete_club(uuid) from public, anon;
grant execute on function public.admin_delete_club(uuid) to authenticated;

-- -------------------------------------------------------------- payments
-- Approving a payment sent without a method (the app allows that) failed:
-- the billing note came out null. The same function, with the note joined
-- by concat_ws so a blank method is just left out.
create or replace function public.admin_decide_payment(p_id uuid, p_approve boolean, p_reason text default '')
returns timestamptz language plpgsql security definer set search_path = public as $$
declare
  r payment_requests;
  c clubs;
  base timestamptz;
  until timestamptz;
begin
  if not is_platform_admin(array['owner', 'billing']) then raise exception 'Not allowed'; end if;
  select * into r from payment_requests where id = p_id for update;
  if r.id is null then raise exception 'Payment not found'; end if;
  if r.status <> 'pending' then raise exception 'This payment was already %.', r.status; end if;
  if not p_approve then
    update payment_requests set status = 'rejected', reject_reason = coalesce(p_reason, ''),
           decided_by = auth.uid(), decided_at = now() where id = p_id;
    insert into billing_events (club_id, kind, note)
      values (r.club_id, 'payment_rejected', concat_ws(' · ', r.payer_name, nullif(p_reason, '')));
    return null;
  end if;
  select * into c from clubs where id = r.club_id for update;
  base := case when c.plan = 'pro' and c.plan_expires_at > now() then c.plan_expires_at else now() end;
  until := base + case when r.period = 'year' then interval '1 year' else interval '1 month' end;
  update clubs set plan = 'pro', plan_expires_at = until where id = r.club_id;
  update payment_requests set status = 'approved', pro_until = until,
         decided_by = auth.uid(), decided_at = now() where id = p_id;
  insert into billing_events (club_id, kind, amount_pkr, note)
    values (r.club_id, 'payment', r.amount_pkr,
            concat_ws(' · ', 'Pro ' || case when r.period = 'year' then 'yearly' else 'monthly' end,
                      nullif(r.method, ''), r.payer_name));
  return until;
end $$;
revoke all on function public.admin_decide_payment(uuid, boolean, text) from public, anon;
grant execute on function public.admin_decide_payment(uuid, boolean, text) to authenticated;

-- Log the existing admin functions' changes too.
create or replace function public.admin_actions_from_billing()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is not null and is_platform_admin() then
    insert into admin_actions (action, target_type, target_id, target_name, summary)
      values ('billing.' || new.kind, 'club', new.club_id::text, coalesce((select name from clubs where id = new.club_id), ''),
              trim(both ' ' from coalesce(new.note, '') || case when new.amount_pkr > 0 then ' · PKR ' || new.amount_pkr else '' end));
  end if;
  return new;
end $$;
drop trigger if exists admin_actions_billing on public.billing_events;
create trigger admin_actions_billing after insert on public.billing_events
  for each row execute function public.admin_actions_from_billing();

-- ----------------------------------------------------------------- team
create or replace function public.admin_team()
returns table (user_id uuid, email text, name text, role text, created_at timestamptz, last_sign_in_at timestamptz)
language sql stable security definer set search_path = public as $$
  select a.user_id, u.email::text, coalesce(nullif(p.name, ''), split_part(u.email::text, '@', 1)), a.role, a.created_at, u.last_sign_in_at
  from platform_admins a
  join auth.users u on u.id = a.user_id
  left join profiles p on p.id = a.user_id
  where is_platform_admin()
  order by a.created_at;
$$;
revoke all on function public.admin_team() from public, anon;
grant execute on function public.admin_team() to authenticated;

-- The person must have signed in to the app (or the panel) once.
create or replace function public.admin_add_admin(p_email text, p_role text)
returns void language plpgsql security definer set search_path = public as $$
declare uid uuid;
begin
  if not is_platform_admin(array['owner']) then raise exception 'Only an owner can add admins' using errcode = '42501'; end if;
  if p_role not in ('owner', 'billing', 'support') then raise exception 'Unknown role'; end if;
  select id into uid from auth.users where lower(email) = lower(trim(p_email));
  if uid is null then raise exception 'No account with this e-mail. Ask them to sign in once first.'; end if;
  if p_role <> 'owner' and (select role from platform_admins where user_id = uid) = 'owner'
     and (select count(*) from platform_admins where role = 'owner') <= 1 then
    raise exception 'There must always be one owner.';
  end if;
  insert into platform_admins (user_id, role) values (uid, p_role)
    on conflict (user_id) do update set role = excluded.role;
  insert into admin_actions (action, target_type, target_id, target_name, summary)
    values ('admin.add', 'admin', uid::text, p_email, 'Role: ' || p_role);
end $$;
revoke all on function public.admin_add_admin(text, text) from public, anon;
grant execute on function public.admin_add_admin(text, text) to authenticated;

create or replace function public.admin_remove_admin(p_user uuid)
returns void language plpgsql security definer set search_path = public as $$
declare e text;
begin
  if not is_platform_admin(array['owner']) then raise exception 'Only an owner can remove admins' using errcode = '42501'; end if;
  if (select role from platform_admins where user_id = p_user) = 'owner'
     and (select count(*) from platform_admins where role = 'owner') <= 1 then
    raise exception 'There must always be one owner.';
  end if;
  select email into e from auth.users where id = p_user;
  delete from platform_admins where user_id = p_user;
  insert into admin_actions (action, target_type, target_id, target_name, summary)
    values ('admin.remove', 'admin', p_user::text, coalesce(e, ''), 'Removed from the admin panel');
end $$;
revoke all on function public.admin_remove_admin(uuid) from public, anon;
grant execute on function public.admin_remove_admin(uuid) to authenticated;

notify pgrst, 'reload schema';
