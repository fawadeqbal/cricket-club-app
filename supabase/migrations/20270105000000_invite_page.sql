-- The website's invite page (/invite/?c=<code>) for a club's invite code.
--
-- public_invite(code) tells the page which club sent the invite and what the
-- new club gets, so it can say "Lahore Lions invited you: 10% off Pro" next
-- to the download button. It only reads: the code still has to be typed in
-- the app when paying, and every rule against abuse stays in pro_quote()
-- and admin_decide_payment().
--
-- It shows no more than the code already gives away: the club's name and
-- city and the discount. A code that doesn't exist, or invites switched off,
-- return null (the page then shows a plain download page). The code must
-- look like one (letters and digits, 6 to 12), so the call can't be used to
-- search clubs.
create or replace function public.public_invite(p_code text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_code text := upper(regexp_replace(coalesce(p_code, ''), '\s', '', 'g'));
  c clubs;
  s app_settings;
begin
  if v_code !~ '^[A-Z0-9]{6,12}$' then return null; end if;
  select * into s from app_settings where id = 1;
  if not coalesce(s.referrals_on, true) then return null; end if;
  select * into c from clubs where referral_code = v_code;
  if c.id is null or c.status <> 'active' then return null; end if;
  return jsonb_build_object(
    'code', c.referral_code,
    'club', c.name,
    'city', c.city,
    'logo', case when c.logo_url ~ '^https://' then c.logo_url end,
    'discount_pct', coalesce(s.referral_discount_pct, 0));
end $$;
revoke all on function public.public_invite(text) from public;
grant execute on function public.public_invite(text) to anon, authenticated;
