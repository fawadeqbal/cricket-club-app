-- Tests for the accounts service queue (20270115000000_accounts_service.sql).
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
on conflict (id) do update set url = excluded.url, secret_hash = excluded.secret_hash, accounts_seen_at = null;
insert into fb_private.config (id, graph) values (1, 'https://graph.facebook.com/v21.0') on conflict (id) do nothing;

-- A connected page as the camera's place.
insert into fb_private.pages (club_id, page_id, token) values (t.id('lions'), 'P1', 'page-token');
update live_destinations set fb_page_id = 'P1' where club_id = t.id('lions');
create temp table cam as select token from live_cameras where id = t.id('camera');
grant select on cam to public;
update live_cameras set fans = '{}'::jsonb where id = t.id('camera');  -- the seed's fans are an older shape

-- ------------------------------------------------------------- privileges
select t.ok(not has_function_privilege('anon', 'public.accounts_claim(text, integer)', 'execute')
        and not has_function_privilege('authenticated', 'public.accounts_claim(text, integer)', 'execute'),
        'only the relay can take jobs');
select t.ok(not has_function_privilege('authenticated', 'public.accounts_done(text, bigint, integer, jsonb, jsonb)', 'execute'),
        'or hand answers back');
select t.fails($$select accounts_claim('wrong')$$, 'not allowed', 'a wrong secret takes nothing');

-- ------------------------------------------------------ service not running
-- Facebook is called at once, as before (the local stub answers 200 {}).
select t.ok(relay_target((select token from cam), 's3cret') is null, 'no video without the service: the stub made none');
select t.ok((select error is not null from fb_private.lives where camera_id = t.id('camera')), 'and the refusal is noted on the camera');
select t.ok(t.n('select 1 from fb_private.jobs') = 0, 'nothing is queued while the service is down');

-- ------------------------------------------------------------ making a video
update relay_private.config set accounts_seen_at = now() where id = 1;
update fb_private.lives set error = null, error_at = null where camera_id = t.id('camera');
select t.ok(relay_target((select token from cam), 's3cret') is null, 'with the service up, the relay waits for the video');
select relay_target((select token from cam), 's3cret');
select t.ok(t.n($$select 1 from fb_private.jobs where key = 'make:' || t.id('camera') and state = 'queued'$$) = 1,
            'one job to make it, however often the relay asks');
create temp table claimed as select accounts_claim('s3cret', 10) as j;
select t.ok((select jsonb_array_length(j->'jobs') from claimed) = 1, 'the service takes it');
select t.ok((select j->'jobs'->0->'params'->>'access_token' from claimed) = 'page-token', 'with the page''s token');
select t.ok((select j->'jobs'->0->>'path' from claimed) = 'P1/live_videos', 'to make a live video on the page');
select t.ok((select j->'jobs'->0->'params'->>'status' from claimed) = 'LIVE_NOW', 'live now');
select t.ok(not exists (select 1 from fb_private.jobs where params ? 'access_token'), 'the token is never stored in the queue');
select t.ok((select jsonb_array_length(j->'jobs') from (select accounts_claim('s3cret', 10) j) x) = 0, 'and nobody else gets it');
select accounts_done('s3cret', (select (j->'jobs'->0->>'id')::bigint from claimed), 200,
                     '{"id": "V1", "secure_stream_url": "rtmps://fb/V1"}'::jsonb,
                     '{"app": {"call_count": 7}}'::jsonb);
select t.ok(relay_target((select token from cam), 's3cret') = 'rtmps://fb/V1', 'the next poll sends to the new video');
select t.ok((select lives->(destination_id::text)->>'state' from live_cameras where id = t.id('camera')) = 'made',
            'and the place shows it made');
select t.ok(fb_private.usage_pct() = 7, 'Facebook''s usage header is kept');

-- --------------------------------------------------------- checking a video
update fb_private.lives set checked_at = now() - interval '2 minutes' where camera_id = t.id('camera');
select t.ok(relay_target((select token from cam), 's3cret') = 'rtmps://fb/V1', 'while it''s checked, the relay keeps sending');
drop table claimed;
create temp table claimed as select accounts_claim('s3cret', 10) as j;
select t.ok((select j->'jobs'->0->'params'->>'fields' from claimed) = 'status,secure_stream_url', 'the check asks for its status');
select accounts_done('s3cret', (select (j->'jobs'->0->>'id')::bigint from claimed), 200, '{"status": "VOD"}'::jsonb);
select t.ok((select ended_at is not null from fb_private.lives where camera_id = t.id('camera')), 'Facebook ended it: noted');
select t.ok(relay_target((select token from cam), 's3cret') is null, 'and the relay waits for a new one');
select t.ok(t.n($$select 1 from fb_private.jobs where key = 'make:' || t.id('camera') and state = 'queued'$$) = 1, 'which is queued');
drop table claimed;
create temp table claimed as select accounts_claim('s3cret', 10) as j;
select accounts_done('s3cret', (select (j->'jobs'->0->>'id')::bigint from claimed), 200,
                     '{"id": "V2", "secure_stream_url": "rtmps://fb/V2"}'::jsonb);
select t.ok(relay_target((select token from cam), 's3cret') = 'rtmps://fb/V2', 'then sends to it');

-- A busy Facebook keeps the stream where it was.
update fb_private.lives set checked_at = now() - interval '2 minutes' where camera_id = t.id('camera');
select relay_target((select token from cam), 's3cret');
drop table claimed;
create temp table claimed as select accounts_claim('s3cret', 10) as j;
select accounts_done('s3cret', (select (j->'jobs'->0->>'id')::bigint from claimed), 400,
                     '{"error": {"code": 4, "message": "busy"}}'::jsonb);
select t.ok((select ended_at is null and checked_at > now() - interval '5 seconds' from fb_private.lives where camera_id = t.id('camera')),
            'a busy answer doesn''t end the video');
select t.ok(relay_target((select token from cam), 's3cret') = 'rtmps://fb/V2', 'and the relay carries on');
select t.ok(fb_private.usage_pct() = 100, 'and the rest of the app waits for Facebook');
update fb_private.config set busy_until = null where id = 1;

-- ------------------------------------------------------- viewers and comments
select studio_fans((select token from cam), 's3cret');
select t.ok(t.n($$select 1 from fb_private.jobs where key = 'fans:V2' and state = 'queued'$$) = 1, 'viewers are read through the queue');
drop table claimed;
create temp table claimed as select accounts_claim('s3cret', 10) as j;
select accounts_done('s3cret', (select (j->'jobs'->0->>'id')::bigint from claimed), 200, jsonb_build_object(
  'live_views', 12,
  'reactions', jsonb_build_object('summary', jsonb_build_object('total_count', 3)),
  'comments', jsonb_build_object('summary', jsonb_build_object('total_count', 1), 'data', jsonb_build_array(
    jsonb_build_object('id', 'C1', 'message', 'Six!', 'created_time', now(), 'from', jsonb_build_object('id', 'U1', 'name', 'Ali'))))));
select t.ok((select (fans->>'viewers')::int from live_cameras where id = t.id('camera')) = 12, 'the viewers reach the camera');
select t.ok((select (fans->>'reactions')::int from live_cameras where id = t.id('camera')) = 3, 'with the reactions');
select t.ok(exists (select 1 from fb_private.live_comments where camera_id = t.id('camera') and id = 'C1'), 'and the comment');
select t.ok((select (lives->(destination_id::text)->>'viewers')::int from live_cameras where id = t.id('camera')) = 12,
            'and the place shows its viewers');

-- A refusal of the new fields asks again the old way, once.
delete from fb_private.fan_reads;
select studio_fans((select token from cam), 's3cret');
drop table claimed;
create temp table claimed as select accounts_claim('s3cret', 10) as j;
select accounts_done('s3cret', (select (j->'jobs'->0->>'id')::bigint from claimed), 400, '{"error": {"code": 100}}'::jsonb);
select t.ok(t.n($$select 1 from fb_private.jobs where key = 'fans2:V2' and state = 'queued'$$) = 1, 'a refused read is asked again with the old fields');

-- ---------------------------------------------------------- the first comment
update live_cameras set post = '{"comment": "Welcome to the final"}'::jsonb where id = t.id('camera');
select fb_private.on_air(t.id('camera'));
select t.ok(t.n($$select 1 from fb_private.jobs where key = 'link:V2' and state = 'queued'$$) = 1, 'on air: the link is asked for');
select t.ok(t.n($$select 1 from fb_private.jobs where key = 'first:V2' and state = 'queued'$$) = 1, 'and the first comment posted');
update fb_private.jobs set state = 'running' where key in ('link:V2', 'first:V2');
select accounts_done('s3cret', (select id from fb_private.jobs where key = 'link:V2' and state = 'running'), 200,
                     '{"permalink_url": "/lions/videos/V2"}'::jsonb);
select accounts_done('s3cret', (select id from fb_private.jobs where key = 'first:V2' and state = 'running'), 200, '{"id": "C9"}'::jsonb);
select t.ok((select permalink from fb_private.lives where camera_id = t.id('camera')) = 'https://www.facebook.com/lions/videos/V2', 'the link is kept');
select t.ok((select comment_id from fb_private.lives where camera_id = t.id('camera')) = 'C9', 'and the comment''s id');
select t.ok(exists (select 1 from fb_private.live_comments where id = 'C9' and mine), 'shown as the club''s');

-- -------------------------------------------------------------------- ending
select fb_private.end_live(t.id('camera'));
select t.ok(t.n($$select 1 from fb_private.jobs where key = 'end:V2' and state = 'queued'
                     and params->>'end_live_video' = 'true'$$) = 1, 'ending is a queued call too');
select t.ok((select ended_at is not null from fb_private.lives where camera_id = t.id('camera')), 'and the camera shows it ended at once');

-- ------------------------------------------------------------- stuck jobs
update fb_private.jobs set state = 'running', claimed_at = now() - interval '2 minutes', attempts = 3 where key = 'end:V2';
select accounts_claim('s3cret', 10);
select t.ok((select state = 'done' and status = 0 from fb_private.jobs where key = 'end:V2'), 'a job tried three times is given up on');

-- ---------------------------------------------- the studio's comment stream
select t.ok((studio_comment_source((select token from cam), 's3cret')) is null, 'no comment stream for an ended video');
update fb_private.lives set ended_at = null where camera_id = t.id('camera');
select t.ok((studio_comment_source((select token from cam), 's3cret'))->>'live_id' = 'V2', 'a page''s video has one');
update fb_private.pages set kind = 'profile' where page_id = 'P1';
select t.ok(studio_comment_source((select token from cam), 's3cret') is null, 'a profile''s doesn''t: Facebook refuses it');

-- ----------------------------------------------------- service goes away
update relay_private.config set accounts_seen_at = now() - interval '1 minute' where id = 1;
select t.ok(not fb_private.accounts_on(), 'a service unheard for 30 s counts as down');

rollback;
\echo 'All accounts service tests passed.'
