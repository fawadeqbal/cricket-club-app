-- Tests for streams left behind (20270119000000_end_stale_streams.sql).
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
values (1, 'https://cam.1-2-3-4.sslip.io', encode(sha256('s3cret'::bytea), 'hex'), true)
on conflict (id) do update set url = excluded.url, secret_hash = excluded.secret_hash, studio = true,
                               accounts_seen_at = null;
insert into fb_private.config (id, graph) values (1, 'https://graph.facebook.com/v21.0') on conflict (id) do nothing;
insert into fb_private.pages (club_id, page_id, token) values (t.id('lions'), 'P1', 'page-token');
update live_destinations set fb_page_id = 'P1' where club_id = t.id('lions');

-- A link as Go live makes it: on air, waiting for its camera.
create function t.link(n text) returns void language plpgsql as $$
declare i uuid;
begin
  insert into live_cameras (club_id, match_id, destination_id, title, on_air_at)
  select t.id('lions'), t.id('live_match')::text, d.id, n, now()
    from live_destinations d where d.club_id = t.id('lions')
  returning id into i;
  insert into t.ids values (n, i);
end $$;
create function t.tok(n text) returns text language sql stable as $$
  select token from live_cameras where id = t.id(n) $$;
create function t.state(n text) returns text language sql stable as $$
  select state from live_cameras where id = t.id(n) $$;

-- ------------------------------------------------------- End in the match
select t.link('ended');
update live_cameras set state = 'live', live_since = now() - interval '20 minutes', camera_seen_at = now()
 where id = t.id('ended');
set role authenticated;
select t.act('club');
update live_cameras set stop_requested = true where id = t.id('ended');  -- what End in the app sends
reset role;
select t.ok(t.state('ended') = 'ended', 'End in the match ends the link at once');
select t.ok((select ended_at = now() from live_cameras where id = t.id('ended')), 'ended now');
select t.ok(camera_report(t.tok('ended'), 'live', null, 0) ->> 'state' = 'ended', 'the camera page is told it ended');
select t.ok(not camera_usable(c), 'nothing can send on it') from live_cameras c where id = t.id('ended');

-- The app already says a link that never had a camera ended: kept as sent.
select t.link('never_came');
update live_cameras set stop_requested = true, state = 'ended', ended_at = now() - interval '1 second'
 where id = t.id('never_came');
select t.ok((select ended_at = now() - interval '1 second' from live_cameras where id = t.id('never_came')),
            'the app''s own end time is kept');

-- Stop in the admin panel does the same.
select t.link('admin_stop');
select t.act('support');
select admin_stop_stream(t.id('admin_stop'));
select t.act('');
select t.ok(t.state('admin_stop') = 'ended', 'Stop in the admin panel ends it too');

-- A new live for the match stops the old link: ended too.
select t.link('old');
select t.link('new_one');
update live_cameras set stop_requested = true where id = t.id('old');
select t.ok(t.state('old') = 'ended' and t.state('new_one') = 'waiting', 'a new live ends the old link, not itself');

-- ------------------------------------------------ its Facebook video ends
select t.link('fb');
insert into fb_private.lives (camera_id, page_id, live_id, stream_url) values (t.id('fb'), 'P1', 'V7', 'rtmps://fb/7');
update relay_private.config set accounts_seen_at = now() where id = 1;
update live_cameras set stop_requested = true where id = t.id('fb');
select t.ok(t.n($$select 1 from fb_private.jobs where key = 'end:V7' and state = 'queued'
                     and params->>'end_live_video' = 'true'$$) = 1, 'its Facebook video is ended at once, through the queue');
select t.ok((select ended_at is not null from fb_private.lives where camera_id = t.id('fb')), 'and noted as ended');

-- With the accounts service down, End doesn't wait on Facebook: the
-- every-minute sweep (sweep_lives) ends the video.
update relay_private.config set accounts_seen_at = null where id = 1;
select t.link('fb_down');
insert into fb_private.lives (camera_id, page_id, live_id, stream_url) values (t.id('fb_down'), 'P1', 'V8', 'rtmps://fb/8');
update live_cameras set stop_requested = true where id = t.id('fb_down');
select t.ok(t.state('fb_down') = 'ended', 'with the service down the link still ends');
select t.ok(t.n($$select 1 from fb_private.jobs where key = 'end:V8'$$) = 0
            and (select ended_at is null from fb_private.lives where camera_id = t.id('fb_down')),
            'and its video is left to the sweep');

-- --------------------------------------------- nobody there for 2 hours
select t.link('left');
update live_cameras set created_at = now() - interval '5 hours', on_air_at = now() - interval '5 hours',
       live_since = now() - interval '5 hours', camera_seen_at = now() - interval '3 hours',
       director_seen_at = now() - interval '150 minutes',
       studio = jsonb_build_object('output', 'sending', 'at', now() - interval '5 seconds')
 where id = t.id('left');
select t.ok(not camera_usable(c), 'a live with no camera and no scorer for 2 hours stops') from live_cameras c where id = t.id('left');
select t.ok(t.tok('left') not in (select studio_links('s3cret')), 'the studio lets it go');

select t.link('scoring');
update live_cameras set created_at = now() - interval '5 hours', on_air_at = now() - interval '5 hours',
       director_seen_at = now() - interval '20 seconds'
 where id = t.id('scoring');
select t.ok(camera_usable(c), 'a live with no camera stays while the scorer''s phone checks in') from live_cameras c where id = t.id('scoring');

select t.link('filming');
update live_cameras set created_at = now() - interval '5 hours', on_air_at = now() - interval '5 hours',
       state = 'live', live_since = now() - interval '5 hours', camera_seen_at = now() - interval '2 seconds'
 where id = t.id('filming');
select t.ok(camera_usable(c), 'and while its camera films, scorer or not') from live_cameras c where id = t.id('filming');

select t.link('quiet_hour');
update live_cameras set created_at = now() - interval '3 hours', on_air_at = now() - interval '3 hours',
       director_seen_at = now() - interval '70 minutes'
 where id = t.id('quiet_hour');
select t.ok(camera_usable(c), 'an hour''s break doesn''t end it') from live_cameras c where id = t.id('quiet_hour');

-- ------------------------------------------------------------- the sweep
-- Left behind before this change: stopped, but the camera page was gone,
-- so it stayed live. The studio noted when it stopped sending.
alter table live_cameras disable trigger live_cameras_stopped;
select t.link('stuck');
update live_cameras set created_at = now() - interval '3 days', state = 'live',
       live_since = now() - interval '3 days', camera_seen_at = now() - interval '3 days' + interval '20 minutes',
       stop_requested = true,
       studio = jsonb_build_object('output', 'idle', 'note', 'Link ended', 'at', now() - interval '3 days' + interval '22 minutes')
 where id = t.id('stuck');
alter table live_cameras enable trigger live_cameras_stopped;

-- The match ended: the link stops a minute after the result. Its camera is
-- gone in one, still there in the other.
select t.link('result_gone');
update live_cameras set created_at = now() - interval '2 hours', state = 'live', live_since = now() - interval '2 hours',
       camera_seen_at = now() - interval '6 minutes', end_at = now() - interval '4 minutes'
 where id = t.id('result_gone');
select t.link('result_there');
update live_cameras set created_at = now() - interval '2 hours', state = 'live', live_since = now() - interval '2 hours',
       camera_seen_at = now() - interval '30 seconds', end_at = now() - interval '10 seconds'
 where id = t.id('result_there');

-- Junk the app wrote in the studio column doesn't stop the sweep.
select t.link('junk');
update live_cameras set created_at = now() - interval '4 hours', on_air_at = now() - interval '4 hours',
       camera_seen_at = now() - interval '3 hours', studio = '{"at": "soon"}', relay = '{"at": 5}'
 where id = t.id('junk');

select t.ok(relay_private.end_stale_links() = 4, 'the sweep ends the four links left behind');
select t.ok(t.state('stuck') = 'ended', 'the link stuck on live');
select t.ok((select ended_at = now() - interval '3 days' + interval '22 minutes' from live_cameras where id = t.id('stuck')),
            'ended when the studio stopped sending it');
select t.ok(t.state('result_gone') = 'ended', 'the link past its end time with no camera');
select t.ok((select ended_at = end_at from live_cameras where id = t.id('result_gone')), 'ended at its end time');
select t.ok(t.state('left') = 'ended', 'the live nobody was at');
select t.ok((select ended_at = now() - interval '5 seconds' from live_cameras where id = t.id('left')),
            'ended when the studio last sent it');
select t.ok(t.state('junk') = 'ended', 'the one with junk in its notes');
select t.ok((select ended_at = now() - interval '3 hours' from live_cameras where id = t.id('junk')),
            'ended when its camera was last seen');

select t.ok(t.state('result_there') = 'live', 'a camera still there is left to end the link itself');
select t.ok(camera_report(t.tok('result_there'), 'live', null, 0) ->> 'stop' = 'true', 'it is told to stop');
select t.ok(camera_report(t.tok('result_there'), 'ended', null, 0) ->> 'state' = 'ok', 'the page reports it ended');
select t.ok(t.state('result_there') = 'ended', 'and ends it');

select t.ok(t.state('camera') = 'live' and t.state('scoring') = 'waiting' and t.state('filming') = 'live'
            and t.state('quiet_hour') = 'waiting' and t.state('new_one') = 'waiting', 'lives still going are left alone');
select t.ok(relay_private.end_stale_links() = 0, 'a second run finds nothing');

-- ------------------------------------------------------------ privileges
select t.ok(not has_function_privilege('anon', 'relay_private.end_stale_links()', 'execute')
        and not has_function_privilege('authenticated', 'relay_private.end_stale_links()', 'execute'),
        'only the database runs the sweep');

select 'All stale stream tests passed.';
rollback;
