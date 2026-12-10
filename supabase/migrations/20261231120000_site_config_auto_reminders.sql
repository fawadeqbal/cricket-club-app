-- The website's Free and Pro comparison shows every switch on the admin
-- panel's Plans page. public_site_config() returned all of them except
-- auto_reminders; this adds it. Same function otherwise, so existing
-- grants (anon, authenticated) stay as they are.
create or replace function public.public_site_config()
returns jsonb
language sql stable security definer
set search_path = public
as $$
  select jsonb_build_object(
    'apk_url', s.apk_url,
    'play_url', s.play_url,
    'version', s.app_version,
    'apk_size', s.apk_size,
    'updated_at', s.updated_at,
    'plans', (select coalesce(jsonb_object_agg(p.id, jsonb_build_object(
                'price_month_pkr', p.price_month_pkr,
                'price_year_pkr', p.price_year_pkr,
                'max_members', p.max_members,
                'max_matches_month', p.max_matches_month,
                'max_active_tournaments', p.max_active_tournaments,
                'max_tournament_teams', p.max_tournament_teams,
                'trial_days', p.trial_days,
                'live_stream', p.live_stream,
                'player_stats', p.player_stats,
                'brackets', p.brackets,
                'exports', p.exports,
                'fund_goals', p.fund_goals,
                'auto_reminders', p.auto_reminders)), '{}'::jsonb)
              from public.plans p)
  )
  from public.app_settings s
  where s.id = 1;
$$;

notify pgrst, 'reload schema';
