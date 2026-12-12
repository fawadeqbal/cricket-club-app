-- Tests for the live split, stage 1 (20270114000000_broadcast_parts.sql).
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

-- A second Facebook place, and the studio's report.
insert into live_destinations (id, club_id, name, kind, stream_key, fb_page_id, fb_account_id, fb_account_name)
values (gen_random_uuid(), t.id('lions'), 'Lions Juniors', 'page', 'juniors-key', 'p2', 'acc1', 'Bilal Ahmed');
insert into t.ids select 'juniors', id from live_destinations where name = 'Lions Juniors';
update live_cameras
   set extra_destinations = array[t.id('juniors')],
       on_air_at = now(),
       studio = jsonb_build_object('web', 'sending', 'output', 'sending', 'at', now(),
                                   'targets', jsonb_build_object(t.id('juniors')::text, 'failed')),
       lives = jsonb_build_object(t.id('juniors')::text, jsonb_build_object('state', 'failed', 'error', 'Needs 100 followers'))
 where id = t.id('camera');

select t.ok((select state from broadcasts where id = t.id('camera')) = 'live', 'the broadcast is live');
select t.ok((select count(*) from broadcast_sources where broadcast_id = t.id('camera')) = 2, 'two sources: the camera link and the drone');
select t.ok((select kind || ':' || state from broadcast_outputs where broadcast_id = t.id('camera') and position = 0) = 'website:live',
            'the club website comes first and is live');
select t.ok((select state from broadcast_outputs where broadcast_id = t.id('camera') and position = 1) = 'live',
            'the main Facebook place is live (the studio sends it)');
select t.ok((select state || ':' || error from broadcast_outputs where destination_id = t.id('juniors')) = 'failed:Needs 100 followers',
            'the second place failed, with why');
select t.ok((select title from studio_state where broadcast_id = t.id('camera')) is not distinct from
            (select title from live_cameras where id = t.id('camera')), 'the studio state is the link''s look');

-- The website alone.
update live_cameras set destination_id = null, extra_destinations = '{}' where id = t.id('camera');
select t.ok((select count(*) from broadcast_outputs where broadcast_id = t.id('camera')) = 1
            and (select kind from broadcast_outputs where broadcast_id = t.id('camera')) = 'website', 'no Facebook: the website only');

-- Ended.
update live_cameras set state = 'ended', ended_at = now() where id = t.id('camera');
select t.ok((select bool_and(state = 'ended') from broadcast_outputs where broadcast_id = t.id('camera')), 'an ended broadcast ends every place');

-- Who can see what.
select t.ok(not has_table_privilege('anon', 'public.broadcast_outputs', 'select'), 'the public can''t read the parts');
set role authenticated;
select t.act('new');
select t.ok((select count(*) from broadcasts) = 0, 'someone outside the club sees no broadcast');
select t.ok((select count(*) from live_accounts(t.id('lions'))) = 0, 'nor the club''s accounts');
select t.act('club');
select t.ok((select count(*) from broadcasts) >= 1, 'the club sees its broadcasts');
select t.ok((select count(*) from live_accounts(t.id('lions'))) >= 1, 'and its accounts');
reset role;

select 'All broadcast parts tests passed.';
rollback;
