-- Knockout brackets that run to the final, and tournament set-up choices.
--
-- fixtures.src_a / src_b say where a knockout team comes from:
--   'T:<team id>', 'G:<group>:<place>' or 'W:<fixture id>' (winner of).
-- tournaments.group_count / qualify: number of groups, and how many teams
-- go through to the knockouts (per group, or the top N of a league).
-- Stages gain the round of 16 and round of 32 for bigger knockouts.

alter table public.fixtures
  add column if not exists src_a text not null default '',
  add column if not exists src_b text not null default '';

alter table public.tournaments
  add column if not exists group_count smallint not null default 2,
  add column if not exists qualify smallint not null default 2;

-- Leagues made before this had no knockouts.
update public.tournaments set qualify = 0 where format = 'league' and qualify = 2
  and not exists (select 1 from public.fixtures f where f.tournament_id = tournaments.id and f.stage <> 'group');

do $$
begin
  if not exists (select 1 from pg_constraint
                  where conname = 'fixtures_stage_check2' and conrelid = 'public.fixtures'::regclass) then
    alter table public.fixtures
      add constraint fixtures_stage_check2
      check (stage in ('group', 'r32', 'r16', 'quarter', 'semi', 'final')) not valid;
  end if;
end $$;

alter table public.fixtures drop constraint if exists fixtures_stage_check;
