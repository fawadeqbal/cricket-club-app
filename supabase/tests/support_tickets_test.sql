-- Tests for support tickets (20270118000000_support_tickets.sql): the app,
-- the website's Contact us form and the admin panel, the life of a ticket,
-- who can read what, and the files. Local copy only.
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
delete from notifications;

-- =============================================================== the app
set role authenticated;
select t.act('club');
insert into t.ids select 'tk', (support_open('Can''t start the live', 'The Go live button stays grey.', 'live', t.id('lions'))->>'id')::uuid;
reset role;
select t.ok((select status = 'open' and source = 'app' and club_id = t.id('lions') and email = 'club@test.local'
             and name = 'Club Person' and admin_unread = 1 from support_tickets where id = t.id('tk')),
            'a ticket from the app starts open, with who sent it and their club');
select t.ok((select count(*) from notifications where kind = 'support_ticket') = 2
            and not exists (select 1 from notifications where kind = 'support_ticket' and user_id = t.id('billing')),
            'the owner and support admins hear about it, the billing admin doesn''t');
select t.ok((select link from notifications where kind = 'support_ticket' limit 1)
            = 'url:https://cricket.fawadiqbal.dev/admin/support/?id=' || t.id('tk'), 'the alert opens the ticket in the panel');

set role authenticated;
select t.act('club');
select t.ok(jsonb_array_length(support_my_tickets()) = 1, 'the person sees their ticket');
select t.ok((support_ticket(t.id('tk'))->'messages'->0->>'body') = 'The Go live button stays grey.', 'with its first message');
select t.ok((select count(*) from support_tickets) = 1, 'RLS: they can read their own row');
select t.act('new');
select t.ok(jsonb_array_length(support_my_tickets()) = 0, 'someone else sees none of it');
select t.ok((select count(*) from support_tickets) = 0 and (select count(*) from support_messages) = 0,
            'RLS: nor its rows');
select t.fails($$select support_ticket(t.id('tk'))$$, 'not found', 'nor opens it by id');
select t.fails($$select support_reply(t.id('tk'), 'me too')$$, 'not found', 'nor replies to it');
select t.fails($$select support_close(t.id('tk'))$$, 'not found', 'nor closes it');
select t.ok(not exists (select 1 from admin_support_tickets()), 'a non-admin gets an empty list');
select t.fails($$select admin_support_reply(t.id('tk'), 'hi')$$, 'Not allowed', 'and can''t answer as support');
select t.fails($$insert into support_messages (ticket_id, body) values (t.id('tk'), 'x')$$, '42501', 'nobody writes the tables directly');
select t.fails($$update support_tickets set status = 'closed'$$, '42501', 'nor changes a ticket directly');
reset role;

-- ============================================================ the panel
set role authenticated;
select t.act('support');
select t.ok((select admin_unread from admin_support_tickets() where id = t.id('tk')) = 1, 'the panel lists it as unread');
select t.ok((admin_support_thread(t.id('tk'))->>'userId')::uuid = t.id('club'), 'the panel sees who it is');
select t.ok((select admin_unread from admin_support_tickets() where id = t.id('tk')) = 0, 'opening it marks it read');
select t.ok((admin_support_set(t.id('tk'), 'in_progress', 'high')->>'status') = 'in_progress', 'support takes it: in progress');
select t.ok((select priority from support_tickets where id = t.id('tk')) = 'high', 'and raises its priority');
\o /dev/null
select admin_support_reply(t.id('tk'), 'Turn on Pro first, then try again.') is not null;
\o
reset role;
select t.ok((select status from support_tickets where id = t.id('tk')) = 'waiting_on_user', 'an answer waits on the person');
select t.ok((select user_unread from support_tickets where id = t.id('tk')) = 1, 'who has one unread reply');
select t.ok((select title || ' | ' || link from notifications where user_id = t.id('club') and kind = 'support_reply')
            = 'Reply on ticket #' || (select number from support_tickets where id = t.id('tk')) || ' | support:' || t.id('tk'),
            'the person hears about the reply, and it opens the ticket');
select t.ok(exists (select 1 from admin_actions where action = 'support_reply'), 'the reply is in the audit log');

-- The person answers: back to open.
set role authenticated;
select t.act('club');
select t.ok((select (x->>'author') = 'Club Manager support' from jsonb_array_elements(support_ticket(t.id('tk'))->'messages') x
             where (x->>'fromAdmin')::boolean and x->>'kind' = 'message'), 'the person sees support''s answer');
select t.ok((select user_unread from support_tickets where id = t.id('tk')) = 0, 'reading it clears the count');
select t.ok((support_reply(t.id('tk'), 'Done, it works now. Thanks!')->>'status') = 'open', 'their reply reopens it');
select t.fails($$select support_reply(t.id('tk'), '  ')$$, 'Write a message', 'an empty reply is refused');
reset role;

-- Resolved, then closed by the person.
set role authenticated;
select t.act('owner');
\o /dev/null
select admin_support_reply(t.id('tk'), 'Glad it works.', '[]', 'resolved') is not null;
\o
reset role;
select t.ok((select status = 'resolved' and resolved_at is not null from support_tickets where id = t.id('tk')), 'support marks it resolved');
select t.ok(exists (select 1 from notifications where user_id = t.id('club') and kind = 'support_resolved'), 'the person is told it''s resolved');
set role authenticated;
select t.act('support');
select t.fails($$select admin_support_set(t.id('tk'), 'waiting_on_user')$$, 'can''t be moved', 'resolved can''t jump back to waiting');
select t.act('club');
select t.ok((support_close(t.id('tk'))->>'status') = 'closed', 'the person closes it');
select t.fails($$select support_reply(t.id('tk'), 'one more thing')$$, 'closed', 'a closed ticket takes no replies');
select t.act('support');
select t.fails($$select admin_support_reply(t.id('tk'), 'hello?')$$, 'Reopen', 'nor answers until reopened');
select t.ok((admin_support_set(t.id('tk'), 'open')->>'status') = 'open', 'an admin can reopen it');
select t.ok((select string_agg(x->>'body', ',' order by x->>'at') from jsonb_array_elements(admin_support_thread(t.id('tk'))->'messages') x
             where x->>'kind' = 'event') = 'in_progress,waiting_on_user,open,resolved,closed,open',
            'every change of state is in the conversation');
select t.act('club');
select t.ok((select count(*) from support_tickets where id = t.id('tk')) = 1, 'the person still reads their ticket');
reset role;

-- ============================================================ the files
set role authenticated;
select t.act('club');
insert into t.ids select 'tk2', (support_open('Wrong total', 'See the photo.', 'bug')->>'id')::uuid;
insert into t.ids select 'm2', (select id from support_messages where ticket_id = t.id('tk2'));
insert into t.ids select 'key2', file_key from support_tickets where id = t.id('tk2');
select t.ok(t.n(format($$insert into storage.objects (bucket_id, name, metadata) values ('support-files', 't/%s/shot.png', '{"size": 2048, "mimetype": "image/png"}')$$,
                       t.id('key2'))) = 1, 'the person uploads into their ticket''s folder');
select t.fails(format($$insert into storage.objects (bucket_id, name) values ('support-files', 't/%s/x.png')$$, t.id('tk2')),
               'row-level security', 'but not into a made-up folder');
select t.ok((support_attach(t.id('tk2'), t.id('m2'), jsonb_build_array('t/' || t.id('key2') || '/shot.png'))->'messages'->0->'files'->0->>'type')
            = 'image/png', 'and adds it to their first message, as stored');
select t.fails(format($$select support_reply(%L, 'x', '["t/%s/nope.png"]')$$, t.id('tk2'), t.id('key2')), 'File not found',
               'a file that isn''t there is refused');
select t.fails(format($$select support_reply(%L, 'x', '["t/%s/shot.png"]')$$, t.id('tk2'), t.id('tk2')), 'File not found',
               'so is one from another folder');
select t.act('new');
select t.ok(t.n($$select * from storage.objects where bucket_id = 'support-files'$$) = 0, 'someone else can''t see the file');
select t.fails(format($$insert into storage.objects (bucket_id, name) values ('support-files', 't/%s/y.png')$$, t.id('key2')),
               'row-level security', 'nor add to the folder');
select t.act('billing');
select t.ok(t.n($$select * from storage.objects where bucket_id = 'support-files'$$) = 1, 'admins see every ticket''s files');
select t.ok(t.n(format($$insert into storage.objects (bucket_id, name, metadata) values ('support-files', 't/%s/fix.pdf', '{"size": 10, "mimetype": "application/pdf"}')$$,
                       t.id('key2'))) = 1, 'and can share a file back');
select t.ok((select jsonb_array_length(x->'files') from jsonb_array_elements(
               admin_support_reply(t.id('tk2'), '', jsonb_build_array('t/' || t.id('key2') || '/fix.pdf'))->'messages') x
             where (x->>'fromAdmin')::boolean and x->>'kind' = 'message') = 1, 'a reply can be only a file');
reset role;
set role anon;
\o /dev/null
select set_config('request.jwt.claims', '', false);
\o
select t.ok(t.n($$select * from storage.objects where bucket_id = 'support-files'$$) = 0, 'visitors can''t see app tickets'' files');
reset role;

-- ========================================================= the website
set role anon;
\o /dev/null
select set_config('request.headers', '{"user-agent": "Mozilla/5.0 Chrome/140", "x-forwarded-for": "39.32.1.1, 10.0.0.1"}', false);
\o
create temp table w as select support_web_open('Sara Ahmed', 'Sara@Example.com', 'How much is Pro?', 'For a club of 40.', 'billing', '0300 1234567') r;
select t.ok((select r->>'token' ~ '^[0-9a-f]{64}$' from w), 'the form gives a private link token');
reset role;
select t.ok((select source = 'website' and user_id is null and email = 'sara@example.com' and category = 'billing'
             and web_token_hash is not null and web_token_hash <> (select r->>'token' from w) and origin_hash is not null
             from support_tickets where number = (select (r->>'number')::bigint from w)),
            'a website ticket: no account, the token stored only as a hash');
set role anon;
select t.ok((select support_web_ticket(r->>'token')->>'subject' from w) = 'How much is Pro?', 'the link opens it');
select t.ok((select support_web_ticket(r->>'token') ? 'email' from w) is false, 'without showing the email back');
select t.ok(support_web_ticket(repeat('a', 64)) is null and support_web_ticket('x') is null, 'a wrong token opens nothing');
select t.fails($$select support_my_tickets()$$, 'permission denied', 'visitors can''t use the app''s calls');
select t.fails($$select * from support_tickets$$, 'permission denied', 'nor read the tables');
select t.ok(t.n(format($$insert into storage.objects (bucket_id, name, metadata) values ('support-files', 't/%s/club.jpg', '{"size": 99, "mimetype": "image/jpeg"}')$$,
                       (select r->>'fileKey' from w))) = 1, 'the visitor uploads a photo to their ticket');
select t.ok((select jsonb_array_length(support_web_attach(r->>'token', (r->>'messageId')::uuid,
               jsonb_build_array('t/' || (r->>'fileKey') || '/club.jpg'))->'messages'->0->'files') from w) = 1,
            'and attaches it to their message');
select t.ok(t.n(format($$select * from storage.objects where bucket_id = 'support-files' and name like 't/%s/%%'$$,
                       (select r->>'fileKey' from w))) = 1, 'they can read their own ticket''s files');
select t.ok(t.n(format($$select * from storage.objects where bucket_id = 'support-files' and name like 't/%s/%%'$$, t.id('key2'))) = 0,
            'but not an app ticket''s, even knowing its folder');
reset role;

set role authenticated;
select t.act('support');
select t.ok((admin_support_thread((select id from support_tickets where source = 'website'))->>'email') = 'sara@example.com',
            'the panel sees the visitor''s email and phone');
\o /dev/null
select admin_support_reply((select id from support_tickets where source = 'website'), 'Rs 999 a month.') is not null;
\o
reset role;
set role anon;
select t.ok((select (support_web_ticket(r->>'token')->'messages'->1->>'body') = 'Rs 999 a month.' from w), 'the visitor sees the answer on their link');
select t.ok((select support_web_reply(r->>'token', 'Thanks, we''ll pay today.')->>'status' from w) = 'open', 'and their reply reopens it');
select t.ok((select support_web_close(r->>'token')->>'status' from w) = 'closed', 'they can close it');
reset role;

-- Floods and robots.
set role anon;
\o /dev/null
select support_web_open('Bot', 'b@example.com', 's', 'm'), support_web_open('Bot', 'b@example.com', 's', 'm'),
       support_web_open('Bot', 'b@example.com', 's', 'm');
\o
select t.fails($$select support_web_open('Bot', 'b@example.com', 's', 'm')$$, 'Too many', 'one email opens at most 3 an hour');
\o /dev/null
select support_web_open('Bot', 'c@example.com', 's', 'm');
\o
select t.fails($$select support_web_open('Bot', 'e@example.com', 's', 'm')$$, 'Too many', 'one address at most 5 an hour');
\o /dev/null
select set_config('request.headers', '{"user-agent": "Mozilla/5.0", "x-forwarded-for": "39.32.9.9"}', false);
\o
select t.fails($$select support_web_open('Bot', 'd@example.com', 's', 'm', 'general', '', 'http://spam')$$, 'Not allowed',
               'the hidden field catches robots');
select t.fails($$select support_web_open('Sara', 'not-an-email', 's', 'm')$$, 'email', 'a bad email is refused');
select t.fails($$select support_web_open('', 'e@example.com', 's', 'm')$$, 'name', 'so is a missing name');
reset role;

-- ============================================================ tidying up
update support_tickets set status = 'resolved', resolved_at = now() - interval '8 days' where id = t.id('tk2');
select t.ok(support_private.sweep() >= 1, 'the sweep closes what was resolved a week ago');
select t.ok((select status from support_tickets where id = t.id('tk2')) = 'closed', 'that ticket is closed');
select t.ok((select status from support_tickets where id = t.id('tk')) = 'open', 'an open one is left alone');
set role anon;
select t.fails(format($$insert into storage.objects (bucket_id, name) values ('support-files', 't/%s/late.jpg')$$,
                      (select r->>'fileKey' from w)), 'row-level security', 'no new files on a closed ticket');
reset role;

rollback;
