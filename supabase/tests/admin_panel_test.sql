-- Tests for the admin panel's database side (20261231000000_admin_panel.sql):
-- each platform admin role can do what the panel offers it and nothing more.
-- Runs on a local copy built by run_local.sh, never on the real project.
\set ON_ERROR_STOP 1
set client_min_messages = notice;

\ir seed.sql

-- ================================================================ reads
set role authenticated;

select t.act('billing');
select t.ok((admin_dashboard(7)->'queues'->>'paymentsToCheck')::int = 1, 'dashboard: 1 payment to check');
select t.ok((admin_dashboard(7)->'queues'->>'liveNow')::int = 1, 'dashboard: 1 match live');
select t.ok((admin_dashboard(7)->'clubs'->>'total')::int = 2 and (admin_dashboard(7)->'clubs'->>'pro')::int = 1, 'dashboard: 2 clubs, 1 Pro');
select t.ok((admin_dashboard(7)->'current'->>'liveViewers')::int = 150, 'dashboard: live viewers from the Facebook peak');
select t.ok(jsonb_array_length(admin_dashboard(30)->'daily') = 30, 'dashboard: one row per day');
select t.ok((admin_dashboard(7)->>'mrr')::int = 999, 'dashboard: monthly revenue from Pro clubs');
select t.ok((select count(*) from admin_clubs()) = 2, 'billing admin lists clubs');
select t.ok((select count(*) from tournament_teams) = 2, 'billing admin sees tournament teams');
select t.ok((select count(*) from fund_goals) = 1 and (select count(*) from fixtures) = 0, 'billing admin reads fund goals and fixtures');
select t.ok((select count(*) from admin_streams()) = 1, 'billing admin sees streams');
select t.ok((select fans->>'peak' from admin_streams()) = '150' and (select fans->'comments' from admin_streams()) is null,
            'streams carry viewers, not comments');
select t.ok(not exists (select 1 from information_schema.routines r join information_schema.parameters p
                          on p.specific_name = r.specific_name
                        where r.routine_name = 'admin_streams' and p.parameter_name in ('token', 'stream_key')),
            'streams never return the camera token or stream key');
select t.ok((select count(*) from admin_team()) = 3, 'admin team lists 3 admins');
select t.ok((select email from admin_team() where role = 'owner') = 'owner@test.local', 'admin team shows e-mails');
select t.ok((select count(*) from admin_users()) = 5, 'users: every account, with or without a club');
select t.ok((select jsonb_array_length(clubs) from admin_users() where user_id = t.id('club')) = 2
            and (select bool_and((c->>'role') = 'owner' and (c->>'createdIt')::boolean)
                 from admin_users() u, jsonb_array_elements(u.clubs) c where u.user_id = t.id('club')), 'users: the club owner owns both clubs');
select t.ok((select devices from admin_users() where user_id = t.id('club')) = 2, 'users: devices signed in');
select t.ok((select jsonb_array_length(clubs) from admin_users() where user_id = t.id('new')) = 0
            and (select is_admin from admin_users() where user_id = t.id('owner')), 'users: no clubs yet, and who is an admin');

select t.act('club');
select t.ok((select count(*) from admin_streams()) = 0, 'a club owner sees no streams through admin_streams');
select t.ok((select count(*) from admin_team()) = 0, 'a club owner sees no admin team');
select t.ok((select count(*) from admin_users()) = 0, 'a club owner sees no users');
select t.fails('select admin_dashboard(7)', '42501', 'a club owner cannot read the dashboard');
select t.ok((select count(*) from admin_actions) = 0, 'a club owner reads no admin actions');
select t.ok((select count(*) from fund_goals) = 1, 'a club owner still reads their own goals');

select t.act('');
select t.fails('select admin_dashboard(7)', '42501', 'nobody signed in cannot read the dashboard');
reset role;
set role anon;
select t.fails('select admin_dashboard(7)', 'permission denied', 'the anon role cannot run admin functions');
reset role;

-- ======================================================== club changes
set role authenticated;

select t.act('support');
select t.ok(t.n(format('update clubs set name = %L, city = %L where id = %L', 'Lahore Lions CC', 'Lahore', t.id('lions'))) = 1,
            'support renames a club');
select t.fails(format('update clubs set plan = %L where id = %L', 'pro', t.id('kings')), 'plan', 'support cannot change a plan by hand');
select t.fails(format('select admin_set_plan(%L, %L, null, %L)', t.id('kings'), 'pro', ''), 'Not allowed', 'support cannot give Pro');
select admin_set_status(t.id('kings'), 'suspended', 'Testing');
select t.ok((select status from clubs where id = t.id('kings')) = 'suspended', 'support suspends a club');
select admin_set_status(t.id('kings'), 'active', null);
select admin_set_notes(t.id('kings'), 'Called on Monday');

select t.act('billing');
select t.ok(t.n(format('update clubs set name = %L where id = %L', 'Nope', t.id('lions'))) = 0, 'billing cannot rename a club');
select admin_extend_trial(t.id('kings'), 7);
select t.ok((select trial_ends_at > now() + interval '6 days' from clubs where id = t.id('kings')), 'billing gives a 7-day trial');
insert into billing_events (club_id, kind, amount_pkr, note) values (t.id('lions'), 'payment', 2500, 'Cash · Ahmed');
select t.ok(exists (select 1 from admin_actions where action = 'billing.payment' and actor = t.id('billing') and summary like '%2500%'),
            'a recorded payment shows in the audit log');
select t.ok(exists (select 1 from admin_actions where action = 'billing.trial_extended' or action like 'billing.trial%'),
            'a trial shows in the audit log');

-- Approving a payment whose method is blank (allowed by submit_payment).
select t.ok(admin_decide_payment(t.id('payment'), true, '') > now(), 'billing approves a payment with no method');
select t.ok((select plan from clubs where id = t.id('kings')) = 'pro', 'the approved club is on Pro');
select t.fails(format('select admin_decide_payment(%L, false, %L)', t.id('payment'), 'late'), 'already', 'a payment cannot be decided twice');

-- ============================================== members, cricket, money
select t.act('support');
select t.ok(t.n(format('insert into club_members (club_id, name, phone, role) values (%L, %L, %L, %L)', t.id('lions'), 'Hassan', '03003333333', 'member')) = 1,
            'support adds a member');
select t.ok(t.n(format('update club_members set role = %L where name = %L', 'scorer', 'Hassan')) = 1, 'support edits a member');
select t.ok(t.n(format('delete from club_members where name = %L', 'Hassan')) = 1, 'support removes a member');
select t.ok(t.n(format('insert into matches (club_id, team_a, team_b, starts_at) values (%L, %L, %L, now() + interval %L)', t.id('lions'), 'A', 'B', '2 days')) = 1,
            'support adds a match');
select t.ok(t.n(format('update matches set venue = %L, is_public = false where team_a = %L', 'Bagh-e-Jinnah', 'A')) = 1, 'support edits a match');
select t.ok(t.n('delete from matches where team_a = ''A''') = 1, 'support deletes a match');
select t.ok(t.n(format('insert into teams (club_id, name) values (%L, %L)', t.id('lions'), 'Lions B')) = 1, 'support adds a team');
select t.ok(t.n(format('insert into players (club_id, name) values (%L, %L)', t.id('lions'), 'Fakhar')) = 1, 'support adds a player');
select t.ok(t.n(format('update tournaments set name = %L where id = %L', 'Ramzan Cup 2026', t.id('cup'))) = 1, 'support edits a tournament');
select t.ok(t.n(format('update transactions set status = %L, void_reason = %L where id = %L', 'void', 'x', t.id('txn'))) = 0,
            'support cannot void money entries');
insert into announcements (title, body, audience, published) values ('Draft', 'Soon', 'pro', false);
select t.ok(true, 'support writes an announcement');
select admin_stop_stream(t.id('camera'));
select t.ok((select stop_requested from admin_streams() where id = t.id('camera')), 'support stops a stream');
select t.ok(exists (select 1 from admin_actions where action = 'stream.stop' and actor = t.id('support')), 'stopping a stream is logged');
select admin_log('match.update', 'match', t.id('live_match')::text, 'Lions XI v Kings XI', 'Venue');
select t.ok((select actor from admin_actions where action = 'match.update') = t.id('support'), 'admin_log records who did it');

select t.act('billing');
select t.fails(format('insert into matches (club_id, team_a, team_b) values (%L, %L, %L)', t.id('lions'), 'C', 'D'), '42501', 'billing cannot add a match');
select t.ok(t.n(format('update matches set venue = %L', 'Nope')) = 0, 'billing cannot edit matches');
select t.ok(t.n('delete from players') = 0, 'billing cannot delete players');
select t.ok(t.n(format('update transactions set status = %L, void_reason = %L where id = %L', 'void', 'Entered twice', t.id('txn'))) = 1,
            'billing voids a money entry');
select t.ok(t.n(format('delete from transactions where id = %L', t.id('txn'))) = 0, 'admins cannot delete money entries (void only)');
select t.fails('insert into announcements (title, body) values (''x'', ''y'')', '42501', 'billing cannot write announcements');
select t.fails(format('select admin_stop_stream(%L)', t.id('camera')), '42501', 'billing cannot stop streams');
select t.ok(t.n('update plans set price_month_pkr = 1 where id = ''pro''') = 0, 'billing cannot change prices');
select t.ok(t.n('update app_settings set apk_url = ''https://x'' where id = 1') = 0, 'billing cannot change the download link');

select t.act('owner');
select t.ok(t.n('update plans set price_month_pkr = 1099 where id = ''pro''') = 1, 'owner changes the Pro price');
select t.ok(t.n('update app_settings set pay_note = ''Use your club name'' where id = 1') = 1, 'owner changes payment accounts');

select t.act('club');
select t.fails(format('select admin_log(%L)', 'club.update'), '42501', 'a club owner cannot write the audit log');
select t.ok(t.n(format('update matches set venue = %L where club_id = %L', 'Home ground', t.id('lions'))) >= 1,
            'a club owner still edits their own matches (the app keeps working)');

-- =================================================================== team
select t.act('support');
select t.fails('select admin_add_admin(''new@test.local'', ''support'')', '42501', 'support cannot add admins');
select t.act('owner');
select t.fails('select admin_add_admin(''nobody@test.local'', ''support'')', 'No account', 'adding an unknown e-mail explains itself');
select admin_add_admin('NEW@test.local ', 'support');
select t.ok((select role from platform_admins where user_id = t.id('new')) = 'support', 'owner adds an admin (any case, spaces trimmed)');
select t.fails('select admin_add_admin(''owner@test.local'', ''billing'')', 'one owner', 'the last owner cannot be demoted');
select t.fails(format('select admin_remove_admin(%L)', t.id('owner')), 'one owner', 'the last owner cannot be removed');
select admin_remove_admin(t.id('new'));
select t.ok(not exists (select 1 from platform_admins where user_id = t.id('new')), 'owner removes an admin');
select t.ok((select count(*) from admin_actions where action in ('admin.add', 'admin.remove')) = 2, 'team changes are logged');

-- ============================================================ deleting
select t.act('support');
select t.fails(format('select admin_delete_club(%L)', t.id('lions')), '42501', 'support cannot delete a club');
select t.act('owner');
select admin_delete_club(t.id('lions'));
reset role;
select t.ok(not exists (select 1 from clubs where id = t.id('lions')), 'owner deletes a club');
select t.ok(not exists (select 1 from transactions where club_id = t.id('lions'))
            and not exists (select 1 from matches where club_id = t.id('lions'))
            and not exists (select 1 from live_cameras where club_id = t.id('lions'))
            and not exists (select 1 from audit_log where club_id = t.id('lions')), 'its money, matches, streams and change log go too');
select t.ok(exists (select 1 from admin_actions where action = 'club.delete' and target_name = 'Lahore Lions CC'), 'the delete is logged');
select t.ok(current_setting('app.deleting_club', true) is distinct from 'on', 'the delete flag does not leak');

-- An admin who has done things can still delete their own account.
set role authenticated;
select t.act('support');
select delete_my_account();
reset role;
select t.ok(not exists (select 1 from auth.users where id = t.id('support')), 'an admin deletes their account');
select t.ok(exists (select 1 from admin_actions where action = 'stream.stop' and actor is null), 'their audit rows stay, without a name');

\echo 'All admin panel tests passed.'
