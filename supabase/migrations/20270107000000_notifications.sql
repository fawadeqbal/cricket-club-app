-- Notifications: one inbox per person (the bell on Home), push alerts to
-- their phones, and what each person wants buzzing.
--
--   public.notifications       a row per person per alert; read_at = read
--   public.push_tokens         the phones (Firebase tokens) of each person
--   public.notification_prefs  which kinds buzz the phone, quiet hours
--
-- Rows are made only by the server, from what happens in the club:
--   member joins, payment in, match goes live, result, match reminders
--   (1 hour and a day before), trial / Pro ending, invite rewards, and
--   announcements from the admin panel.
--
-- Each new row is handed to the push-send Edge Function (pg_net), which
-- sends it to the person's phones through Firebase. Until the push address
-- is set (notify_private.set_push), the inbox works and nothing is pushed.

create schema if not exists notify_private;
revoke all on schema notify_private from public, anon, authenticated;

-- ------------------------------------------------------------------ tables
create table if not exists public.notifications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users on delete cascade,
  club_id uuid references public.clubs on delete cascade,
  -- match_reminder, match_live, match_result, payment, member_joined,
  -- trial_ending, pro_ending, pro_expired, pro_reward, invite_used,
  -- announcement
  kind text not null,
  title text not null,
  body text not null default '',
  -- What a tap opens, read by the app: match:<id>, money, entry:<id>,
  -- member:<id>, pro, invite, url:<https link>. Empty: just the inbox.
  link text not null default '',
  data jsonb not null default '{}',
  read_at timestamptz,
  pushed_at timestamptz,
  created_at timestamptz not null default now()
);
create index if not exists notifications_user_idx on public.notifications (user_id, created_at desc);
create index if not exists notifications_unread_idx on public.notifications (user_id) where read_at is null;

create table if not exists public.push_tokens (
  token text primary key,
  user_id uuid not null references auth.users on delete cascade,
  platform text not null default 'android',
  device text not null default '',
  updated_at timestamptz not null default now()
);
create index if not exists push_tokens_user_idx on public.push_tokens (user_id);

create table if not exists public.notification_prefs (
  user_id uuid primary key references auth.users on delete cascade default auth.uid(),
  -- Groups that should not buzz: reminders, live, money, club, pro, news.
  -- They still show in the inbox.
  muted text[] not null default '{}',
  quiet boolean not null default true,
  quiet_from smallint not null default 23 check (quiet_from between 0 and 23),
  quiet_to smallint not null default 7 check (quiet_to between 0 and 23),
  updated_at timestamptz not null default now()
);

-- Keys of alerts already made, so a reminder or result goes out once.
create table if not exists notify_private.sent (
  key text primary key,
  at timestamptz not null default now()
);

-- Where new rows are pushed from: the push-send function and its secret.
create table if not exists notify_private.config (
  id integer primary key default 1 check (id = 1),
  push_url text not null default '',
  push_secret text not null default ''
);
insert into notify_private.config (id) values (1) on conflict do nothing;

-- -------------------------------------------------------------------- RLS
alter table public.notifications enable row level security;
alter table public.push_tokens enable row level security;
alter table public.notification_prefs enable row level security;

drop policy if exists "own notifications" on public.notifications;
create policy "own notifications" on public.notifications for select using (user_id = auth.uid());
drop policy if exists "mark own read" on public.notifications;
create policy "mark own read" on public.notifications for update
  using (user_id = auth.uid()) with check (user_id = auth.uid());
drop policy if exists "delete own" on public.notifications;
create policy "delete own" on public.notifications for delete using (user_id = auth.uid());

revoke insert, update on public.notifications from anon, authenticated;
grant select, delete on public.notifications to authenticated;
grant update (read_at) on public.notifications to authenticated;

drop policy if exists "own tokens" on public.push_tokens;
create policy "own tokens" on public.push_tokens for select using (user_id = auth.uid());
revoke insert, update, delete on public.push_tokens from anon, authenticated;

drop policy if exists "own prefs" on public.notification_prefs;
create policy "own prefs" on public.notification_prefs for all
  using (user_id = auth.uid()) with check (user_id = auth.uid());
grant select, insert, update on public.notification_prefs to authenticated;

-- The bell's count updates as rows arrive.
do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (select 1 from pg_publication_tables
                     where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'notifications') then
    alter publication supabase_realtime add table public.notifications;
  end if;
end $$;

-- ------------------------------------------------------------- the core
-- One alert for one person, in their language. [key] makes it once only.
create or replace function notify_private.send(
  p_user uuid, p_club uuid, p_kind text,
  p_title text, p_body text, p_title_ur text, p_body_ur text,
  p_link text default '', p_data jsonb default '{}', p_key text default null)
returns boolean language plpgsql security definer set search_path = public as $$
declare
  ur boolean;
begin
  if p_user is null then return false; end if;
  if p_key is not null then
    insert into notify_private.sent (key) values (p_key || ':' || p_user) on conflict do nothing;
    if not found then return false; end if;
  end if;
  select language = 'ur' into ur from profiles where id = p_user;
  insert into notifications (user_id, club_id, kind, title, body, link, data)
  values (p_user, p_club, p_kind,
          case when coalesce(ur, false) and coalesce(p_title_ur, '') <> '' then p_title_ur else p_title end,
          case when coalesce(ur, false) and coalesce(p_body_ur, '') <> '' then p_body_ur else coalesce(p_body, '') end,
          coalesce(p_link, ''), coalesce(p_data, '{}'));
  return true;
end $$;

-- The same alert for everyone in a club (active members with an account),
-- or only those with one of [p_roles]. [p_except] is who did it.
create or replace function notify_private.club(
  p_club uuid, p_kind text,
  p_title text, p_body text, p_title_ur text, p_body_ur text,
  p_link text default '', p_roles text[] default null, p_except uuid default null,
  p_key text default null, p_data jsonb default '{}')
returns integer language plpgsql security definer set search_path = public as $$
declare
  u uuid;
  n integer := 0;
begin
  for u in
    select distinct profile_id from club_members
     where club_id = p_club and profile_id is not null and status = 'active'
       and (p_roles is null or role = any(p_roles))
       and profile_id is distinct from p_except
  loop
    if notify_private.send(u, p_club, p_kind, p_title, p_body, p_title_ur, p_body_ur, p_link, p_data, p_key) then
      n := n + 1;
    end if;
  end loop;
  return n;
end $$;

-- For other server code (e.g. invite rewards) that wants to tell a club.
create or replace function public.notify_club(
  p_club uuid, p_kind text, p_title text, p_body text,
  p_title_ur text default null, p_body_ur text default null,
  p_link text default '', p_roles text[] default null, p_key text default null)
returns integer language sql security definer set search_path = public as $$
  select notify_private.club(p_club, p_kind, p_title, p_body, p_title_ur, p_body_ur, p_link, p_roles, null, p_key);
$$;
revoke all on function public.notify_club(uuid, text, text, text, text, text, text, text[], text) from public, anon, authenticated;

create or replace function notify_private.rs(n integer)
returns text language sql immutable as $$ select 'Rs ' || to_char(n, 'FM999,999,999'); $$;

create or replace function notify_private.pk_time(t timestamptz)
returns text language sql stable as $$
  -- Marked left-to-right so it reads "3:00 PM" inside Urdu text too.
  select chr(8206) || ltrim(to_char(t at time zone 'Asia/Karachi', 'HH12:MI AM'), '0') || chr(8206);
$$;

-- ------------------------------------------------------------------ push
-- Set once, after deploying the push-send function:
--   select notify_private.set_push('https://<ref>.supabase.co/functions/v1/push-send');
-- It makes a new secret each time; push-send checks it with push_secret_ok().
create or replace function notify_private.set_push(p_url text)
returns void language sql security definer as $$
  update notify_private.config
     set push_url = coalesce(p_url, ''),
         push_secret = replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '')
   where id = 1;
$$;

-- For push-send (service role only): is this the secret the database sent?
create or replace function public.push_secret_ok(p_secret text)
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce(p_secret, '') <> '' and p_secret = push_secret from notify_private.config where id = 1;
$$;
revoke all on function public.push_secret_ok(text) from public, anon, authenticated;
do $$
begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.push_secret_ok(text) to service_role;
  end if;
end $$;

-- New rows go to push-send in batches; the function does the rest
-- (settings, quiet hours, every phone of the person).
create or replace function notify_private.after_insert()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  c notify_private.config;
  ids uuid[];
begin
  select * into c from notify_private.config where id = 1;
  if c.push_url is null or c.push_url = '' or to_regnamespace('net') is null then
    return null;
  end if;
  for ids in
    select array_agg(id) from (select id, (row_number() over () - 1) / 200 as chunk from new_rows) x group by chunk
  loop
    perform net.http_post(
      url := c.push_url,
      body := jsonb_build_object('ids', to_jsonb(ids)),
      headers := jsonb_build_object('Content-Type', 'application/json', 'x-push-secret', c.push_secret),
      timeout_milliseconds := 10000);
  end loop;
  return null;
exception when others then
  -- A push problem never stops the alert itself.
  return null;
end $$;

drop trigger if exists notifications_push on public.notifications;
create trigger notifications_push after insert on public.notifications
  referencing new table as new_rows for each statement execute function notify_private.after_insert();

do $$
begin
  if exists (select 1 from pg_available_extensions where name = 'pg_net') then
    create extension if not exists pg_net;
  end if;
end $$;

-- ------------------------------------------------------- app functions
-- The phone's Firebase token, after sign-in. A token moves with whoever
-- signed in last on that phone.
create or replace function public.register_push_token(p_token text, p_device text default '')
returns void language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null or coalesce(p_token, '') = '' then return; end if;
  insert into push_tokens (token, user_id, device, updated_at)
  values (p_token, auth.uid(), left(coalesce(p_device, ''), 80), now())
  on conflict (token) do update set user_id = auth.uid(), device = excluded.device, updated_at = now();
end $$;

-- On sign-out, so the next person on the phone doesn't get these alerts.
create or replace function public.unregister_push_token(p_token text)
returns void language sql security definer set search_path = public as $$
  delete from push_tokens where token = p_token and user_id = auth.uid();
$$;

create or replace function public.mark_notifications_read(p_ids uuid[] default null)
returns integer language plpgsql security definer set search_path = public as $$
declare n integer;
begin
  update notifications set read_at = now()
   where user_id = auth.uid() and read_at is null and (p_ids is null or id = any(p_ids));
  get diagnostics n = row_count;
  return n;
end $$;

revoke all on function public.register_push_token(text, text), public.unregister_push_token(text),
  public.mark_notifications_read(uuid[]) from public, anon;
grant execute on function public.register_push_token(text, text), public.unregister_push_token(text),
  public.mark_notifications_read(uuid[]) to authenticated;

-- --------------------------------------------------------------- events
-- Someone joins the club (or claims their member row): owners and admins.
create or replace function notify_private.on_member()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  club_name text;
begin
  if new.profile_id is null or new.status <> 'active' then return new; end if;
  if tg_op = 'UPDATE' and old.profile_id is not distinct from new.profile_id then return new; end if;
  select name into club_name from clubs where id = new.club_id;
  perform notify_private.club(new.club_id, 'member_joined',
    new.name || ' joined ' || club_name, 'Tap to see the members.',
    new.name || ' نے ' || club_name || ' جوائن کر لیا', 'ممبرز دیکھنے کے لیے ٹیپ کریں۔',
    'member:' || new.id, array['owner', 'admin'], new.profile_id, 'join:' || new.id);
  return new;
end $$;
drop trigger if exists club_members_notify on public.club_members;
create trigger club_members_notify after insert or update of profile_id on public.club_members
  for each row execute function notify_private.on_member();

-- Money in: owners, admins and treasurers (not whoever entered it), and
-- the member who paid, when they have an account.
create or replace function notify_private.on_transaction()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  payer uuid;
  who text;
begin
  if new.direction <> 'in' or new.status <> 'active' or new.date < current_date - 7 then return new; end if;
  who := coalesce(nullif(new.party_name, ''), 'Someone');
  perform notify_private.club(new.club_id, 'payment',
    who || ' paid ' || notify_private.rs(new.amount_pkr), new.category,
    who || ' نے ' || notify_private.rs(new.amount_pkr) || ' جمع کروائے', new.category,
    'entry:' || new.id, array['owner', 'admin', 'treasurer'], new.created_by, 'tx:' || new.id);
  if new.member_id is not null then
    select profile_id into payer from club_members where id = new.member_id;
    if payer is not null and payer is distinct from new.created_by then
      perform notify_private.send(payer, new.club_id, 'payment',
        'Your payment of ' || notify_private.rs(new.amount_pkr) || ' is recorded', new.category,
        'آپ کی ' || notify_private.rs(new.amount_pkr) || ' کی ادائیگی درج ہو گئی', new.category,
        'entry:' || new.id, '{}', 'tx:' || new.id);
    end if;
  end if;
  return new;
end $$;
drop trigger if exists transactions_notify on public.transactions;
create trigger transactions_notify after insert on public.transactions
  for each row execute function notify_private.on_transaction();

-- A match goes live, and its result: the whole club (not the scorer).
create or replace function notify_private.on_match()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  vs text := new.team_a || ' vs ' || new.team_b;
begin
  if new.starts_at < now() - interval '2 days' then return new; end if;
  if new.status = 'live' and new.scored_by_us
     and (tg_op = 'INSERT' or old.status is distinct from 'live') then
    perform notify_private.club(new.club_id, 'match_live',
      vs || ' is live', 'Follow it ball by ball.',
      vs || ' لائیو ہے', 'ہر گیند کا اسکور دیکھیں۔',
      'match:' || new.id, null, new.scorer_id, 'live:' || new.id);
  end if;
  if new.status = 'completed' and coalesce(new.result, '') <> ''
     and (tg_op = 'INSERT' or old.status is distinct from 'completed' or coalesce(old.result, '') = '') then
    perform notify_private.club(new.club_id, 'match_result',
      new.result, vs || ' · tap for the scorecard',
      new.result, vs || ' · اسکور کارڈ کے لیے ٹیپ کریں',
      'match:' || new.id, null, new.scorer_id, 'result:' || new.id);
  end if;
  return new;
end $$;
drop trigger if exists matches_notify on public.matches;
create trigger matches_notify after insert or update of status, result on public.matches
  for each row execute function notify_private.on_match();

-- An invite reward lands: the club that invited.
create or replace function notify_private.on_reward()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  friend text;
begin
  select name into friend from clubs where id = new.referred_club_id;
  perform notify_private.club(new.referrer_club_id, 'pro_reward',
    new.days || ' free days of Pro added',
    coalesce(friend, 'A club') || ' joined Pro with your invite code.',
    new.days || ' دن کا مفت Pro شامل',
    coalesce(friend, 'ایک کلب') || ' نے آپ کے انوائٹ کوڈ سے Pro لیا۔',
    'invite', array['owner', 'admin', 'treasurer'], null, 'reward:' || new.referred_club_id);
  return new;
end $$;
do $$
begin
  if to_regclass('public.referral_rewards') is not null then
    drop trigger if exists referral_rewards_notify on public.referral_rewards;
    create trigger referral_rewards_notify after insert on public.referral_rewards
      for each row execute function notify_private.on_reward();
  end if;
end $$;

-- A new club signs up with this club's invite code: the inviting club
-- hears now, and again when the reward lands (on_reward).
create or replace function notify_private.on_referred()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.referred_by is null or old.referred_by is not null then return new; end if;
  perform notify_private.club(new.referred_by, 'invite_used',
    new.name || ' used your invite code',
    'You get free days of Pro when they pay for Pro.',
    new.name || ' نے آپ کا انوائٹ کوڈ استعمال کیا',
    'جب وہ Pro لیں گے تو آپ کو مفت Pro دن ملیں گے۔',
    'invite', array['owner', 'admin', 'treasurer'], null, 'referred:' || new.id);
  return new;
end $$;
do $$
begin
  if exists (select 1 from information_schema.columns
             where table_schema = 'public' and table_name = 'clubs' and column_name = 'referred_by') then
    drop trigger if exists clubs_referred_notify on public.clubs;
    create trigger clubs_referred_notify after update of referred_by on public.clubs
      for each row execute function notify_private.on_referred();
  end if;
end $$;

-- An announcement is published in the admin panel: everyone it's for.
create or replace function notify_private.on_announcement()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  u uuid;
begin
  if not new.published or (tg_op = 'UPDATE' and old.published) then return new; end if;
  for u in
    select distinct m.profile_id from club_members m
     where m.profile_id is not null and m.status = 'active'
       and (new.audience = 'all' or club_plan(m.club_id) = new.audience)
  loop
    perform notify_private.send(u, null, 'announcement', new.title, new.body, null, null,
      'news:' || new.id, '{}', 'ann:' || new.id);
  end loop;
  return new;
end $$;
drop trigger if exists announcements_notify on public.announcements;
create trigger announcements_notify after insert or update of published on public.announcements
  for each row execute function notify_private.on_announcement();

-- ------------------------------------------------------ scheduled alerts
-- Every 5 minutes: matches a day away and an hour away; once a day, in the
-- morning in Pakistan: trials and Pro ending.
create or replace function notify_private.sweep()
returns integer language plpgsql security definer set search_path = public as $$
declare
  m record;
  c record;
  n integer := 0;
  vs text;
  hour_pk integer := extract(hour from now() at time zone 'Asia/Karachi');
  left_days integer;
begin
  for m in
    select * from matches
     where status = 'upcoming'
       and coalesce(details ->> 'no_date', '') <> '1'
       and starts_at between now() + interval '30 minutes' and now() + interval '25 hours'
  loop
    vs := m.team_a || ' vs ' || m.team_b;
    if m.starts_at <= now() + interval '65 minutes' then
      n := n + notify_private.club(m.club_id, 'match_reminder',
        vs || ' starts in 1 hour',
        notify_private.pk_time(m.starts_at) || case when m.venue <> '' then ' at ' || m.venue else '' end,
        vs || ' ایک گھنٹے میں شروع',
        notify_private.pk_time(m.starts_at) || case when m.venue <> '' then ' · ' || m.venue else '' end,
        'match:' || m.id, null, null, 'rem1:' || m.id || ':' || extract(epoch from m.starts_at)::bigint);
    elsif m.starts_at >= now() + interval '23 hours' then
      n := n + notify_private.club(m.club_id, 'match_reminder',
        vs || ' tomorrow at ' || notify_private.pk_time(m.starts_at),
        'Are you playing? Tap to say yes or no.',
        vs || ' کل ' || notify_private.pk_time(m.starts_at) || ' بجے',
        'کیا آپ کھیل رہے ہیں؟ ہاں یا نہ کے لیے ٹیپ کریں۔',
        'match:' || m.id, null, null, 'rem24:' || m.id || ':' || extract(epoch from m.starts_at)::bigint);
    end if;
  end loop;

  if hour_pk between 9 and 20 then
    for c in select * from clubs loop
      if c.plan = 'pro' and c.plan_expires_at is not null then
        left_days := (c.plan_expires_at at time zone 'Asia/Karachi')::date - (now() at time zone 'Asia/Karachi')::date;
        if left_days in (7, 1) then
          n := n + notify_private.club(c.id, 'pro_ending',
            case when left_days = 1 then 'Pro ends tomorrow' else 'Pro ends in 7 days' end,
            'Renew now and keep every day you have left.',
            case when left_days = 1 then 'Pro کل ختم ہو رہا ہے' else 'Pro سات دن میں ختم ہو رہا ہے' end,
            'ابھی تجدید کریں، باقی دن ضائع نہیں ہوں گے۔',
            'pro', array['owner', 'admin', 'treasurer'], null,
            'proend' || left_days || ':' || c.id || ':' || c.plan_expires_at::date);
        elsif c.plan_expires_at < now() and c.plan_expires_at > now() - interval '2 days' then
          n := n + notify_private.club(c.id, 'pro_expired',
            'Pro has ended', 'Your data is safe. Renew to turn Pro features back on.',
            'Pro ختم ہو گیا', 'آپ کا ڈیٹا محفوظ ہے۔ Pro دوبارہ چلانے کے لیے تجدید کریں۔',
            'pro', array['owner', 'admin', 'treasurer'], null, 'proexp:' || c.id || ':' || c.plan_expires_at::date);
        end if;
      elsif c.trial_started_at is not null and c.trial_ends_at is not null
            and not (c.plan = 'pro' and (c.plan_expires_at is null or c.plan_expires_at > now())) then
        left_days := (c.trial_ends_at at time zone 'Asia/Karachi')::date - (now() at time zone 'Asia/Karachi')::date;
        if left_days = 2 then
          n := n + notify_private.club(c.id, 'trial_ending',
            'Your Pro trial ends in 2 days', 'Keep live streaming, reports and stats.',
            'آپ کا Pro ٹرائل دو دن میں ختم', 'لائیو اسٹریمنگ، رپورٹس اور اعدادوشمار جاری رکھیں۔',
            'pro', array['owner', 'admin', 'treasurer'], null, 'trial2:' || c.id || ':' || c.trial_ends_at::date);
        end if;
      end if;
    end loop;
  end if;

  delete from notify_private.sent where at < now() - interval '120 days';
  return n;
end $$;

revoke all on function notify_private.sweep() from public;

do $$
begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    create extension if not exists pg_cron with schema pg_catalog;
    perform cron.schedule('notify-sweep', '*/5 * * * *', 'select notify_private.sweep()');
  end if;
end $$;
