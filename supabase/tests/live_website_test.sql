-- Tests for the club website as a Go live choice
-- (20270113000000_live_website_choice.sql). Local copy only.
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
on conflict (id) do update set url = excluded.url, secret_hash = excluded.secret_hash, studio = true;

-- The club's choice is kept.
select t.ok((select website_only from club_live where club_id = t.id('lions')) is not true, 'a club starts with Facebook as before');
insert into club_live (club_id, website_only) values (t.id('lions'), true)
  on conflict (club_id) do update set website_only = true, destination_id = null, extra_destinations = '{}';
select t.ok((select website_only from club_live where club_id = t.id('lions')), 'and can choose the website alone');

-- A link with no Facebook place still goes live on the website.
update live_cameras set destination_id = null, extra_destinations = '{}', on_air_at = now() where id = t.id('camera');
select t.ok(camera_usable(c), 'the link is usable') from live_cameras c where id = t.id('camera');
select t.ok((select token from live_cameras where id = t.id('camera')) in (select studio_links('s3cret')),
            'the studio picks up a link with no Facebook place');
select t.ok((studio_feed((select token from live_cameras where id = t.id('camera')), 's3cret') ->> 'places')::int = 0,
            'and is told it has no Facebook places');
select t.ok(relay_target((select token from live_cameras where id = t.id('camera')), 's3cret') is null,
            'there is no Facebook address to send to');

-- With a page, it has one place again.
update live_cameras set destination_id = (select id from live_destinations where club_id = t.id('lions') limit 1) where id = t.id('camera');
select t.ok((studio_feed((select token from live_cameras where id = t.id('camera')), 's3cret') ->> 'places')::int = 1,
            'a link with a page has one place');

-- Not for the app.
select t.ok(not has_function_privilege('authenticated', 'public.studio_links(text)', 'execute')
        and not has_function_privilege('anon', 'public.studio_feed(text, text)', 'execute'), 'studio functions stay relay only');

select 'All live website tests passed.';
rollback;
