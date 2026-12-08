-- Saved Facebook live destinations (page, profile or group + stream key),
-- set up once per club and shared by every scorer's phone.
--
-- A stream key lets anyone stream to the page, so only the club's owner,
-- admins and scorers (the people who go live) can read or change them;
-- ordinary members and supporters can't see them.

create table if not exists public.live_destinations (
  id uuid primary key,
  club_id uuid not null references public.clubs(id) on delete cascade,
  name text not null default '' check (length(name) <= 80),
  kind text not null default 'page' check (kind in ('page', 'profile', 'group')),
  stream_key text not null check (length(stream_key) between 1 and 500),
  created_by uuid default auth.uid(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists live_destinations_club on public.live_destinations (club_id, created_at);

alter table public.live_destinations enable row level security;

do $$
begin
  if not exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'live_destinations'
                  and policyname = 'streamers read destinations') then
    create policy "streamers read destinations" on public.live_destinations for select
      using (has_club_role(club_id, array['owner', 'admin', 'scorer']));
  end if;
  if not exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'live_destinations'
                  and policyname = 'streamers add destinations') then
    create policy "streamers add destinations" on public.live_destinations for insert
      with check (has_club_role(club_id, array['owner', 'admin', 'scorer']));
  end if;
  if not exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'live_destinations'
                  and policyname = 'streamers edit destinations') then
    create policy "streamers edit destinations" on public.live_destinations for update
      using (has_club_role(club_id, array['owner', 'admin', 'scorer']))
      with check (has_club_role(club_id, array['owner', 'admin', 'scorer']));
  end if;
  if not exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'live_destinations'
                  and policyname = 'streamers delete destinations') then
    create policy "streamers delete destinations" on public.live_destinations for delete
      using (has_club_role(club_id, array['owner', 'admin', 'scorer']));
  end if;
end $$;

do $$
begin
  if not exists (select 1 from pg_trigger
                  where tgname = 't_touch' and tgrelid = 'public.live_destinations'::regclass) then
    create trigger t_touch before update on public.live_destinations
      for each row execute function public.touch_updated_at();
  end if;
end $$;

grant select, insert, update, delete on public.live_destinations to authenticated;
