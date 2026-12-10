-- Custom tournaments and scheduled matches.
--
-- tournaments.format gains double_league, double_knockout, ipl (league +
-- Qualifier 1, Eliminator, Qualifier 2, Final), super (groups, a Super
-- league, final) and custom (stages added by hand).
-- fixtures.stage gains 'ko' (a knockout match with its own name) and
-- 'super' (a Super league table match); fixtures.round is that name
-- ("Qualifier 1", "Pre semi", "Losers round 2") and no_date marks a match
-- whose date is not fixed yet. Sources may now be 'L:<fixture id>' (loser of).
-- tournaments.open marks a tournament built as it goes ("Start now"):
-- it stays active when every match so far is played, until its final is
-- played or the organiser marks it finished.
-- matches.manual_score holds a result typed in for a match played without
-- ball-by-ball scoring; matches.details holds optional umpires, scorer,
-- notes and reporting time.

alter table public.tournaments drop constraint if exists tournaments_format_check;
do $$
begin
  if not exists (select 1 from pg_constraint
                  where conname = 'tournaments_format_check2' and conrelid = 'public.tournaments'::regclass) then
    alter table public.tournaments
      add constraint tournaments_format_check2
      check (format in ('league', 'double_league', 'groups_knockout', 'knockout', 'double_knockout',
                        'ipl', 'super', 'custom')) not valid;
  end if;
end $$;

alter table public.tournaments
  add column if not exists open boolean not null default false;

alter table public.fixtures
  add column if not exists round text not null default '',
  add column if not exists no_date boolean not null default false;

alter table public.fixtures drop constraint if exists fixtures_stage_check2;
do $$
begin
  if not exists (select 1 from pg_constraint
                  where conname = 'fixtures_stage_check3' and conrelid = 'public.fixtures'::regclass) then
    alter table public.fixtures
      add constraint fixtures_stage_check3
      check (stage in ('group', 'super', 'r32', 'r16', 'quarter', 'semi', 'final', 'ko')) not valid;
  end if;
end $$;

alter table public.matches
  add column if not exists manual_score jsonb,
  add column if not exists details jsonb not null default '{}';
