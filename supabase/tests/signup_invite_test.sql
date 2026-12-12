-- Tests for the invite code at sign-up, the grace period and the better of
-- two discounts (20270106000000_signup_invite_grace.sql). Local copy only.
\set ON_ERROR_STOP 1
set client_min_messages = notice;
\set QUIET 1

begin;
set local client_min_messages = warning;
drop schema if exists t cascade;
truncate auth.users, public.clubs, public.platform_admins, public.announcements cascade;
set local client_min_messages = notice;
\ir seed.sql

create temp table codes as select id, referral_code as code, invite_code as join_code from clubs;
grant select on codes to public;

set role authenticated;
select t.act('billing');
insert into promo_codes (code, kind, value) values ('EID5', 'percent', 5), ('EID50', 'percent', 50);

-- Before the club exists.
select t.act('new');
select t.ok((check_signup_code(lower((select code from codes where id = t.id('lions'))))->>'kind') = 'referral'
            and (check_signup_code((select code from codes where id = t.id('lions'))))->>'club' = 'Lahore Lions',
            'an invite code says which club invited');
select t.ok((check_signup_code('eid5')->>'kind') = 'promo', 'a promo code is recognised for checkout');
select t.ok((check_signup_code((select join_code from codes where id = t.id('lions'))))->>'kind' = 'join',
            'a club join code is recognised');
select t.ok((check_signup_code('NOPE99')->>'error') ~ 'exist', 'an unknown code is refused');
select t.ok((check_signup_code('')->>'error') ~ 'Type', 'an empty code asks for one');
select t.act('club');
select t.ok((check_signup_code((select code from codes where id = t.id('lions'))))->>'error' ~ 'same people',
            'the Lions owner cannot use the Lions code for a new club');

-- The new club saves who invited it.
select t.act('new');
insert into t.ids select 'eagles', create_club('Islamabad Eagles', 'Islamabad', 'Nadia');
select t.ok((set_club_referrer(t.id('eagles'), 'EID5')->>'error') ~ 'promo code', 'a promo code is not an invite code');
select t.ok((set_club_referrer(t.id('eagles'), (select code from codes where id = t.id('lions'))))->>'club' = 'Lahore Lions',
            'the invite code is saved');
select t.ok((select referred_by from clubs where id = t.id('eagles')) = t.id('lions'), 'the club is marked as invited');
select t.ok((set_club_referrer(t.id('eagles'), (select code from codes where id = t.id('kings'))))->>'error' ~ 'another club',
            'a second inviter is refused');
select t.ok((club_referrals(t.id('eagles'))->>'invite_discount')::boolean
            and club_referrals(t.id('eagles'))->>'invited_by' = 'Lahore Lions'
            and not (club_referrals(t.id('eagles'))->>'can_add_invite')::boolean, 'the club sees its saved invite discount');
select t.ok((quote_pro(t.id('eagles'), 'year', '')->>'kind') = 'referral', 'the invite discount applies with no code typed');
select t.ok((quote_pro(t.id('eagles'), 'year', 'EID5')->>'kind') = 'referral'
            and quote_pro(t.id('eagles'), 'year', 'EID5') ? 'note', 'a smaller promo code keeps the invite discount');
select t.ok((quote_pro(t.id('eagles'), 'year', 'EID50')->>'kind') = 'promo', 'a bigger promo code wins');
select t.ok(submit_payment(t.id('eagles'), 'year', 'JazzCash', 'Nadia', '', t.id('eagles') || '/r.jpg', 'EID50') is not null,
            'paying with the promo code');
select t.ok((select referrer_club_id from payment_requests where club_id = t.id('eagles')) = t.id('lions')
            and (select code from payment_requests where club_id = t.id('eagles')) = 'EID50',
            'the inviting club is still credited when a promo code was used');
select t.act('club');
select t.ok(exists (select 1 from jsonb_array_elements(club_referrals(t.id('lions'))->'invited') x
                     where x->>'name' = 'Islamabad Eagles' and not (x->>'paid')::boolean),
            'the Lions see the Eagles waiting for approval');
select t.ok((club_referrals(t.id('lions'))->>'rewards_left')::int = 12, 'rewards left this year');
reset role;

-- Grace period and pending renewals.
update clubs set plan = 'pro', plan_expires_at = now() - interval '2 days' where id = t.id('kings');
delete from payment_requests where club_id = t.id('kings');
select t.ok(club_plan(t.id('kings')) = 'pro', 'Pro keeps working 2 days after it ended (grace is 3)');
update clubs set plan_expires_at = now() - interval '4 days' where id = t.id('kings');
select t.ok(club_plan(t.id('kings')) = 'free', 'after the grace period the club is Free');
insert into payment_requests (club_id, period, amount_pkr, payer_name, receipt_path)
values (t.id('kings'), 'month', 999, 'Kamran', t.id('kings') || '/x.jpg');
select t.ok(club_plan(t.id('kings')) = 'pro', 'a renewal being checked keeps Pro on');
update clubs set plan_expires_at = now() - interval '20 days' where id = t.id('kings');
select t.ok(club_plan(t.id('kings')) = 'free', 'but not for long after Pro ended');
update plans set grace_days = 0 where id = 'pro';
delete from payment_requests where club_id = t.id('kings');
update clubs set plan_expires_at = now() - interval '1 hour' where id = t.id('kings');
select t.ok(club_plan(t.id('kings')) = 'free', 'grace 0 turns it off');
rollback;
\echo All sign-up invite tests passed.
