-- Promo codes, club referrals and the club's own subscription history.
--
-- * promo_codes: made in the admin panel. A code takes a % or a fixed PKR
--   amount off a Pro payment, or gives free Pro days with no payment. It can
--   be limited to monthly or yearly, to a club's first payment, to a number
--   of uses and to a date. Each club can use a code once.
-- * Referrals: every club has its own code (clubs.referral_code). A new club
--   that pays with it gets referral_discount_pct off its first payment; when
--   that payment is approved the club that invited it gets
--   referral_reward_days of Pro, added after any Pro it has. Both numbers
--   (and an on/off switch) are in app_settings, edited in the admin panel.
-- * One code per payment. The server works out the price (pro_quote); the
--   app only shows it. submit_payment stores the list price, the discount and
--   the code, so the admin checks the receipt against the right amount.
-- * club_billing_history(): what the club sees under Subscription & billing.
--
-- Against abuse:
-- * Prices, discounts and rewards are worked out here, never taken from
--   the app; the plan and referral fields of a club can't be written by it.
-- * A reward is only given when the admin approves the invited club's
--   payment (after checking the receipt), once per invited club, and at
--   most referral_max_per_year times a year per club.
-- * An invite code can't be used between clubs that share an owner, admin
--   or treasurer, by the club that invited the inviter, or on anything
--   but the first payment.
-- * Wrong codes are counted per person: after 10 in an hour, codes are
--   refused for an hour (stops guessing promo codes).
-- * Each payment gets review notes for the admin (same payer number as
--   another club, a phone shared with the inviting club, a club made
--   minutes ago).

-- ------------------------------------------------------------ settings
alter table public.app_settings
  add column if not exists referrals_on boolean not null default true,
  add column if not exists referral_reward_days integer not null default 30
    check (referral_reward_days between 0 and 365),
  add column if not exists referral_discount_pct integer not null default 10
    check (referral_discount_pct between 0 and 90),
  add column if not exists referral_max_per_year integer not null default 12
    check (referral_max_per_year between 0 and 100);

-- Codes typed in the app that didn't work, to stop guessing.
create table if not exists public.code_attempts (
  id bigserial primary key,
  user_id uuid not null default auth.uid(),
  club_id uuid,
  code text not null default '',
  at timestamptz not null default now()
);
create index if not exists code_attempts_user_at on public.code_attempts (user_id, at desc);
alter table public.code_attempts enable row level security;
drop policy if exists "admins read code attempts" on public.code_attempts;
create policy "admins read code attempts" on public.code_attempts for select using (is_platform_admin());

-- --------------------------------------------------------- promo codes
create table if not exists public.promo_codes (
  id uuid primary key default gen_random_uuid(),
  code text not null unique check (code ~ '^[A-Z0-9]{3,20}$'),
  kind text not null check (kind in ('percent', 'amount', 'days')),
  value integer not null check (value > 0),
  applies_to text not null default 'both' check (applies_to in ('month', 'year', 'both')),
  first_payment_only boolean not null default false,
  max_uses integer check (max_uses is null or max_uses > 0),
  expires_at timestamptz,
  active boolean not null default true,
  note text not null default '' check (length(note) <= 200),
  created_by uuid default auth.uid(),
  created_at timestamptz not null default now(),
  check (kind <> 'percent' or value between 1 and 90),
  check (kind <> 'days' or value <= 366)
);
alter table public.promo_codes enable row level security;
drop policy if exists "billing manages promo codes" on public.promo_codes;
create policy "billing manages promo codes" on public.promo_codes for all
  using (is_platform_admin(array['owner', 'billing'])) with check (is_platform_admin(array['owner', 'billing']));
drop policy if exists "admins read promo codes" on public.promo_codes;
create policy "admins read promo codes" on public.promo_codes for select using (is_platform_admin());

-- Free-days codes used (no payment behind them).
create table if not exists public.promo_redemptions (
  id uuid primary key default gen_random_uuid(),
  promo_id uuid not null references public.promo_codes on delete cascade,
  club_id uuid not null references public.clubs on delete cascade,
  days integer not null,
  pro_until timestamptz not null,
  created_by uuid default auth.uid(),
  created_at timestamptz not null default now(),
  unique (promo_id, club_id)
);
alter table public.promo_redemptions enable row level security;
drop policy if exists "admins read promo redemptions" on public.promo_redemptions;
create policy "admins read promo redemptions" on public.promo_redemptions for select using (is_platform_admin());

-- ------------------------------------------------------------ payments
alter table public.payment_requests
  add column if not exists list_price_pkr integer,
  add column if not exists discount_pkr integer not null default 0 check (discount_pkr >= 0),
  add column if not exists code text not null default '',
  add column if not exists promo_id uuid references public.promo_codes on delete set null,
  add column if not exists referrer_club_id uuid references public.clubs on delete set null,
  add column if not exists review_notes text[] not null default '{}';
update public.payment_requests set list_price_pkr = amount_pkr where list_price_pkr is null;

-- ----------------------------------------------------------- referrals
alter table public.clubs
  add column if not exists referral_code text unique,
  add column if not exists referred_by uuid references public.clubs on delete set null;

create table if not exists public.referral_rewards (
  id uuid primary key default gen_random_uuid(),
  referrer_club_id uuid not null references public.clubs on delete cascade,
  referred_club_id uuid not null unique references public.clubs on delete cascade,
  payment_id uuid references public.payment_requests on delete set null,
  days integer not null,
  pro_until timestamptz not null,
  created_at timestamptz not null default now()
);
alter table public.referral_rewards enable row level security;
drop policy if exists "admins read referral rewards" on public.referral_rewards;
create policy "admins read referral rewards" on public.referral_rewards for select using (is_platform_admin());

-- A short code from the club's name and 4 letters that can't be misread:
-- "Lahore Lions" -> LAHOR7KQM.
create or replace function public.new_referral_code(p_name text)
returns text language plpgsql volatile set search_path = public as $$
declare
  head text := left(regexp_replace(upper(coalesce(p_name, '')), '[^A-Z0-9]', '', 'g'), 5);
  alphabet text := 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
  v_code text;
begin
  if length(head) < 3 then head := 'CLUB'; end if;
  loop
    v_code := head;
    for i in 1..4 loop
      v_code := v_code || substr(alphabet, 1 + floor(random() * length(alphabet))::int, 1);
    end loop;
    exit when not exists (select 1 from clubs where referral_code = v_code)
          and not exists (select 1 from promo_codes where promo_codes.code = v_code);
  end loop;
  return v_code;
end $$;

create or replace function public.clubs_referral_code()
returns trigger language plpgsql set search_path = public as $$
begin
  if new.referral_code is null then new.referral_code := new_referral_code(new.name); end if;
  return new;
end $$;
-- Runs after clubs_guard_billing (triggers fire by name), which clears both
-- fields on a club made from the app.
drop trigger if exists clubs_referral_code on public.clubs;
create trigger clubs_referral_code before insert on public.clubs
  for each row execute function public.clubs_referral_code();

update public.clubs set referral_code = new_referral_code(name) where referral_code is null;

-- The plan guard also keeps the referral fields the server's.
create or replace function public.clubs_guard_billing()
returns trigger language plpgsql
set search_path = public
as $$
begin
  if current_user not in ('authenticated', 'anon') then
    return new;
  end if;
  if tg_op = 'INSERT' then
    new.plan := 'free';
    new.plan_expires_at := null;
    new.trial_ends_at := null;
    new.trial_started_at := null;
    new.status := 'active';
    new.referral_code := null;
    new.referred_by := null;
    return new;
  end if;
  if new.plan is distinct from old.plan
     or new.plan_expires_at is distinct from old.plan_expires_at
     or new.trial_ends_at is distinct from old.trial_ends_at
     or new.trial_started_at is distinct from old.trial_started_at
     or new.status is distinct from old.status
     or new.suspended_reason is distinct from old.suspended_reason
     or new.notes is distinct from old.notes
     or new.referral_code is distinct from old.referral_code
     or new.referred_by is distinct from old.referred_by then
    raise exception 'Only the app admin can change a club''s plan.' using errcode = '42501';
  end if;
  return new;
end $$;

-- True when the two clubs share an owner, admin or treasurer (the same
-- sign-in), or a phone number among those roles.
create or replace function public.clubs_share_people(a uuid, b uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from club_members x join club_members y
      on (x.profile_id is not null and x.profile_id = y.profile_id)
      or (length(regexp_replace(x.phone, '\D', '', 'g')) >= 10
          and right(regexp_replace(x.phone, '\D', '', 'g'), 10) = right(regexp_replace(y.phone, '\D', '', 'g'), 10))
     where x.club_id = a and y.club_id = b
       and x.role in ('owner', 'admin', 'treasurer') and y.role in ('owner', 'admin', 'treasurer'));
$$;
revoke all on function public.clubs_share_people(uuid, uuid) from public, anon, authenticated;

-- ------------------------------------------------------------- quoting
-- The price of Pro for this club, period and code. Errors carry a message
-- the app shows as it is. Returns:
--   {period, list, discount, amount, code, kind: none|promo|referral,
--    promo_kind: percent|amount|days, days, label}
create or replace function public.pro_quote(p_club uuid, p_period text, p_code text default '')
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  list integer;
  v_code text := upper(regexp_replace(coalesce(p_code, ''), '\s', '', 'g'));
  p promo_codes;
  ref clubs;
  me clubs;
  s app_settings;
  paid_before boolean;
  used integer;
  off integer := 0;
begin
  if p_period not in ('month', 'year') then raise exception 'Pick monthly or yearly.'; end if;
  select * into me from clubs where id = p_club;
  if me.id is null then raise exception 'Club not found'; end if;
  select case when p_period = 'year' then price_year_pkr else price_month_pkr end into list from plans where id = 'pro';
  list := coalesce(list, 0);
  select * into s from app_settings where id = 1;
  paid_before := exists (select 1 from payment_requests where club_id = p_club and status = 'approved');

  -- No code typed: a club that was invited still gets its first-payment discount.
  if v_code = '' then
    if me.referred_by is not null and not paid_before and coalesce(s.referrals_on, true)
       and coalesce(s.referral_discount_pct, 0) > 0 then
      select * into ref from clubs where id = me.referred_by;
      off := list * s.referral_discount_pct / 100;
      return jsonb_build_object('period', p_period, 'list', list, 'discount', off, 'amount', list - off,
        'code', ref.referral_code, 'kind', 'referral', 'days', 0,
        'label', s.referral_discount_pct || '% off · invited by ' || ref.name);
    end if;
    return jsonb_build_object('period', p_period, 'list', list, 'discount', 0, 'amount', list,
      'code', '', 'kind', 'none', 'days', 0, 'label', '');
  end if;

  select * into p from promo_codes where promo_codes.code = v_code;
  if p.id is not null then
    if not p.active then raise exception 'This code is not active.'; end if;
    if p.expires_at is not null and p.expires_at < now() then raise exception 'This code has expired.'; end if;
    if p.kind <> 'days' and p.applies_to <> 'both' and p.applies_to <> p_period then
      raise exception 'This code only works on the % plan.', case when p.applies_to = 'year' then 'yearly' else 'monthly' end;
    end if;
    if p.first_payment_only and paid_before then raise exception 'This code is only for a club''s first payment.'; end if;
    if exists (select 1 from payment_requests where club_id = p_club and promo_id = p.id and status in ('pending', 'approved'))
       or exists (select 1 from promo_redemptions where club_id = p_club and promo_id = p.id) then
      raise exception 'Your club has already used this code.';
    end if;
    if p.max_uses is not null then
      select (select count(*) from payment_requests where promo_id = p.id and status in ('pending', 'approved'))
           + (select count(*) from promo_redemptions where promo_id = p.id) into used;
      if used >= p.max_uses then raise exception 'This code has been used up.'; end if;
    end if;
    if p.kind = 'days' then
      return jsonb_build_object('period', p_period, 'list', list, 'discount', list, 'amount', 0,
        'code', p.code, 'kind', 'promo', 'promo_kind', 'days', 'days', p.value,
        'label', p.value || ' days of Pro free');
    end if;
    off := case when p.kind = 'percent' then list * p.value / 100 else least(p.value, list) end;
    if list - off < 1 then raise exception 'This code can''t be used on this plan.'; end if;
    return jsonb_build_object('period', p_period, 'list', list, 'discount', off, 'amount', list - off,
      'code', p.code, 'kind', 'promo', 'promo_kind', p.kind, 'days', 0,
      'label', case when p.kind = 'percent' then p.value || '% off' else 'PKR ' || p.value || ' off' end);
  end if;

  select * into ref from clubs where referral_code = v_code;
  if ref.id is not null then
    if ref.id = p_club then raise exception 'You can''t use your own club''s invite code.'; end if;
    if ref.referred_by = p_club then raise exception 'You can''t use the code of a club you invited.'; end if;
    if clubs_share_people(ref.id, p_club) or has_club_role(ref.id, array['owner', 'admin', 'treasurer']) then
      raise exception 'Invite codes only work between different clubs, not clubs run by the same people.';
    end if;
    if not coalesce(s.referrals_on, true) then raise exception 'Invite codes are switched off right now.'; end if;
    if paid_before then raise exception 'Invite codes are only for a club''s first payment.'; end if;
    if me.referred_by is not null and me.referred_by <> ref.id then
      raise exception 'Your club was already invited by another club.';
    end if;
    off := list * coalesce(s.referral_discount_pct, 0) / 100;
    return jsonb_build_object('period', p_period, 'list', list, 'discount', off, 'amount', list - off,
      'code', ref.referral_code, 'kind', 'referral', 'days', 0,
      'label', coalesce(s.referral_discount_pct, 0) || '% off · invited by ' || ref.name);
  end if;

  raise exception 'That code doesn''t exist. Check the spelling.';
end $$;

-- Too many wrong codes from this person in the last hour.
create or replace function public.code_guard()
returns void language plpgsql stable security definer set search_path = public as $$
begin
  if (select count(*) from code_attempts where user_id = auth.uid() and at > now() - interval '1 hour') >= 10 then
    raise exception 'Too many wrong codes. Try again in an hour.' using errcode = '54000';
  end if;
end $$;
revoke all on function public.code_guard() from public, anon, authenticated;

-- What the app calls. A wrong code comes back as {"error": "..."} (not an
-- exception, so the failed try is kept and counted).
create or replace function public.quote_pro(p_club uuid, p_period text, p_code text default '')
returns jsonb language plpgsql volatile security definer set search_path = public as $$
begin
  if not has_club_role(p_club, array['owner', 'admin', 'treasurer']) then
    raise exception 'Only the club owner, an admin or the treasurer can pay for Pro.' using errcode = '42501';
  end if;
  begin
    if coalesce(trim(p_code), '') <> '' then perform code_guard(); end if;
    return pro_quote(p_club, p_period, p_code);
  exception when others then
    if coalesce(trim(p_code), '') = '' then raise; end if;
    insert into code_attempts (club_id, code) values (p_club, left(upper(trim(p_code)), 30));
    return jsonb_build_object('error', sqlerrm);
  end;
end $$;
revoke all on function public.pro_quote(uuid, text, text) from public, anon, authenticated;
revoke all on function public.quote_pro(uuid, text, text) from public, anon;
grant execute on function public.quote_pro(uuid, text, text) to authenticated;
revoke all on function public.new_referral_code(text) from public, anon, authenticated;

-- ------------------------------------------------------- free-days code
create or replace function public.redeem_promo_days(p_club uuid, p_code text)
returns timestamptz language plpgsql security definer set search_path = public as $$
declare
  q jsonb;
  c clubs;
  pid uuid;
  base timestamptz;
  until timestamptz;
begin
  if not has_club_role(p_club, array['owner', 'admin', 'treasurer']) then
    raise exception 'Only the club owner, an admin or the treasurer can use a code.' using errcode = '42501';
  end if;
  perform code_guard();
  if exists (select 1 from promo_codes where code = upper(regexp_replace(coalesce(p_code, ''), '\s', '', 'g')) and kind <> 'days') then
    raise exception 'This code is a discount: choose a plan and pay with it.';
  end if;
  q := pro_quote(p_club, 'month', p_code);
  if q->>'promo_kind' is distinct from 'days' then raise exception 'This code is a discount: choose a plan and pay with it.'; end if;
  select id into pid from promo_codes where code = q->>'code' for update;
  select * into c from clubs where id = p_club for update;
  base := case when c.plan = 'pro' and c.plan_expires_at > now() then c.plan_expires_at
               else greatest(now(), coalesce(c.trial_ends_at, now())) end;
  until := base + make_interval(days => (q->>'days')::int);
  update clubs set plan = 'pro', plan_expires_at = until where id = p_club;
  insert into promo_redemptions (promo_id, club_id, days, pro_until) values (pid, p_club, (q->>'days')::int, until);
  insert into billing_events (club_id, kind, note)
    values (p_club, 'promo_days', concat_ws(' · ', (q->>'days') || ' days free', 'code ' || (q->>'code')));
  return until;
end $$;
revoke all on function public.redeem_promo_days(uuid, text) from public, anon;
grant execute on function public.redeem_promo_days(uuid, text) to authenticated;

alter table public.billing_events drop constraint if exists billing_events_kind_check;
alter table public.billing_events add constraint billing_events_kind_check check (kind in (
  'payment', 'refund', 'manual_grant', 'trial_extended', 'plan_changed', 'trial_started', 'payment_rejected',
  'payment_sent', 'promo_days', 'referral_reward'));

-- ---------------------------------------------------------- submit_payment
drop function if exists public.submit_payment(uuid, text, text, text, text, text);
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
  q := pro_quote(p_club, p_period, p_code);
  if q->>'promo_kind' = 'days' then raise exception 'This code gives free days: use it without paying.'; end if;
  if q->>'kind' = 'promo' then select id into pid from promo_codes where code = q->>'code'; end if;
  if q->>'kind' = 'referral' then select id into refid from clubs where referral_code = q->>'code'; end if;
  -- Things for the admin to look at before approving.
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
    if (select created_at from clubs where id = p_club) > now() - interval '1 day' then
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
revoke all on function public.submit_payment(uuid, text, text, text, text, text, text) from public, anon;
grant execute on function public.submit_payment(uuid, text, text, text, text, text, text) to authenticated;

-- ------------------------------------------------------ approve / reject
-- As before, and on approval of a payment made with an invite code: the
-- invited club is marked as invited, and the club that invited it gets its
-- reward days once.
create or replace function public.admin_decide_payment(p_id uuid, p_approve boolean, p_reason text default '')
returns timestamptz language plpgsql security definer set search_path = public as $$
declare
  r payment_requests;
  c clubs;
  rc clubs;
  base timestamptz;
  until timestamptz;
  rdays integer;
  runtil timestamptz;
begin
  if not is_platform_admin(array['owner', 'billing']) then raise exception 'Not allowed'; end if;
  select * into r from payment_requests where id = p_id for update;
  if r.id is null then raise exception 'Payment not found'; end if;
  if r.status <> 'pending' then raise exception 'This payment was already %.', r.status; end if;
  if not p_approve then
    update payment_requests set status = 'rejected', reject_reason = coalesce(p_reason, ''),
           decided_by = auth.uid(), decided_at = now() where id = p_id;
    insert into billing_events (club_id, kind, note)
      values (r.club_id, 'payment_rejected', concat_ws(' · ', r.payer_name, nullif(p_reason, '')));
    return null;
  end if;
  select * into c from clubs where id = r.club_id for update;
  base := case when c.plan = 'pro' and c.plan_expires_at > now() then c.plan_expires_at else now() end;
  until := base + case when r.period = 'year' then interval '1 year' else interval '1 month' end;
  update clubs set plan = 'pro', plan_expires_at = until where id = r.club_id;
  update payment_requests set status = 'approved', pro_until = until,
         decided_by = auth.uid(), decided_at = now() where id = p_id;
  insert into billing_events (club_id, kind, amount_pkr, note)
    values (r.club_id, 'payment', r.amount_pkr,
            concat_ws(' · ', 'Pro ' || case when r.period = 'year' then 'yearly' else 'monthly' end,
                      nullif(r.method, ''), r.payer_name, case when r.code <> '' then 'code ' || r.code end));

  if r.referrer_club_id is not null and r.referrer_club_id <> r.club_id
     and not clubs_share_people(r.referrer_club_id, r.club_id)
     and not exists (select 1 from referral_rewards where referred_club_id = r.club_id)
     and (select count(*) from referral_rewards where referrer_club_id = r.referrer_club_id
           and created_at > now() - interval '1 year')
         < (select coalesce(referral_max_per_year, 12) from app_settings where id = 1) then
    update clubs set referred_by = r.referrer_club_id where id = r.club_id and referred_by is null;
    select coalesce(referral_reward_days, 0) into rdays from app_settings where id = 1;
    select * into rc from clubs where id = r.referrer_club_id for update;
    if rc.id is not null and coalesce(rdays, 0) > 0 then
      base := case when rc.plan = 'pro' and rc.plan_expires_at > now() then rc.plan_expires_at
                   else greatest(now(), coalesce(rc.trial_ends_at, now())) end;
      runtil := base + make_interval(days => rdays);
      update clubs set plan = 'pro', plan_expires_at = runtil where id = rc.id;
      insert into referral_rewards (referrer_club_id, referred_club_id, payment_id, days, pro_until)
        values (rc.id, r.club_id, r.id, rdays, runtil);
      insert into billing_events (club_id, kind, note)
        values (rc.id, 'referral_reward', rdays || ' days free · invited ' || c.name);
    end if;
  end if;
  return until;
end $$;
revoke all on function public.admin_decide_payment(uuid, boolean, text) from public, anon;
grant execute on function public.admin_decide_payment(uuid, boolean, text) to authenticated;

-- ----------------------------------------------------- the club's own view
-- Subscription & billing: every plan event for the club, newest first.
create or replace function public.club_billing_history(p_club uuid)
returns table (kind text, amount_pkr integer, note text, at timestamptz)
language plpgsql stable security definer set search_path = public as $$
begin
  if not has_club_role(p_club, array['owner', 'admin', 'treasurer']) then
    raise exception 'Only the club owner, an admin or the treasurer can see billing.' using errcode = '42501';
  end if;
  return query
    select b.kind, b.amount_pkr, b.note, b.at from billing_events b
     where b.club_id = p_club and b.kind not in ('payment', 'payment_rejected', 'payment_sent')
     order by b.at desc limit 100;
end $$;
revoke all on function public.club_billing_history(uuid) from public, anon;
grant execute on function public.club_billing_history(uuid) to authenticated;

-- Invite clubs: the club's code, the reward, and who joined with it.
create or replace function public.club_referrals(p_club uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  s app_settings;
begin
  if not has_club_role(p_club, array['owner', 'admin', 'treasurer', 'scorer', 'member']) then
    raise exception 'Not allowed' using errcode = '42501';
  end if;
  select * into s from app_settings where id = 1;
  return jsonb_build_object(
    'code', (select referral_code from clubs where id = p_club),
    'on', coalesce(s.referrals_on, true),
    'reward_days', coalesce(s.referral_reward_days, 30),
    'discount_pct', coalesce(s.referral_discount_pct, 10),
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
      ) x), '[]'::jsonb),
    'days_earned', coalesce((select sum(days) from referral_rewards where referrer_club_id = p_club), 0));
end $$;
revoke all on function public.club_referrals(uuid) from public, anon;
grant execute on function public.club_referrals(uuid) to authenticated;

-- The payments the club reads now carry the code and discount (the columns
-- are on payment_requests; the existing read policy covers them).

-- ------------------------------------------------------------ admin lists
create or replace function public.admin_referrals()
returns table (
  id uuid, referrer_id uuid, referrer_name text, referred_id uuid, referred_name text,
  status text, discount_pkr integer, reward_days integer, at timestamptz)
language plpgsql stable security definer set search_path = public as $$
begin
  if not is_platform_admin() then raise exception 'Not allowed' using errcode = '42501'; end if;
  return query
    select distinct on (p.club_id) p.id, p.referrer_club_id, rc.name, p.club_id, c.name,
           case when rr.id is not null then 'rewarded' else p.status end,
           p.discount_pkr, rr.days, coalesce(rr.created_at, p.created_at)
      from payment_requests p
      join clubs c on c.id = p.club_id
      join clubs rc on rc.id = p.referrer_club_id
      left join referral_rewards rr on rr.referred_club_id = p.club_id
     where p.referrer_club_id is not null
     order by p.club_id, (rr.id is not null) desc, p.created_at desc;
end $$;
revoke all on function public.admin_referrals() from public, anon;
grant execute on function public.admin_referrals() to authenticated;

-- Uses per code, for the Promo codes list.
create or replace function public.admin_promo_uses()
returns table (promo_id uuid, pending bigint, used bigint, discount_pkr bigint)
language plpgsql stable security definer set search_path = public as $$
begin
  if not is_platform_admin() then raise exception 'Not allowed' using errcode = '42501'; end if;
  return query
    select pc.id,
           (select count(*) from payment_requests p where p.promo_id = pc.id and p.status = 'pending'),
           (select count(*) from payment_requests p where p.promo_id = pc.id and p.status = 'approved')
             + (select count(*) from promo_redemptions r where r.promo_id = pc.id),
           coalesce((select sum(p.discount_pkr) from payment_requests p where p.promo_id = pc.id and p.status = 'approved'), 0)
      from promo_codes pc;
end $$;
revoke all on function public.admin_promo_uses() from public, anon;
grant execute on function public.admin_promo_uses() to authenticated;
