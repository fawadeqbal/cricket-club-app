-- SaaS platform admin: operators who run the service across all clubs.
-- Add the first admin after applying:
--   insert into public.platform_admins (user_id, role)
--   select id, 'owner' from auth.users where email = 'you@example.com';

create table public.platform_admins (
  user_id uuid primary key references auth.users on delete cascade,
  role text not null default 'support' check (role in ('owner', 'billing', 'support')),
  created_at timestamptz not null default now()
);

alter table public.clubs
  add column status text not null default 'active' check (status in ('active', 'suspended')),
  add column suspended_reason text,
  add column notes text not null default '';

-- Plan catalogue and limits, editable from the admin panel.
create table public.plans (
  id text primary key,                -- 'free', 'pro'
  name text not null,
  price_month_pkr integer not null default 0,
  price_year_pkr integer not null default 0,
  max_members integer,                -- null = unlimited
  max_matches_month integer,
  max_active_tournaments integer,
  max_tournament_teams integer,
  exports boolean not null default false,
  fund_goals boolean not null default false,
  auto_reminders boolean not null default false,
  updated_at timestamptz not null default now()
);
insert into public.plans values
  ('free', 'Free', 0, 0, 25, 4, 1, 8, false, false, false, now()),
  ('pro', 'Pro', 999, 9999, null, null, null, null, true, true, true, now());

-- Billing events (payments, refunds, manual grants) for revenue reports.
create table public.billing_events (
  id uuid primary key default gen_random_uuid(),
  club_id uuid not null references public.clubs on delete cascade,
  kind text not null check (kind in ('payment', 'refund', 'manual_grant', 'trial_extended', 'plan_changed')),
  amount_pkr integer not null default 0,
  note text not null default '',
  actor uuid default auth.uid(),
  at timestamptz not null default now()
);

create table public.announcements (
  id uuid primary key default gen_random_uuid(),
  title text not null,
  body text not null,
  audience text not null default 'all' check (audience in ('all', 'free', 'pro')),
  published boolean not null default false,
  created_at timestamptz not null default now()
);

create or replace function public.is_platform_admin(roles text[] default array['owner', 'billing', 'support'])
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from platform_admins where user_id = auth.uid() and role = any(roles));
$$;

alter table public.platform_admins enable row level security;
alter table public.plans enable row level security;
alter table public.billing_events enable row level security;
alter table public.announcements enable row level security;

create policy "admins read admins" on public.platform_admins for select using (is_platform_admin());
create policy "owner manages admins" on public.platform_admins for all
  using (is_platform_admin(array['owner'])) with check (is_platform_admin(array['owner']));

create policy "anyone reads plans" on public.plans for select using (true);
create policy "owner edits plans" on public.plans for update using (is_platform_admin(array['owner']));

create policy "admins read billing" on public.billing_events for select using (is_platform_admin());
create policy "billing writes billing" on public.billing_events for insert
  with check (is_platform_admin(array['owner', 'billing']));

create policy "published announcements" on public.announcements for select
  using (published or is_platform_admin());
create policy "admins write announcements" on public.announcements for all
  using (is_platform_admin(array['owner', 'support'])) with check (is_platform_admin(array['owner', 'support']));

-- Platform admins can read every tenant's data (support and reporting).
create policy "platform reads clubs" on public.clubs for select using (is_platform_admin());
create policy "platform reads members" on public.club_members for select using (is_platform_admin());
create policy "platform reads ledger" on public.transactions for select using (is_platform_admin());
create policy "platform reads matches" on public.matches for select using (is_platform_admin());
create policy "platform reads tournaments" on public.tournaments for select using (is_platform_admin());
create policy "platform reads subscriptions" on public.subscriptions for select using (is_platform_admin());
create policy "platform reads audit" on public.audit_log for select using (is_platform_admin());
create policy "platform reads profiles" on public.profiles for select using (is_platform_admin());

-- Suspended clubs become read-only for their members.
create or replace function public.has_club_role(cid uuid, roles text[])
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from club_members cm join clubs c on c.id = cm.club_id
    where cm.club_id = cid and cm.profile_id = auth.uid()
      and cm.status = 'active' and cm.role = any(roles)
      and c.status = 'active'
  );
$$;

-- One row per club with the numbers the admin panel needs.
create or replace function public.admin_clubs()
returns table (
  id uuid, name text, city text, plan text, status text,
  trial_ends_at timestamptz, plan_expires_at timestamptz, created_at timestamptz,
  owner_name text, owner_email text,
  members bigint, transactions bigint, money_in bigint, money_out bigint,
  matches bigint, matches_this_month bigint, tournaments bigint,
  last_activity timestamptz, notes text
) language sql stable security definer set search_path = public as $$
  select c.id, c.name, c.city, c.plan, c.status, c.trial_ends_at, c.plan_expires_at, c.created_at,
    (select cm.name from club_members cm where cm.club_id = c.id and cm.role = 'owner' limit 1),
    (select u.email::text from club_members cm join auth.users u on u.id = cm.profile_id
       where cm.club_id = c.id and cm.role = 'owner' limit 1),
    (select count(*) from club_members cm where cm.club_id = c.id and cm.status = 'active'),
    (select count(*) from transactions t where t.club_id = c.id and t.status = 'active'),
    (select coalesce(sum(amount_pkr), 0) from transactions t where t.club_id = c.id and t.status = 'active' and t.direction = 'in'),
    (select coalesce(sum(amount_pkr), 0) from transactions t where t.club_id = c.id and t.status = 'active' and t.direction = 'out'),
    (select count(*) from matches m where m.club_id = c.id),
    (select count(*) from matches m where m.club_id = c.id and m.starts_at >= date_trunc('month', now())),
    (select count(*) from tournaments t where t.club_id = c.id),
    greatest(
      (select max(created_at) from transactions t where t.club_id = c.id),
      (select max(updated_at) from matches m where m.club_id = c.id),
      c.created_at),
    c.notes
  from clubs c
  where is_platform_admin()
  order by c.created_at desc;
$$;

create or replace function public.admin_set_plan(
  p_club uuid, p_plan text, p_expires timestamptz default null, p_note text default '')
returns void language plpgsql security definer set search_path = public as $$
begin
  if not is_platform_admin(array['owner', 'billing']) then raise exception 'Not allowed'; end if;
  update clubs set plan = p_plan, plan_expires_at = p_expires where id = p_club;
  insert into billing_events (club_id, kind, note) values (p_club, 'plan_changed', p_plan || ' ' || coalesce(p_note, ''));
end $$;

create or replace function public.admin_extend_trial(p_club uuid, p_days integer)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not is_platform_admin(array['owner', 'billing', 'support']) then raise exception 'Not allowed'; end if;
  update clubs set trial_ends_at = greatest(coalesce(trial_ends_at, now()), now()) + make_interval(days => p_days)
    where id = p_club;
  insert into billing_events (club_id, kind, note) values (p_club, 'trial_extended', p_days || ' days');
end $$;

create or replace function public.admin_set_status(p_club uuid, p_status text, p_reason text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not is_platform_admin(array['owner', 'support']) then raise exception 'Not allowed'; end if;
  update clubs set status = p_status, suspended_reason = p_reason where id = p_club;
end $$;

create or replace function public.admin_set_notes(p_club uuid, p_notes text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not is_platform_admin() then raise exception 'Not allowed'; end if;
  update clubs set notes = coalesce(p_notes, '') where id = p_club;
end $$;

grant execute on function public.admin_clubs() to authenticated;
grant execute on function public.admin_set_plan(uuid, text, timestamptz, text) to authenticated;
grant execute on function public.admin_extend_trial(uuid, integer) to authenticated;
grant execute on function public.admin_set_status(uuid, text, text) to authenticated;
grant execute on function public.admin_set_notes(uuid, text) to authenticated;
