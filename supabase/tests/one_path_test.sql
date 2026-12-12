-- Tests for the live split, stage 3 (20270117000000_one_path.sql).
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

insert into relay_private.config (id, url, secret_hash, studio)
values (1, 'https://cam.1-2-3-4.sslip.io', encode(sha256('s3cret'::bytea), 'hex'), false)
on conflict (id) do update set url = excluded.url, secret_hash = excluded.secret_hash, studio = false;
update live_cameras set secure = true, on_air_at = null, live_since = null, state = 'waiting' where id = t.id('camera');

-- The studio is always on.
update live_cameras set on_air_at = now() where id = t.id('camera');
select t.ok((select token from live_cameras where id = t.id('camera')) in (select studio_links('s3cret')),
            'the studio picks up a link with the studio flag off');
update live_cameras set on_air_at = null where id = t.id('camera');

-- Strangers can't.
select t.ok(not has_function_privilege('anon', 'public.camera_self(uuid, text, text)', 'execute'),
            'the public can''t make a phone a camera');
set role authenticated;
select t.act('new');
select t.fails(format('select camera_self(%L, %L)', t.id('camera'), repeat('a', 40)), 'not allowed',
               'someone outside the club can''t either');

-- The scorer's phone films.
select t.act('club');
select t.fails(format('select camera_self(%L, %L)', t.id('camera'), 'short'), 'bad key', 'a short key is refused');
select t.ok((camera_self(t.id('camera'), repeat('a', 40), 'Pixel 8') ->> 'url')
              = 'rtmp://cam.1-2-3-4.sslip.io/cam_' || (select token from live_cameras where id = t.id('camera'))
                || '?key=' || repeat('a', 40),
            'the phone gets the RTMP address with its key');
reset role;
select t.ok((select on_air_at from live_cameras where id = t.id('camera')) is not null, 'the live starts');
select t.ok(relay_check((select token from live_cameras where id = t.id('camera')), repeat('a', 40)),
            'the relay lets the phone publish');
select t.ok(not relay_check((select token from live_cameras where id = t.id('camera')), repeat('b', 40)),
            'but not another device');
select t.ok((select via || ':' || status from camera_devices where link_id = t.id('camera')) = 'phone:allowed',
            'the phone is the link''s camera');

-- Another phone takes over: the first is removed.
set role authenticated;
select t.act('club');
select t.ok(camera_self(t.id('camera'), repeat('c', 40)) ->> 'state' = 'ok', 'a second phone takes over');
reset role;
select t.ok(not relay_check((select token from live_cameras where id = t.id('camera')), repeat('a', 40)),
            'the first phone can''t publish any more');
select t.ok(relay_check((select token from live_cameras where id = t.id('camera')), repeat('c', 40)),
            'the second one can');

-- An ended link.
update live_cameras set state = 'ended', ended_at = now() where id = t.id('camera');
set role authenticated;
select t.act('club');
select t.ok(camera_self(t.id('camera'), repeat('a', 40)) ->> 'state' = 'ended', 'an ended link says so');
reset role;

select 'All one path tests passed.';
rollback;
