-- Tests for alerts about admin panel actions, and offers
-- (20270109000000_admin_alerts.sql). Local copy only.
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

select t.ok((select count(*) from notifications where user_id = t.id('club') and kind = 'plan_changed'
             and club_id = t.id('lions')) = 1, 'the seed''s gift of Pro told the owner');

-- The Lions' treasurer has an account and reads Urdu; Ali is a plain member.
insert into t.ids values ('usman', '00000000-0000-0000-0000-0000000000c2'), ('ali', '00000000-0000-0000-0000-0000000000c1');
insert into auth.users (id, email) values (t.id('usman'), 'usman@test.local'), (t.id('ali'), 'ali@test.local');
insert into profiles (id, name, language) values (t.id('usman'), 'Usman', 'ur') on conflict (id) do update set language = 'ur';
update club_members set profile_id = t.id('usman') where club_id = t.id('lions') and name = 'Usman Tariq';
insert into club_members (club_id, profile_id, name, role) values (t.id('lions'), t.id('ali'), 'Ali Khan', 'member');
-- A new club on a Pro trial.
set role authenticated;
select t.act('new');
insert into t.ids select 'falcons', create_club('Faisalabad Falcons', 'Faisalabad', 'Nadia');
reset role;
update clubs set trial_started_at = now(), trial_ends_at = now() + interval '10 days' where id = t.id('falcons');
delete from notifications;

-- ------------------------------------------------------------ plan
set role authenticated;
select t.act('billing');
select admin_set_plan(t.id('lions'), 'free', null, 'Stopped paying');
reset role;
select t.ok(exists (select 1 from notifications where user_id = t.id('club') and kind = 'plan_changed'
                    and title = 'Your club is on the Free plan' and link = 'pro' and club_id = t.id('lions')),
            'the owner hears that the club moved to Free');
select t.ok((select title from notifications where user_id = t.id('usman') and kind = 'plan_changed') = 'آپ کا کلب Free پلان پر ہے',
            'the treasurer hears it too, in Urdu');
select t.ok(not exists (select 1 from notifications where user_id = t.id('ali')), 'plain members are not told about billing');
select t.ok(not exists (select 1 from notifications where user_id = t.id('billing')), 'nobody outside the club is told');

set role authenticated;
select t.act('billing');
select admin_set_plan(t.id('lions'), 'pro', '2027-01-08 12:00+05', '');
reset role;
select t.ok((select body from notifications where user_id = t.id('club') and title = 'Your club is on Pro')
            like 'Pro until 8 Jan 2027.%', 'Pro says until when, as a date in Pakistan');

-- ------------------------------------------------------------ trial
set role authenticated;
select t.act('support');
select admin_extend_trial(t.id('falcons'), 7);
reset role;
select t.ok((select body from notifications where user_id = t.id('new') and kind = 'trial_extended')
            = 'Your trial now ends on ' || notify_private.day((select trial_ends_at from clubs where id = t.id('falcons'))) || '.',
            'more trial days are announced with the new end date');

-- ------------------------------------------------------- payments
set role authenticated;
select t.act('billing');
\o /dev/null
select admin_decide_payment(t.id('payment'), true);
\o
reset role;
select t.ok((select title || ' | ' || body from notifications where user_id = t.id('club') and kind = 'payment_approved')
            like 'Payment approved, Pro is on | Thank you! Rs 999 received. Pro until %', 'an approved payment is announced');

insert into payment_requests (club_id, period, amount_pkr, method, payer_name, receipt_path)
values (t.id('kings'), 'month', 999, 'JazzCash', 'Kamran', t.id('kings') || '/receipt2.jpg');
insert into t.ids select 'payment2', id from payment_requests where status = 'pending';
set role authenticated;
select t.act('billing');
select admin_decide_payment(t.id('payment2'), false, 'The receipt is not clear.');
reset role;
select t.ok((select body from notifications where user_id = t.id('club') and kind = 'payment_rejected')
            = 'The receipt is not clear. Check the details and send it again.', 'a rejected payment says why');
select t.ok((select link from notifications where kind = 'payment_rejected' limit 1) = 'pro', 'and opens Pro to pay again');

-- ---------------------------------------------------- paused, active
set role authenticated;
select t.act('support');
select admin_set_status(t.id('kings'), 'suspended', 'Unpaid dues.');
select admin_set_status(t.id('kings'), 'suspended', 'Unpaid dues.');
select admin_set_status(t.id('kings'), 'active', null);
reset role;
select t.ok((select string_agg(title || ' | ' || body, ' / ' order by created_at, title desc) from notifications
             where user_id = t.id('club') and kind = 'club_status')
            = 'Karachi Kings is paused | Unpaid dues. Contact support to turn it back on. / Karachi Kings is active again | Everything is back on.',
            'pausing and turning back on are told once each');

-- ------------------------------------------------------- offers
delete from notifications;
set role authenticated;
select admin_set_plan(t.id('kings'), 'free', null, '') from (select t.act('billing')) x;
select t.act('owner');
select t.ok(admin_announcement_reach('pro') = 3, 'paying Pro clubs: the Lions'' three people');
select t.ok(admin_announcement_reach('free') = 1, 'Free clubs: the Kings'' owner');
select t.ok(admin_announcement_reach('trial') = 1, 'clubs on a trial: the Falcons'' owner');
select t.ok(admin_announcement_reach('all', true) = 3, 'owners only: the two owners and the treasurer');
select t.fails('insert into announcements (title, body, action, url) values (''x'', ''y'', ''url'', ''javascript:alert(1)'')',
               'announcements_action_check', 'a button only opens https pages');
select t.fails('insert into announcements (title, body, promo_code) values (''x'', ''y'', ''a code with spaces'')',
               'announcements_promo_code_check', 'a promo code is letters and numbers');
insert into announcements (title, body, kind, action, promo_code, audience, owners_only, published)
values ('Eid offer: 20% off Pro', 'Pay for a year before Eid.', 'offer', 'pro', 'eid20', 'all', true, true);
reset role;
select t.ok((select count(*) from notifications where kind = 'offer') = 3, 'an offer reaches the owners and the treasurer');
select t.ok((select body from notifications where kind = 'offer' limit 1) = E'Pay for a year before Eid.\nCode: EID20',
            'with the promo code under the message');
select t.ok((select link from notifications where kind = 'offer' limit 1) = 'pro', 'and opens Pro');
select t.ok((select data ->> 'code' from notifications where kind = 'offer' limit 1) = 'EID20', 'the code is in the data too');
select t.ok((select sent_count from announcements where kind = 'offer') = 3, 'the panel sees how many it reached');
update announcements set published = false where kind = 'offer';
update announcements set published = true where kind = 'offer';
select t.ok((select count(*) from notifications where kind = 'offer') = 3, 'publishing again sends nothing twice');
select t.ok((select sent_count from announcements where kind = 'offer') = 3, 'and the count stays');

-- --------------------------------------------------- test send
set role authenticated;
select t.act('owner');
select t.ok(admin_test_announcement('Big final on Friday', 'Watch it live.', 'news', 'url', 'https://cricket.fawadiqbal.dev/', ''),
            'an admin can send one to themselves');
select t.act('club');
select t.fails('select admin_test_announcement(''x'', ''y'')', 'Not allowed|42501', 'a club user cannot');
select t.fails('select admin_announcement_reach(''all'')', 'Not allowed|42501', 'nor count who an announcement reaches');
reset role;
select t.ok((select title || ' | ' || link from notifications where user_id = t.id('owner'))
            = '[Test] Big final on Friday | url:https://cricket.fawadiqbal.dev/', 'the test is marked and opens the page');
select t.ok((select count(*) from notifications where kind = 'announcement' and user_id <> t.id('owner')) = 0,
            'nobody else gets the test');

rollback;
