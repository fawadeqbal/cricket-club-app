-- Tighten who can call SECURITY DEFINER functions through the API
-- (Supabase security advisor lints 0011, 0028, 0029).

alter function public.touch_updated_at() set search_path = public;
alter function public.forbid_delete() set search_path = public;

-- Trigger functions are never called through the API.
revoke execute on function public.audit() from public, anon, authenticated;
revoke execute on function public.enforce_member_limit() from public, anon, authenticated;
revoke execute on function public.handle_new_user() from public, anon, authenticated;
revoke execute on function public.touch_updated_at() from public, anon, authenticated;
revoke execute on function public.forbid_delete() from public, anon, authenticated;

-- Signed-in only: club RPCs and admin RPCs (which also check platform_admins).
revoke execute on function public.create_club(text, text, text) from public, anon;
revoke execute on function public.join_club(text, text, text) from public, anon;
revoke execute on function public.admin_clubs() from public, anon;
revoke execute on function public.admin_set_plan(uuid, text, timestamptz, text) from public, anon;
revoke execute on function public.admin_extend_trial(uuid, integer) from public, anon;
revoke execute on function public.admin_set_status(uuid, text, text) from public, anon;
revoke execute on function public.admin_set_notes(uuid, text) from public, anon;
grant execute on function public.create_club(text, text, text), public.join_club(text, text, text),
  public.admin_clubs(), public.admin_set_plan(uuid, text, timestamptz, text),
  public.admin_extend_trial(uuid, integer), public.admin_set_status(uuid, text, text),
  public.admin_set_notes(uuid, text) to authenticated;

-- Policy helpers stay callable by anon and authenticated: read policies on public
-- matches and tournaments (and "for all" policies, which also apply to SELECT)
-- evaluate them. Each one answers only for auth.uid(), which is null for anon.
grant execute on function public.is_club_member(uuid), public.match_club(uuid),
  public.has_club_role(uuid, text[]), public.tournament_club(uuid),
  public.club_is_pro(uuid), public.is_platform_admin(text[]) to anon, authenticated;
