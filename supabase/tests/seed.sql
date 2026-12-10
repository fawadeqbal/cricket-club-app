-- Test data for the local copy: helper functions (schema t), three platform
-- admins (owner, billing, support), a club owner with two clubs, and a bit of
-- everything the admin panel shows. Loaded by admin_panel_test.sql, and by
-- run_local.sh with SEED=1 for trying the panel against a local database.
\set ON_ERROR_STOP 1

-- ------------------------------------------------------------ helpers
create schema t;
grant usage on schema t to public;
create table t.ids (name text primary key, id uuid not null);
grant select, insert on t.ids to public;

create function t.id(n text) returns uuid language sql stable as $$ select id from t.ids where name = n $$;

-- Act as someone: sets the JWT claims PostgREST would set.
create function t.act(who text) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    coalesce((select json_build_object('sub', id, 'role', 'authenticated')::text from t.ids where name = who), ''), false);
end $$;

create function t.ok(cond boolean, what text) returns void language plpgsql as $$
begin
  if cond is not true then raise exception 'FAIL: %', what; end if;
  raise notice 'ok - %', what;
end $$;

-- The statement must fail with an error matching pattern (or that SQLSTATE).
create function t.fails(stmt text, pattern text, what text) returns void language plpgsql as $$
begin
  begin
    execute stmt;
  exception when others then
    if sqlstate = pattern or sqlerrm ~* pattern then
      raise notice 'ok - % (refused: %)', what, sqlerrm;
      return;
    end if;
    raise exception 'FAIL: % failed differently: % %', what, sqlstate, sqlerrm;
  end;
  raise exception 'FAIL: % went through', what;
end $$;

-- Rows a statement touched (0 when row-level security hides them).
create function t.n(stmt text) returns bigint language plpgsql as $$
declare c bigint;
begin
  execute stmt;
  get diagnostics c = row_count;
  return c;
end $$;
grant execute on all functions in schema t to public;

-- ------------------------------------------------------------- people
insert into t.ids values
  ('owner',   '00000000-0000-0000-0000-0000000000a1'),
  ('billing', '00000000-0000-0000-0000-0000000000a2'),
  ('support', '00000000-0000-0000-0000-0000000000a3'),
  ('club',    '00000000-0000-0000-0000-0000000000b1'),
  ('new',     '00000000-0000-0000-0000-0000000000b2');
insert into auth.users (id, email, phone, raw_user_meta_data, last_sign_in_at)
select id, name || '@test.local', case name when 'club' then '+923001234567' end,
       json_build_object('name', initcap(name) || ' Person')::jsonb, now() - interval '1 hour'
from t.ids;
insert into platform_admins (user_id, role) values
  (t.id('owner'), 'owner'), (t.id('billing'), 'billing'), (t.id('support'), 'support');
-- the club user is signed in on two devices
insert into auth.sessions (user_id, user_agent, ip, created_at, updated_at) values
  (t.id('club'), 'Dart/3.10 (dart:io)', '39.32.10.4', now() - interval '20 days', now() - interval '5 minutes'),
  (t.id('club'), 'Mozilla/5.0 Chrome/140', '39.32.10.9', now() - interval '2 days', now() - interval '3 hours');

-- --------------------------------------------- a club, made in the app
set role authenticated;
select t.act('club');
insert into t.ids select 'lions', create_club('Lahore Lions', 'Lahore', 'Kamran');
insert into t.ids select 'kings', create_club('Karachi Kings', 'Karachi', 'Kamran');
reset role;

-- The owner admin gives the Lions Pro (live streaming needs it).
set role authenticated;
select t.act('owner');
select admin_set_plan(t.id('lions'), 'pro', now() + interval '30 days', 'Test gift');
reset role;

-- The rest of the Lions' data, as the app would have it.
insert into club_members (club_id, name, phone, role) values
  (t.id('lions'), 'Ali Raza', '03001111111', 'member'),
  (t.id('lions'), 'Usman Tariq', '03002222222', 'treasurer');
insert into teams (club_id, name, short_name, color, is_own) values (t.id('lions'), 'Lions XI', 'LIO', 4279208012, true);
insert into t.ids select 'team', id from teams where name = 'Lions XI';
insert into players (club_id, team_id, name, role) values (t.id('lions'), t.id('team'), 'Babar Khan', 'batter');
insert into tournaments (club_id, name, start_date) values (t.id('lions'), 'Ramzan Cup', current_date);
insert into t.ids select 'cup', id from tournaments where name = 'Ramzan Cup';
insert into tournament_teams (tournament_id, name) values (t.id('cup'), 'Lions XI'), (t.id('cup'), 'Kings XI');
insert into matches (club_id, tournament_id, team_a, team_b, starts_at, status, public_card)
values (t.id('lions'), t.id('cup'), 'Lions XI', 'Kings XI', now() - interval '1 hour', 'live',
        '{"summary": {"a": {"name": "Lions XI", "score": "120/4", "overs": "15.2"}, "b": {"name": "Kings XI", "score": "", "overs": ""}}}');
insert into t.ids select 'live_match', id from matches where status = 'live';
insert into matches (club_id, team_a, team_b, starts_at, status, result)
values (t.id('lions'), 'Lions XI', 'Gulberg Gymkhana', now() - interval '2 days', 'completed', 'Lions XI won by 12 runs'),
       (t.id('lions'), 'Lions XI', 'Model Town', now() + interval '1 day', 'upcoming', '');
insert into fund_goals (club_id, title, target_pkr) values (t.id('lions'), 'New kit', 50000);
insert into t.ids select 'goal', id from fund_goals;
insert into transactions (club_id, direction, amount_pkr, category, note, fund_goal_id)
values (t.id('lions'), 'in', 1000, 'Member fee', 'October', null), (t.id('lions'), 'out', 500, 'Balls', 'Tape balls', null),
       (t.id('lions'), 'in', 2500, 'Donation', 'For the kit', t.id('goal'));
insert into t.ids select 'txn', id from transactions where note = 'Tape balls';
insert into live_destinations (id, club_id, name, kind, stream_key) values (gen_random_uuid(), t.id('lions'), 'Lions Facebook page', 'page', 'secret-stream-key');
insert into live_cameras (club_id, match_id, destination_id, title, state, live_since, camera, relay, fans)
select t.id('lions'), t.id('live_match')::text, d.id, 'Final over', 'live', now() - interval '10 minutes',
       '{"device": "Galaxy A54", "battery": 71}', '{"state": "sending"}',
       '{"viewers": 120, "peak": 150, "reactions": 40, "comments": [{"name": "A fan", "text": "Shot!"}]}'
from live_destinations d where d.club_id = t.id('lions');
insert into t.ids select 'camera', id from live_cameras;
insert into payment_requests (club_id, period, amount_pkr, method, payer_name, receipt_path)
values (t.id('kings'), 'month', 999, '', 'Kamran', t.id('kings') || '/receipt.jpg');  -- no method picked: the app allows that
insert into t.ids select 'payment', id from payment_requests;
insert into announcements (title, body, published) values ('Welcome', 'Hello clubs', true);
