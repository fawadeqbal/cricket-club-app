-- Swipe to delete: the money roles of a Pro club can delete a fund goal.
-- Payments towards it stay in the ledger (fund_goal_id is set to null).
-- Ledger entries still have no delete: they are voided instead. Tournaments,
-- teams, players, members and matches already had delete rules.

drop policy if exists "pro money roles delete goals" on public.fund_goals;
create policy "pro money roles delete goals" on public.fund_goals for delete
  using (club_is_pro(club_id) and has_club_role(club_id, array['owner', 'admin', 'treasurer']));
