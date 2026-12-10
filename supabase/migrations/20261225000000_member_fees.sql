-- Membership fees: a one-time admission fee, then a weekly or monthly fee.
--
-- * clubs gets the club's fees, which the owner sets on the Fees page. New
--   members start with them.
-- * club_members gets each member's own fee: admission_fee (0 = none),
--   admission_waived, and fee_plans, the member's fee timeline as a list of
--   {period: monthly|weekly|none, amount, from?, set_on?}. The first plan has
--   no "from": it starts when admission is paid (or on joined_on when there
--   is no admission fee). fee_period and monthly_fee keep the newest plan, so
--   older versions of the app keep working.
-- * Whether admission is paid, and what is owed, comes from the ledger
--   (transactions in the "Admission fee", "Weekly fee" and "Monthly fee"
--   categories), like monthly dues before.
-- * Only the owner changes fees. Others (admin, treasurer) can still add and
--   edit members and record payments; a fee change they send is ignored and
--   the rest of the row is saved, so an edit from a phone with an older copy
--   of the member never fails.

alter table public.clubs
  add column if not exists admission_fee_pkr integer not null default 0 check (admission_fee_pkr >= 0),
  add column if not exists default_fee_period text not null default 'monthly'
    check (default_fee_period in ('monthly', 'weekly')),
  add column if not exists monthly_fee_pkr integer not null default 1000 check (monthly_fee_pkr >= 0),
  add column if not exists weekly_fee_pkr integer not null default 0 check (weekly_fee_pkr >= 0);

alter table public.club_members
  add column if not exists fee_period text not null default 'monthly'
    check (fee_period in ('monthly', 'weekly', 'none')),
  add column if not exists fee_plans jsonb not null default '[]'::jsonb
    check (jsonb_typeof(fee_plans) = 'array'),
  add column if not exists admission_fee integer not null default 0 check (admission_fee >= 0),
  add column if not exists admission_waived boolean not null default false;

comment on column public.club_members.monthly_fee is
  'Amount of the newest fee plan (monthly or weekly). fee_plans has the whole timeline.';

-- A fee of 0 meant "no fee" before plans existed.
update public.club_members set fee_period = 'none' where monthly_fee = 0 and fee_period = 'monthly';

-- Only the owner (or a platform admin) changes a member's fees.
create or replace function public.guard_member_fees()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is not null
     and not has_club_role(old.club_id, array['owner'])
     and not is_platform_admin() then
    new.fee_period := old.fee_period;
    new.monthly_fee := old.monthly_fee;
    new.fee_plans := old.fee_plans;
    new.admission_fee := old.admission_fee;
    new.admission_waived := old.admission_waived;
  end if;
  return new;
end $$;

revoke execute on function public.guard_member_fees() from public, anon, authenticated;

drop trigger if exists club_members_fees on public.club_members;
create trigger club_members_fees before update on public.club_members
  for each row execute function public.guard_member_fees();

-- Someone who joins with the invite code starts on the club's fees, and
-- owes its admission fee.
create or replace function public.join_club(p_code text, p_name text default '', p_phone text default '')
returns uuid language plpgsql security definer set search_path = public as $$
declare cid uuid; mid uuid; c clubs;
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  select * into c from clubs where invite_code = upper(trim(p_code));
  cid := c.id;
  if cid is null then raise exception 'Invite code not found'; end if;
  if exists (select 1 from club_members where club_id = cid and profile_id = auth.uid()) then
    return cid;
  end if;
  if coalesce(p_phone, '') <> '' then
    select id into mid from club_members
      where club_id = cid and profile_id is null and phone = p_phone limit 1;
  end if;
  if mid is not null then
    update club_members set profile_id = auth.uid() where id = mid;
  else
    insert into club_members (club_id, profile_id, name, phone, role, fee_period, monthly_fee, admission_fee)
      values (cid, auth.uid(), coalesce(nullif(p_name, ''), 'Member'), coalesce(p_phone, ''), 'member',
              c.default_fee_period,
              case when c.default_fee_period = 'weekly' then c.weekly_fee_pkr else c.monthly_fee_pkr end,
              c.admission_fee_pkr);
  end if;
  return cid;
end $$;

-- Ledger categories for the new fees.
insert into public.categories (club_id, name, direction)
select null, n, 'in' from (values ('Weekly fee'), ('Admission fee')) v(n)
where not exists (select 1 from public.categories where club_id is null and name = v.n);
