-- Pro plan, 7-day trial and manual payments (Easypaisa, JazzCash, bank).
--
-- * plans gains a switch per Pro feature and the trial length, all edited
--   from the admin panel (Plans). The app and these rules read them, so a
--   change there needs no app update.
-- * A club's plan fields (plan, expiry, trial, status) can only be changed
--   by the platform admin's functions: an owner editing the clubs row from a
--   modified app is refused.
-- * One free trial per club, started from the app (start_trial).
-- * Paying: the app shows the accounts from app_settings.pay_methods, the
--   club pays by hand and sends the receipt photo with the payer's name
--   (submit_payment). The admin approves or rejects it
--   (admin_decide_payment); approving moves the club to Pro for the period.
-- * Live streaming is checked here, not only in the app: Facebook connect,
--   Facebook stream addresses, camera links, saved destinations and the
--   camera relay all need the live_stream feature.

-- --------------------------------------------------------------- plans
alter table public.plans
  add column if not exists trial_days integer not null default 7 check (trial_days between 0 and 90),
  add column if not exists live_stream boolean not null default false,
  add column if not exists player_stats boolean not null default false,
  add column if not exists brackets boolean not null default false;

update public.plans set live_stream = true, player_stats = true, brackets = true where id = 'pro';
update public.plans set live_stream = false, player_stats = false, brackets = false where id = 'free';

-- ---------------------------------------------------- payment accounts
alter table public.app_settings
  add column if not exists pay_methods jsonb not null default '[]'::jsonb
    check (jsonb_typeof(pay_methods) = 'array'),
  add column if not exists pay_note text not null default '',
  add column if not exists pay_whatsapp text not null default '';

-- --------------------------------------------------------------- clubs
alter table public.clubs add column if not exists trial_started_at timestamptz;
-- No automatic trial at sign-up any more: the club starts it when it wants.
alter table public.clubs alter column trial_ends_at set default null;
-- Clubs in the old 14-day trial keep it (and have used their trial).
-- Clubs whose old trial ended may start one 7-day trial.
update public.clubs
   set trial_started_at = coalesce(trial_started_at, trial_ends_at - interval '14 days')
 where trial_ends_at > now();

-- Plan fields are the admin's. Functions here run as their owner, so only a
-- signed-in user writing the row straight from the app is checked.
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
    return new;
  end if;
  if new.plan is distinct from old.plan
     or new.plan_expires_at is distinct from old.plan_expires_at
     or new.trial_ends_at is distinct from old.trial_ends_at
     or new.trial_started_at is distinct from old.trial_started_at
     or new.status is distinct from old.status
     or new.suspended_reason is distinct from old.suspended_reason
     or new.notes is distinct from old.notes then
    raise exception 'Only the app admin can change a club''s plan.' using errcode = '42501';
  end if;
  return new;
end $$;
drop trigger if exists clubs_guard_billing on public.clubs;
create trigger clubs_guard_billing before insert or update on public.clubs
  for each row execute function public.clubs_guard_billing();

-- ------------------------------------------------------- entitlements
-- 'pro' while paid Pro has not expired or the trial is running, else 'free'.
create or replace function public.club_plan(cid uuid)
returns text language sql stable security definer set search_path = public as $$
  select case
           when (c.plan = 'pro' and (c.plan_expires_at is null or c.plan_expires_at > now()))
                or c.trial_ends_at > now() then 'pro'
           else 'free'
         end
    from clubs c where c.id = cid;
$$;

create or replace function public.club_is_pro(cid uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce(club_plan(cid) = 'pro', false);
$$;

-- A feature switch of the club's current plan (exports, fund_goals,
-- auto_reminders, live_stream, player_stats, brackets).
create or replace function public.club_has(cid uuid, feature text)
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce((select (to_jsonb(p) ->> feature)::boolean from plans p where p.id = club_plan(cid)), false);
$$;

-- A limit of the club's current plan; null = unlimited.
create or replace function public.club_limit(cid uuid, what text)
returns integer language sql stable security definer set search_path = public as $$
  select (to_jsonb(p) ->> what)::integer from plans p where p.id = club_plan(cid);
$$;

-- anon too: camera_usable() runs for the camera page and the relay.
grant execute on function public.club_plan(uuid), public.club_has(uuid, text), public.club_limit(uuid, text)
  to anon, authenticated;

-- ------------------------------------------------------------- trial
create or replace function public.start_trial(p_club uuid)
returns timestamptz language plpgsql security definer set search_path = public as $$
declare
  c clubs;
  days integer;
begin
  if not has_club_role(p_club, array['owner', 'admin', 'treasurer']) then
    raise exception 'Only the club owner or an admin can start the trial.' using errcode = '42501';
  end if;
  select * into c from clubs where id = p_club for update;
  if c.trial_started_at is not null then
    raise exception 'This club has already used its free trial.';
  end if;
  if c.plan = 'pro' and (c.plan_expires_at is null or c.plan_expires_at > now()) then
    raise exception 'This club already has Pro.';
  end if;
  select trial_days into days from plans where id = 'pro';
  update clubs set trial_started_at = now(),
                   trial_ends_at = now() + make_interval(days => coalesce(days, 7))
   where id = p_club;
  insert into billing_events (club_id, kind, note) values (p_club, 'trial_started', coalesce(days, 7) || ' days');
  return now() + make_interval(days => coalesce(days, 7));
end $$;
revoke all on function public.start_trial(uuid) from public, anon;
grant execute on function public.start_trial(uuid) to authenticated;

alter table public.billing_events drop constraint if exists billing_events_kind_check;
alter table public.billing_events add constraint billing_events_kind_check check (kind in (
  'payment', 'refund', 'manual_grant', 'trial_extended', 'plan_changed', 'trial_started', 'payment_rejected'));

-- -------------------------------------------------- payment requests
create table if not exists public.payment_requests (
  id uuid primary key default gen_random_uuid(),
  club_id uuid not null references public.clubs on delete cascade,
  period text not null check (period in ('month', 'year')),
  amount_pkr integer not null check (amount_pkr >= 0),
  method text not null default '',
  payer_name text not null check (length(trim(payer_name)) between 2 and 80),
  payer_number text not null default '',
  receipt_path text not null,
  status text not null default 'pending' check (status in ('pending', 'approved', 'rejected')),
  reject_reason text not null default '',
  pro_until timestamptz,
  created_by uuid default auth.uid(),
  created_at timestamptz not null default now(),
  decided_by uuid,
  decided_at timestamptz
);
create index if not exists payment_requests_club_idx on public.payment_requests (club_id, created_at desc);
create index if not exists payment_requests_pending_idx on public.payment_requests (status) where status = 'pending';

alter table public.payment_requests enable row level security;
-- Written only through submit_payment and admin_decide_payment.
drop policy if exists "club reads own payments" on public.payment_requests;
create policy "club reads own payments" on public.payment_requests for select
  using (has_club_role(club_id, array['owner', 'admin', 'treasurer']) or is_platform_admin());

-- The club sends what it paid. The amount comes from the plan, not the app.
create or replace function public.submit_payment(
  p_club uuid, p_period text, p_method text, p_payer_name text, p_payer_number text, p_receipt_path text)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  amount integer;
  rid uuid;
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
  select case when p_period = 'year' then price_year_pkr else price_month_pkr end into amount
    from plans where id = 'pro';
  insert into payment_requests (club_id, period, amount_pkr, method, payer_name, payer_number, receipt_path)
  values (p_club, p_period, coalesce(amount, 0), left(coalesce(p_method, ''), 40), trim(p_payer_name),
          left(trim(coalesce(p_payer_number, '')), 20), p_receipt_path)
  returning id into rid;
  return rid;
end $$;
revoke all on function public.submit_payment(uuid, text, text, text, text, text) from public, anon;
grant execute on function public.submit_payment(uuid, text, text, text, text, text) to authenticated;

-- Approve: Pro from today (or from the end of the current paid period, so a
-- renewal adds on) for one month or one year. Reject: with a reason.
create or replace function public.admin_decide_payment(p_id uuid, p_approve boolean, p_reason text default '')
returns timestamptz language plpgsql security definer set search_path = public as $$
declare
  r payment_requests;
  c clubs;
  base timestamptz;
  until timestamptz;
begin
  if not is_platform_admin(array['owner', 'billing']) then raise exception 'Not allowed'; end if;
  select * into r from payment_requests where id = p_id for update;
  if r.id is null then raise exception 'Payment not found'; end if;
  if r.status <> 'pending' then raise exception 'This payment was already %.', r.status; end if;
  if not p_approve then
    update payment_requests set status = 'rejected', reject_reason = coalesce(p_reason, ''),
           decided_by = auth.uid(), decided_at = now() where id = p_id;
    insert into billing_events (club_id, kind, note)
      values (r.club_id, 'payment_rejected', r.payer_name || ' · ' || coalesce(p_reason, ''));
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
            'Pro ' || case when r.period = 'year' then 'yearly' else 'monthly' end
              || ' · ' || nullif(r.method, '') || ' · ' || r.payer_name);
  return until;
end $$;
revoke all on function public.admin_decide_payment(uuid, boolean, text) from public, anon;
grant execute on function public.admin_decide_payment(uuid, boolean, text) to authenticated;

-- Receipt photos: private bucket, one folder per club.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('payment-receipts', 'payment-receipts', false, 5242880,
        array['image/jpeg', 'image/png', 'image/webp', 'image/heic'])
on conflict (id) do nothing;

drop policy if exists "club uploads receipts" on storage.objects;
create policy "club uploads receipts" on storage.objects for insert to authenticated
  with check (bucket_id = 'payment-receipts'
              and has_club_role(((storage.foldername(name))[1])::uuid, array['owner', 'admin', 'treasurer']));
drop policy if exists "club and admin read receipts" on storage.objects;
create policy "club and admin read receipts" on storage.objects for select to authenticated
  using (bucket_id = 'payment-receipts'
         and (is_platform_admin()
              or has_club_role(((storage.foldername(name))[1])::uuid, array['owner', 'admin', 'treasurer'])));

-- -------------------------------------------------------- admin view
drop function if exists public.admin_clubs();
create or replace function public.admin_clubs()
returns table (
  id uuid, name text, city text, plan text, status text,
  trial_ends_at timestamptz, plan_expires_at timestamptz, created_at timestamptz,
  owner_name text, owner_email text,
  members bigint, transactions bigint, money_in bigint, money_out bigint,
  matches bigint, matches_this_month bigint, tournaments bigint,
  last_activity timestamptz, notes text,
  trial_started_at timestamptz, pending_payments bigint
) language sql stable security definer set search_path = public as $$
  select c.id, c.name, c.city, c.plan, c.status, c.trial_ends_at, c.plan_expires_at, c.created_at,
    (select cm.name from club_members cm where cm.club_id = c.id and cm.role = 'owner' limit 1),
    (select u.email::text from club_members cm join auth.users u on u.id = cm.profile_id
       where cm.club_id = c.id and cm.role = 'owner' limit 1),
    (select count(*) from club_members cm where cm.club_id = c.id and cm.status = 'active'),
    (select count(*) from transactions t where t.club_id = c.id and t.status = 'active'),
    (select coalesce(sum(amount_pkr), 0) from transactions t where t.club_id = c.id and t.status = 'active' and t.direction = 'in'),
    (select coalesce(sum(amount_pkr), 0) from transactions t where t.club_id = c.id and t.status = 'active' and t.direction = 'out'),
    (select count(*) from matches m where m.club_id = c.id),
    (select count(*) from matches m where m.club_id = c.id and m.starts_at >= date_trunc('month', now())),
    (select count(*) from tournaments t where t.club_id = c.id),
    greatest(
      (select max(created_at) from transactions t where t.club_id = c.id),
      (select max(updated_at) from matches m where m.club_id = c.id),
      c.created_at),
    c.notes,
    c.trial_started_at,
    (select count(*) from payment_requests p where p.club_id = c.id and p.status = 'pending')
  from clubs c
  where is_platform_admin()
  order by c.created_at desc;
$$;
revoke all on function public.admin_clubs() from public, anon;
grant execute on function public.admin_clubs() to authenticated;

-- Extending a trial also counts as the club's trial.
create or replace function public.admin_extend_trial(p_club uuid, p_days integer)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not is_platform_admin(array['owner', 'billing', 'support']) then raise exception 'Not allowed'; end if;
  update clubs set trial_ends_at = greatest(coalesce(trial_ends_at, now()), now()) + make_interval(days => p_days),
                   trial_started_at = coalesce(trial_started_at, now())
    where id = p_club;
  insert into billing_events (club_id, kind, note) values (p_club, 'trial_extended', p_days || ' days');
end $$;

-- Moving a club to Free also ends a running trial, so the downgrade is real.
create or replace function public.admin_set_plan(
  p_club uuid, p_plan text, p_expires timestamptz default null, p_note text default '')
returns void language plpgsql security definer set search_path = public as $$
begin
  if not is_platform_admin(array['owner', 'billing']) then raise exception 'Not allowed'; end if;
  if p_plan not in ('free', 'pro') then raise exception 'Unknown plan'; end if;
  update clubs set plan = p_plan, plan_expires_at = case when p_plan = 'pro' then p_expires end,
                   trial_ends_at = case when p_plan = 'free' and trial_ends_at > now() then now() else trial_ends_at end
    where id = p_club;
  insert into billing_events (club_id, kind, note) values (p_club, 'plan_changed', p_plan || ' ' || coalesce(p_note, ''));
end $$;

-- --------------------------------------------------- limits on the server
-- Members: the plan's max_members (re-saving an existing member is fine).
create or replace function public.enforce_member_limit()
returns trigger language plpgsql security definer set search_path = public as $$
declare lim integer;
begin
  if exists (select 1 from club_members where id = new.id) then return new; end if;
  lim := club_limit(new.club_id, 'max_members');
  if lim is not null
     and (select count(*) from club_members where club_id = new.club_id and status = 'active') >= lim then
    raise exception 'Your plan allows up to % members. Upgrade to Pro for more.', lim;
  end if;
  return new;
end $$;

-- Scored matches a month: checked when a match starts (upcoming -> live or
-- completed). A match that already started keeps saving.
create or replace function public.enforce_match_limit()
returns trigger language plpgsql security definer set search_path = public as $$
declare lim integer;
begin
  if new.kind <> 'match' or not new.scored_by_us or new.status = 'upcoming' then return new; end if;
  if exists (select 1 from matches where id = new.id and status in ('live', 'completed')) then return new; end if;
  lim := club_limit(new.club_id, 'max_matches_month');
  if lim is not null and (
       select count(*) from matches m
        where m.club_id = new.club_id and m.id <> new.id and m.kind = 'match' and m.scored_by_us
          and m.status in ('live', 'completed')
          and date_trunc('month', m.starts_at) = date_trunc('month', new.starts_at)) >= lim then
    raise exception 'Your plan allows % scored matches a month. Upgrade to Pro for unlimited matches.', lim;
  end if;
  return new;
end $$;
drop trigger if exists matches_limit on public.matches;
create trigger matches_limit before insert or update on public.matches
  for each row execute function public.enforce_match_limit();

-- Fund goals follow the plan's switch.
drop policy if exists "pro money roles write goals" on public.fund_goals;
create policy "pro money roles write goals" on public.fund_goals for insert
  with check (club_has(club_id, 'fund_goals') and has_club_role(club_id, array['owner', 'admin', 'treasurer']));
drop policy if exists "pro money roles edit goals" on public.fund_goals;
create policy "pro money roles edit goals" on public.fund_goals for update
  using (club_has(club_id, 'fund_goals') and has_club_role(club_id, array['owner', 'admin', 'treasurer']));

-- ------------------------------------------------------------- live
create or replace function public.require_live_stream()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if not club_has(new.club_id, 'live_stream') then
    raise exception 'Live streaming is a Pro feature. Start the free trial or upgrade to Pro.' using errcode = '42501';
  end if;
  return new;
end $$;
drop trigger if exists live_destinations_pro on public.live_destinations;
create trigger live_destinations_pro before insert on public.live_destinations
  for each row execute function public.require_live_stream();
drop trigger if exists live_cameras_pro on public.live_cameras;
create trigger live_cameras_pro before insert on public.live_cameras
  for each row execute function public.require_live_stream();
drop trigger if exists club_live_pro on public.club_live;
create trigger club_live_pro before insert on public.club_live
  for each row execute function public.require_live_stream();

-- A camera link works while the club has Live. A stream already on air is
-- never cut when the plan ends mid-match: it may finish (up to 6 hours).
create or replace function public.camera_usable(c public.live_cameras)
returns boolean
language sql stable
set search_path = public
as $$
  select c.state <> 'ended' and not c.stop_requested
     and (c.end_at is null or c.end_at > now())
     and greatest(c.created_at, coalesce(c.camera_seen_at, c.created_at)) > now() - interval '1 day'
     and (club_has(c.club_id, 'live_stream')
          or (c.live_since is not null and c.live_since > now() - interval '6 hours'));
$$;

create or replace function public.fb_connect_start(p_club_id uuid, p_kind text default 'page')
returns text
language plpgsql security definer
set search_path = public, extensions
as $$
declare
  s text;
begin
  if not has_club_role(p_club_id, array['owner', 'admin']) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  if not club_has(p_club_id, 'live_stream') then
    raise exception 'Live streaming is a Pro feature. Start the free trial or upgrade to Pro.' using errcode = '42501';
  end if;
  if coalesce(p_kind, 'page') not in ('page', 'profile', 'all') then
    raise exception 'bad kind';
  end if;
  delete from fb_private.oauth_states where created_at < now() - interval '1 hour';
  s := encode(gen_random_bytes(24), 'hex');
  insert into fb_private.oauth_states (state, club_id, user_id, kind)
  values (s, p_club_id, auth.uid(), coalesce(p_kind, 'page'));
  return s;
end;
$$;

create or replace function public.fb_stream_url(p_destination_id uuid, p_title text, p_description text)
returns text
language plpgsql security definer
set search_path = public
as $$
declare
  d live_destinations;
  tok text;
  r jsonb;
begin
  select * into d from live_destinations where id = p_destination_id;
  if d.id is null or not has_club_role(d.club_id, array['owner', 'admin', 'scorer']) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  if not club_has(d.club_id, 'live_stream') then
    raise exception 'Live streaming is a Pro feature. Start the free trial or upgrade to Pro.' using errcode = '42501';
  end if;
  select token into tok from fb_private.pages where club_id = d.club_id and page_id = d.fb_page_id;
  if tok is null then
    raise exception 'The Facebook page isn''t connected. Connect it in More › Facebook live.';
  end if;
  r := fb_private.new_live(d.fb_page_id, tok, p_title, p_description);
  if (r->>'status')::int <> 200 or r->'body'->>'secure_stream_url' is null then
    raise exception 'Facebook said: %', fb_private.error_text(r);
  end if;
  return r->'body'->>'secure_stream_url';
end;
$$;
alter function public.fb_stream_url(uuid, text, text) set statement_timeout = '20s';

-- ------------------------------------------------------------ website
create or replace function public.public_site_config()
returns jsonb
language sql stable security definer
set search_path = public
as $$
  select jsonb_build_object(
    'apk_url', s.apk_url,
    'play_url', s.play_url,
    'version', s.app_version,
    'apk_size', s.apk_size,
    'updated_at', s.updated_at,
    'plans', (select coalesce(jsonb_object_agg(p.id, jsonb_build_object(
                'price_month_pkr', p.price_month_pkr,
                'price_year_pkr', p.price_year_pkr,
                'max_members', p.max_members,
                'max_matches_month', p.max_matches_month,
                'max_active_tournaments', p.max_active_tournaments,
                'max_tournament_teams', p.max_tournament_teams,
                'trial_days', p.trial_days,
                'live_stream', p.live_stream,
                'player_stats', p.player_stats,
                'brackets', p.brackets,
                'exports', p.exports,
                'fund_goals', p.fund_goals)), '{}'::jsonb)
              from public.plans p)
  )
  from public.app_settings s
  where s.id = 1;
$$;

notify pgrst, 'reload schema';
