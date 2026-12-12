-- Support tickets: people ask for help from the app (More → Help and
-- support) or from the website's Contact us form, and the admin panel
-- (Support) answers them. Each ticket is a conversation with files both ways.
--
-- Life of a ticket:
--
--   open ──► in_progress ──► waiting_on_user ──► resolved ──► closed
--     ▲                              │               │
--     └──────── the person replies ──┴───────────────┘
--
-- * open: new, or the person wrote again. Needs an answer.
-- * in_progress: an admin is on it.
-- * waiting_on_user: an admin answered or asked something. An admin's reply
--   moves an open or in-progress ticket here unless they pick another state.
-- * resolved: an admin says it's sorted. The person can reply to reopen it;
--   otherwise it closes by itself after 7 days.
-- * closed: done. The person can close their own ticket at any time. Only
--   an admin can reopen a closed one; the person opens a new ticket instead.
--   A ticket left waiting on the person for 14 days closes by itself.
--
-- Who sees what:
-- * App tickets belong to the signed-in person who opened them. They read
--   them with support_my_tickets() / support_ticket(), and RLS lets them
--   read their own rows and nobody else's.
-- * Website tickets have no account. The form returns a private link token
--   (only its sha256 is stored) and support_web_* take that token.
-- * Platform admins read and answer every ticket through admin_support_*.
--
-- Files: private bucket support-files, one folder per ticket,
-- t/<file_key>/<name>, where file_key is a random id only the ticket's
-- readers are given. Uploads go there first; a message then lists them, and
-- the server checks each one is really in that ticket's folder.

create schema if not exists support_private;
revoke all on schema support_private from public, anon, authenticated;

-- ------------------------------------------------------------- tables
create table if not exists public.support_tickets (
  id uuid primary key default gen_random_uuid(),
  number bigint generated always as identity unique,
  -- Who opened it from the app. Null for the website form.
  user_id uuid references auth.users on delete set null,
  club_id uuid references public.clubs on delete set null,
  source text not null default 'app' check (source in ('app', 'website')),
  name text not null default '',
  email text not null default '',
  phone text not null default '',
  subject text not null check (length(subject) between 1 and 140),
  category text not null default 'general'
    check (category in ('general', 'account', 'billing', 'scoring', 'live', 'bug', 'other')),
  status text not null default 'open'
    check (status in ('open', 'in_progress', 'waiting_on_user', 'resolved', 'closed')),
  priority text not null default 'normal' check (priority in ('low', 'normal', 'high', 'urgent')),
  -- Website tickets: sha256 of the visitor's private link token, and of
  -- their IP address (only to slow down floods).
  web_token_hash text unique,
  origin_hash text,
  file_key uuid not null default gen_random_uuid() unique,
  last_message_at timestamptz not null default now(),
  last_from text not null default 'user' check (last_from in ('user', 'admin')),
  -- Messages the other side hasn't read yet.
  user_unread integer not null default 0,
  admin_unread integer not null default 0,
  resolved_at timestamptz,
  closed_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists support_tickets_user_idx on public.support_tickets (user_id, last_message_at desc);
create index if not exists support_tickets_status_idx on public.support_tickets (status, last_message_at desc);
create index if not exists support_tickets_origin_idx on public.support_tickets (origin_hash, created_at);
create index if not exists support_tickets_email_idx on public.support_tickets (lower(email), created_at);

create table if not exists public.support_messages (
  id uuid primary key default gen_random_uuid(),
  ticket_id uuid not null references public.support_tickets on delete cascade,
  author_id uuid references auth.users on delete set null,
  from_admin boolean not null default false,
  -- message: words and files. event: a change of state; body is the new
  -- status (open, in_progress, waiting_on_user, resolved, closed).
  kind text not null default 'message' check (kind in ('message', 'event')),
  body text not null default '' check (length(body) <= 5000),
  -- [{path, name, size, type}], checked against storage.
  files jsonb not null default '[]' check (jsonb_typeof(files) = 'array'),
  created_at timestamptz not null default now()
);
create index if not exists support_messages_ticket_idx on public.support_messages (ticket_id, created_at);

alter table public.support_tickets enable row level security;
alter table public.support_messages enable row level security;
revoke all on public.support_tickets, public.support_messages from anon, authenticated;
grant select on public.support_tickets, public.support_messages to authenticated;

drop policy if exists "own tickets and admins" on public.support_tickets;
create policy "own tickets and admins" on public.support_tickets for select to authenticated
  using (user_id = auth.uid() or is_platform_admin());
drop policy if exists "messages of readable tickets" on public.support_messages;
create policy "messages of readable tickets" on public.support_messages for select to authenticated
  using (exists (select 1 from support_tickets t where t.id = ticket_id
                 and (t.user_id = auth.uid() or is_platform_admin())));

-- -------------------------------------------------------------- files
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('support-files', 'support-files', false, 10485760,
        array['image/jpeg', 'image/png', 'image/webp', 'image/heic', 'image/gif',
              'application/pdf', 'text/plain', 'video/mp4'])
on conflict (id) do update set file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types, public = false;

-- May the caller read (or add to) the files of the ticket with this key?
-- Admins: every ticket. App tickets: their owner. Website tickets: whoever
-- has the key, which only the private link hands out.
create or replace function public.support_files_ok(p_key text, p_write boolean default false)
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce(p_key ~ '^[0-9a-f-]{36}$', false) and exists (
    select 1 from support_tickets t
     where t.file_key::text = p_key
       and (not p_write or t.status <> 'closed')
       and (is_platform_admin()
            or (t.user_id is not null and t.user_id = auth.uid())
            or (t.user_id is null and t.web_token_hash is not null)));
$$;
revoke all on function public.support_files_ok(text, boolean) from public;
grant execute on function public.support_files_ok(text, boolean) to anon, authenticated;

drop policy if exists "support files read" on storage.objects;
create policy "support files read" on storage.objects for select to anon, authenticated
  using (bucket_id = 'support-files' and (storage.foldername(name))[1] = 't'
         and support_files_ok((storage.foldername(name))[2], false));
drop policy if exists "support files upload" on storage.objects;
create policy "support files upload" on storage.objects for insert to anon, authenticated
  with check (bucket_id = 'support-files' and (storage.foldername(name))[1] = 't'
              and array_length(storage.foldername(name), 1) = 2
              and support_files_ok((storage.foldername(name))[2], true));

-- ------------------------------------------------------------ helpers
-- The files a message lists, as stored: each must be in the ticket's folder.
create or replace function support_private.files(t public.support_tickets, p_files jsonb)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  out jsonb := '[]';
  f jsonb;
  p text;
  o storage.objects;
  prefix text := 't/' || t.file_key || '/';
begin
  if p_files is null or jsonb_typeof(p_files) <> 'array' then return '[]'; end if;
  if jsonb_array_length(p_files) > 5 then
    raise exception 'Up to 5 files in one message' using errcode = '22023';
  end if;
  for f in select value from jsonb_array_elements(p_files) loop
    p := case jsonb_typeof(f) when 'string' then f #>> '{}' else f->>'path' end;
    select * into o from storage.objects where bucket_id = 'support-files' and name = p;
    if o.id is null or left(o.name, length(prefix)) <> prefix then
      raise exception 'File not found' using errcode = '22023';
    end if;
    out := out || jsonb_build_array(jsonb_build_object(
      'path', o.name,
      'name', left(coalesce(nullif(case when jsonb_typeof(f) = 'object' then f->>'name' end, ''),
                            regexp_replace(o.name, '^.*/', '')), 120),
      'size', coalesce((o.metadata->>'size')::bigint, 0),
      'type', coalesce(o.metadata->>'mimetype', '')));
  end loop;
  return out;
end $$;

-- Adds a message and keeps the ticket's counters right.
create or replace function support_private.post(
  t public.support_tickets, p_author uuid, p_admin boolean, p_kind text, p_body text, p_files jsonb default '[]')
returns uuid language plpgsql security definer set search_path = public as $$
declare
  mid uuid;
begin
  -- clock_timestamp: a reply and the change of state it causes keep their order.
  insert into support_messages (ticket_id, author_id, from_admin, kind, body, files, created_at)
  values (t.id, p_author, p_admin, p_kind, coalesce(p_body, ''), coalesce(p_files, '[]'), clock_timestamp())
  returning id into mid;
  if p_kind = 'message' then
    update support_tickets set
      last_message_at = now(), updated_at = now(),
      last_from = case when p_admin then 'admin' else 'user' end,
      user_unread = case when p_admin then user_unread + 1 else 0 end,
      admin_unread = case when p_admin then 0 else admin_unread + 1 end
    where id = t.id;
  else
    update support_tickets set updated_at = now() where id = t.id;
  end if;
  return mid;
end $$;

-- Moves a ticket along its life (see the top of this file).
create or replace function support_private.move(t public.support_tickets, p_to text, p_admin boolean, p_by uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  ok boolean;
begin
  if p_to = t.status then return; end if;
  ok := case t.status
    when 'open' then p_to in ('in_progress', 'waiting_on_user', 'resolved', 'closed')
    when 'in_progress' then p_to in ('open', 'waiting_on_user', 'resolved', 'closed')
    when 'waiting_on_user' then p_to in ('open', 'in_progress', 'resolved', 'closed')
    when 'resolved' then p_to in ('open', 'closed')
    when 'closed' then p_to = 'open' and p_admin
    else false end;
  if not coalesce(ok, false) then
    raise exception 'A % ticket can''t be moved to %', replace(t.status, '_', ' '), replace(coalesce(p_to, '?'), '_', ' ')
      using errcode = '22023';
  end if;
  update support_tickets set
    status = p_to, updated_at = now(),
    resolved_at = case when p_to = 'resolved' then now() when p_to = 'open' then null else resolved_at end,
    closed_at = case when p_to = 'closed' then now() when p_to = 'open' then null else closed_at end
  where id = t.id;
  perform support_private.post(t, p_by, p_admin, 'event', p_to);
end $$;

-- The whole conversation, as the app, the website and the panel show it.
create or replace function support_private.thread(p_id uuid, p_admin boolean)
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'id', t.id, 'number', t.number, 'subject', t.subject, 'category', t.category,
    'status', t.status, 'priority', t.priority, 'source', t.source,
    'name', t.name, 'email', t.email, 'phone', t.phone,
    'clubId', t.club_id, 'clubName', (select c.name from clubs c where c.id = t.club_id),
    'userId', case when p_admin then t.user_id end,
    'fileKey', t.file_key,
    'createdAt', t.created_at, 'updatedAt', t.updated_at, 'lastMessageAt', t.last_message_at,
    'resolvedAt', t.resolved_at, 'closedAt', t.closed_at,
    'messages', coalesce((
      select jsonb_agg(jsonb_build_object(
          'id', m.id, 'fromAdmin', m.from_admin, 'kind', m.kind, 'body', m.body, 'files', m.files,
          'at', m.created_at,
          'author', case
            when m.from_admin and not p_admin then 'Club Manager support'
            when m.from_admin then coalesce(nullif(p.name, ''), nullif(split_part(u.email::text, '@', 1), ''), 'Support')
            else coalesce(nullif(t.name, ''), 'Customer') end)
        order by m.created_at, m.id)
      from support_messages m
      left join profiles p on p.id = m.author_id
      left join auth.users u on u.id = m.author_id
      where m.ticket_id = t.id), '[]'::jsonb))
  from support_tickets t where t.id = p_id;
$$;

-- Tell the support admins (owner and support roles) on their phones.
create or replace function support_private.tell_admins(t public.support_tickets, p_title text, p_body text, p_key text)
returns void language plpgsql security definer set search_path = public as $$
declare
  a uuid;
begin
  for a in select user_id from platform_admins where role in ('owner', 'support') loop
    perform notify_private.send(a, null, 'support_ticket', p_title, left(coalesce(p_body, ''), 140), null, null,
      'url:https://cricket.fawadiqbal.dev/admin/support/?id=' || t.id, jsonb_build_object('ticket', t.id), p_key);
  end loop;
exception when others then
  raise warning 'support alert: %', sqlerrm;
end $$;

-- Tell the person who opened an app ticket.
create or replace function support_private.tell_user(t public.support_tickets, p_resolved boolean, p_body text, p_key text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if t.user_id is null then return; end if;
  if p_resolved then
    perform notify_private.send(t.user_id, t.club_id, 'support_resolved',
      'Ticket #' || t.number || ' is resolved', 'Reply if you still need help.',
      'ٹکٹ #' || t.number || ' حل ہو گیا', 'اگر مزید مدد چاہیے تو جواب دیں۔',
      'support:' || t.id, jsonb_build_object('ticket', t.id), p_key);
  else
    perform notify_private.send(t.user_id, t.club_id, 'support_reply',
      'Reply on ticket #' || t.number, left(coalesce(nullif(p_body, ''), 'A file was shared with you.'), 140),
      'ٹکٹ #' || t.number || ' پر جواب', left(coalesce(nullif(p_body, ''), 'آپ کو ایک فائل بھیجی گئی ہے۔'), 140),
      'support:' || t.id, jsonb_build_object('ticket', t.id), p_key);
  end if;
exception when others then
  raise warning 'support alert: %', sqlerrm;
end $$;

create or replace function support_private.clean(p text, n integer)
returns text language sql immutable as $$
  select left(btrim(regexp_replace(coalesce(p, ''), '[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]', '', 'g')), n);
$$;

create or replace function support_private.token_hash(p_token text)
returns text language sql immutable as $$
  select encode(sha256(convert_to(coalesce(p_token, ''), 'UTF8')), 'hex');
$$;

create or replace function support_private.web_ticket(p_token text)
returns public.support_tickets language sql stable security definer set search_path = public as $$
  select * from support_tickets
   where p_token ~ '^[0-9a-f]{64}$' and web_token_hash = support_private.token_hash(p_token);
$$;

-- A person's reply: reopens a ticket that was waiting on them or resolved.
create or replace function support_private.user_reply(t public.support_tickets, p_author uuid, p_body text, p_files jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  body text := support_private.clean(p_body, 5000);
  fl jsonb;
  mid uuid;
begin
  if t.id is null then raise exception 'Ticket not found' using errcode = 'P0002'; end if;
  if t.status = 'closed' then
    raise exception 'This ticket is closed. Open a new one if you still need help.' using errcode = '22023';
  end if;
  fl := support_private.files(t, p_files);
  if body = '' and jsonb_array_length(fl) = 0 then
    raise exception 'Write a message or add a file' using errcode = '22023';
  end if;
  if (select count(*) from support_messages where ticket_id = t.id and not from_admin
        and created_at > now() - interval '1 hour') >= 30 then
    raise exception 'Too many messages. Try again in a while.' using errcode = '54000';
  end if;
  mid := support_private.post(t, p_author, false, 'message', body, fl);
  if t.status in ('waiting_on_user', 'resolved') then
    perform support_private.move(t, 'open', false, p_author);
  end if;
  perform support_private.tell_admins(t, 'Ticket #' || t.number || ': ' || t.subject,
    coalesce(nullif(t.name, ''), 'Customer') || ': ' || coalesce(nullif(body, ''), 'sent a file'), 'support:' || mid);
  return mid;
end $$;

-- Files added to the person's own message right after sending it (the first
-- message of a new ticket can only get its files after the ticket exists).
create or replace function support_private.attach(t public.support_tickets, p_message uuid, p_files jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare
  m support_messages;
  fl jsonb;
begin
  select * into m from support_messages where id = p_message and ticket_id = t.id;
  if m.id is null or m.from_admin or m.kind <> 'message' or m.created_at < now() - interval '30 minutes' then
    raise exception 'Message not found' using errcode = 'P0002';
  end if;
  fl := support_private.files(t, p_files);
  if jsonb_array_length(m.files) + jsonb_array_length(fl) > 5 then
    raise exception 'Up to 5 files in one message' using errcode = '22023';
  end if;
  update support_messages set files = m.files || fl where id = m.id;
end $$;

-- ------------------------------------------------------------ the app
create or replace function public.support_open(
  p_subject text, p_body text, p_category text default 'general', p_club uuid default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  me uuid := auth.uid();
  t support_tickets;
  mid uuid;
  subj text := support_private.clean(p_subject, 140);
  body text := support_private.clean(p_body, 5000);
begin
  if me is null then raise exception 'Sign in first' using errcode = '42501'; end if;
  if subj = '' or body = '' then raise exception 'Write a subject and a message' using errcode = '22023'; end if;
  if (select count(*) from support_tickets where user_id = me and created_at > now() - interval '1 hour') >= 5 then
    raise exception 'Too many tickets. Try again in a while.' using errcode = '54000';
  end if;
  insert into support_tickets (user_id, club_id, source, name, email, phone, subject, category)
  select me,
    case when p_club is not null and exists (select 1 from club_members where club_id = p_club and profile_id = me)
         then p_club end,
    'app',
    coalesce(nullif(p.name, ''), nullif(u.raw_user_meta_data->>'name', ''), nullif(u.raw_user_meta_data->>'full_name', ''),
             split_part(coalesce(u.email::text, ''), '@', 1)),
    coalesce(u.email::text, ''),
    coalesce(nullif(p.phone, ''), u.phone::text, ''),
    subj,
    case when p_category in ('general', 'account', 'billing', 'scoring', 'live', 'bug', 'other') then p_category else 'general' end
  from auth.users u left join profiles p on p.id = u.id
  where u.id = me
  returning * into t;
  mid := support_private.post(t, me, false, 'message', body);
  perform support_private.tell_admins(t, 'New ticket #' || t.number || ': ' || t.subject,
    t.name || ': ' || body, 'support:' || mid);
  return jsonb_build_object('id', t.id, 'number', t.number, 'fileKey', t.file_key, 'messageId', mid);
end $$;

create or replace function public.support_my_tickets()
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object(
      'id', t.id, 'number', t.number, 'subject', t.subject, 'category', t.category, 'status', t.status,
      'lastMessageAt', t.last_message_at, 'lastFrom', t.last_from, 'unread', t.user_unread,
      'createdAt', t.created_at,
      'preview', (select left(case when m.body = '' then '' else m.body end, 140) from support_messages m
                   where m.ticket_id = t.id and m.kind = 'message' order by m.created_at desc limit 1))
    order by t.last_message_at desc), '[]'::jsonb)
  from support_tickets t where t.user_id = auth.uid();
$$;

-- One ticket with its messages; reading it clears its unread count.
create or replace function public.support_ticket(p_id uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from support_tickets where id = p_id and user_id = auth.uid() and auth.uid() is not null) then
    raise exception 'Ticket not found' using errcode = 'P0002';
  end if;
  update support_tickets set user_unread = 0 where id = p_id and user_unread > 0;
  return support_private.thread(p_id, false);
end $$;

create or replace function public.support_reply(p_id uuid, p_body text, p_files jsonb default '[]')
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  t support_tickets;
begin
  select * into t from support_tickets where id = p_id and user_id = auth.uid() and auth.uid() is not null;
  perform support_private.user_reply(t, auth.uid(), p_body, p_files);
  return support_private.thread(p_id, false);
end $$;

create or replace function public.support_attach(p_id uuid, p_message uuid, p_files jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  t support_tickets;
begin
  select * into t from support_tickets where id = p_id and user_id = auth.uid() and auth.uid() is not null;
  if t.id is null then raise exception 'Ticket not found' using errcode = 'P0002'; end if;
  perform support_private.attach(t, p_message, p_files);
  return support_private.thread(p_id, false);
end $$;

-- The person says they're done.
create or replace function public.support_close(p_id uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  t support_tickets;
begin
  select * into t from support_tickets where id = p_id and user_id = auth.uid() and auth.uid() is not null;
  if t.id is null then raise exception 'Ticket not found' using errcode = 'P0002'; end if;
  if t.status <> 'closed' then perform support_private.move(t, 'closed', false, auth.uid()); end if;
  return support_private.thread(p_id, false);
end $$;

revoke all on function public.support_open(text, text, text, uuid), public.support_my_tickets(),
  public.support_ticket(uuid), public.support_reply(uuid, text, jsonb), public.support_attach(uuid, uuid, jsonb),
  public.support_close(uuid) from public, anon;
grant execute on function public.support_open(text, text, text, uuid), public.support_my_tickets(),
  public.support_ticket(uuid), public.support_reply(uuid, text, jsonb), public.support_attach(uuid, uuid, jsonb),
  public.support_close(uuid) to authenticated;

-- --------------------------------------------------------- the website
-- The Contact us form. Returns the private link token (shown once, kept in
-- the visitor's browser) with the ticket number and its file folder.
create or replace function public.support_web_open(
  p_name text, p_email text, p_subject text, p_body text,
  p_category text default 'general', p_phone text default '', p_website text default '')
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  hdr jsonb := coalesce(nullif(current_setting('request.headers', true), '')::jsonb, '{}');
  ip text := btrim(split_part(coalesce(hdr->>'cf-connecting-ip', hdr->>'x-forwarded-for', hdr->>'x-real-ip', ''), ',', 1));
  origin text := case when ip <> '' then support_private.token_hash('ip:' || ip) end;
  nm text := support_private.clean(p_name, 80);
  em text := lower(support_private.clean(p_email, 160));
  ph text := support_private.clean(p_phone, 30);
  subj text := support_private.clean(p_subject, 140);
  body text := support_private.clean(p_body, 5000);
  token text := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
  t support_tickets;
  mid uuid;
begin
  -- p_website is a field people never see; only robots fill it in.
  if coalesce(p_website, '') <> '' or site_is_bot(coalesce(hdr->>'user-agent', '')) then
    raise exception 'Not allowed' using errcode = '42501';
  end if;
  if nm = '' or subj = '' or body = '' then
    raise exception 'Write your name, a subject and a message' using errcode = '22023';
  end if;
  if em !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    raise exception 'Check your email address' using errcode = '22023';
  end if;
  if (origin is not null and (select count(*) from support_tickets
        where origin_hash = origin and created_at > now() - interval '1 hour') >= 5)
     or (select count(*) from support_tickets where source = 'website' and lower(email) = em
           and created_at > now() - interval '1 hour') >= 3
     or (select count(*) from support_tickets where source = 'website' and created_at > now() - interval '1 minute') >= 30 then
    raise exception 'Too many messages. Try again in a while.' using errcode = '54000';
  end if;
  insert into support_tickets (source, name, email, phone, subject, category, web_token_hash, origin_hash)
  values ('website', nm, em, ph, subj,
          case when p_category in ('general', 'account', 'billing', 'scoring', 'live', 'bug', 'other') then p_category else 'general' end,
          support_private.token_hash(token), origin)
  returning * into t;
  mid := support_private.post(t, null, false, 'message', body);
  perform support_private.tell_admins(t, 'New ticket #' || t.number || ' (website): ' || t.subject,
    nm || ': ' || body, 'support:' || mid);
  return jsonb_build_object('token', token, 'number', t.number, 'fileKey', t.file_key, 'messageId', mid);
end $$;

create or replace function public.support_web_ticket(p_token text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  t support_tickets := support_private.web_ticket(p_token);
begin
  if t.id is null then return null; end if;
  update support_tickets set user_unread = 0 where id = t.id and user_unread > 0;
  return support_private.thread(t.id, false) - 'email' - 'phone';
end $$;

create or replace function public.support_web_reply(p_token text, p_body text, p_files jsonb default '[]')
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  t support_tickets := support_private.web_ticket(p_token);
begin
  perform support_private.user_reply(t, null, p_body, p_files);
  return support_private.thread(t.id, false) - 'email' - 'phone';
end $$;

create or replace function public.support_web_attach(p_token text, p_message uuid, p_files jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  t support_tickets := support_private.web_ticket(p_token);
begin
  if t.id is null then raise exception 'Ticket not found' using errcode = 'P0002'; end if;
  perform support_private.attach(t, p_message, p_files);
  return support_private.thread(t.id, false) - 'email' - 'phone';
end $$;

create or replace function public.support_web_close(p_token text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  t support_tickets := support_private.web_ticket(p_token);
begin
  if t.id is null then raise exception 'Ticket not found' using errcode = 'P0002'; end if;
  if t.status <> 'closed' then perform support_private.move(t, 'closed', false, null); end if;
  return support_private.thread(t.id, false) - 'email' - 'phone';
end $$;

revoke all on function public.support_web_open(text, text, text, text, text, text, text),
  public.support_web_ticket(text), public.support_web_reply(text, text, jsonb),
  public.support_web_attach(text, uuid, jsonb), public.support_web_close(text) from public;
grant execute on function public.support_web_open(text, text, text, text, text, text, text),
  public.support_web_ticket(text), public.support_web_reply(text, text, jsonb),
  public.support_web_attach(text, uuid, jsonb), public.support_web_close(text) to anon, authenticated;

-- ------------------------------------------------------ the admin panel
create or replace function public.admin_support_tickets()
returns table (
  id uuid, number bigint, subject text, category text, status text, priority text, source text,
  name text, email text, phone text, user_id uuid, club_id uuid, club_name text,
  created_at timestamptz, updated_at timestamptz, last_message_at timestamptz, last_from text,
  admin_unread integer, messages bigint, files bigint, preview text
) language sql stable security definer set search_path = public as $$
  select t.id, t.number, t.subject, t.category, t.status, t.priority, t.source,
    t.name, t.email, t.phone, t.user_id, t.club_id, c.name,
    t.created_at, t.updated_at, t.last_message_at, t.last_from, t.admin_unread,
    (select count(*) from support_messages m where m.ticket_id = t.id and m.kind = 'message'),
    (select coalesce(sum(jsonb_array_length(m.files)), 0) from support_messages m where m.ticket_id = t.id),
    (select left(m.body, 160) from support_messages m where m.ticket_id = t.id and m.kind = 'message'
      order by m.created_at desc limit 1)
  from support_tickets t left join clubs c on c.id = t.club_id
  where is_platform_admin()
  order by t.last_message_at desc;
$$;

create or replace function public.admin_support_thread(p_id uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not is_platform_admin() then raise exception 'Not allowed' using errcode = '42501'; end if;
  update support_tickets set admin_unread = 0 where id = p_id and admin_unread > 0;
  return support_private.thread(p_id, true);
end $$;

-- An admin's answer. Without p_status, an open or in-progress ticket moves
-- to waiting_on_user; otherwise it moves to p_status.
create or replace function public.admin_support_reply(p_id uuid, p_body text, p_files jsonb default '[]', p_status text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  t support_tickets;
  body text := support_private.clean(p_body, 5000);
  fl jsonb;
  mid uuid;
  next text;
begin
  if not is_platform_admin() then raise exception 'Not allowed' using errcode = '42501'; end if;
  select * into t from support_tickets where id = p_id;
  if t.id is null then raise exception 'Ticket not found' using errcode = 'P0002'; end if;
  if t.status = 'closed' then raise exception 'Reopen the ticket to reply' using errcode = '22023'; end if;
  fl := support_private.files(t, p_files);
  if body = '' and jsonb_array_length(fl) = 0 then
    raise exception 'Write a message or add a file' using errcode = '22023';
  end if;
  mid := support_private.post(t, auth.uid(), true, 'message', body, fl);
  next := coalesce(nullif(p_status, ''), case when t.status in ('open', 'in_progress') then 'waiting_on_user' end);
  if next is not null and next <> t.status then
    perform support_private.move(t, next, true, auth.uid());
  end if;
  if next = 'resolved' then
    perform support_private.tell_user(t, true, body, 'support:' || mid);
  else
    perform support_private.tell_user(t, false, body, 'support:' || mid);
  end if;
  perform admin_log('support_reply', 'ticket', t.id::text, '#' || t.number || ' ' || t.subject,
    left(coalesce(nullif(body, ''), '(file)'), 200));
  return support_private.thread(p_id, true);
end $$;

create or replace function public.admin_support_set(p_id uuid, p_status text default null, p_priority text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  t support_tickets;
begin
  if not is_platform_admin() then raise exception 'Not allowed' using errcode = '42501'; end if;
  select * into t from support_tickets where id = p_id;
  if t.id is null then raise exception 'Ticket not found' using errcode = 'P0002'; end if;
  if p_priority is not null and p_priority <> t.priority then
    if p_priority not in ('low', 'normal', 'high', 'urgent') then
      raise exception 'Unknown priority' using errcode = '22023';
    end if;
    update support_tickets set priority = p_priority, updated_at = now() where id = t.id;
    perform admin_log('support_priority', 'ticket', t.id::text, '#' || t.number || ' ' || t.subject, p_priority);
  end if;
  if p_status is not null and p_status <> t.status then
    perform support_private.move(t, p_status, true, auth.uid());
    if p_status = 'resolved' then perform support_private.tell_user(t, true, '', 'support:resolved:' || t.id || ':' || now()); end if;
    perform admin_log('support_status', 'ticket', t.id::text, '#' || t.number || ' ' || t.subject, p_status);
  end if;
  return support_private.thread(p_id, true);
end $$;

revoke all on function public.admin_support_tickets(), public.admin_support_thread(uuid),
  public.admin_support_reply(uuid, text, jsonb, text), public.admin_support_set(uuid, text, text) from public, anon;
grant execute on function public.admin_support_tickets(), public.admin_support_thread(uuid),
  public.admin_support_reply(uuid, text, jsonb, text), public.admin_support_set(uuid, text, text) to authenticated;

-- ----------------------------------------------------------- tidying up
-- Resolved for 7 days, or waiting on the person for 14: closed.
create or replace function support_private.sweep()
returns integer language plpgsql security definer set search_path = public as $$
declare
  t support_tickets;
  n integer := 0;
begin
  for t in select * from support_tickets
            where (status = 'resolved' and resolved_at < now() - interval '7 days')
               or (status = 'waiting_on_user' and last_message_at < now() - interval '14 days')
  loop
    perform support_private.move(t, 'closed', true, null);
    n := n + 1;
  end loop;
  return n;
end $$;

revoke all on all functions in schema support_private from public, anon, authenticated;

do $$
begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    create extension if not exists pg_cron with schema pg_catalog;
    perform cron.schedule('support-sweep', '23 * * * *', 'select support_private.sweep()');
  end if;
end $$;

notify pgrst, 'reload schema';
