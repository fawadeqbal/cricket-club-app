-- Invite code at sign-up, a grace period after Pro ends, and the better of
-- two discounts at checkout.
--
-- * check_signup_code(code): the Create club sheet checks a code before the
--   club exists. An invite code says which club invited and the discount; a
--   promo code is recognised (the app keeps it for checkout); a club join
--   code is recognised (the app offers to join that club). Wrong codes count
--   towards the same 10-an-hour limit as checkout.
-- * set_club_referrer(club, code): saves who invited a club, right after it
--   is made (or later, from Subscription, until its first payment). Uses all
--   of pro_quote()'s invite rules. It gives nothing by itself: the discount
--   is applied at the first payment and the inviting club is rewarded only
--   when the admin approves that payment, as before.
-- * plans.grace_days (Pro, default 3, set in the admin panel): after paid Pro
--   ends, Pro keeps working this many days. While a renewal is waiting for
--   the admin, Pro keeps working too (up to 14 days after it ended).
-- * Checkout: an invited club that types a promo code gets whichever
--   discount is bigger, and the inviting club still gets its reward when the
--   first payment is approved.
-- * club_referrals() also returns who invited this club, whether an invite
--   code can still be added, the rewards left this year, and clubs that
--   signed up with the code but haven't paid yet.

-- ---------------------------------------------------------------- grace
alter table public.plans
  add column if not exists grace_days integer not null default 3 check (grace_days between 0 and 14);
update public.plans set grace_days = 0 where id = 'free';

create or replace function public.club_plan(cid uuid)
returns text language sql stable security definer set search_path = public as $$
  select case
           when (c.plan = 'pro' and (
                   c.plan_expires_at is null
                   or c.plan_expires_at + make_interval(days => coalesce(
                        (select grace_days from plans where id = 'pro'), 0)) > now()
                   or (c.plan_expires_at > now() - interval '14 days'
                       and exists (select 1 from payment_requests p
                                    where p.club_id = c.id and p.status = 'pending'))))
                or c.trial_ends_at > now() then 'pro'
           else 'free'
         end
    from clubs c where c.id = cid;
$$;

-- ---------------------------------------------------- code at sign-up
create or replace function public.check_signup_code(p_code text)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
  v_code text := upper(regexp_replace(coalesce(p_code, ''), '\s', '', 'g'));
  s app_settings;
  ref clubs;
  p promo_codes;
  j clubs;
begin
  if auth.uid() is null then raise exception 'Sign in first.' using errcode = '42501'; end if;
  if v_code = '' then return jsonb_build_object('error', 'Type the code.'); end if;
  perform code_guard();
  begin
    select * into s from app_settings where id = 1;
    select * into ref from clubs where referral_code = v_code;
    if ref.id is not null then
      if not coalesce(s.referrals_on, true) then raise exception 'Invite codes are switched off right now.'; end if;
      if has_club_role(ref.id, array['owner', 'admin', 'treasurer']) then
        raise exception 'Invite codes only work between different clubs, not clubs run by the same people.';
      end if;
      return jsonb_build_object('kind', 'referral', 'code', ref.referral_code, 'club', ref.name,
                                'city', coalesce(ref.city, ''), 'discount_pct', coalesce(s.referral_discount_pct, 0));
    end if;
    select * into p from promo_codes where code = v_code;
    if p.id is not null then
      return jsonb_build_object('kind', 'promo', 'code', p.code);
    end if;
    select * into j from clubs where invite_code = v_code;
    if j.id is not null then
      return jsonb_build_object('kind', 'join', 'code', j.invite_code, 'club', j.name);
    end if;
    raise exception 'That code doesn''t exist. Check the spelling.';
  exception when others then
    insert into code_attempts (code) values (left(v_code, 30));
    return jsonb_build_object('error', sqlerrm);
  end;
end $$;
revoke all on function public.check_signup_code(text) from public, anon;
grant execute on function public.check_signup_code(text) to authenticated;

-- Saves the club that invited [p_club]. Returns the same shape as
-- check_signup_code, or {"error": "..."}.
create or replace function public.set_club_referrer(p_club uuid, p_code text)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
  q jsonb;
  ref clubs;
begin
  if not has_club_role(p_club, array['owner', 'admin', 'treasurer']) then
    raise exception 'Only the club owner, an admin or the treasurer can add an invite code.' using errcode = '42501';
  end if;
  perform code_guard();
  begin
    if coalesce(trim(p_code), '') = '' then raise exception 'Type the code.'; end if;
    q := pro_quote(p_club, 'year', p_code);
    if q->>'kind' is distinct from 'referral' then
      raise exception 'This is a promo code. Use it when you buy Pro.';
    end if;
    select * into ref from clubs where referral_code = q->>'code';
    update clubs set referred_by = ref.id where id = p_club and referred_by is null;
    return jsonb_build_object('kind', 'referral', 'code', ref.referral_code, 'club', ref.name,
                              'city', coalesce(ref.city, ''),
                              'discount_pct', (select coalesce(referral_discount_pct, 0) from app_settings where id = 1));
  exception when others then
    insert into code_attempts (club_id, code) values (p_club, left(upper(trim(coalesce(p_code, ''))), 30));
    return jsonb_build_object('error', sqlerrm);
  end;
end $$;
revoke all on function public.set_club_referrer(uuid, text) from public, anon;
grant execute on function public.set_club_referrer(uuid, text) to authenticated;

-- ------------------------------------------------- better of two codes
-- pro_quote(), and for an invited club on its first payment with a typed
-- promo discount: the invite discount instead when it is bigger.
create or replace function public.best_quote(p_club uuid, p_period text, p_code text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  q jsonb := pro_quote(p_club, p_period, p_code);
  r jsonb;
begin
  if q->>'kind' = 'promo' and coalesce(q->>'promo_kind', '') <> 'days' then
    r := pro_quote(p_club, p_period, '');
    if r->>'kind' = 'referral' and (r->>'discount')::int > (q->>'discount')::int then
      return r || jsonb_build_object('note', 'Your invite discount is bigger, so we kept it.');
    end if;
  end if;
  return q;
end $$;
revoke all on function public.best_quote(uuid, text, text) from public, anon, authenticated;

create or replace function public.quote_pro(p_club uuid, p_period text, p_code text default '')
returns jsonb language plpgsql volatile security definer set search_path = public as $$
begin
  if not has_club_role(p_club, array['owner', 'admin', 'treasurer']) then
    raise exception 'Only the club owner, an admin or the treasurer can pay for Pro.' using errcode = '42501';
  end if;
  begin
    if coalesce(trim(p_code), '') <> '' then perform code_guard(); end if;
    return best_quote(p_club, p_period, p_code);
  exception when others then
    if coalesce(trim(p_code), '') = '' then raise; end if;
    insert into code_attempts (club_id, code) values (p_club, left(upper(trim(p_code)), 30));
    return jsonb_build_object('error', sqlerrm);
  end;
end $$;

create or replace function public.submit_payment(
  p_club uuid, p_period text, p_method text, p_payer_name text, p_payer_number text, p_receipt_path text,
  p_code text default '')
returns uuid language plpgsql security definer set search_path = public as $$
declare
  q jsonb;
  rid uuid;
  pid uuid;
  refid uuid;
  notes text[] := '{}';
  num text := right(regexp_replace(coalesce(p_payer_number, ''), '\D', '', 'g'), 10);
  other text;
  me clubs;
begin
  if not has_club_role(p_club, array['owner', 'admin', 'treasurer']) then
    raise exception 'Only the club owner, an admin or the treasurer can pay for Pro.' using errcode = '42501';
  end if;
  if p_period not in ('month', 'year') then raise exception 'Pick monthly or yearly.'; end if;
  if length(trim(coalesce(p_payer_name, ''))) < 2 then raise exception 'Enter the name of the person who paid.'; end if;
  if coalesce(p_receipt_path, '') = '' or split_part(p_receipt_path, '/', 1) <> p_club::text then
    raise exception 'Add a photo of the receipt.';
  end if;
  if exists (select 1 from payment_requests where club_id = p_club and status = 'pending') then
    raise exception 'Your last payment is still being checked. You''ll get Pro as soon as it is approved.';
  end if;
  if coalesce(trim(p_code), '') <> '' then perform code_guard(); end if;
  q := best_quote(p_club, p_period, p_code);
  if q->>'promo_kind' = 'days' then raise exception 'This code gives free days: use it without paying.'; end if;
  if q->>'kind' = 'promo' then select id into pid from promo_codes where code = q->>'code'; end if;
  if q->>'kind' = 'referral' then select id into refid from clubs where referral_code = q->>'code'; end if;
  -- An invited club paying the first time with a promo code: the club that
  -- invited it is still rewarded when this payment is approved.
  select * into me from clubs where id = p_club;
  if refid is null and me.referred_by is not null
     and not exists (select 1 from payment_requests where club_id = p_club and status = 'approved')
     and (select coalesce(referrals_on, true) from app_settings where id = 1) then
    refid := me.referred_by;
  end if;
  if length(num) = 10 then
    select string_agg(distinct c.name, ', ') into other from payment_requests p join clubs c on c.id = p.club_id
     where p.club_id <> p_club and right(regexp_replace(p.payer_number, '\D', '', 'g'), 10) = num;
    if other is not null then notes := notes || ('Same payer number paid for ' || other); end if;
  end if;
  if refid is not null then
    if length(num) = 10 and exists (select 1 from club_members m where m.club_id = refid
                                     and right(regexp_replace(m.phone, '\D', '', 'g'), 10) = num) then
      notes := notes || 'Payer number is a member of the club that invited them'::text;
    end if;
    if me.created_at > now() - interval '1 day' then
      notes := notes || 'Club made less than a day ago, with an invite code'::text;
    end if;
  end if;
  insert into payment_requests (club_id, period, amount_pkr, list_price_pkr, discount_pkr, code, promo_id, referrer_club_id,
                                review_notes, method, payer_name, payer_number, receipt_path)
  values (p_club, p_period, (q->>'amount')::int, (q->>'list')::int, (q->>'discount')::int, coalesce(q->>'code', ''),
          pid, refid, notes, left(coalesce(p_method, ''), 40), trim(p_payer_name),
          left(trim(coalesce(p_payer_number, '')), 20), p_receipt_path)
  returning id into rid;
  insert into billing_events (club_id, kind, amount_pkr, note)
    values (p_club, 'payment_sent', (q->>'amount')::int,
            concat_ws(' · ', 'Pro ' || case when p_period = 'year' then 'yearly' else 'monthly' end,
                      nullif(left(coalesce(p_method, ''), 40), ''), trim(p_payer_name),
                      case when q->>'code' <> '' then 'code ' || (q->>'code') end));
  return rid;
end $$;

-- ------------------------------------------------------ invite screen
create or replace function public.club_referrals(p_club uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  s app_settings;
  me clubs;
  paid boolean;
  inv clubs;
begin
  if not has_club_role(p_club, array['owner', 'admin', 'treasurer', 'scorer', 'member']) then
    raise exception 'Not allowed' using errcode = '42501';
  end if;
  select * into s from app_settings where id = 1;
  select * into me from clubs where id = p_club;
  select * into inv from clubs where id = me.referred_by;
  paid := exists (select 1 from payment_requests where club_id = p_club and status = 'approved');
  return jsonb_build_object(
    'code', me.referral_code,
    'on', coalesce(s.referrals_on, true),
    'reward_days', coalesce(s.referral_reward_days, 30),
    'discount_pct', coalesce(s.referral_discount_pct, 10),
    'invited_by', coalesce(inv.name, ''),
    'invite_discount', inv.id is not null and not paid and coalesce(s.referrals_on, true),
    'can_add_invite', inv.id is null and not paid and coalesce(s.referrals_on, true),
    'rewards_left', greatest(0, coalesce(s.referral_max_per_year, 12)
                     - (select count(*) from referral_rewards where referrer_club_id = p_club
                         and created_at > now() - interval '1 year')::int),
    'invited', coalesce((
      select jsonb_agg(x order by x.at desc) from (
        select c.name, coalesce(rr.created_at, p.created_at) as at, rr.days is not null as paid, coalesce(rr.days, 0) as days
          from (select distinct on (club_id) club_id, created_at from payment_requests
                 where referrer_club_id = p_club order by club_id, created_at) p
          join clubs c on c.id = p.club_id
          left join referral_rewards rr on rr.referred_club_id = c.id and rr.referrer_club_id = p_club
        union
        select c.name, rr.created_at, true, rr.days from referral_rewards rr join clubs c on c.id = rr.referred_club_id
         where rr.referrer_club_id = p_club
           and not exists (select 1 from payment_requests p where p.club_id = c.id and p.referrer_club_id = p_club)
        union
        select c.name, c.created_at, false, 0 from clubs c
         where c.referred_by = p_club
           and not exists (select 1 from payment_requests p where p.club_id = c.id and p.referrer_club_id = p_club)
           and not exists (select 1 from referral_rewards rr where rr.referred_club_id = c.id)
      ) x), '[]'::jsonb),
    'days_earned', coalesce((select sum(days) from referral_rewards where referrer_club_id = p_club), 0));
end $$;
