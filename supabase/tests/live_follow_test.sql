-- Tests for following a live match (20270108000000_live_follow.sql).
-- Local copy only.
\set ON_ERROR_STOP 1
set client_min_messages = notice;
\set QUIET 1

begin;
set local client_min_messages = warning;
drop schema if exists t cascade;
truncate auth.users, public.clubs, public.platform_admins, public.announcements cascade;
truncate notify_private.sent, notify_private.match_follows, notify_private.live_sent;
set local client_min_messages = notice;
\ir seed.sql

-- pg_net isn't here: a stand-in that keeps what would have been sent.
create schema if not exists net;
create table t.calls (url text, body jsonb);
-- Inbox alerts go out the same way; these tests look at live scores only.
create view t.live as select * from t.calls where body ? 'live';
create or replace function net.http_post(url text, body jsonb, headers jsonb, timeout_milliseconds integer)
returns bigint language plpgsql as $$
begin
  insert into t.calls values (url, body);
  return 1;
end $$;
\o /dev/null
select notify_private.set_push('https://example.test/functions/v1/push-send');
\o

-- Two public matches and a private one.
insert into matches (id, club_id, team_a, team_b, status, starts_at, is_public) values
  ('a1b2c3d4-0000-0000-0000-000000000001', t.id('lions'), 'Lions', 'Tigers', 'upcoming', now(), true),
  ('b1b2c3d4-0000-0000-0000-000000000002', t.id('lions'), 'Lions', 'Eagles', 'completed', now() - interval '1 day', true),
  ('c1b2c3d4-0000-0000-0000-000000000003', t.id('lions'), 'Lions', 'Hawks', 'upcoming', now(), false);
delete from t.calls;

\set phone '''fcmTokenAAAAAAAAAAAAAAAAAAAAAAAAAAA:APA91b-x_y'''
\set web '''https://fcm.googleapis.com/fcm/send/abc123:xyz'''

-- ----------------------------------------------------------- follow
set role anon;
select t.ok((follow_match('a1b2c3d4', :phone, 'android') ->> 'ok')::boolean, 'anyone with the link can follow, no sign-in');
select t.ok((follow_match('a1b2-c3d4', :web, 'web') ->> 'ok')::boolean, 'a browser can follow too, code with a dash');
select t.ok(follow_match('a1b2c3d4', 'short', 'android') ->> 'why' = 'token', 'a made-up phone token is refused');
select t.ok(follow_match('a1b2c3d4', 'https://evil.example/hook', 'web') ->> 'why' = 'token',
            'a browser push address must be a real push service');
select t.ok(follow_match('a1b2c3d4', :phone, 'email') ->> 'why' = 'platform', 'only app or web');
select t.ok(follow_match('c1b2c3d4', :phone, 'android') ->> 'why' = 'missing', 'a private match cannot be followed');
select t.ok(follow_match('b1b2c3d4', :phone, 'android') ->> 'why' = 'ended', 'a finished match cannot be followed');
select t.ok(follow_match('ffffffff', :phone, 'android') ->> 'why' = 'missing', 'an unknown code says missing');
select t.ok(match_following(:phone) = array['a1b2c3d4'], 'a phone can see what it follows');
select t.ok(web_push_key() is null, 'no web key until push-send makes one');
select t.fails('select push_vapid()', 'permission|42501', 'the web key''s private half is not for the public');
select t.fails('select live_drop_tokens(array[''x''])', 'permission|42501', 'nobody else can drop followers');
select t.fails('select * from notify_private.match_follows', 'permission|42501', 'the follower list is private');
reset role;
select t.ok((select count(*) from notify_private.match_follows) = 2, 'two follows saved');
select t.ok((select platform from notify_private.match_follows where token = :web) = 'web', 'saved as a browser');

-- Following again just refreshes it; at most 10 matches per phone.
\o /dev/null
select follow_match('a1b2c3d4', :phone, 'android');
\o
select t.ok((select count(*) from notify_private.match_follows where token = :phone) = 1, 'following twice keeps one row');
insert into matches (id, club_id, team_a, team_b, status, starts_at, is_public)
select ('d' || lpad(g::text, 7, '0') || '-0000-0000-0000-000000000000')::uuid, t.id('lions'), 'Lions', 'Team ' || g, 'upcoming', now(), true
  from generate_series(1, 11) g;
\o /dev/null
select follow_match('d' || lpad(g::text, 7, '0'), :phone, 'android') from generate_series(1, 11) g;
\o
select t.ok((select count(*) from notify_private.match_follows where token = :phone) = 10, 'a phone follows at most 10 matches');
select t.ok(not exists (select 1 from notify_private.match_follows f join matches m on m.id = f.match_id
                         where f.token = :phone and m.short_id = 'a1b2c3d4'), 'the oldest follow goes first');
\o /dev/null
select unfollow_match('d0000011', :phone);
\o
select t.ok((select count(*) from notify_private.match_follows where token = :phone) = 9, 'unfollow removes it');
delete from notify_private.match_follows where token = :phone;
\o /dev/null
select follow_match('a1b2c3d4', :phone, 'android');
select notify_private.set_push('https://example.test/functions/v1/push-send');
\o

-- ------------------------------------------------------- what happened
create function t.card(status text, inns jsonb, com jsonb default '[]', live jsonb default null, extra jsonb default '{}')
returns jsonb language sql as $$
  select jsonb_build_object('v', 1, 'code', 'a1b2c3d4', 'status', status, 'bpo', 6,
    'summary', jsonb_build_object('a', jsonb_build_object('name', 'Lions', 'score', '168/6', 'overs', '20'),
                                  'b', jsonb_build_object('name', 'Tigers', 'score', '145/10', 'overs', '19.3')),
    'innings', inns, 'commentary', com) || coalesce(jsonb_build_object('live', live), '{}') || extra;
$$;
create function t.inn(team text, score int, wkts int, overs text, balls int)
returns jsonb language sql as $$
  select jsonb_build_object('team', team, 'score', score, 'wkts', wkts, 'overs', overs, 'balls', balls, 'max_overs', 20);
$$;
create function t.ball(over text, label text, kind text, text text, extra jsonb default '{}')
returns jsonb language sql as $$
  select jsonb_build_object('inn', 1, 'over', over, 'label', label, 'kind', kind, 'text', text) || extra;
$$;

select t.ok(notify_private.live_event(t.card('upcoming', '[]'), null) is null, 'nothing before the match starts');

select t.ok(notify_private.live_event(
  t.card('live', '[]', '[]', null, '{"toss":"Lions won the toss and chose to bat"}'),
  t.card('upcoming', '[]')) @> '{"kind":"start","big":true,"title":"Lions vs Tigers has started","body":"Lions won the toss and chose to bat"}',
  'the start buzzes, with the toss');

select t.ok(notify_private.live_event(
  t.card('live', jsonb_build_array(t.inn('Lions', 7, 0, '0.2', 2)),
         jsonb_build_array(t.ball('0.2', '6', 'six', 'Hamza to Usman, SIX'), t.ball('0.1', '1', 'run', 'Hamza to Bilal, 1 run')),
         '{"crr":"21.00"}'),
  t.card('live', jsonb_build_array(t.inn('Lions', 1, 0, '0.1', 1)),
         jsonb_build_array(t.ball('0.1', '1', 'run', 'Hamza to Bilal, 1 run')), '{"crr":"6.00"}'))
  @> '{"kind":"ball","big":false,"title":"Lions 7/0 (0.2 ov)","body":"Run rate 21.00","lines":["0.2  6 · Hamza to Usman, SIX","0.1  1 · Hamza to Bilal, 1 run"],"progress":2,"max":120}',
  'a normal ball updates quietly: score, run rate, the last balls, overs bar');

select t.ok(notify_private.live_event(
  t.card('live', jsonb_build_array(t.inn('Lions', 168, 6, '20', 120), t.inn('Tigers', 87, 3, '11.2', 68)),
         jsonb_build_array(t.ball('11.2', 'W', 'wicket', 'Hamza to Bilal, OUT', '{"dis":"Bilal Khan b Hamza 32 (24b)"}'),
                           '{"kind":"fan","name":"Ali","text":"wow"}'::jsonb),
         '{"target":169,"need":"Tigers need 82 runs from 52 balls"}'),
  t.card('live', jsonb_build_array(t.inn('Lions', 168, 6, '20', 120), t.inn('Tigers', 87, 2, '11.1', 67)), '[]',
         '{"target":169}'))
  @> '{"kind":"wicket","big":true,"title":"Wicket! Bilal Khan b Hamza 32 (24b)","body":"Tigers 87/3 (11.2 ov) · Tigers need 82 runs from 52 balls","progress":87,"max":169}',
  'a wicket buzzes, says who, and the chase bar counts runs of the target');

select t.ok(notify_private.live_event(
  t.card('live', jsonb_build_array(t.inn('Lions', 120, 2, '12.3', 75)),
         jsonb_build_array(t.ball('12.3', '4', 'four', 'Ali to Usman, FOUR', '{"ms":["FIFTY for Usman Tariq, 52 off 30 balls (6 fours, 2 sixes)"]}'))),
  t.card('live', jsonb_build_array(t.inn('Lions', 116, 2, '12.2', 74)), '[]'))
  ->> 'title' = 'FIFTY for Usman Tariq, 52 off 30 balls (6 fours, 2 sixes)', 'a fifty buzzes');

select t.ok(notify_private.live_event(
  t.card('live', jsonb_build_array(t.inn('Lions', 168, 6, '20', 120), t.inn('Tigers', 0, 0, '0', 0)), '[]',
         '{"target":169,"need":"Tigers need 169 runs from 120 balls"}'),
  t.card('live', jsonb_build_array(t.inn('Lions', 168, 6, '20', 120)), '[]'))
  @> '{"kind":"innings","big":true,"title":"Innings break","body":"Lions 168/6 (20 ov) · Tigers need 169 runs from 120 balls"}',
  'the innings break buzzes with the target');

select t.ok(notify_private.live_event(
  t.card('completed', jsonb_build_array(t.inn('Lions', 168, 6, '20', 120), t.inn('Tigers', 145, 10, '19.3', 117)), '[]', null,
         '{"result":"Lions won by 23 runs","pom":{"name":"Hamza Ali"}}'),
  t.card('live', jsonb_build_array(t.inn('Lions', 168, 6, '20', 120), t.inn('Tigers', 145, 9, '19.2', 116)), '[]'))
  @> '{"kind":"result","big":true,"final":true,"title":"Lions won by 23 runs","body":"Lions 168/6 (20) · Tigers 145/10 (19.3)","lines":["Player of the match: Hamza Ali"],"max":0}',
  'the result is final, with both scores and the player of the match');

select t.ok(notify_private.live_event(
  t.card('live', jsonb_build_array(t.inn('Lions', 7, 0, '0.2', 2))),
  t.card('live', jsonb_build_array(t.inn('Lions', 7, 0, '0.2', 2)))) is null, 'nothing new, nothing sent');

-- ------------------------------------------------------------ trigger
update matches set status = 'live', public_card = t.card('live', '[]', '[]', null, '{"toss":"Lions won the toss"}')
 where id = 'a1b2c3d4-0000-0000-0000-000000000001';
select t.ok((select count(*) from t.live) = 1, 'a followed match going live is sent');
select t.ok((select body #>> '{live,kind}' from t.live) = 'start' and (select body #>> '{live,code}' from t.live) = 'a1b2c3d4',
            'with what happened and the match code');
select t.ok((select jsonb_array_length(body -> 'to') from t.live) = 2
            and (select body -> 'to' from t.live) @> jsonb_build_array(jsonb_build_object('t', :web, 'p', 'web')),
            'to every follower, phones and browsers');

delete from t.live;
update matches set public_card = t.card('live', jsonb_build_array(t.inn('Lions', 1, 0, '0.1', 1)),
                                        jsonb_build_array(t.ball('0.1', '1', 'run', 'x')))
 where id = 'a1b2c3d4-0000-0000-0000-000000000001';
select t.ok((select count(*) from t.live) = 0, 'a quiet ball right after another send waits (3 seconds)');
update notify_private.live_sent set at = now() - interval '6 seconds';
update matches set public_card = t.card('live', jsonb_build_array(t.inn('Lions', 2, 0, '0.2', 2)),
                                        jsonb_build_array(t.ball('0.2', '1', 'run', 'y')))
 where id = 'a1b2c3d4-0000-0000-0000-000000000001';
select t.ok((select count(*) from t.live) = 1 and (select body #>> '{live,kind}' from t.live) = 'ball', 'then the next ball goes');
update matches set public_card = t.card('live', jsonb_build_array(t.inn('Lions', 2, 1, '0.3', 3)),
                                        jsonb_build_array(t.ball('0.3', 'W', 'wicket', 'z', '{"dis":"Bilal b Hamza 1 (2b)"}')))
 where id = 'a1b2c3d4-0000-0000-0000-000000000001';
select t.ok((select count(*) from t.live) = 2, 'a wicket goes at once, however soon');

delete from t.live;
update matches set public_card = t.card('live', jsonb_build_array(t.inn('Lions', 2, 1, '0.3', 3)), '[]')
 where id = 'c1b2c3d4-0000-0000-0000-000000000003';
select t.ok((select count(*) from t.live) = 0, 'a match nobody follows sends nothing');

update matches set status = 'completed', public_card = t.card('completed', jsonb_build_array(t.inn('Lions', 2, 1, '0.3', 3)), '[]',
                                                              null, '{"result":"No result"}')
 where id = 'a1b2c3d4-0000-0000-0000-000000000001';
select t.ok((select body #>> '{live,final}' from t.live) = 'true', 'the result goes as the last one');
select t.ok(not exists (select 1 from notify_private.match_follows f join matches m on m.id = f.match_id where m.short_id = 'a1b2c3d4'),
            'and the follows are dropped');

-- ------------------------------------------------------------ catch-up
-- A ball held back by the 3-second gap goes a few seconds later, as the
-- latest score, even if nothing else is scored.
insert into matches (id, club_id, team_a, team_b, status, starts_at, is_public) values
  ('e1b2c3d4-0000-0000-0000-000000000005', t.id('lions'), 'Lions', 'Tigers', 'upcoming', now(), true);
\o /dev/null
select follow_match('e1b2c3d4', :phone, 'android');
\o
delete from t.calls;
update matches set status = 'live', public_card = t.card('live', '[]', '[]', null, '{"toss":"Lions won the toss"}')
 where id = 'e1b2c3d4-0000-0000-0000-000000000005';
update matches set public_card = t.card('live', jsonb_build_array(t.inn('Lions', 1, 0, '0.1', 1)),
                                        jsonb_build_array(t.ball('0.1', '1', 'run', 'x')))
 where id = 'e1b2c3d4-0000-0000-0000-000000000005';
update matches set public_card = t.card('live', jsonb_build_array(t.inn('Lions', 5, 0, '0.2', 2)),
                                        jsonb_build_array(t.ball('0.2', '4', 'four', 'y'), t.ball('0.1', '1', 'run', 'x')))
 where id = 'e1b2c3d4-0000-0000-0000-000000000005';
select t.ok((select count(*) from t.live) = 1, 'two quick balls after the start are held');
select t.ok((select pending from notify_private.live_sent where match_id = 'e1b2c3d4-0000-0000-0000-000000000005'),
            'and the match is marked as owing an update');
select t.ok(notify_private.live_flush() = 0 and (select count(*) from t.live) = 1, 'the catch-up waits out the gap too');
update notify_private.live_sent set at = now() - interval '4 seconds' where match_id = 'e1b2c3d4-0000-0000-0000-000000000005';
select t.ok(notify_private.live_flush() = 1, 'then the catch-up sends it');
select t.ok((select body #>> '{live,title}' from t.live where body #>> '{live,kind}' = 'ball') = 'Lions 5/0 (0.2 ov)',
            'as the latest score, both balls in one');
select t.ok((select body #>> '{live,lines,0}' from t.live where body #>> '{live,kind}' = 'ball') = '0.2  4 · y',
            'with the newest ball first');
select t.ok(not (select pending from notify_private.live_sent where match_id = 'e1b2c3d4-0000-0000-0000-000000000005')
            and (select card #>> '{innings,0,score}' from notify_private.live_sent
                  where match_id = 'e1b2c3d4-0000-0000-0000-000000000005') = '5',
            'and notes what followers now see');
select t.ok(notify_private.live_flush() = 0 and (select count(*) from t.live) = 2, 'it is sent once');

-- The next ball is worked out against what followers saw, not the save
-- before it.
update notify_private.live_sent set at = now() - interval '4 seconds' where match_id = 'e1b2c3d4-0000-0000-0000-000000000005';
update matches set public_card = t.card('live', jsonb_build_array(t.inn('Lions', 5, 0, '0.2', 2)),
                                        jsonb_build_array('{"kind":"fan","name":"Ali","text":"come on"}'::jsonb,
                                                          t.ball('0.2', '4', 'four', 'y'), t.ball('0.1', '1', 'run', 'x')))
 where id = 'e1b2c3d4-0000-0000-0000-000000000005';
select t.ok((select count(*) from t.live) = 2, 'a fan comment alone sends nothing');

-- Held, then everyone unfollows: nothing goes.
update matches set public_card = t.card('live', jsonb_build_array(t.inn('Lions', 6, 0, '0.3', 3)),
                                        jsonb_build_array(t.ball('0.3', '1', 'run', 'z')))
 where id = 'e1b2c3d4-0000-0000-0000-000000000005';
update matches set public_card = t.card('live', jsonb_build_array(t.inn('Lions', 7, 0, '0.4', 4)),
                                        jsonb_build_array(t.ball('0.4', '1', 'run', 'w')))
 where id = 'e1b2c3d4-0000-0000-0000-000000000005';
select t.ok((select count(*) from t.live) = 3, 'a ball after the gap goes at once');
select t.ok((select pending from notify_private.live_sent where match_id = 'e1b2c3d4-0000-0000-0000-000000000005'),
            'the one right after it is held');
\o /dev/null
select unfollow_match('e1b2c3d4', :phone);
\o
update notify_private.live_sent set at = now() - interval '4 seconds' where match_id = 'e1b2c3d4-0000-0000-0000-000000000005';
select t.ok(notify_private.live_flush() = 0 and (select count(*) from t.live) = 3, 'nobody following, nothing sent');
select t.ok(not (select pending from notify_private.live_sent where match_id = 'e1b2c3d4-0000-0000-0000-000000000005'),
            'and it is no longer owed');

-- ------------------------------------------------------------ web key
select t.ok(push_vapid_set('pub-1', 'priv-1') ->> 'public' = 'pub-1', 'push-send saves the first web key');
select t.ok(push_vapid_set('pub-2', 'priv-2') ->> 'public' = 'pub-1', 'and a second run keeps the first');
set role anon;
select t.ok(web_push_key() = 'pub-1', 'the web page gets the public half');
reset role;
\o /dev/null
select live_drop_tokens(array[:web]);
\o
select t.ok(not exists (select 1 from notify_private.match_follows where token = :web), 'gone browsers are dropped');

rollback;
