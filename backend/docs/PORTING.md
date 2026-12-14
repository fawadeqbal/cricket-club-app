# Porting the Supabase backend, area by area

Every area of the old backend has one module in `src/modules/<area>/` and one schema file in
`src/database/schema/<area>.ts`. The final SQL of every legacy function is produced by
`scripts/export-legacy.sh` (one file per function, plus policies, triggers, views, crons, buckets).
What the clients call today: [legacy-api-surface.md](legacy-api-surface.md). Each area keeps its
legacy-to-new mapping in `src/modules/<area>/README.md`.

Done means: every legacy function, RLS rule, trigger and cron of the area has a NestJS equivalent
(endpoint, service rule, event listener or job) with e2e tests, and every client call in the API
surface list has an endpoint. Client switching (app, admin panel, relay) is a later phase; the data
copy and the one switch are in the README ("Moving off Supabase").

Every area below is ported. Each area's README is the detailed record (endpoints, who may call them,
the legacy function each one replaces, and what behaves differently); this page is the index.

| Area                                           | Status            | What it covers                                                                                                                     |
| ---------------------------------------------- | ----------------- | ---------------------------------------------------------------------------------------------------------------------------------- |
| [auth](../src/modules/auth/)                   | done (foundation) | Sign-in, sessions, profile, account deletion                                                                                       |
| [clubs](../src/modules/clubs/)                 | done              | Clubs, members, money (ledger, dues, fees, supporters, fund goals, categories), audit log, logos, invite page                      |
| [cricket](../src/modules/cricket/)             | done              | Teams, players, awards, matches, ball-by-ball events, availability, public match pages                                             |
| [tournaments](../src/modules/tournaments/)     | done              | Tournaments, tournament teams, fixtures, brackets, points table, public tournament page                                            |
| [billing](../src/modules/billing/)             | done              | Plans, Pro payments to check, trials, promo codes, referrals, signup codes, subscriptions, billing history                         |
| [platform](../src/modules/platform/)           | done              | Admin panel back office: dashboard, clubs list and actions, admins, users, audit, app settings, site config, announcements         |
| [live](../src/modules/live/)                   | done              | Camera links, phone and drone cameras, relay checks, studio feed, stream destinations, club always-on camera, broadcasts           |
| [facebook](../src/modules/facebook/)           | done              | Facebook connect (pages and profiles), lives, accounts service jobs, fans and comments, fan actions and commentary, phone lives    |
| [notifications](../src/modules/notifications/) | done              | In-app notifications, push tokens and sending (FCM, web push), preferences, live match follow, admin alerts, announcement delivery |
| [support](../src/modules/support/)             | done              | Support tickets (app, web, admin replies, files), website analytics (visits, events, reports)                                      |
| [integrations](../src/modules/integrations/)   | new               | The owner's keys for email (SMTP), push (Firebase) and the Facebook app, set in the admin panel instead of `.env`                  |

## auth

Sign-in, sessions, profile, account deletion.

- Module: `src/modules/auth/`, schema: `src/database/schema/auth.ts` (users, authSessions, refreshTokens, oneTimeCodes, profiles, accountSessions, accountEvents, ipPlaces)
- Legacy migrations: account_sessions, delete_account, (handle_new_user in init)
- Clients to read: app: lib/data/supabase_repository.dart (SupabaseAuth), lib/data/account_security.dart; admin: src/lib/auth.ts, src/features/auth; edge: ip-place
- Events: -
- Scheduled jobs: auth-code-cleanup (new)
- Moving off Supabase (new): `POST /v1/auth/exchange-supabase` takes a phone's Supabase access token (checked with the project's signing keys, or `SUPABASE_JWT_SECRET`) and signs it in here on the same account, so phones keep their sign-in through the switch. Off unless `SUPABASE_URL` is set.
- Legacy functions (20): `_clean` `_end_session` `_jwt_session` `_my_device_name` `_request_ip` `_session_json` `admin_end_user_sessions` `admin_user_sessions` `confirm_my_session` `delete_my_account` `end_my_other_sessions` `end_my_session` `handle_new_user` `ip_place_get` `ip_place_save` `my_sessions` `my_sign_in_history` `note_code_event` `note_sign_out` `touch_session`

## clubs

Clubs, members, money (ledger, dues, fees, supporters, fund goals, categories), audit log, logos, invite page.

- Module: `src/modules/clubs/`, schema: `src/database/schema/clubs.ts` (clubs, clubMembers, feePlans, categories, supporters, fundGoals, transactions, dues, auditLog)
- Legacy migrations: init, member_fees, swipe_deletes, logos, invite_page, (clubs parts of delete_account)
- Clients to read: app: lib/data/supabase_repository.dart, lib/data/fees.dart, lib/data/repository.dart; admin: supabase-backend.ts (clubs, members, money, audit)
- Events: emits club.member.linked, club.status.changed (with platform), money.transaction.created
- Scheduled jobs: -
- Legacy functions (11): `audit` `clubs_share_people` `create_club` `enforce_member_limit` `forbid_delete` `guard_member_fees` `has_club_role` `is_club_member` `join_club` `public_invite` `touch_updated_at`

## cricket

Teams, players, awards, matches, ball-by-ball events, availability, public match pages.

- Module: `src/modules/cricket/`, schema: `src/database/schema/cricket.ts` (teams, players, matches, ballEvents, availability)
- Legacy migrations: init (matches, ball_events, availability), teams_players_awards, public_pages, super_overs, watch, web_first (public_watch), live_catch_up (public_card)
- Clients to read: app: lib/data/supabase_repository.dart, lib/scoring/, lib/models/; admin: supabase-backend.ts (players, teams, matches); web_public/
- Events: emits match.changed, match.card.changed; publishes match:<id> realtime
- Scheduled jobs: -
- Legacy functions (4): `match_club` `public_match` `public_recent` `public_watch`

## tournaments

Tournaments, tournament teams, fixtures, brackets, points table, public tournament page.

- Module: `src/modules/tournaments/`, schema: `src/database/schema/tournaments.ts` (tournaments, tournamentTeams, fixtures)
- Legacy migrations: init (tournaments, fixtures, points_table view), tournament_brackets, custom_tournaments, public_pages (public_tournament)
- Clients to read: app: lib/data/supabase_repository.dart, lib/models/ (tournaments, points table), lib/services/fixtures_pdf.dart; admin: supabase-backend.ts (tournaments)
- Events: -; realtime room tournament:<id> (cricket also publishes match changes there)
- Scheduled jobs: -
- Legacy functions (2): `public_tournament` `tournament_club`

## billing

Plans, Pro payments to check, trials, promo codes, referrals, signup codes, subscriptions, billing history.

- Module: `src/modules/billing/`, schema: `src/database/schema/billing.ts` (plans, subscriptions, billingEvents, paymentRequests, codeAttempts, promoCodes, promoRedemptions, referralRewards)
- Legacy migrations: platform_admin (plans, billing_events), pro_plans, promo_referrals, signup_invite_grace, admin_panel (admin_decide_payment, admin_actions_from_billing)
- Clients to read: app: lib/data/supabase_repository.dart (payments, plans, codes); admin: supabase-backend.ts (payments, billing, plans, promos, referrals, pay accounts)
- Events: emits billing.event.created, billing.payment.decided, billing.referral.rewarded, club.referred
- Scheduled jobs: -
- Legacy functions (25): `admin_actions_from_billing` `admin_decide_payment` `admin_extend_trial` `admin_promo_uses` `admin_referrals` `admin_set_plan` `best_quote` `check_signup_code` `club_billing_history` `club_has` `club_is_pro` `club_limit` `club_plan` `club_referrals` `clubs_guard_billing` `clubs_referral_code` `code_guard` `enforce_match_limit` `new_referral_code` `pro_quote` `quote_pro` `redeem_promo_days` `set_club_referrer` `start_trial` `submit_payment`

## platform

Admin panel back office: dashboard, clubs list and actions, admins, users, audit, app settings, site config, announcements.

- Module: `src/modules/platform/`, schema: `src/database/schema/platform.ts` (platformAdmins, announcements, adminActions, appSettings)
- Legacy migrations: platform_admin, admin_panel, app_settings, site_config_auto_reminders, admin_users, admin_alerts (announcement parts)
- Clients to read: admin: src/lib/data/supabase-backend.ts, src/lib/data/api.ts, src/lib/auth.ts, src/features/*; app: app_settings reads
- Events: emits platform.announcement.published, club.status.changed
- Scheduled jobs: - (the legacy cron-log-trim cleaned pg_cron's own run log; there is no pg_cron here)
- Legacy functions (13): `admin_add_admin` `admin_clubs` `admin_dashboard` `admin_delete_club` `admin_log` `admin_remove_admin` `admin_set_notes` `admin_set_status` `admin_team` `admin_users` `app_settings_touch` `is_platform_admin` `public_site_config`
- Moved to other areas: `admin_streams` and `admin_stop_stream` to live, `admin_support_*` to support

## live

Camera links, phone and drone cameras, relay checks, studio feed, stream destinations, club always-on camera, broadcasts.

- Module: `src/modules/live/`, schema: `src/database/schema/live.ts` (liveDestinations, clubLive, liveCameras, cameraDevices, relayConfig)
- Legacy migrations: live_destinations, live_cameras, club_live, studio, director, camera_devices, scorer_owns_stream, drone, drone_states, live_hardening, live_website_choice, broadcast_parts, one_path, phone_score_screen (studio parts), end_stale_streams
- Clients to read: app: lib/data/supabase_repository.dart (cameras, destinations, club_live, camera_devices); relay: relay/worker/relay.py, relay/studio/studio.js; web_public/cam.html; admin: supabase-backend.ts (streams)
- Events: emits live.camera.stopped, live.destination.deleted (for facebook)
- Scheduled jobs: studio-watch, end-stale-links (end-stale-lives runs in facebook)
- Legacy functions (36): `admin_stop_stream` `admin_streams` `camera_decide` `camera_link_stopped` `camera_direct` `camera_join` `camera_link_guard` `camera_pair` `camera_pair_code` `camera_remove` `camera_report` `camera_retry` `camera_self` `camera_studio` `camera_token` `camera_usable` `club_camera_report` `club_camera_token` `destination_in_club` `drone_address` `drone_check` `drone_key` `output_state` `relay_check` `require_live_stream` `studio_feed` `studio_links` `studio_report` `relay_private.camera_device` `relay_private.camera_payload` `relay_private.camera_report_any` `relay_private.at_or_null` `relay_private.end_stale_links` `relay_private.scorer_name` `relay_private.secret_ok` `relay_private.studio_watch`

## facebook

Facebook connect (pages and profiles), lives, accounts service jobs, fans and comments, fan actions and commentary, phone lives.

- Module: `src/modules/facebook/`, schema: `src/database/schema/facebook.ts` (fbOauthStates, fbFanReads, fbConfig, fbChoices, fbLives, fbPhoneLives, fbJobs, fbPages, fbLiveComments, fbExtraLives)
- Legacy migrations: fb_connect, fb_profile, fb_audience, fb_profile_privacy, fb_live_timeout, fb_live_retry_wait, fb_fans, fb_accounts, fan_actions, fb_login_elsewhere, fan_commentary, live_everywhere, lives_kept, phone_score_screen, web_first, accounts_service, live_hardening (login watch)
- Clients to read: app: lib/data/supabase_repository.dart (fb_*); relay: relay/accounts/accounts.js, relay/studio/studio.js; edge: supabase/functions/fb-oauth
- Events: emits live.destination.deleted; listens to live.destination.deleted, live.camera.stopped, auth.user.deleted
- Not ported: `fb_private.read_video` (nothing called it in the final schema)
- `fb_private.link_ended` (end_stale_streams): the live.camera.stopped listener
- Scheduled jobs: fb-login-watch, end-stale-lives
- Legacy functions (70): `fb_private.accounts_on` `fb_private.after_cap` `fb_private.after_fans_read` `fb_private.after_first_comment` `fb_private.after_live_made` `fb_private.after_live_status` `fb_private.after_permalink` `fb_private.busy_text` `fb_private.busy_wait` `fb_private.call` `fb_private.end_live` `fb_private.end_phone_live` `fb_private.error_text` `fb_private.extra_note` `fb_private.extra_target` `fb_private.fans_compute` `fb_private.fans_fields` `fb_private.fans_latest` `fb_private.fans_touch` `fb_private.finish` `fb_private.forget_page` `fb_private.graph` `fb_private.is_busy` `fb_private.live_params` `fb_private.live_target` `fb_private.live_verdict` `fb_private.login_ends` `fb_private.login_watch` `fb_private.new_live` `fb_private.note` `fb_private.note_usage` `fb_private.on_air` `fb_private.place` `fb_private.post_text` `fb_private.profile_privacy` `fb_private.read_cap` `fb_private.read_video` `fb_private.record_check` `fb_private.refresh_fans` `fb_private.run_after` `fb_private.stand_in_of` `fb_private.sweep_lives` `fb_private.usage_pct` `accounts_claim` `accounts_done` `camera_fans` `fan_act` `fan_live_url` `fb_check_live` `fb_check_lives` `fb_connect_choose` `fb_connect_offer` `fb_connect_options` `fb_connect_result` `fb_connect_save` `fb_connect_start` `fb_phone_end` `fb_phone_live` `fb_phone_mode` `fb_phone_seen` `fb_stream_url` `live_accounts` `studio_comment_source` `studio_comments` `studio_fans` `relay_target` `relay_targets` `relay_report` `studio_stand_ins` `studio_stand_in_report`

## notifications

In-app notifications, push tokens and sending (FCM, web push), preferences, live match follow, admin alerts, announcement delivery.

- Module: `src/modules/notifications/`, schema: `src/database/schema/notifications.ts` (notifications, pushTokens, notificationPrefs, notifySent, notifyLiveSent, notifyConfig, notifyMatchFollows)
- Legacy migrations: notifications, live_follow, admin_alerts, live_catch_up
- Clients to read: app: lib/services/notifications.dart, push.dart, push_tray.dart, live_follow.dart; edge: supabase/functions/push-send; web_public/ (web push)
- Events: listens to the club._, money._, match._, billing._, platform.* events and notifications.created (push delivery); `NotifyService` (`src/infra/notify/`, used by every area) emits notifications.created
- Scheduled jobs: notify-sweep, live-follow-catch-up, live-follow-cleanup
- Legacy functions (40): `notify_private.after_insert` `notify_private.ann_body` `notify_private.ann_link` `notify_private.ann_people` `notify_private.club` `notify_private.code_of` `notify_private.day` `notify_private.live_event` `notify_private.live_flush` `notify_private.live_send` `notify_private.on_announcement` `notify_private.on_billing` `notify_private.on_club_status` `notify_private.on_match` `notify_private.on_match_card` `notify_private.on_member` `notify_private.on_payment_decided` `notify_private.on_referred` `notify_private.on_reward` `notify_private.on_transaction` `notify_private.pk_time` `notify_private.rs` `notify_private.send` `notify_private.set_push` `notify_private.sweep` `notify_private.web_push_ok` `admin_announcement_reach` `admin_test_announcement` `follow_match` `live_drop_tokens` `mark_notifications_read` `match_following` `notify_club` `push_secret_ok` `push_vapid` `push_vapid_set` `register_push_token` `unfollow_match` `unregister_push_token` `web_push_key`

## support

Support tickets (app, web, admin replies, files), website analytics (visits, events, reports).

- Module: `src/modules/support/`, schema: `src/database/schema/support.ts` (supportTickets, supportMessages, siteVisits, siteEvents)
- Legacy migrations: support_tickets, site_analytics
- Clients to read: app: lib/services/support.dart; admin: supabase-backend.ts (support, marketing/site report); web_site/ (site.js tracking, contact form)
- Events: -
- Scheduled jobs: support-sweep
- Legacy functions (37): `admin_site_report` `admin_site_visits` `admin_support_reply` `admin_support_set` `admin_support_thread` `admin_support_tickets` `site_device` `site_host` `site_in_app` `site_is_bot` `site_param` `site_source` `site_track` `support_attach` `support_close` `support_files_ok` `support_my_tickets` `support_open` `support_reply` `support_ticket` `support_web_attach` `support_web_close` `support_web_open` `support_web_reply` `support_web_ticket` `support_private.attach` `support_private.clean` `support_private.files` `support_private.move` `support_private.post` `support_private.sweep` `support_private.tell_admins` `support_private.tell_user` `support_private.thread` `support_private.token_hash` `support_private.user_reply` `support_private.web_ticket`
