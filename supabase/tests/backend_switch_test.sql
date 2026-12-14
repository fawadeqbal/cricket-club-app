-- Tests for the one switch to our own API (20270120000000_backend_switch.sql).
-- Local copy only.
\set ON_ERROR_STOP 1
set client_min_messages = notice;
\set QUIET 1

begin;
set local client_min_messages = warning;
drop schema if exists t cascade;
truncate auth.users, public.clubs, public.platform_admins, public.announcements cascade;
set local client_min_messages = notice;
\ir seed.sql

-- pg_cron is not installed locally: a stand-in with the same names.
create schema if not exists cron;
create table cron.job (jobid bigserial primary key, jobname text, active boolean not null default true);
create function cron.alter_job(job_id bigint, schedule text default null, command text default null,
                               database text default null, username text default null,
                               active boolean default null)
returns void language plpgsql as $$
begin
  update cron.job j set active = coalesce($6, j.active) where j.jobid = $1;
end $$;
insert into cron.job (jobname, active) values ('notify-sweep', true), ('end-stale-links', true), ('left-off', false);

create function t.guarded(tbl text) returns boolean language sql stable as $$
  select exists (select 1 from pg_trigger where tgrelid = tbl::regclass and tgname = 'backend_moved_guard') $$;
create function t.job(n text) returns boolean language sql stable as $$
  select active from cron.job where jobname = n $$;

-- --------------------------------------------------------- before the switch
select t.ok((select backend = 'supabase' and api_url = '' from app_settings), 'everything starts on Supabase');
set role anon;
select t.ok((select backend from app_settings) = 'supabase', 'anyone reads the switch (the app does, signed out)');
reset role;
select t.ok(not exists (select 1 from pg_trigger where tgname = 'backend_moved_guard'), 'no table is guarded yet');
insert into announcements (title, body) values ('Before', 'writes work');
select t.ok(true, 'writes work before the switch');

-- Only the switch command moves phones to another address.
set role authenticated;
select t.act('owner');
select t.ok(t.n($$update app_settings set apk_url = 'https://example.com/a.apk' where id = 1$$) = 1,
            'an owner still edits the download link');
select t.fails($$update app_settings set backend = 'api', api_url = 'https://evil.example' where id = 1$$,
               'switch command', 'an owner can''t flip the switch from the panel');
reset role;
select t.fails($$update app_settings set api_url = 'https://evil.example' where id = 1$$,
               'switch command', 'not even the database owner, outside switch_backend()');
select t.ok(not has_function_privilege('anon', 'switch_backend(text, text)', 'execute')
        and not has_function_privilege('authenticated', 'switch_backend(text, text)', 'execute')
        and not has_function_privilege('service_role', 'switch_backend(text, text)', 'execute'),
        'only the database owner calls switch_backend');
select t.fails($$select switch_backend('nestjs')$$, '22023', 'an unknown backend is refused');
select t.fails($$select switch_backend('api')$$, '22023', 'moving to the API needs its address');

-- ------------------------------------------------------------------- moving
select t.ok((switch_backend('moving', 'https://api.example.com') ->> 'paused_jobs')::int = 2,
            'moving pauses the two running cron jobs');
select t.ok((select backend = 'moving' and api_url = 'https://api.example.com' from app_settings), 'the switch says moving');
select t.ok(t.guarded('public.clubs') and t.guarded('public.ball_events') and t.guarded('fb_private.lives')
            and t.guarded('notify_private.sent') and t.guarded('relay_private.config'), 'the app''s tables are guarded');
select t.ok(not t.guarded('public.app_settings'), 'the switch itself is not');
select t.ok(not t.job('notify-sweep') and not t.job('end-stale-links') and not t.job('left-off'), 'cron jobs paused');
select t.fails($$insert into announcements (title, body) values ('During', 'refused')$$, 'PT503',
               'a write while moving is refused with PT503');
select t.fails($$update clubs set city = 'Multan' where id = t.id('lions')$$, '^MOVING:',
               'its message says it is moving');
set role authenticated;
select t.act('club');
select t.fails($$update clubs set city = 'Multan' where id = t.id('kings')$$, 'PT503',
               'the app''s own writes are refused too');
select t.ok((select count(*) from clubs) = 2, 'reads still work');
reset role;
select t.fails($$truncate announcements$$, 'PT503', 'emptying a table is refused');

-- ---------------------------------------------------------------------- api
select t.ok(switch_backend('api') ->> 'api_url' = 'https://api.example.com', 'api keeps the address');
select t.ok((select backend = 'api' from app_settings), 'the switch says api');
select t.fails($$insert into announcements (title, body) values ('After', 'refused')$$, 'PT410',
               'a write after the move is refused with PT410');
select t.fails($$delete from players$$, '^MOVED:', 'its message says the app moved');
select t.fails($$insert into auth.users (id, email) values (gen_random_uuid(), 'late@test.local')$$, 'PT410',
               'a new sign-up on Supabase is refused (its profile can''t be written)');
select t.ok(not t.job('notify-sweep'), 'cron jobs stay paused');
select t.ok((switch_backend('api', 'https://api2.example.com') ->> 'guarded_tables')::int
            = (select count(*) from pg_trigger where tgname = 'backend_moved_guard'), 'calling it again is harmless');
select t.ok((select api_url = 'https://api2.example.com' from app_settings), 'and can change the address');

-- ----------------------------------------------------------------- go back
select t.ok((switch_backend('supabase') ->> 'paused_jobs')::int = 0, 'going back resumes the paused jobs');
select t.ok(not exists (select 1 from pg_trigger where tgname = 'backend_moved_guard'), 'every guard is gone');
select t.ok(t.job('notify-sweep') and t.job('end-stale-links'), 'the jobs it paused run again');
select t.ok(not t.job('left-off'), 'a job that was off stays off');
insert into announcements (title, body) values ('Back', 'writes work again');
select t.ok((select backend = 'supabase' from app_settings), 'the switch says supabase');

select 'All backend switch tests passed.';
rollback;
