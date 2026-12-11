-- Tests for promo codes, invite (referral) codes and the club's billing
-- history (20270104000000_promo_referrals.sql). Local copy only.
\set ON_ERROR_STOP 1
set client_min_messages = notice;
\set QUIET 1

-- Start from the same test data as the admin panel tests, inside a
-- transaction that is rolled back at the end.
begin;
set local client_min_messages = warning;
drop schema if exists t cascade;
truncate auth.users, public.clubs, public.platform_admins, public.announcements cascade;
set local client_min_messages = notice;
\ir seed.sql

-- A new club, made in the app by another user.
set role authenticated;
select t.act('new');
insert into t.ids select 'eagles', create_club('Islamabad Eagles', 'Islamabad', 'Nadia');
reset role;
create temp table codes as select id, referral_code as code from clubs;
grant select on codes to public;

select t.ok((select code from codes where id = t.id('eagles')) ~ '^ISLAM[A-Z2-9]{4}$', 'a new club gets its own invite code');
select t.ok((select count(*) from clubs where referral_code is null) = 0, 'every club has an invite code');

set role authenticated;
select t.act('new');
select t.fails(format('update clubs set referred_by = %L where id = %L', t.id('lions'), t.id('eagles')), 'plan',
               'a club cannot set who invited it by hand');
select t.ok((quote_pro(t.id('eagles'), 'year', (select code from codes where id = t.id('eagles')))->>'error') ~* 'own club',
            'a club cannot use its own invite code');
select t.ok((quote_pro(t.id('eagles'), 'year', '')->>'discount')::int = 0, 'no code, no discount');
select t.ok((quote_pro(t.id('eagles'), 'year', lower((select code from codes where id = t.id('lions'))))->>'discount')::int
            = (select price_year_pkr from plans where id = 'pro') / 10, 'an invite code gives 10% off the first payment');
select t.ok((quote_pro(t.id('eagles'), 'year', 'NOPE123')->>'error') ~* 'exist',
            'an unknown code is refused');
select t.ok((select count(*) from promo_codes) = 0, 'a club cannot read promo codes');
select t.fails(format('select quote_pro(%L, %L, %L)', t.id('lions'), 'year', ''), '42501', 'only the club''s own people get a quote');

-- The website's invite page.
set role anon;
select t.ok((public_invite(lower((select code from codes where id = t.id('lions')))))->>'club' = 'Lahore Lions'
            and (public_invite((select code from codes where id = t.id('lions')))->>'discount_pct')::int = 10,
            'the invite page shows which club invited and the discount, to anyone');
select t.ok(public_invite('NOPE1234') is null and public_invite('') is null and public_invite('%') is null,
            'an unknown or odd code shows nothing');
select t.ok(public_invite((select code from codes where id = t.id('lions'))) ?& array['code', 'club', 'city', 'logo', 'discount_pct']
            and not public_invite((select code from codes where id = t.id('lions'))) ? 'id',
            'the invite page gets nothing but the name, city, logo and discount');
reset role;
update app_settings set referrals_on = false where id = 1;
set role anon;
select t.ok(public_invite((select code from codes where id = t.id('lions'))) is null, 'no invite page while invites are off');
reset role;
update app_settings set referrals_on = true where id = 1;
set role authenticated;

-- The billing admin makes two codes.
select t.act('billing');
insert into promo_codes (code, kind, value, applies_to) values ('WINTER20', 'percent', 20, 'year');
insert into promo_codes (code, kind, value, max_uses) values ('FREE30', 'days', 30, 1);
insert into promo_codes (code, kind, value, active) values ('OLD500', 'amount', 500, false);
select t.act('support');
select t.ok(t.n('update promo_codes set value = 90 where code = ''WINTER20''') = 0, 'support cannot change promo codes');

select t.act('new');
select t.ok((quote_pro(t.id('eagles'), 'month', 'WINTER20')->>'error') ~* 'yearly',
            'a yearly-only code is refused on monthly');
select t.ok((quote_pro(t.id('eagles'), 'year', 'OLD500')->>'error') ~* 'not active',
            'a switched-off code is refused');
select t.ok((quote_pro(t.id('eagles'), 'year', 'winter20')->>'amount')::int
            = (select price_year_pkr - price_year_pkr * 20 / 100 from plans where id = 'pro'), 'a 20% code takes 20% off');

-- Pay with the invite code.
select t.ok(submit_payment(t.id('eagles'), 'year', 'Easypaisa', 'Nadia', '', t.id('eagles') || '/r.jpg',
                      (select code from codes where id = t.id('lions'))) is not null, 'payment sent with an invite code');
select t.ok((select discount_pkr from payment_requests where club_id = t.id('eagles')) > 0
            and (select referrer_club_id from payment_requests where club_id = t.id('eagles')) = t.id('lions'),
            'the payment keeps the discount and who invited');
select t.ok((select review_notes from payment_requests where club_id = t.id('eagles'))[1] ~ 'less than a day',
            'the admin is told the club was made minutes before using an invite code');
select t.ok((select count(*) from club_billing_history(t.id('eagles')) where kind = 'payment_sent') = 0,
            'sent payments are shown from payment_requests, not twice in history');
reset role;
insert into t.ids select 'eagles_pay', id from payment_requests where club_id = t.id('eagles');
create temp table before_lions as select plan_expires_at from clubs where id = t.id('lions');
grant select on before_lions to public;

set role authenticated;
select t.act('billing');
select t.ok(admin_decide_payment(t.id('eagles_pay'), true, '') is not null, 'billing approves it');
select t.ok((select plan from clubs where id = t.id('eagles')) = 'pro', 'approving gives the new club Pro');
select t.ok((select referred_by from clubs where id = t.id('eagles')) = t.id('lions'), 'the new club is marked as invited by the Lions');
select t.ok((select count(*) from referral_rewards) = 1, 'one referral reward');
select t.ok((select plan_expires_at from clubs where id = t.id('lions'))
            = greatest(now(), (select plan_expires_at from before_lions)) + interval '30 days'
            or (select plan_expires_at from before_lions) is null,
            'the Lions get 30 more days of Pro');
select t.ok((select count(*) from admin_referrals()) = 1 and (select status from admin_referrals()) = 'rewarded', 'admin sees the referral');

select t.act('new');
select t.ok((quote_pro(t.id('eagles'), 'year', (select code from codes where id = t.id('lions')))->>'error') ~* 'first payment',
            'an invite code only works on the first payment');
select t.ok((quote_pro(t.id('eagles'), 'year', '')->>'discount')::int = 0, 'after paying, no automatic invite discount');
create temp table e as select plan_expires_at from clubs where id = t.id('eagles');
select t.ok(redeem_promo_days(t.id('eagles'), 'free30') is not null, 'a free-days code is used');
select t.ok((select plan_expires_at from clubs where id = t.id('eagles')) > now() + interval '1 year 29 days',
            'a free-days code adds 30 days after the paid year');
select t.fails(format('select redeem_promo_days(%L, %L)', t.id('eagles'), 'FREE30'), 'already used', 'a code works once per club');
select t.fails(format('select redeem_promo_days(%L, %L)', t.id('eagles'), 'WINTER20'), 'discount', 'a discount code cannot be redeemed as free days');
select t.ok((select count(*) from club_billing_history(t.id('eagles')) where kind = 'promo_days') = 1, 'history shows the free days');

select t.act('club');
select t.fails(format('select redeem_promo_days(%L, %L)', t.id('kings'), 'FREE30'), 'used up', 'a code with one use is used up');
select t.ok((club_referrals(t.id('lions'))->>'days_earned')::int = 30
            and jsonb_array_length(club_referrals(t.id('lions'))->'invited') = 1, 'the Lions see one club invited and 30 days earned');
select t.ok((select count(*) from club_billing_history(t.id('lions')) where kind = 'referral_reward') = 1, 'the reward is in the Lions history');
select t.fails(format('select club_billing_history(%L)', t.id('eagles')), '42501', 'another club''s history is private');
select t.ok((quote_pro(t.id('kings'), 'year', (select code from codes where id = t.id('lions')))->>'error') ~ 'same people',
            'two clubs with the same owner cannot invite each other');
select t.ok((quote_pro(t.id('kings'), 'year', 'GUESS' || g)->>'error') ~ 'exist', 'a guess is refused') from generate_series(1, 9) g;
select t.ok((quote_pro(t.id('kings'), 'year', 'WINTER20')->>'error') ~ 'Too many',
            'after 10 wrong codes in an hour even a good code is refused');
select t.ok((quote_pro(t.id('kings'), 'year', '')->>'amount')::int > 0, 'the plain price still works');
select t.act('billing');
select t.ok((select count(*) from admin_promo_uses() u join promo_codes p on p.id = u.promo_id where p.code = 'FREE30' and u.used = 1) = 1,
            'uses are counted per code');
reset role;
rollback;
\echo All promo and referral tests passed.
