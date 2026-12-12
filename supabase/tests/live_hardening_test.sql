-- Tests for the live streaming hardening (20270112000000_live_hardening.sql).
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

-- ------------------------------------------- relay functions: relay only
select t.ok(not has_function_privilege('anon', 'public.relay_check(text, text)', 'execute'), 'anon can''t call relay_check');
select t.ok(not has_function_privilege('authenticated', 'public.drone_check(text)', 'execute'), 'nor drone_check');
select t.ok(not has_function_privilege('anon', 'public.relay_target(text, text)', 'execute'), 'nor relay_target');
select t.ok(not has_function_privilege('authenticated', 'public.studio_links(text)', 'execute'), 'nor studio_links');
select t.ok(has_function_privilege('service_role', 'public.relay_check(text, text)', 'execute')
        and has_function_privilege('service_role', 'public.drone_check(text)', 'execute')
        and has_function_privilege('service_role', 'public.studio_links(text)', 'execute')
        and has_function_privilege('service_role', 'public.relay_target(text, text)', 'execute'), 'the relay (service role) can');
select t.ok(has_function_privilege('anon', 'public.camera_studio()', 'execute'), 'the camera page still reads camera_studio');
select t.ok(not has_function_privilege('authenticated', 'public.club_limit(uuid, text)', 'execute'), 'the 11 Dec lockdown is in the migrations');

-- ------------------------------------------- destinations stay in the club
select t.ok(relay_target((select token from live_cameras where id = t.id('camera')), 's3cret')
            = 'rtmps://live-api-s.facebook.com:443/rtmp/secret-stream-key', 'a link sends to its own club''s destination');
update clubs set plan = 'pro', plan_expires_at = now() + interval '30 days' where id = t.id('kings');
insert into live_destinations (id, club_id, name, kind, stream_key) values (gen_random_uuid(), t.id('kings'), 'Kings page', 'page', 'kings-key');
insert into t.ids select 'kings_dest', id from live_destinations where club_id = t.id('kings');
select t.fails($$update live_cameras set destination_id = t.id('kings_dest') where id = t.id('camera')$$,
               'another club', 'a link can''t point at another club''s destination');
select t.fails($$insert into club_live (club_id, destination_id) values (t.id('lions'), t.id('kings_dest'))
                 on conflict (club_id) do update set destination_id = excluded.destination_id$$,
               'another club', 'nor can the club''s live settings');
-- Even if one got there, relay_target sends nothing to it.
alter table live_cameras disable trigger live_cameras_destination_in_club;
update live_cameras set destination_id = t.id('kings_dest') where id = t.id('camera');
alter table live_cameras enable trigger live_cameras_destination_in_club;
select t.ok(relay_target((select token from live_cameras where id = t.id('camera')), 's3cret') is null, 'relay_target ignores another club''s destination');
update live_cameras set destination_id = (select id from live_destinations where club_id = t.id('lions')) where id = t.id('camera');

-- ------------------------------------------- what the app can't change
set role authenticated;
select t.act('club');
update live_cameras set note = 'Pavilion end' where id = t.id('camera');
select t.ok((select note from live_cameras where id = t.id('camera')) = 'Pavilion end', 'the scorer still edits a link');
select t.fails($$update live_cameras set token = 'ABCDEFGHJK' where id = t.id('camera')$$, 'can''t be changed', 'but not its token');
select t.fails($$update live_cameras set relay = '{"state": "failed"}' where id = t.id('camera')$$, 'can''t be changed', 'nor the relay''s state');
reset role;

-- ------------------------------------------- studio heartbeat and alerts
update relay_private.config set studio = true, studio_seen_at = null, studio_alerted_at = null where id = 1;
select count(*) from studio_links('s3cret');
select t.ok((select studio_seen_at > now() - interval '5 seconds' from relay_private.config), 'studio_links notes the studio');
select relay_private.studio_watch();
select t.ok(not exists (select 1 from notifications where kind = 'studio_down'), 'no alert while the studio checks in');

update relay_private.config set studio_seen_at = now() - interval '5 minutes' where id = 1;
select relay_private.studio_watch();
select relay_private.studio_watch();
select t.ok((select count(*) from notifications where kind = 'studio_down') = 3, 'each platform admin gets one alert when it stops');
select t.ok((select count(*) from notifications where kind = 'studio_down' and user_id = t.id('owner')
              and title = 'Live studio is not responding') = 1, 'saying the studio isn''t responding');

-- (One transaction here, so now() stands still: the alert is moved back.)
update relay_private.config set studio_alerted_at = now() - interval '2 minutes', studio_seen_at = now() where id = 1;
select relay_private.studio_watch();
select t.ok((select count(*) from notifications where kind = 'studio_down' and title = 'Live studio is back') = 3, 'and one when it''s back');
select t.ok((select studio_alerted_at is null from relay_private.config), 'ready for the next outage');

update relay_private.config set studio = false, studio_seen_at = now() - interval '1 hour' where id = 1;
select relay_private.studio_watch();
select t.ok((select count(*) from notifications where kind = 'studio_down') = 6, 'no alerts while the studio is off');

-- ------------------------------------------- Facebook profile login
insert into fb_private.pages (club_id, page_id, token, kind, connected_at, expires_at)
values (t.id('lions'), 'me1', 'tok', 'profile', now() - interval '53 days', null);
select fb_private.login_watch();
select t.ok((select count(*) from notifications where kind = 'fb_login' and title = 'Facebook login runs out in 7 days') >= 1,
            'the club hears 7 days before a profile login runs out');
select fb_private.login_watch();
select t.ok((select count(*) from notifications where kind = 'fb_login') = (select count(distinct user_id) from notifications where kind = 'fb_login'),
            'once each');
update fb_private.pages set expires_at = now() - interval '1 day' where page_id = 'me1';
select fb_private.login_watch();
select t.ok(exists (select 1 from notifications where kind = 'fb_login' and title = 'Facebook login ran out'), 'and when it has run out');
select t.ok(not exists (select 1 from notifications n join profiles p on p.id = n.user_id
                         where n.kind = 'fb_login' and n.user_id = t.id('new')), 'people outside the club hear nothing');

select 'All live hardening tests passed.';
rollback;
