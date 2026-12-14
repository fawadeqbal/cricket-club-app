# notifications

The inbox behind the bell, notification settings, phones' push tokens, sending to phones (FCM) and
browsers (web push), the alerts made from other areas' events, following a public match's live
score, announcement sending and the scheduled alerts. Ports the Supabase side of: notifications,
live_follow, admin_alerts (the alerts and announcement sending), live_catch_up, and the push-send
Edge Function.

| File                                                                                 | What                                                                                                      |
| ------------------------------------------------------------------------------------ | --------------------------------------------------------------------------------------------------------- |
| `notifications.controller.ts`                                                        | `/v1/notifications`: my inbox, unread count, mark read / unread, delete                                   |
| `notification-prefs.controller.ts`                                                   | `/v1/notification-prefs`: what buzzes my phones                                                           |
| `push-tokens.controller.ts`                                                          | `/v1/push-tokens`: my phones' Firebase tokens                                                             |
| `live-follows.controller.ts`                                                         | `/v1/public/live-follows`, `/v1/public/web-push-key`: follow a public match, no sign-in                   |
| `admin-announcements.controller.ts`                                                  | `/v1/admin/announcements/:announcementId/reach` and `/test`                                               |
| `inbox.service.ts`                                                                   | inbox, settings and tokens (the "own rows" policies and their functions)                                  |
| `delivery.listener.ts`                                                               | new inbox rows to the open apps (realtime) and to phones                                                  |
| `push.service.ts`                                                                    | sending to phones and browsers (push-send)                                                                |
| `alerts.listener.ts`                                                                 | alerts from other areas' events (most `notify_private.on_*` triggers)                                     |
| `announcements.service.ts`                                                           | announcement reach, test send, sending on publish (the platform area's class of the same name saves them) |
| `sweep.service.ts`                                                                   | match reminders, Pro and trial ending (`notify_private.sweep`)                                            |
| `live-follow.service.ts`, `live-event.ts`                                            | live follow: updates, catch-up, cleanup                                                                   |
| `notifications.jobs.ts`                                                              | the three crons                                                                                           |
| `fcm.client.ts`, `web-push.client.ts`, `web-push-crypto.ts`, `vapid-keys.service.ts` | FCM HTTP v1, Web Push (VAPID, RFC 8291), the VAPID key pair                                               |
| `format.ts`                                                                          | text helpers ported from `notify_private`                                                                 |
| `notifications.config.ts`                                                            | settings                                                                                                  |
| `*.repository.ts`                                                                    | SQL: inbox, tokens, prefs and VAPID; follows; the other areas' rows alerts are made from                  |
| `src/infra/notify/notify.service.ts`                                                 | the sender every area calls (`NotifyService`, outside this folder)                                        |

## Endpoints

| Method and path                                     | Access                                          | Replaces                                                                                                                    |
| --------------------------------------------------- | ----------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------- |
| `GET /v1/notifications`                             | signed in (own rows)                            | app `notifications.select(...).order('created_at').limit(150)` (`lib/services/notifications.dart`); RLS "own notifications" |
| `GET /v1/notifications/unread-count`                | signed in (own rows)                            | nothing (the app counted the rows it had loaded)                                                                            |
| `POST /v1/notifications/read`                       | signed in (own rows)                            | app `rpc('mark_notifications_read')`, with `p_ids` or without (all)                                                         |
| `POST /v1/notifications/unread`                     | signed in (own rows)                            | app `notifications.update({read_at: null}).inFilter('id', ...)` (RLS "mark own read")                                       |
| `DELETE /v1/notifications/:notificationId`          | signed in (own rows)                            | app `notifications.delete().eq('id', id)` (RLS "delete own")                                                                |
| `GET /v1/notification-prefs`                        | signed in (own row)                             | app `notification_prefs.select().eq('user_id', user).maybeSingle()` (RLS "own prefs")                                       |
| `PUT /v1/notification-prefs`                        | signed in (own row)                             | app `notification_prefs.upsert({user_id, muted, quiet, quiet_from, quiet_to, updated_at})`                                  |
| `GET /v1/push-tokens`                               | signed in (own rows)                            | RLS "own tokens" (no client read the table)                                                                                 |
| `POST /v1/push-tokens`                              | signed in                                       | app `rpc('register_push_token', {p_token, p_device})` (`lib/services/push.dart`)                                            |
| `POST /v1/push-tokens/unregister`                   | signed in                                       | app `rpc('unregister_push_token', {p_token})`                                                                               |
| `POST /v1/public/live-follows`                      | public (a signed-in follower is remembered)     | `rpc('follow_match')`: app `lib/services/live_follow.dart` (android), public web `web_public/pub/app.js` (web)              |
| `POST /v1/public/live-follows/unfollow`             | public                                          | `rpc('unfollow_match')`: app `live_follow.dart` and `push_tray.dart`, public web                                            |
| `POST /v1/public/live-follows/following`            | public                                          | `match_following(token)` (granted to anon; no client called it)                                                             |
| `GET /v1/public/web-push-key`                       | public                                          | public web `rpc('web_push_key')`                                                                                            |
| `GET /v1/admin/announcements/:announcementId/reach` | platform `View` (every admin)                   | admin panel `rpc('admin_announcement_reach', {p_audience, p_owners_only})`                                                  |
| `POST /v1/admin/announcements/:announcementId/test` | platform `AnnouncementsManage` (owner, support) | admin panel `rpc('admin_test_announcement', ...)`                                                                           |

"Own rows" = every query has the person's id in its WHERE clause, as the policies had
`user_id = auth.uid()`: someone else's ids are not counted when marking, and deleting one is 404
`NOTIFICATION_NOT_FOUND`. The platform roles match the functions' checks: `is_platform_admin()` for
reach, owner and support only for the test. `:announcementId` is a saved announcement or `new` (not
saved yet). Phone tokens and browser endpoints travel in the body, never in URLs.

## Legacy -> new

All 40 legacy functions of the area are ported or not needed; nothing is left unported.

### Functions

| Legacy                                                          | New                                                                                                                                                                                                                                                                                                                                                                                   |
| --------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `notify_private.send`                                           | `NotifyService.send`: no person, nothing; once-only key `<key>:<userId>` in `notify_private.sent`; the Urdu title and body when the profile language is `ur` and they are not empty; then emits `notifications.created`.                                                                                                                                                              |
| `notify_private.club`, `notify_club`                            | `NotifyService.toClub`: active members with a sign-in, optionally some roles, optionally one person left out. `notify_club` was revoked from anon and authenticated (no client), so it gets no endpoint.                                                                                                                                                                              |
| `notify_private.after_insert`                                   | `DeliveryListener.onCreated` (`notifications.created`) -> `PushService.pushNotifications`, 200 ids per run like the trigger's chunks.                                                                                                                                                                                                                                                 |
| `notify_private.on_member`                                      | `AlertsListener.onMemberLinked` (`club.member.linked`): an active member got a new sign-in -> owners and admins except that person; `member_joined`, key `join:<memberId>`.                                                                                                                                                                                                           |
| `notify_private.on_transaction`                                 | `AlertsListener.onTransaction` (`money.transaction.created`): money in, active, dated in the last 7 days (UTC) -> owners, admins and treasurers except whoever entered it, and the member who paid when they have a sign-in and didn't enter it; `payment`, key `tx:<id>`.                                                                                                            |
| `notify_private.on_match`                                       | `AlertsListener.onMatch` (`match.changed`): matches starting no more than 2 days ago. Goes live and scored by us -> `match_live` (`live:<id>`); completed with a result (new, newly completed, or the result filled in) -> `match_result` (`result:<id>`); the whole club except the scorer.                                                                                          |
| `notify_private.on_billing`                                     | `AlertsListener.onBilling` (`billing.event.created`): `plan_changed` (on Pro with its end date, or on Free) and `trial_extended` (trial still running) -> owners, admins, treasurers; key `bill:<billingEventId>`.                                                                                                                                                                    |
| `notify_private.on_payment_decided`                             | `AlertsListener.onPaymentDecided` (`billing.payment.decided`): pending -> approved (`payment_approved`) or rejected (`payment_rejected`, with the reason) -> managers; key `payreq:<id>`.                                                                                                                                                                                             |
| `notify_private.on_club_status`                                 | `AlertsListener.onClubStatus` (`club.status.changed`): paused or active again -> managers; `club_status`, no key.                                                                                                                                                                                                                                                                     |
| `notify_private.on_referred`                                    | `AlertsListener.onReferred` (`club.referred`): the first referrer only -> the inviting club's managers; `invite_used`, key `referred:<clubId>`.                                                                                                                                                                                                                                       |
| `notify_private.on_reward`                                      | `AlertsListener.onReward` (`billing.referral.rewarded`): the inviting club's managers; `pro_reward`, key `reward:<referredClubId>`.                                                                                                                                                                                                                                                   |
| `notify_private.on_announcement`                                | `AnnouncementsService.onPublished` (`platform.announcement.published`): everyone in the audience once (`announcement` or `offer`, key `ann:<id>`), then `sent_count` + n and `sent_at`.                                                                                                                                                                                               |
| `notify_private.ann_people`                                     | `AlertsRepository.announcementPeople` / `announcementReach`: same SQL, with `club_plan(c.id)` inlined (`clubIsPro`).                                                                                                                                                                                                                                                                  |
| `notify_private.ann_body`, `notify_private.ann_link`            | `annBody`, `annLink` (`announcements.service.ts`).                                                                                                                                                                                                                                                                                                                                    |
| `admin_announcement_reach`                                      | `GET /v1/admin/announcements/:announcementId/reach` -> `AnnouncementsService.reach`.                                                                                                                                                                                                                                                                                                  |
| `admin_test_announcement`                                       | `POST /v1/admin/announcements/:announcementId/test` -> `AnnouncementsService.sendTest`: same clean-up (title 80, body 400, kind, button, https link, promo code), `[Test]` title, no once-only key, link `news:` without a button.                                                                                                                                                    |
| `notify_private.sweep`                                          | `SweepService.sweep` (job `notify-sweep`): reminders to the club 30-65 minutes (`rem1:<id>:<epoch>`) and 23-25 hours (`rem24:<id>:<epoch>`) before a match; from 09:00 to 20:59 Pakistan time, to managers: Pro ending in 7 or 1 days (`proend7`, `proend1`), Pro ended in the last 2 days (`proexp`), trial ending in 2 days (`trial2`); forgets once-only keys older than 120 days. |
| `notify_private.on_match_card`                                  | `LiveFollowService.onCardChanged` (`match.card.changed`): compares with what followers last saw (if sent in the last 10 minutes, else the previous card); quiet updates at most one every 3 seconds (the rest held as pending), big moments at once.                                                                                                                                  |
| `notify_private.live_event`                                     | `liveEvent` (`live-event.ts`), line for line, keeping SQL's NULL handling.                                                                                                                                                                                                                                                                                                            |
| `notify_private.live_send`                                      | `LiveFollowService.send` (notes `live_sent`; after the result drops the follows and the note) -> `PushService.pushLive`, 400 followers per run.                                                                                                                                                                                                                                       |
| `notify_private.live_flush`                                     | `LiveFollowService.flush` (job `live-follow-catch-up`).                                                                                                                                                                                                                                                                                                                               |
| `notify_private.rs`, `pk_time`, `day`, `code_of`, `web_push_ok` | `rs`, `pkTime`, `day`, `codeOf`, `webPushOk` (`format.ts`).                                                                                                                                                                                                                                                                                                                           |
| `follow_match`                                                  | `POST /v1/public/live-follows` -> `LiveFollowService.follow`: same checks (platform, token shape, public match not ended, 20,000 followers per match), 10 matches per token with the oldest going.                                                                                                                                                                                    |
| `unfollow_match`                                                | `POST /v1/public/live-follows/unfollow` -> `LiveFollowService.unfollow`.                                                                                                                                                                                                                                                                                                              |
| `match_following`                                               | `POST /v1/public/live-follows/following` -> `LiveFollowService.following`.                                                                                                                                                                                                                                                                                                            |
| `live_drop_tokens`                                              | `LiveFollowRepository.dropTokens`, called by `PushService.pushLive` for phones and browsers that are gone.                                                                                                                                                                                                                                                                            |
| `mark_notifications_read`                                       | `POST /v1/notifications/read` -> `InboxService.markRead`.                                                                                                                                                                                                                                                                                                                             |
| `register_push_token`                                           | `POST /v1/push-tokens` -> `InboxService.registerToken`: the token moves to whoever signed in last; device cut to 80.                                                                                                                                                                                                                                                                  |
| `unregister_push_token`                                         | `POST /v1/push-tokens/unregister` -> `InboxService.unregisterToken`.                                                                                                                                                                                                                                                                                                                  |
| `web_push_key`                                                  | `GET /v1/public/web-push-key` -> `VapidKeys.publicKey`.                                                                                                                                                                                                                                                                                                                               |
| `push_vapid`, `push_vapid_set`                                  | `NotificationsRepository.vapidPair` / `saveVapidPairIfNone` (the first pair saved wins), used by `VapidKeys`.                                                                                                                                                                                                                                                                         |
| `push_secret_ok`, `notify_private.set_push`                     | Not needed: they let the database call push-send over pg_net (URL and secret in `notify_private.config.push_url` / `push_secret`). Sending now happens inside the API; those columns are unused.                                                                                                                                                                                      |

### Triggers

| Legacy trigger                                                      | Event (emitted by)                                   | Listener               |
| ------------------------------------------------------------------- | ---------------------------------------------------- | ---------------------- |
| `notifications_push` (after insert on notifications, per statement) | `notifications.created` (`NotifyService`)            | `DeliveryListener`     |
| `club_members_notify` (insert, update of `profile_id`)              | `club.member.linked` (clubs: create club, join club) | `AlertsListener`       |
| `transactions_notify` (insert)                                      | `money.transaction.created` (clubs)                  | `AlertsListener`       |
| `matches_notify` (insert, update of status, result)                 | `match.changed` (cricket)                            | `AlertsListener`       |
| `matches_live_push` (update of `public_card`)                       | `match.card.changed` (cricket)                       | `LiveFollowService`    |
| `billing_events_notify` (insert)                                    | `billing.event.created` (billing)                    | `AlertsListener`       |
| `payment_requests_notify` (update of status)                        | `billing.payment.decided` (billing)                  | `AlertsListener`       |
| `clubs_status_notify` (update of status)                            | `club.status.changed` (platform)                     | `AlertsListener`       |
| `clubs_referred_notify` (update of `referred_by`)                   | `club.referred` (billing)                            | `AlertsListener`       |
| `referral_rewards_notify` (insert)                                  | `billing.referral.rewarded` (billing)                | `AlertsListener`       |
| `announcements_notify` (insert, update of `published`)              | `platform.announcement.published` (platform)         | `AnnouncementsService` |

### Policies, grants, realtime

| Legacy                                                                                                                                 | New                                                                                                                               |
| -------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------- |
| notifications "own notifications" (select), "mark own read" (update, granted on `read_at` only), "delete own"; no inserts from clients | `@Authenticated()` routes, each query scoped by the person (`NotificationsRepository`); rows are only written by `NotifyService`. |
| notification_prefs "own prefs" (granted select, insert, update)                                                                        | `GET` / `PUT /v1/notification-prefs` on the person's own row.                                                                     |
| push_tokens "own tokens" (select; writes only through the functions)                                                                   | `GET /v1/push-tokens`; writes only through `POST /v1/push-tokens` and `/unregister`.                                              |
| `notifications` in the supabase_realtime publication (app channel `notices-<user>`, inserts with `user_id=eq`)                         | Room `user:<id>`, event `notification.created` (see below).                                                                       |

### push-send Edge Function

| push-send                                                                                                                                                                                                                                                    | New                                                                                                       |
| ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ | --------------------------------------------------------------------------------------------------------- |
| `{ids}`: unpushed inbox rows to every phone of their person (FCM HTTP v1): muted groups skipped, the `quiet` channel in quiet hours (Pakistan time, on by default 23 to 7), data only for "rich" devices, unread badge, gone tokens deleted, `pushed_at` set | `PushService.pushNotifications` (`GROUP`, `quietNow`, `noticeMessage`) and `FcmClient`                    |
| `{live, to}`: a followed match's score to phones (FCM data) and browsers (empty web push)                                                                                                                                                                    | `PushService.pushLive` (`liveData`) and `WebPushClient`                                                   |
| Google sign-in (RS256 JWT, cached access token)                                                                                                                                                                                                              | `FcmClient` (`googleAssertion`)                                                                           |
| VAPID key pair read with `push_vapid`, made and saved with `push_vapid_set` the first time; `{init: true}` made it after set-up                                                                                                                              | `VapidKeys`: made the first time it is needed (the key endpoint or the first web push); `init` not needed |
| VAPID JWT and the push (TTL, Urgency, Topic), to browsers' push services only                                                                                                                                                                                | `vapidAuthorization` (`web-push-crypto.ts`), `WebPushClient.send`                                         |
| `x-push-secret` header checked with `push_secret_ok`                                                                                                                                                                                                         | Not needed: no HTTP hop between the database and the sender                                               |

### Crons

| Legacy cron                                                             | New                                                                                       |
| ----------------------------------------------------------------------- | ----------------------------------------------------------------------------------------- |
| `notify-sweep` (`*/5 * * * *`, `notify_private.sweep()`)                | `NotificationsJobs.sweep`, same schedule (UTC) -> `SweepService.sweep`                    |
| `live-follow-catch-up` (every 5 seconds, `notify_private.live_flush()`) | `NotificationsJobs.liveCatchUp` (`*/5 * * * * *`) -> `LiveFollowService.flush`            |
| `live-follow-cleanup` (`17 3 * * *`, follows older than 3 days)         | `NotificationsJobs.liveFollowCleanup`, same schedule (UTC) -> `LiveFollowService.cleanup` |

Each runs through `JobRunner.exclusive` (one instance at a time, a Postgres advisory lock), only
where `JOBS_ENABLED` is on (the default). `cron-log-trim`, from the same migration, is in the
platform area.

### Writes to other areas' tables

`AlertsRepository.noteAnnouncementSent` writes `announcements.sent_count` and `sent_at` (the
platform area's table), as `on_announcement` did. Everything else here only reads other areas'
rows (members, clubs, ledger, matches, payment requests, rewards, announcements).

## Events and realtime

- `AlertsListener`: `club.member.linked`, `money.transaction.created`, `match.changed`,
  `billing.event.created`, `billing.payment.decided`, `club.status.changed`, `club.referred`,
  `billing.referral.rewarded`. Each loads the current rows by id and writes through `NotifyService`.
- `AnnouncementsService`: `platform.announcement.published`.
- `LiveFollowService`: `match.card.changed` (pushes to followers only, no inbox rows).
- `DeliveryListener`: `notifications.created`, which `NotifyService` emits for rows from any area
  (support and live call it too).

Realtime: room `user:<id>` (only that person may join; registered in `RealtimeModule`), event
`notification.created` with `{ notification, unread }`: the row as `GET /v1/notifications` returns
it, and the person's new unread count for the bell. Reading, unreading and deleting publish
nothing (the app only listened to inserts).

## Settings

Read from the environment by `NotificationsConfig` (`notifications.config.ts`), not yet from
`src/config/env.ts` or `.env.example`. A bad value stops the app at start-up.

| Variable              | Meaning                                                                                                                                                                          | Default                                                                                           |
| --------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------- |
| `FCM_SERVICE_ACCOUNT` | The Firebase service account JSON (the whole file, or the file in base64) for FCM HTTP v1, with `project_id`, `client_email` and `private_key`; same value as push-send's secret | unset: nothing goes to phones and rows stay unpushed; the inbox, realtime and web push still work |
| `WEB_PUSH_SUBJECT`    | The VAPID `sub` claim, `https:` or `mailto:`                                                                                                                                     | `https://cricket.fawadiqbal.dev/` (push-send's fixed value)                                       |
| `PUSH_TIMEOUT_MS`     | Timeout of each call to Google or a browser's push service                                                                                                                       | `10000`                                                                                           |

VAPID keys are not settings: the pair lives in `notify_private.config` (`vapid_public`, and
`vapid_private` as a JWK; `notifyConfig` in `src/database/schema/notifications.ts`), where
push-send kept it. It is made the first time it is needed and the first pair saved wins. A pair
imported from Supabase keeps working (`vapidPrivateKey` reads push-send's WebCrypto JWK), so
browsers that subscribed before keep getting pushes.

## Where it differs from the legacy backend

- Alerts are written after the change commits, each in its own transaction, and a failing alert is
  logged without undoing the change. The legacy triggers ran inside the change; `on_member`,
  `on_transaction`, `on_match`, `on_referred`, `on_reward` and `on_announcement` had no exception
  handler, so an error there failed the write.
- A match's live updates are handled one at a time, in save order, by an in-memory queue in each
  API process; `on_match_card` ran inside the scorer's transaction.
- Browsers get live pushes without `FCM_SERVICE_ACCOUNT`, and `GET /v1/public/web-push-key` makes
  the key pair when there is none. Legacy `live_send` sent nothing until `set_push` had stored
  push-send's URL, and `web_push_key` returned null until push-send had made a pair (the page took
  that as alerts being off).
- At most 10 inbox rows (and 20 live pushes) are sent at a time, each call with a timeout; push-send
  sent everything at once with no timeout. If Google refuses the service account, nothing is marked
  pushed, as when push-send failed.
- `POST /v1/public/live-follows` answers errors instead of `{ok: false, why}`: 400
  `FOLLOW_PLATFORM_INVALID` / `PUSH_TOKEN_INVALID`, 404 `MATCH_NOT_FOUND`, 422 `MATCH_ENDED` /
  `MATCH_FOLLOWERS_FULL`, each with the legacy reason in `details.why`; success is
  `{matchId, code, status}`. Unfollow and following answer `{removed}` and `{codes}`.
- The inbox is cursor-paged (50 by default, 200 at most); the app read the newest 150 in one
  request. Deleting a notification that isn't yours or doesn't exist is a 404; PostgREST quietly
  deleted nothing.
- `GET /v1/notification-prefs` answers the defaults (`updatedAt: null`) when nothing is saved, where
  the table read found no row. `muted` is trimmed, de-duplicated and limited to 20 groups of 40
  characters.
- `POST /v1/push-tokens` and `/unregister` refuse an empty token (400; the functions did nothing);
  tokens over 4,096 characters and device names over 500 are refused too (the device is still cut
  to 80).
- Reach and test work on an announcement (`:announcementId`, or `new`), the form's fields winning
  over the saved ones. An unknown audience is a 400 (the function counted 0), no audience at all 400
  `ANNOUNCEMENT_AUDIENCE_REQUIRED`, an unknown announcement 404 `ANNOUNCEMENT_NOT_FOUND`, and a
  test without a title 422 `ANNOUNCEMENT_TITLE_REQUIRED` with the legacy words "Write a title
  first" (the function raised a database error).
