-- Teams, players and awards.
-- Teams belong to a club (its own side and saved opponents). Players belong to a
-- team squad; a player needs only a name ("guest") and may link to a club member.

create table public.teams (
  id uuid primary key default gen_random_uuid(),
  club_id uuid not null references public.clubs on delete cascade,
  name text not null check (length(name) between 1 and 60),
  short_name text not null default '',
  color bigint not null default 4279208012,       -- ARGB
  is_own boolean not null default false,          -- the club's own side
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index on public.teams (club_id);

create table public.players (
  id uuid primary key default gen_random_uuid(),
  club_id uuid not null references public.clubs on delete cascade,
  team_id uuid references public.teams on delete set null,
  name text not null check (length(name) between 1 and 60),
  role text not null default '' check (role in ('', 'batter', 'bowler', 'allrounder', 'keeper')),
  member_id uuid references public.club_members on delete set null,
  phone text,
  status text not null default 'active' check (status in ('active', 'inactive', 'merged')),
  merged_into uuid references public.players on delete set null,
  merged_at timestamptz,
  added_in_match uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index on public.players (club_id);
create index on public.players (team_id);

alter table public.matches
  add column team_a_id uuid,
  add column team_b_id uuid,
  add column captain_a text,
  add column keeper_a text,
  add column captain_b text,
  add column keeper_b text,
  add column awards jsonb not null default '{}',
  add column xi_size_a smallint,            -- planned players when the XI is not all named yet
  add column xi_size_b smallint;

alter table public.tournaments
  add column awards jsonb not null default '{}',
  add column awards_published boolean not null default false;

create trigger t_touch before update on public.teams
  for each row execute function public.touch_updated_at();
create trigger t_touch before update on public.players
  for each row execute function public.touch_updated_at();

alter table public.teams enable row level security;
alter table public.players enable row level security;

-- Members read; scorers and managers add and edit (players are created while scoring).
create policy "members read teams" on public.teams for select using (is_club_member(club_id));
create policy "scorers add teams" on public.teams for insert
  with check (has_club_role(club_id, array['owner', 'admin', 'treasurer', 'scorer']));
create policy "scorers edit teams" on public.teams for update
  using (has_club_role(club_id, array['owner', 'admin', 'treasurer', 'scorer']));
create policy "admins delete teams" on public.teams for delete
  using (has_club_role(club_id, array['owner', 'admin']));

create policy "members read players" on public.players for select using (is_club_member(club_id));
create policy "scorers add players" on public.players for insert
  with check (has_club_role(club_id, array['owner', 'admin', 'treasurer', 'scorer']));
create policy "scorers edit players" on public.players for update
  using (has_club_role(club_id, array['owner', 'admin', 'treasurer', 'scorer']));
create policy "admins delete players" on public.players for delete
  using (has_club_role(club_id, array['owner', 'admin']));

create policy "platform reads teams" on public.teams for select using (is_platform_admin());
create policy "platform reads players" on public.players for select using (is_platform_admin());
