-- The one switch from Supabase to our own API (backend/), and back.
--
-- app_settings.backend tells every client where its data lives:
--   supabase  (default) everything stays here
--   moving    for the minute the final data copy runs: this database refuses
--             writes, so nothing written here gets left behind
--   api       clients use app_settings.api_url (the API's address, no /v1);
--             this database keeps refusing writes, so app versions that never
--             moved can't keep writing to a database nobody reads
--
-- Only switch_backend() changes those two columns. The switch command
-- (backend/scripts/switch-backend.sh) calls it. Nothing changes for anyone
-- until it is called: the write guards and the cron pause only exist while
-- backend is moving or api, and switch_backend('supabase') removes them.
--
-- Refused writes answer with these Postgres codes (PostgREST turns PT503 into
-- HTTP 503 and PT410 into HTTP 410; supabase clients see them as the error code):
--   PT503  MOVING: The app is moving to a new server. Try again in a minute.
--   PT410  MOVED: This app moved to a new server. Update the app to keep going.

alter table public.app_settings
  add column if not exists backend text not null default 'supabase',
  add column if not exists api_url text not null default '';

do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'app_settings_backend_check') then
    alter table public.app_settings add constraint app_settings_backend_check
      check (backend = any (array['supabase', 'moving', 'api']));
  end if;
  if not exists (select 1 from pg_constraint where conname = 'app_settings_api_url_check') then
    alter table public.app_settings add constraint app_settings_api_url_check
      check (api_url = '' or api_url ~ '^https?://[^/]+');
  end if;
end $$;

-- The admin panel can't move every phone to another address: the two columns
-- change only inside switch_backend().
create or replace function public.app_settings_backend_lock()
returns trigger language plpgsql
set search_path = public, pg_temp
as $$
begin
  if (new.backend, new.api_url) is distinct from (old.backend, old.api_url)
     and coalesce(current_setting('cricket.backend_switch', true), '') <> 'on' then
    raise exception 'The backend switch changes only with the switch command.'
      using errcode = '42501';
  end if;
  return new;
end $$;

drop trigger if exists app_settings_backend_lock on public.app_settings;
create trigger app_settings_backend_lock before update on public.app_settings
  for each row execute function public.app_settings_backend_lock();

-- Refuses a write while the data is moving or after it moved. Attached to
-- every table of the app's schemas by switch_backend(), removed when going
-- back. security definer: whoever writes (even a role that can't read
-- app_settings) gets the switch's answer, never a permission error.
create or replace function public.backend_moved_guard()
returns trigger language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  b text;
begin
  select backend into b from public.app_settings where id = 1;
  if b = 'moving' then
    raise exception 'MOVING: The app is moving to a new server. Try again in a minute.'
      using errcode = 'PT503';
  elsif b = 'api' then
    raise exception 'MOVED: This app moved to a new server. Update the app to keep going.'
      using errcode = 'PT410';
  end if;
  return null;
end $$;

-- Cron jobs paused by the switch, so going back resumes only those.
create schema if not exists switch_private;
revoke all on schema switch_private from public;
create table if not exists switch_private.paused_jobs (
  jobid bigint primary key,
  jobname text,
  paused_at timestamptz not null default now()
);

-- switch_backend('moving' | 'api', url): guards every table and pauses the
-- cron jobs (they would send pushes and Facebook calls from old data).
-- switch_backend('supabase'): removes the guards and resumes those jobs.
-- Returns what it did. Only the database owner may call it.
create or replace function public.switch_backend(p_backend text, p_api_url text default null)
returns jsonb language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_url text := coalesce(p_api_url, (select api_url from public.app_settings where id = 1), '');
  r record;
begin
  if p_backend is null or p_backend not in ('supabase', 'moving', 'api') then
    raise exception 'backend must be supabase, moving or api' using errcode = '22023';
  end if;
  if p_backend = 'api' and v_url !~ '^https?://[^/]+' then
    raise exception 'Moving to the API needs its address (https://...)' using errcode = '22023';
  end if;
  -- Busy tables make it stop with an error instead of waiting for long.
  set local lock_timeout = '10s';
  perform set_config('cricket.backend_switch', 'on', true);
  update public.app_settings set backend = p_backend, api_url = v_url where id = 1;
  perform set_config('cricket.backend_switch', '', true);

  if p_backend = 'supabase' then
    for r in
      select t.tgrelid::regclass as tbl from pg_trigger t where t.tgname = 'backend_moved_guard'
    loop
      execute format('drop trigger backend_moved_guard on %s', r.tbl);
    end loop;
    if to_regclass('cron.job') is not null then
      for r in
        select p.jobid from switch_private.paused_jobs p join cron.job j on j.jobid = p.jobid
      loop
        perform cron.alter_job(r.jobid, active := true);
      end loop;
    end if;
    delete from switch_private.paused_jobs;
  else
    for r in
      select c.oid::regclass as tbl
        from pg_class c join pg_namespace n on n.oid = c.relnamespace
       where c.relkind in ('r', 'p')
         and n.nspname in ('public', 'fb_private', 'notify_private', 'relay_private')
         and not (n.nspname = 'public' and c.relname = 'app_settings')
         and has_table_privilege(c.oid, 'TRIGGER')
         and not exists (select 1 from pg_depend d
                          where d.classid = 'pg_class'::regclass and d.objid = c.oid and d.deptype = 'e')
         and not exists (select 1 from pg_trigger t
                          where t.tgrelid = c.oid and t.tgname = 'backend_moved_guard')
    loop
      execute format(
        'create trigger backend_moved_guard before insert or update or delete or truncate on %s '
        'for each statement execute function public.backend_moved_guard()', r.tbl);
    end loop;
    if to_regclass('cron.job') is not null then
      insert into switch_private.paused_jobs (jobid, jobname)
      select jobid, jobname from cron.job where active
      on conflict (jobid) do nothing;
      for r in select jobid from cron.job where active loop
        perform cron.alter_job(r.jobid, active := false);
      end loop;
    end if;
  end if;

  return jsonb_build_object(
    'backend', p_backend,
    'api_url', v_url,
    'guarded_tables', (select count(*) from pg_trigger where tgname = 'backend_moved_guard'),
    'paused_jobs', (select count(*) from switch_private.paused_jobs)
  );
end $$;

revoke all on function public.switch_backend(text, text) from public;
revoke all on function public.backend_moved_guard() from public;
do $$
begin
  if exists (select 1 from pg_roles where rolname = 'anon') then
    revoke all on function public.switch_backend(text, text) from anon, authenticated;
    revoke all on function public.backend_moved_guard() from anon, authenticated;
    revoke all on schema switch_private from anon, authenticated;
  end if;
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    revoke all on function public.switch_backend(text, text) from service_role;
  end if;
end $$;
