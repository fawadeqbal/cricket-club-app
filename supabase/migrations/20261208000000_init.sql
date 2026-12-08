-- Cricket Club Manager: initial schema, row-level security and helpers.
-- Apply with `supabase db push` or paste into the Supabase SQL editor.

create extension if not exists pgcrypto;

-- ---------------------------------------------------------------------------
-- Tables
-- ---------------------------------------------------------------------------

create table public.profiles (
  id uuid primary key references auth.users on delete cascade,
  name text not null default '',
  phone text,
  language text not null default 'en' check (language in ('en', 'ur')),
  created_at timestamptz not null default now()
);

create table public.clubs (
  id uuid primary key default gen_random_uuid(),
  name text not null check (length(name) between 2 and 80),
  city text not null default '',
  logo_url text,
  plan text not null default 'free' check (plan in ('free', 'pro')),
  plan_expires_at timestamptz,
  trial_ends_at timestamptz default now() + interval '14 days',
  invite_code text not null unique default upper(substr(md5(gen_random_uuid()::text), 1, 8)),
  created_by uuid references auth.users default auth.uid(),
  created_at timestamptz not null default now()
);

create table public.club_members (
  id uuid primary key default gen_random_uuid(),
  club_id uuid not null references public.clubs on delete cascade,
  profile_id uuid references auth.users on delete set null,
  name text not null,
  phone text not null default '',
  role text not null default 'member'
    check (role in ('owner', 'admin', 'treasurer', 'scorer', 'member', 'supporter')),
  status text not null default 'active' check (status in ('active', 'inactive')),
  monthly_fee integer not null default 1000 check (monthly_fee >= 0),
  joined_on date not null default current_date,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (club_id, profile_id)
);
create index on public.club_members (profile_id);

create table public.fee_plans (
  id uuid primary key default gen_random_uuid(),
  club_id uuid not null references public.clubs on delete cascade,
  type text not null check (type in ('monthly', 'per_match')),
  amount_pkr integer not null check (amount_pkr >= 0)
);

create table public.categories (
  id uuid primary key default gen_random_uuid(),
  club_id uuid references public.clubs on delete cascade, -- null = default
  name text not null,
  direction text not null check (direction in ('in', 'out'))
);

create table public.supporters (
  id uuid primary key default gen_random_uuid(),
  club_id uuid not null references public.clubs on delete cascade,
  name text not null,
  phone text,
  type text not null default 'donor' check (type in ('donor', 'sponsor'))
);

create table public.fund_goals (
  id uuid primary key default gen_random_uuid(),
  club_id uuid not null references public.clubs on delete cascade,
  title text not null,
  target_pkr integer not null check (target_pkr > 0),
  deadline date,
  created_at timestamptz not null default now()
);

-- The single ledger behind the statement. Amounts are whole rupees.
-- Rows are never deleted: they are voided.
create table public.transactions (
  id uuid primary key default gen_random_uuid(),
  club_id uuid not null references public.clubs on delete cascade,
  direction text not null check (direction in ('in', 'out')),
  amount_pkr integer not null check (amount_pkr > 0),
  date date not null default current_date,
  category text not null,
  member_id uuid references public.club_members on delete set null,
  supporter_id uuid references public.supporters on delete set null,
  party_type text not null default 'other'
    check (party_type in ('member', 'donor', 'sponsor', 'vendor', 'team', 'other')),
  party_name text not null default '',
  fund_goal_id uuid references public.fund_goals on delete set null,
  method text not null default 'Cash',
  note text not null default '',
  receipt_path text,
  status text not null default 'active' check (status in ('active', 'void')),
  void_reason text,
  created_by uuid references auth.users default auth.uid(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index on public.transactions (club_id, date desc);

create table public.dues (
  id uuid primary key default gen_random_uuid(),
  club_id uuid not null references public.clubs on delete cascade,
  member_id uuid not null references public.club_members on delete cascade,
  period date not null,
  amount_pkr integer not null check (amount_pkr >= 0),
  status text not null default 'pending' check (status in ('pending', 'paid', 'waived')),
  unique (member_id, period)
);

create table public.tournaments (
  id uuid primary key default gen_random_uuid(),
  club_id uuid not null references public.clubs on delete cascade,
  name text not null,
  format text not null default 'groups_knockout'
    check (format in ('league', 'groups_knockout', 'knockout')),
  overs integer not null default 20,
  ball_type text not null default 'tape',
  start_date date not null default current_date,
  organiser boolean not null default true,
  organiser_name text not null default '',
  entry_fee_pkr integer not null default 0,
  is_public boolean not null default false,
  created_at timestamptz not null default now()
);

create table public.tournament_teams (
  id uuid primary key default gen_random_uuid(),
  tournament_id uuid not null references public.tournaments on delete cascade,
  name text not null,
  group_name text not null default 'A',
  entry_paid boolean not null default false
);

create table public.fixtures (
  id uuid primary key default gen_random_uuid(),
  tournament_id uuid not null references public.tournaments on delete cascade,
  team_a uuid references public.tournament_teams on delete cascade,
  team_b uuid references public.tournament_teams on delete cascade,
  starts_at timestamptz not null,
  ground text not null default '',
  stage text not null default 'group' check (stage in ('group', 'quarter', 'semi', 'final')),
  group_name text not null default '',
  status text not null default 'scheduled' check (status in ('scheduled', 'live', 'done')),
  a_runs integer not null default 0, a_wkts integer not null default 0,
  a_balls integer not null default 0, a_all_out boolean not null default false,
  b_runs integer not null default 0, b_wkts integer not null default 0,
  b_balls integer not null default 0, b_all_out boolean not null default false,
  winner text, -- team id, 'tie' or 'nr'
  match_id uuid
);

create table public.matches (
  id uuid primary key default gen_random_uuid(),
  club_id uuid not null references public.clubs on delete cascade,
  tournament_id uuid references public.tournaments on delete set null,
  fixture_id uuid references public.fixtures on delete set null,
  kind text not null default 'match' check (kind in ('match', 'practice')),
  team_a text not null,
  team_b text not null,
  format text not null default 'T20',
  overs integer not null default 20,
  balls_per_over integer not null default 6,
  ball_type text not null default 'tape',
  venue text not null default '',
  starts_at timestamptz not null default now(),
  status text not null default 'upcoming' check (status in ('upcoming', 'live', 'completed')),
  squad_a jsonb not null default '[]',
  squad_b jsonb not null default '[]',
  toss_winner text, toss_decision text, batting_first text,
  free_hit boolean not null default true,
  last_man_bats boolean not null default false,
  result text not null default '',
  is_public boolean not null default true,
  scored_by_us boolean not null default true,
  scorer_id uuid references auth.users default auth.uid(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index on public.matches (club_id, starts_at desc);
alter table public.fixtures
  add constraint fixtures_match_fk foreign key (match_id) references public.matches on delete set null;

-- Append-only ball log. The scorecard is derived from these rows in order.
-- `id` is generated on the phone, so a replayed upload is an idempotent upsert.
create table public.ball_events (
  id uuid primary key,
  match_id uuid not null references public.matches on delete cascade,
  innings_no smallint not null check (innings_no in (0, 1, 2, 3)),
  seq integer not null check (seq >= 0),
  payload jsonb not null,
  created_by uuid references auth.users default auth.uid(),
  created_at timestamptz not null default now(),
  unique (match_id, innings_no, seq)
);

create table public.availability (
  match_id uuid not null references public.matches on delete cascade,
  member_id uuid not null references public.club_members on delete cascade,
  answer text not null check (answer in ('yes', 'no', 'maybe')),
  updated_at timestamptz not null default now(),
  primary key (match_id, member_id)
);

create table public.subscriptions (
  id uuid primary key default gen_random_uuid(),
  club_id uuid not null references public.clubs on delete cascade,
  store text not null check (store in ('google_play', 'app_store', 'web')),
  product_id text not null,
  purchase_token text,
  status text not null,
  expires_at timestamptz
);

create table public.audit_log (
  id bigserial primary key,
  club_id uuid,
  table_name text not null,
  row_id uuid,
  action text not null,
  before jsonb,
  after jsonb,
  actor uuid default auth.uid(),
  at timestamptz not null default now()
);

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------

create or replace function public.has_club_role(cid uuid, roles text[])
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from club_members
    where club_id = cid and profile_id = auth.uid()
      and status = 'active' and role = any(roles)
  );
$$;

create or replace function public.is_club_member(cid uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from club_members
    where club_id = cid and profile_id = auth.uid() and status = 'active'
  );
$$;

create or replace function public.club_is_pro(cid uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from clubs where id = cid and (
      (plan = 'pro' and (plan_expires_at is null or plan_expires_at > now()))
      or trial_ends_at > now()
    )
  );
$$;

create or replace function public.match_club(mid uuid)
returns uuid language sql stable security definer set search_path = public as $$
  select club_id from matches where id = mid;
$$;

create or replace function public.tournament_club(tid uuid)
returns uuid language sql stable security definer set search_path = public as $$
  select club_id from tournaments where id = tid;
$$;

-- Create a club and make the caller its owner.
create or replace function public.create_club(p_name text, p_city text default '', p_owner_name text default '')
returns uuid language plpgsql security definer set search_path = public as $$
declare cid uuid;
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  insert into clubs (name, city, created_by) values (p_name, coalesce(p_city, ''), auth.uid())
    returning id into cid;
  insert into club_members (club_id, profile_id, name, role)
    values (cid, auth.uid(), coalesce(nullif(p_owner_name, ''), 'Owner'), 'owner');
  return cid;
end $$;

-- Join a club with its invite code. Links an existing member row with the
-- same phone number if there is one, otherwise adds the caller as a member.
create or replace function public.join_club(p_code text, p_name text default '', p_phone text default '')
returns uuid language plpgsql security definer set search_path = public as $$
declare cid uuid; mid uuid;
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  select id into cid from clubs where invite_code = upper(trim(p_code));
  if cid is null then raise exception 'Invite code not found'; end if;
  if exists (select 1 from club_members where club_id = cid and profile_id = auth.uid()) then
    return cid;
  end if;
  if coalesce(p_phone, '') <> '' then
    select id into mid from club_members
      where club_id = cid and profile_id is null and phone = p_phone limit 1;
  end if;
  if mid is not null then
    update club_members set profile_id = auth.uid() where id = mid;
  else
    insert into club_members (club_id, profile_id, name, phone, role)
      values (cid, auth.uid(), coalesce(nullif(p_name, ''), 'Member'), coalesce(p_phone, ''), 'member');
  end if;
  return cid;
end $$;

-- Free plan: at most 25 members per club.
create or replace function public.enforce_member_limit()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if not club_is_pro(new.club_id)
     and (select count(*) from club_members where club_id = new.club_id and status = 'active') >= 25 then
    raise exception 'Free plan allows up to 25 members. Upgrade to Pro for more.';
  end if;
  return new;
end $$;
create trigger club_members_limit before insert on public.club_members
  for each row execute function public.enforce_member_limit();

create or replace function public.touch_updated_at()
returns trigger language plpgsql as $$
begin new.updated_at = now(); return new; end $$;
create trigger t_touch before update on public.transactions
  for each row execute function public.touch_updated_at();
create trigger t_touch before update on public.club_members
  for each row execute function public.touch_updated_at();
create trigger t_touch before update on public.matches
  for each row execute function public.touch_updated_at();

-- Money rows are never hard deleted.
create or replace function public.forbid_delete()
returns trigger language plpgsql as $$
begin raise exception 'Entries cannot be deleted. Void them instead.'; end $$;
create trigger transactions_no_delete before delete on public.transactions
  for each row execute function public.forbid_delete();

-- Audit trail for money and members.
create or replace function public.audit()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'DELETE' then
    insert into audit_log (club_id, table_name, row_id, action, before, after)
    values (old.club_id, tg_table_name, old.id, tg_op, to_jsonb(old), null);
    return old;
  end if;
  insert into audit_log (club_id, table_name, row_id, action, before, after)
  values (new.club_id, tg_table_name, new.id, tg_op,
          case when tg_op = 'UPDATE' then to_jsonb(old) end, to_jsonb(new));
  return new;
end $$;
create trigger transactions_audit after insert or update on public.transactions
  for each row execute function public.audit();
create trigger club_members_audit after insert or update or delete on public.club_members
  for each row execute function public.audit();

-- Profile row for each new auth user.
create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  insert into profiles (id, name, phone)
  values (new.id, coalesce(new.raw_user_meta_data->>'name', ''), new.phone)
  on conflict do nothing;
  return new;
end $$;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_user();

-- Default categories
insert into public.categories (club_id, name, direction) values
  (null, 'Monthly fee', 'in'), (null, 'Match fee', 'in'), (null, 'Donation', 'in'),
  (null, 'Sponsorship', 'in'), (null, 'Entry fee', 'in'), (null, 'Other income', 'in'),
  (null, 'Ground rent', 'out'), (null, 'Balls and equipment', 'out'), (null, 'Kits', 'out'),
  (null, 'Ground improvement', 'out'), (null, 'Travel', 'out'), (null, 'Food', 'out'),
  (null, 'Tournament fees', 'out'), (null, 'Other', 'out');

-- ---------------------------------------------------------------------------
-- Row-level security
-- ---------------------------------------------------------------------------

alter table public.profiles enable row level security;
alter table public.clubs enable row level security;
alter table public.club_members enable row level security;
alter table public.fee_plans enable row level security;
alter table public.categories enable row level security;
alter table public.supporters enable row level security;
alter table public.fund_goals enable row level security;
alter table public.transactions enable row level security;
alter table public.dues enable row level security;
alter table public.tournaments enable row level security;
alter table public.tournament_teams enable row level security;
alter table public.fixtures enable row level security;
alter table public.matches enable row level security;
alter table public.ball_events enable row level security;
alter table public.availability enable row level security;
alter table public.subscriptions enable row level security;
alter table public.audit_log enable row level security;

-- profiles: each person manages their own
create policy "own profile read" on public.profiles for select using (id = auth.uid());
create policy "own profile write" on public.profiles for update using (id = auth.uid());
create policy "own profile insert" on public.profiles for insert with check (id = auth.uid());

-- clubs: members read, owner updates (plan changes come from the verify-purchase function)
create policy "members read club" on public.clubs for select using (is_club_member(id));
create policy "owner updates club" on public.clubs for update
  using (has_club_role(id, array['owner']))
  with check (has_club_role(id, array['owner']));

-- club_members: members see the list; owner, admin and treasurer manage it
create policy "members read members" on public.club_members for select using (is_club_member(club_id));
create policy "managers add members" on public.club_members for insert
  with check (has_club_role(club_id, array['owner', 'admin', 'treasurer']));
create policy "managers edit members" on public.club_members for update
  using (has_club_role(club_id, array['owner', 'admin', 'treasurer']));
create policy "owner removes members" on public.club_members for delete
  using (has_club_role(club_id, array['owner']));

create policy "members read fee plans" on public.fee_plans for select using (is_club_member(club_id));
create policy "money roles write fee plans" on public.fee_plans for all
  using (has_club_role(club_id, array['owner', 'treasurer']))
  with check (has_club_role(club_id, array['owner', 'treasurer']));

create policy "read categories" on public.categories for select
  using (club_id is null or is_club_member(club_id));
create policy "pro custom categories" on public.categories for insert
  with check (club_id is not null and club_is_pro(club_id)
              and has_club_role(club_id, array['owner', 'admin', 'treasurer']));

create policy "members read supporters" on public.supporters for select using (is_club_member(club_id));
create policy "money roles write supporters" on public.supporters for all
  using (has_club_role(club_id, array['owner', 'admin', 'treasurer']))
  with check (has_club_role(club_id, array['owner', 'admin', 'treasurer']));

-- fund goals are Pro only
create policy "members read goals" on public.fund_goals for select using (is_club_member(club_id));
create policy "pro money roles write goals" on public.fund_goals for insert
  with check (club_is_pro(club_id) and has_club_role(club_id, array['owner', 'admin', 'treasurer']));
create policy "pro money roles edit goals" on public.fund_goals for update
  using (club_is_pro(club_id) and has_club_role(club_id, array['owner', 'admin', 'treasurer']));

-- transactions: members read; owner, admin and treasurer write; no deletes
create policy "members read ledger" on public.transactions for select using (is_club_member(club_id));
create policy "money roles add" on public.transactions for insert
  with check (has_club_role(club_id, array['owner', 'admin', 'treasurer']));
create policy "money roles edit" on public.transactions for update
  using (has_club_role(club_id, array['owner', 'admin', 'treasurer']));

create policy "members read dues" on public.dues for select using (is_club_member(club_id));
create policy "money roles write dues" on public.dues for all
  using (has_club_role(club_id, array['owner', 'treasurer']))
  with check (has_club_role(club_id, array['owner', 'treasurer']));

-- matches: club members read, public matches readable by anyone (live link)
create policy "read matches" on public.matches for select
  using (is_public or is_club_member(club_id));
create policy "scorers add matches" on public.matches for insert
  with check (has_club_role(club_id, array['owner', 'admin', 'scorer']));
create policy "scorers edit matches" on public.matches for update
  using (has_club_role(club_id, array['owner', 'admin', 'scorer']));
create policy "admins delete matches" on public.matches for delete
  using (has_club_role(club_id, array['owner', 'admin']));

create policy "read balls" on public.ball_events for select
  using (exists (select 1 from matches m where m.id = match_id
                 and (m.is_public or is_club_member(m.club_id))));
create policy "scorers write balls" on public.ball_events for insert
  with check (has_club_role(match_club(match_id), array['owner', 'admin', 'scorer']));
create policy "scorers fix balls" on public.ball_events for update
  using (has_club_role(match_club(match_id), array['owner', 'admin', 'scorer']));
-- undo removes the last ball
create policy "scorers undo balls" on public.ball_events for delete
  using (has_club_role(match_club(match_id), array['owner', 'admin', 'scorer']));

create policy "members read availability" on public.availability for select
  using (is_club_member(match_club(match_id)));
create policy "answer availability" on public.availability for all
  using (
    has_club_role(match_club(match_id), array['owner', 'admin'])
    or exists (select 1 from club_members cm where cm.id = member_id and cm.profile_id = auth.uid())
  )
  with check (
    has_club_role(match_club(match_id), array['owner', 'admin'])
    or exists (select 1 from club_members cm where cm.id = member_id and cm.profile_id = auth.uid())
  );

-- tournaments
create policy "read tournaments" on public.tournaments for select
  using (is_public or is_club_member(club_id));
create policy "admins write tournaments" on public.tournaments for all
  using (has_club_role(club_id, array['owner', 'admin']))
  with check (has_club_role(club_id, array['owner', 'admin']));

create policy "read teams" on public.tournament_teams for select
  using (exists (select 1 from tournaments t where t.id = tournament_id
                 and (t.is_public or is_club_member(t.club_id))));
create policy "admins write teams" on public.tournament_teams for all
  using (has_club_role(tournament_club(tournament_id), array['owner', 'admin']))
  with check (has_club_role(tournament_club(tournament_id), array['owner', 'admin']));

create policy "read fixtures" on public.fixtures for select
  using (exists (select 1 from tournaments t where t.id = tournament_id
                 and (t.is_public or is_club_member(t.club_id))));
create policy "organisers write fixtures" on public.fixtures for all
  using (has_club_role(tournament_club(tournament_id), array['owner', 'admin', 'scorer']))
  with check (has_club_role(tournament_club(tournament_id), array['owner', 'admin', 'scorer']));

create policy "owner reads subscriptions" on public.subscriptions for select
  using (has_club_role(club_id, array['owner']));

create policy "owner reads audit" on public.audit_log for select
  using (has_club_role(club_id, array['owner', 'admin', 'treasurer']));

-- ---------------------------------------------------------------------------
-- Points table view (ICC: 2 for a win, 1 for tie or no result)
-- ---------------------------------------------------------------------------
create or replace view public.points_table with (security_invoker = on) as
select
  t.tournament_id, t.id as team_id, t.name, t.group_name,
  count(f.id) as played,
  count(f.id) filter (where f.winner = t.id::text) as won,
  count(f.id) filter (where f.winner not in (t.id::text, 'tie', 'nr')) as lost,
  count(f.id) filter (where f.winner in ('tie', 'nr')) as no_result,
  2 * count(f.id) filter (where f.winner = t.id::text)
    + count(f.id) filter (where f.winner in ('tie', 'nr')) as points
from public.tournament_teams t
left join public.fixtures f
  on f.status = 'done' and f.stage = 'group' and (f.team_a = t.id or f.team_b = t.id)
group by t.tournament_id, t.id, t.name, t.group_name;

-- ---------------------------------------------------------------------------
-- Realtime for live scorecards
-- ---------------------------------------------------------------------------
alter publication supabase_realtime add table public.ball_events;
alter publication supabase_realtime add table public.matches;

-- Grants (Supabase gives anon and authenticated access through RLS)
grant execute on function public.create_club(text, text, text) to authenticated;
grant execute on function public.join_club(text, text, text) to authenticated;
