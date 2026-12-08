-- Settings for the marketing site and the public pages, edited from the admin
-- panel (Settings > Website and app download).
--
-- One row. Anyone can read it (the website does, with the publishable key);
-- only a platform owner can change it. public_site_config() returns it with
-- the plan catalogue so the website needs one request.

create table if not exists public.app_settings (
  id integer primary key default 1 check (id = 1),
  apk_url text not null
    default 'https://github.com/fawadeqbal/cricket-club-app/releases/latest/download/cricket-club-manager.apk'
    check (apk_url ~ '^https://'),
  play_url text not null default '' check (play_url = '' or play_url ~ '^https://'),
  app_version text not null default '',     -- blank: the site shows the latest GitHub release
  apk_size text not null default '',
  updated_at timestamptz not null default now(),
  updated_by uuid default auth.uid()
);
insert into public.app_settings (id) values (1) on conflict (id) do nothing;

alter table public.app_settings enable row level security;
-- No insert or delete policy: the single row is only read and updated.
do $$
begin
  if not exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'app_settings'
                  and policyname = 'anyone reads app settings') then
    create policy "anyone reads app settings" on public.app_settings for select using (true);
  end if;
  if not exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'app_settings'
                  and policyname = 'owner edits app settings') then
    create policy "owner edits app settings" on public.app_settings for update
      using (is_platform_admin(array['owner'])) with check (is_platform_admin(array['owner']));
  end if;
end $$;

create or replace function public.app_settings_touch()
returns trigger language plpgsql
set search_path = public
as $$
begin
  new.updated_at := now();
  new.updated_by := auth.uid();
  return new;
end $$;
do $$
begin
  if not exists (select 1 from pg_trigger
                  where tgname = 't_touch' and tgrelid = 'public.app_settings'::regclass) then
    create trigger t_touch before update on public.app_settings
      for each row execute function public.app_settings_touch();
  end if;
end $$;

-- Everything the website shows that the admin panel controls.
create or replace function public.public_site_config()
returns jsonb
language sql stable security definer
set search_path = public
as $$
  select jsonb_build_object(
    'apk_url', s.apk_url,
    'play_url', s.play_url,
    'version', s.app_version,
    'apk_size', s.apk_size,
    'updated_at', s.updated_at,
    'plans', (select coalesce(jsonb_object_agg(p.id, jsonb_build_object(
                'price_month_pkr', p.price_month_pkr,
                'price_year_pkr', p.price_year_pkr,
                'max_members', p.max_members,
                'max_matches_month', p.max_matches_month,
                'max_active_tournaments', p.max_active_tournaments,
                'max_tournament_teams', p.max_tournament_teams)), '{}'::jsonb)
              from public.plans p)
  )
  from public.app_settings s
  where s.id = 1;
$$;
grant execute on function public.public_site_config() to anon, authenticated;
