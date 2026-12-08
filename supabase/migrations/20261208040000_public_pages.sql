-- Public match and tournament pages (GitHub Pages site at /m/<code> and /t/<code>).
--
-- The app writes a ready-made `public_card` (scores, scorecard, commentary,
-- names only) every time it saves a public match, so the web page never has
-- to re-run the scoring rules. Anyone can read a public card through the two
-- functions below, which return only that card. Realtime on `matches` tells
-- open pages to fetch it again.

alter table public.matches
  add column if not exists public_card jsonb,
  add column if not exists public_hide text[] not null default '{}',
  add column if not exists short_id text
    generated always as (left(replace(id::text, '-', ''), 8)) stored;
create index if not exists matches_short_id_idx on public.matches (short_id);

alter table public.tournaments
  add column if not exists updated_at timestamptz not null default now(),
  add column if not exists public_card jsonb,
  add column if not exists short_id text
    generated always as (left(replace(id::text, '-', ''), 8)) stored;
create index if not exists tournaments_short_id_idx on public.tournaments (short_id);
do $$
begin
  if not exists (select 1 from pg_trigger
                  where tgname = 't_touch' and tgrelid = 'public.tournaments'::regclass) then
    create trigger t_touch before update on public.tournaments
      for each row execute function public.touch_updated_at();
  end if;
end $$;

-- One match by its short code (first 8 hex digits of the id) or full id.
-- state: ok | private | missing
create or replace function public.public_match(code text)
returns jsonb
language plpgsql stable security definer
set search_path = public
as $$
declare
  m record;
  club_name text;
begin
  select x.id, x.club_id, x.short_id, x.status, x.is_public, x.updated_at, x.public_card
    into m
    from matches x
   where x.short_id = lower(left(replace(code, '-', ''), 8))
     and (length(code) < 36 or x.id::text = lower(code))
   order by x.created_at
   limit 1;
  if not found then
    return jsonb_build_object('state', 'missing');
  end if;
  select c.name into club_name from clubs c where c.id = m.club_id;
  if not m.is_public then
    return jsonb_build_object('state', 'private', 'club', club_name);
  end if;
  return jsonb_build_object(
    'state', 'ok', 'id', m.id, 'code', m.short_id, 'status', m.status,
    'updated_at', m.updated_at, 'club', club_name, 'card', m.public_card);
end;
$$;

-- One tournament with the short summary of each of its public matches.
create or replace function public.public_tournament(code text)
returns jsonb
language plpgsql stable security definer
set search_path = public
as $$
declare
  t record;
  club_name text;
  ms jsonb;
begin
  select x.id, x.club_id, x.short_id, x.is_public, x.updated_at, x.public_card
    into t
    from tournaments x
   where x.short_id = lower(left(replace(code, '-', ''), 8))
     and (length(code) < 36 or x.id::text = lower(code))
   order by x.created_at
   limit 1;
  if not found then
    return jsonb_build_object('state', 'missing');
  end if;
  select c.name into club_name from clubs c where c.id = t.club_id;
  if not t.is_public then
    return jsonb_build_object('state', 'private', 'club', club_name);
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
           'code', m.short_id, 'status', m.status, 'updated_at', m.updated_at,
           'summary', m.public_card -> 'summary') order by m.starts_at), '[]'::jsonb)
    into ms
    from matches m
   where m.tournament_id = t.id and m.is_public;
  return jsonb_build_object(
    'state', 'ok', 'id', t.id, 'code', t.short_id, 'updated_at', t.updated_at,
    'club', club_name, 'card', t.public_card, 'matches', ms);
end;
$$;

grant execute on function public.public_match(text) to anon, authenticated;
grant execute on function public.public_tournament(text) to anon, authenticated;

-- Recent public matches for the job that writes WhatsApp previews.
create or replace function public.public_recent(since timestamptz)
returns table (code text, kind text, status text, updated_at timestamptz, card jsonb)
language sql stable security definer
set search_path = public
as $$
  select m.short_id, 'm', m.status, m.updated_at, m.public_card
    from matches m
   where m.is_public and m.public_card is not null and m.updated_at >= since
  union all
  select t.short_id, 't', null, t.updated_at, t.public_card
    from tournaments t
   where t.is_public and t.public_card is not null and t.updated_at >= since;
$$;
grant execute on function public.public_recent(timestamptz) to anon, authenticated;

-- Open tournament pages refresh when the tournament changes.
do $$
begin
  if not exists (select 1 from pg_publication_tables
                  where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'tournaments') then
    alter publication supabase_realtime add table public.tournaments;
  end if;
end $$;
