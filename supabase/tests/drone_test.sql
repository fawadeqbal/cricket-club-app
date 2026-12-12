-- Tests for the drone on the live stream (20270111000000_drone.sql).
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

insert into relay_private.config (id, url, secret_hash)
values (1, 'https://cam.1-2-3-4.sslip.io', encode(sha256('s3cret'::bytea), 'hex'))
on conflict (id) do update set url = excluded.url, secret_hash = excluded.secret_hash;

select t.ok((select drone_key ~ '^[a-z0-9]{16}$' from live_cameras where id = t.id('camera')), 'each link has a drone key');
select t.ok(not drone_check('nope'), 'an unknown key may not stream');
select t.ok(drone_check((select upper(drone_key) from live_cameras where id = t.id('camera'))), 'a live link''s drone may stream');

-- The scorer's app gets the address.
set role authenticated;
select t.act('club');
select t.ok(drone_address(t.id('camera')) ->> 'server' = 'rtmp://cam.1-2-3-4.sslip.io/live', 'the RTMP server is the relay''s host');
select t.ok(drone_address(t.id('camera')) ->> 'url' like 'rtmp://cam.1-2-3-4.sslip.io/live/%', 'and the full address ends in the key');
select t.ok((select count(*) from live_cameras where id = t.id('camera')
              and drone_address(t.id('camera')) ->> 'key' = drone_key) = 1, 'the key is the link''s own');
-- Cut to the drone, then a bad choice.
update live_cameras set drone_show = 'full', drone_until = now() + interval '20 seconds' where id = t.id('camera');
select t.fails($$update live_cameras set drone_show = 'sideways' where id = t.id('camera')$$, 'drone_show', 'only off, full or corner');
select t.act('new');
select t.fails($$select drone_address(t.id('camera'))$$, 'not allowed', 'someone outside the club gets no address');
reset role;

-- The studio sees the choice and the seconds left.
select t.ok(studio_feed((select token from live_cameras where id = t.id('camera')), 's3cret') ->> 'drone_show' = 'full', 'the studio gets the scorer''s choice');
select t.ok((studio_feed((select token from live_cameras where id = t.id('camera')), 's3cret') ->> 'drone_left')::int between 18 and 20, 'and the seconds left');
update live_cameras set drone_cut_at = '2026-12-12 10:00:00+00' where id = t.id('camera');
select t.ok((studio_feed((select token from live_cameras where id = t.id('camera')), 's3cret') ->> 'drone_cut_at')::timestamptz = '2026-12-12 10:00:00+00', 'and which cut it is');

update live_cameras set stop_requested = true where id = t.id('camera');
select t.ok(not drone_check((select drone_key from live_cameras where id = t.id('camera'))), 'an ended link''s drone is refused');

rollback;
