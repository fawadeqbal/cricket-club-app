-- Tests for the notification inbox and its alerts
-- (20270107000000_notifications.sql). Local copy only.
\set ON_ERROR_STOP 1
set client_min_messages = notice;
\set QUIET 1

begin;
set local client_min_messages = warning;
drop schema if exists t cascade;
truncate auth.users, public.clubs, public.platform_admins, public.announcements cascade;
truncate notify_private.sent;
set local client_min_messages = notice;
\ir seed.sql

-- A second person joins the Lions as a member with their own account.
insert into t.ids values ('ali', '00000000-0000-0000-0000-0000000000c1');
insert into auth.users (id, email) values (t.id('ali'), 'ali@test.local');
insert into profiles (id, name, language) values (t.id('ali'), 'Ali', 'ur') on conflict (id) do update set language = 'ur';
delete from notifications;
insert into club_members (club_id, profile_id, name, role) values (t.id('lions'), t.id('ali'), 'Ali Khan', 'member');

select t.ok((select count(*) from notifications n where n.user_id = t.id('club') and kind = 'member_joined'
             and title = 'Ali Khan joined Lahore Lions') = 1, 'the owner hears that someone joined');
select t.ok((select count(*) from notifications where user_id = t.id('ali')) = 0, 'the one who joined is not told about themselves');

-- Money in, entered by the owner, from Ali's member row.
insert into transactions (club_id, direction, amount_pkr, category, member_id, party_type, party_name, created_by)
select t.id('lions'), 'in', 1000, 'Monthly fee', id, 'member', 'Ali Khan', t.id('club')
  from club_members where profile_id = t.id('ali') and club_id = t.id('lions');
select t.ok((select count(*) from notifications where user_id = t.id('club') and kind = 'payment') = 0,
            'whoever entered a payment is not told about it');
select t.ok((select title from notifications where user_id = t.id('ali') and kind = 'payment') like '%Rs 1,000%',
            'the member who paid hears it, in Urdu when that is their language');
select t.ok((select title from notifications where user_id = t.id('ali') and kind = 'payment') like '%ادائیگی%',
            'Urdu text for an Urdu speaker');

-- A match goes live, then finishes; the scorer is someone else.
insert into matches (id, club_id, team_a, team_b, status, scorer_id, starts_at)
values ('00000000-0000-0000-0000-00000000d001', t.id('lions'), 'Lions', 'Tigers', 'upcoming', t.id('ali'), now());
update matches set status = 'live' where id = '00000000-0000-0000-0000-00000000d001';
update matches set status = 'live' where id = '00000000-0000-0000-0000-00000000d001';
select t.ok((select count(*) from notifications where user_id = t.id('club') and kind = 'match_live') = 1,
            'the club hears once that a match is live');
select t.ok((select count(*) from notifications where user_id = t.id('ali') and kind = 'match_live') = 0,
            'the scorer is not told');
update matches set status = 'completed', result = 'Lions won by 23 runs' where id = '00000000-0000-0000-0000-00000000d001';
update matches set result = 'Lions won by 23 runs ' where id = '00000000-0000-0000-0000-00000000d001';
select t.ok((select count(*) from notifications where user_id = t.id('club') and kind = 'match_result'
             and title = 'Lions won by 23 runs' and link = 'match:00000000-0000-0000-0000-00000000d001') = 1,
            'the result goes out once and opens the match');

-- Reminders: an hour away and a day away, once each however often the sweep runs.
insert into matches (club_id, team_a, team_b, status, starts_at, venue)
values (t.id('lions'), 'Lions', 'Eagles', 'upcoming', now() + interval '58 minutes', 'Model Town'),
       (t.id('lions'), 'Lions', 'Hawks', 'upcoming', now() + interval '24 hours', '');
select notify_private.sweep();
select notify_private.sweep();
select t.ok((select count(*) from notifications where user_id = t.id('ali') and kind = 'match_reminder'
             and data = '{}' and body like '%Model Town%') = 1, 'one hour-before reminder, with the ground');
select t.ok((select count(*) from notifications where user_id = t.id('club') and kind = 'match_reminder' and title like 'Lions vs Hawks tomorrow%') = 1,
            'one day-before reminder too');

-- What each person can see and change.
set role authenticated;
select t.act('ali');
select t.ok((select count(*) from notifications) = (select count(*) from notifications where user_id = t.id('ali')),
            'a person sees only their own alerts');
select t.ok((select count(*) from notifications where read_at is null) > 0, 'new alerts are unread');
select t.ok(mark_notifications_read() > 0, 'mark all read');
select t.ok((select count(*) from notifications where read_at is null) = 0, 'nothing left unread');
select t.fails('update notifications set title = ''x''', 'permission|42501', 'the text of an alert cannot be changed');
select t.fails(format('insert into notifications (user_id, kind, title) values (%L, ''x'', ''x'')', t.id('ali')),
               'permission|42501', 'nobody makes alerts by hand');
select register_push_token('tok-1', 'Pixel 7');
select t.ok((select count(*) from push_tokens) = 1, 'the phone is registered');
insert into notification_prefs (muted) values ('{news}');
select t.ok((select muted from notification_prefs) = '{news}', 'a person mutes a kind');
select t.act('club');
select register_push_token('tok-1', 'Pixel 7');
select t.ok((select count(*) from push_tokens) = 1, 'the token moves to whoever signed in last on that phone');
select t.ok((select count(*) from notification_prefs) = 0, 'nobody sees another person''s settings');
reset role;
select t.ok((select user_id from push_tokens where token = 'tok-1') = t.id('club'), 'token belongs to the new person');

-- An announcement from the admin panel reaches everyone, once.
insert into announcements (title, body, audience, published) values ('New: wagon wheel', 'In scorecards.', 'all', true);
update announcements set published = true;
select t.ok((select count(*) from notifications where kind = 'announcement') = 2, 'an announcement reaches each person once');

-- Push set-up: a secret is made, and only it passes.
select notify_private.set_push('https://example.test/functions/v1/push-send');
select t.ok(push_secret_ok((select push_secret from notify_private.config)), 'the database''s own secret passes');
select t.ok(not push_secret_ok('guess') and not push_secret_ok(''), 'any other secret fails');
set role authenticated;
select t.fails('select push_secret_ok(''x'')', 'permission|42501', 'the app cannot check secrets');
reset role;

rollback;
