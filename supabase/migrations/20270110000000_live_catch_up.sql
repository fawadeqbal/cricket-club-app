-- Followed live scores: the last ball is never lost.
--
-- Quiet updates (a run, a dot ball) are held to one every few seconds so a
-- follower's phone isn't flooded. Until now a ball that came inside that
-- window was simply skipped, and if scoring then paused the alert showed an
-- old score until the next ball. Now a skipped ball marks the match as
-- pending, and a job every 5 seconds sends the latest score for anything
-- still pending. Each send also remembers the card it showed, so the next
-- one is worked out against what followers actually saw.

alter table notify_private.live_sent
  add column if not exists pending boolean not null default false,
  add column if not exists card jsonb;
create index if not exists live_sent_pending_idx on notify_private.live_sent (at) where pending;

-- Sends one live update to everyone following the match, and notes it.
create or replace function notify_private.live_send(p_match uuid, p_code text, p_card jsonb, ev jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare
  cfg notify_private.config;
  tos jsonb;
begin
  insert into notify_private.live_sent (match_id, at, pending, card) values (p_match, now(), false, p_card)
  on conflict (match_id) do update set at = now(), pending = false, card = excluded.card;

  select * into cfg from notify_private.config where id = 1;
  if coalesce(cfg.push_url, '') <> '' and to_regnamespace('net') is not null then
    ev := ev || jsonb_build_object(
      'match', p_match, 'code', p_code,
      -- Newer beats older if they arrive out of order.
      'seq', (extract(epoch from clock_timestamp()) * 1000)::bigint);
    for tos in
      select jsonb_agg(jsonb_build_object('t', token, 'p', platform))
        from (select token, platform, (row_number() over () - 1) / 400 as chunk
                from notify_private.match_follows where match_id = p_match) x
       group by chunk
    loop
      perform net.http_post(
        url := cfg.push_url,
        body := jsonb_build_object('live', ev, 'to', tos),
        headers := jsonb_build_object('Content-Type', 'application/json', 'x-push-secret', cfg.push_secret),
        timeout_milliseconds := 10000);
    end loop;
  end if;

  if (ev ->> 'final')::boolean then
    delete from notify_private.match_follows where match_id = p_match;
    delete from notify_private.live_sent where match_id = p_match;
  end if;
end $$;

-- Each save of a public match that someone follows.
create or replace function notify_private.on_match_card()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  sent notify_private.live_sent;
  seen jsonb;
  ev jsonb;
begin
  if not new.is_public or new.public_card is null or new.public_card is not distinct from old.public_card then
    return null;
  end if;
  if not exists (select 1 from notify_private.match_follows where match_id = new.id) then return null; end if;
  select * into sent from notify_private.live_sent where match_id = new.id;
  -- Compare with what followers last saw; an old note (nobody was
  -- following for a while) says nothing about now.
  seen := case when sent.at > now() - interval '10 minutes' and sent.card is not null
               then sent.card else old.public_card end;
  ev := notify_private.live_event(new.public_card, seen);
  if ev is null then return null; end if;
  -- Quiet updates at most one every 3 seconds; big moments always go. A
  -- held one goes with the catch-up job a few seconds later.
  if not (ev ->> 'big')::boolean and sent.at > now() - interval '3 seconds' then
    update notify_private.live_sent set pending = true, card = coalesce(card, old.public_card)
     where match_id = new.id;
    return null;
  end if;
  perform notify_private.live_send(new.id, new.short_id, new.public_card, ev);
  return null;
exception when others then
  -- A push problem never stops the scorer saving.
  return null;
end $$;

-- The catch-up: the latest score of every match with a held update.
create or replace function notify_private.live_flush()
returns int language plpgsql security definer set search_path = public as $$
declare
  r record;
  ev jsonb;
  n int := 0;
begin
  for r in
    select s.match_id, s.card, m.public_card, m.short_id, m.is_public
      from notify_private.live_sent s
      join public.matches m on m.id = s.match_id
     where s.pending and s.at <= now() - interval '3 seconds'
       for update of s skip locked
  loop
    begin
      ev := null;
      if r.is_public and r.public_card is not null and r.card is not null
         and exists (select 1 from notify_private.match_follows where match_id = r.match_id) then
        ev := notify_private.live_event(r.public_card, r.card);
      end if;
      if ev is null then
        update notify_private.live_sent set pending = false where match_id = r.match_id;
      else
        perform notify_private.live_send(r.match_id, r.short_id, r.public_card, ev);
        n := n + 1;
      end if;
    exception when others then
      update notify_private.live_sent set pending = false where match_id = r.match_id;
    end;
  end loop;
  return n;
end $$;

revoke all on function notify_private.live_send(uuid, text, jsonb, jsonb), notify_private.live_flush() from public;

drop trigger if exists matches_live_push on public.matches;
create trigger matches_live_push after update of public_card on public.matches
  for each row execute function notify_private.on_match_card();

-- Every 5 seconds; it only touches matches with a held update. Its run log
-- is trimmed every hour so it doesn't pile up (other jobs keep a week).
do $$
begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    create extension if not exists pg_cron with schema pg_catalog;
    perform cron.schedule('live-follow-catch-up', '5 seconds', 'select notify_private.live_flush()');
    perform cron.schedule('cron-log-trim', '41 * * * *',
      $q$delete from cron.job_run_details
          where end_time < now() - interval '7 days'
             or (end_time < now() - interval '1 hour'
                 and jobid in (select jobid from cron.job where jobname = 'live-follow-catch-up'))$q$);
  end if;
end $$;
