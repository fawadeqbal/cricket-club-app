-- Super Overs: a tied match can be decided by one over a side, and by
-- another if that is tied too. Their innings follow the match's own:
-- 2 and 3 for the first Super Over, 4 and 5 for the next, and so on.
-- Innings numbers were capped at 3; allow up to 19 (nine Super Overs).
alter table public.ball_events drop constraint if exists ball_events_innings_no_check;
alter table public.ball_events
  add constraint ball_events_innings_no_check check (innings_no between 0 and 19);
