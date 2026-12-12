-- Alerts for what the admin panel does to a club, and offers from it.
--
-- * The club's owner, admins and treasurer hear when the plan is changed,
--   the trial gets more days, a payment is approved or not, and when the
--   club is paused or turned back on.
-- * Announcements can be news or an offer, with a button (Get Pro, invite
--   clubs, a web page), a promo code, an audience that includes clubs on
--   trial, owners only, and a count of who it reached. Admins can send one
--   to themselves first, to see it on their phone.

-- 8 Jan 2027, in Pakistan.
create or replace function notify_private.day(t timestamptz)
returns text language sql stable as $$
  select to_char(t at time zone 'Asia/Karachi', 'FMDD Mon YYYY');
$$;

-- ------------------------------------------------------ plan and trial
create or replace function notify_private.on_billing()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  c clubs;
  who constant text[] := array['owner', 'admin', 'treasurer'];
begin
  select * into c from clubs where id = new.club_id;
  if c.id is null then return new; end if;
  if new.kind = 'plan_changed' and c.plan = 'pro' then
    perform notify_private.club(c.id, 'plan_changed',
      'Your club is on Pro',
      case when c.plan_expires_at is null then 'Live streaming, reports and stats are on.'
           else 'Pro until ' || notify_private.day(c.plan_expires_at) || '. Live streaming, reports and stats are on.' end,
      'آپ کا کلب Pro پر ہے',
      case when c.plan_expires_at is null then 'لائیو اسٹریمنگ، رپورٹس اور اسٹیٹس چالو ہیں۔'
           else 'Pro ' || notify_private.day(c.plan_expires_at) || ' تک۔ لائیو اسٹریمنگ، رپورٹس اور اسٹیٹس چالو ہیں۔' end,
      'pro', who, null, 'bill:' || new.id, jsonb_build_object('plan', 'pro'));
  elsif new.kind = 'plan_changed' then
    perform notify_private.club(c.id, 'plan_changed',
      'Your club is on the Free plan',
      'Live streaming, reports and stats need Pro.',
      'آپ کا کلب Free پلان پر ہے',
      'لائیو اسٹریمنگ، رپورٹس اور اسٹیٹس کے لیے Pro چاہیے۔',
      'pro', who, null, 'bill:' || new.id, jsonb_build_object('plan', 'free'));
  elsif new.kind = 'trial_extended' and c.trial_ends_at > now() then
    perform notify_private.club(c.id, 'trial_extended',
      'More days of your Pro trial',
      'Your trial now ends on ' || notify_private.day(c.trial_ends_at) || '.',
      'آپ کے Pro ٹرائل میں مزید دن',
      'آپ کا ٹرائل اب ' || notify_private.day(c.trial_ends_at) || ' کو ختم ہوگا۔',
      'pro', who, null, 'bill:' || new.id);
  end if;
  return new;
exception when others then
  -- An alert must never stop the admin's change.
  raise warning 'billing alert: %', sqlerrm;
  return new;
end $$;
drop trigger if exists billing_events_notify on public.billing_events;
create trigger billing_events_notify after insert on public.billing_events
  for each row execute function notify_private.on_billing();

-- --------------------------------------------------- payment decisions
create or replace function notify_private.on_payment_decided()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  who constant text[] := array['owner', 'admin', 'treasurer'];
  why text := nullif(trim(new.reject_reason), '');
begin
  if old.status <> 'pending' or new.status = old.status then return new; end if;
  if new.status = 'approved' then
    perform notify_private.club(new.club_id, 'payment_approved',
      'Payment approved, Pro is on',
      'Thank you! ' || notify_private.rs(new.amount_pkr) || ' received.'
        || coalesce(' Pro until ' || notify_private.day(new.pro_until) || '.', ''),
      'ادائیگی منظور، Pro چالو ہے',
      'شکریہ! ' || notify_private.rs(new.amount_pkr) || ' موصول ہو گئے۔'
        || coalesce(' Pro ' || notify_private.day(new.pro_until) || ' تک۔', ''),
      'pro', who, null, 'payreq:' || new.id);
  elsif new.status = 'rejected' then
    perform notify_private.club(new.club_id, 'payment_rejected',
      'Your payment could not be confirmed',
      coalesce(why || ' ', '') || 'Check the details and send it again.',
      'آپ کی ادائیگی کی تصدیق نہیں ہو سکی',
      coalesce(why || ' ', '') || 'تفصیل دیکھ کر دوبارہ بھیجیں۔',
      'pro', who, null, 'payreq:' || new.id);
  end if;
  return new;
exception when others then
  raise warning 'payment alert: %', sqlerrm;
  return new;
end $$;
drop trigger if exists payment_requests_notify on public.payment_requests;
create trigger payment_requests_notify after update of status on public.payment_requests
  for each row execute function notify_private.on_payment_decided();

-- ------------------------------------------------- paused, active again
create or replace function notify_private.on_club_status()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  who constant text[] := array['owner', 'admin', 'treasurer'];
  why text := nullif(trim(new.suspended_reason), '');
begin
  if new.status is not distinct from old.status then return new; end if;
  if new.status = 'suspended' then
    perform notify_private.club(new.id, 'club_status',
      new.name || ' is paused',
      coalesce(why || ' ', '') || 'Contact support to turn it back on.',
      new.name || ' روک دیا گیا ہے',
      coalesce(why || ' ', '') || 'دوبارہ چالو کرنے کے لیے سپورٹ سے رابطہ کریں۔',
      '', who, null, null, jsonb_build_object('status', 'suspended'));
  elsif new.status = 'active' then
    perform notify_private.club(new.id, 'club_status',
      new.name || ' is active again',
      'Everything is back on.',
      new.name || ' دوبارہ چالو ہے',
      'سب کچھ پھر سے چالو ہے۔',
      '', who, null, null, jsonb_build_object('status', 'active'));
  end if;
  return new;
exception when others then
  raise warning 'club status alert: %', sqlerrm;
  return new;
end $$;
drop trigger if exists clubs_status_notify on public.clubs;
create trigger clubs_status_notify after update of status on public.clubs
  for each row execute function notify_private.on_club_status();

-- ---------------------------------------------------- news and offers
alter table public.announcements
  add column if not exists kind text not null default 'news',
  add column if not exists action text not null default '',
  add column if not exists url text not null default '',
  add column if not exists promo_code text not null default '',
  add column if not exists owners_only boolean not null default false,
  add column if not exists sent_count integer,
  add column if not exists sent_at timestamptz;
alter table public.announcements drop constraint if exists announcements_kind_check;
alter table public.announcements add constraint announcements_kind_check check (kind in ('news', 'offer'));
alter table public.announcements drop constraint if exists announcements_action_check;
alter table public.announcements add constraint announcements_action_check
  check (action in ('', 'pro', 'invite', 'url') and (action <> 'url' or url ~ '^https://[^\s]+$'));
alter table public.announcements drop constraint if exists announcements_audience_check;
alter table public.announcements add constraint announcements_audience_check
  check (audience in ('all', 'free', 'trial', 'pro'));
alter table public.announcements drop constraint if exists announcements_promo_code_check;
alter table public.announcements add constraint announcements_promo_code_check
  check (promo_code ~ '^[A-Za-z0-9_-]{0,24}$');

-- Where the alert opens, and its text with the code.
create or replace function notify_private.ann_link(a public.announcements)
returns text language sql stable as $$
  select case a.action when 'pro' then 'pro' when 'invite' then 'invite'
                       when 'url' then 'url:' || a.url else 'news:' || a.id end;
$$;
create or replace function notify_private.ann_body(a public.announcements)
returns text language sql stable as $$
  select a.body || case when a.promo_code <> '' then E'\nCode: ' || upper(a.promo_code) else '' end;
$$;

-- Who an announcement is for: all clubs, Free ones, ones on a Pro trial,
-- or paying Pro ones; everyone in them or only the owner, admins and
-- treasurer. Paused clubs are left out.
create or replace function notify_private.ann_people(a public.announcements)
returns setof uuid language sql stable security definer set search_path = public as $$
  select distinct m.profile_id
    from club_members m join clubs c on c.id = m.club_id
   where m.profile_id is not null and m.status = 'active' and c.status = 'active'
     and (not a.owners_only or m.role in ('owner', 'admin', 'treasurer'))
     and case a.audience
           when 'all' then true
           when 'free' then club_plan(c.id) = 'free'
           when 'trial' then c.trial_ends_at > now() and not (c.plan = 'pro' and coalesce(c.plan_expires_at > now(), true))
           when 'pro' then c.plan = 'pro' and coalesce(c.plan_expires_at > now(), true)
           else false
         end;
$$;

create or replace function notify_private.on_announcement()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  u uuid;
  n integer := 0;
begin
  if not new.published or (tg_op = 'UPDATE' and old.published) then return new; end if;
  for u in select notify_private.ann_people(new) loop
    if notify_private.send(u, null, case when new.kind = 'offer' then 'offer' else 'announcement' end,
         new.title, notify_private.ann_body(new), null, null, notify_private.ann_link(new),
         case when new.promo_code <> '' then jsonb_build_object('code', upper(new.promo_code)) else '{}' end,
         'ann:' || new.id) then
      n := n + 1;
    end if;
  end loop;
  -- Not "update of published": this doesn't fire the trigger again.
  update announcements set sent_count = coalesce(sent_count, 0) + n, sent_at = now() where id = new.id;
  return new;
end $$;
drop trigger if exists announcements_notify on public.announcements;
create trigger announcements_notify after insert or update of published on public.announcements
  for each row execute function notify_private.on_announcement();

-- How many people an announcement would reach, before publishing it.
create or replace function public.admin_announcement_reach(
  p_audience text, p_owners_only boolean default false)
returns integer language plpgsql stable security definer set search_path = public as $$
declare
  a announcements;
begin
  if not is_platform_admin() then raise exception 'Not allowed' using errcode = '42501'; end if;
  a.id := gen_random_uuid();
  a.audience := p_audience;
  a.owners_only := coalesce(p_owners_only, false);
  return (select count(*) from notify_private.ann_people(a));
end $$;
revoke all on function public.admin_announcement_reach(text, boolean) from public, anon;
grant execute on function public.admin_announcement_reach(text, boolean) to authenticated;

-- Sends it to the admin alone, marked as a test (not counted, not once
-- only), so they can see it on their own phone first.
create or replace function public.admin_test_announcement(
  p_title text, p_body text, p_kind text default 'news', p_action text default '',
  p_url text default '', p_code text default '')
returns boolean language plpgsql security definer set search_path = public as $$
declare
  a announcements;
begin
  if not is_platform_admin(array['owner', 'support']) then raise exception 'Not allowed' using errcode = '42501'; end if;
  if coalesce(trim(p_title), '') = '' then raise exception 'Write a title first'; end if;
  a.id := gen_random_uuid();
  a.title := left(trim(p_title), 80);
  a.body := left(coalesce(trim(p_body), ''), 400);
  a.kind := case when p_kind = 'offer' then 'offer' else 'news' end;
  a.action := case when p_action in ('pro', 'invite') then p_action
                   when p_action = 'url' and p_url ~ '^https://[^\s]+$' then 'url' else '' end;
  a.url := coalesce(p_url, '');
  a.promo_code := case when coalesce(p_code, '') ~ '^[A-Za-z0-9_-]{1,24}$' then p_code else '' end;
  return notify_private.send(auth.uid(), null, case when a.kind = 'offer' then 'offer' else 'announcement' end,
    '[Test] ' || a.title, notify_private.ann_body(a), null, null,
    -- A test has no page of its own in the app: News opens the inbox.
    case when a.action = '' then 'news:' else notify_private.ann_link(a) end,
    case when a.promo_code <> '' then jsonb_build_object('code', upper(a.promo_code)) else '{}' end, null);
end $$;
revoke all on function public.admin_test_announcement(text, text, text, text, text, text) from public, anon;
grant execute on function public.admin_test_announcement(text, text, text, text, text, text) to authenticated;
