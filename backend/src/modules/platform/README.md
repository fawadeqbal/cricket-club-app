# platform

The admin panel's back office: the signed-in admin and the admin team, the dashboard, every club
(list, club page, rename, pause, notes, delete), every account, the panel's audit log, the app
settings (download links, payment accounts, invite rewards), the website's config and
announcements. Ports the Supabase side of: platform_admin, admin_panel, app_settings,
site_config_auto_reminders, admin_users and the announcement parts of admin_alerts.

| File | What |
|---|---|
| `admin-team.controller.ts` | `/v1/admin/me`, `/v1/admin/admins`: the signed-in admin, the team, add and remove admins |
| `admin-dashboard.controller.ts` | `/v1/admin/dashboard` |
| `admin-clubs.controller.ts` | `/v1/admin/clubs`: list, club page, name and city, status, notes, delete |
| `admin-users.controller.ts` | `/v1/admin/users` |
| `admin-log.controller.ts` | `/v1/admin/log`: read and write the audit log |
| `settings.controller.ts` | `/v1/admin/settings`, `/v1/settings`, `/v1/public/site-config` |
| `announcements.controller.ts` | `/v1/admin/announcements` |
| `*.service.ts` | the rules (legacy functions, policies and triggers) |
| `*.repository.ts` | SQL (the dashboard keeps the legacy query as is) |
| `paging.ts` | keyset cursors for the lists that grow without bound |

## Endpoints

Platform roles: owner, billing, support (`src/modules/access/permissions.ts`). `View` = every admin.

| Method and path | Access | Replaces |
|---|---|---|
| `GET /v1/admin/me` | platform `View` (non-admins 403) | admin `lib/auth.ts`: `platform_admins.select('role').eq('user_id', me)`; returns the role and its platform permissions |
| `GET /v1/admin/dashboard?days=7` | platform `View` | `admin_dashboard(p_days)` + the panel's `support_tickets` count for the sidebar badge |
| `GET /v1/admin/clubs` | platform `View` | `admin_clubs()` + the panel's `clubs.select('id, invite_code, club_members(phone, role)')` (cursor-paged) |
| `GET /v1/admin/clubs/:clubId` | platform `View` | the panel's club page: `club_members`, `matches` (300), `payment_requests`, `tournaments`, `billing_events` (200), `teams` with player counts (RLS "platform reads ...") |
| `PATCH /v1/admin/clubs/:clubId` | platform `ClubsManage` (owner, support) | `clubs.update({name, city})` (RLS "platform edits clubs") |
| `PUT /v1/admin/clubs/:clubId/status` | platform `ClubsManage` (owner, support) | `admin_set_status(p_club, p_status, p_reason)` + trigger `clubs_status_notify` |
| `PUT /v1/admin/clubs/:clubId/notes` | platform `View` (every admin, as before) | `admin_set_notes(p_club, p_notes)` |
| `DELETE /v1/admin/clubs/:clubId?confirm=DELETE` | platform `ClubsDelete` (owner) | `admin_delete_club(p_club)` |
| `GET /v1/admin/admins` | platform `View` | `admin_team()` |
| `POST /v1/admin/admins` | platform `AdminsManage` (owner) | `admin_add_admin(p_email, p_role)` |
| `DELETE /v1/admin/admins/:userId` | platform `AdminsManage` (owner) | `admin_remove_admin(p_user)` |
| `GET /v1/admin/users` | platform `View` | `admin_users()` (cursor-paged) |
| `GET /v1/admin/log` | platform `View` | `admin_actions.select('*').order('at', desc)` (RLS "admins read admin actions"; cursor-paged) |
| `POST /v1/admin/log` | platform `View` | `admin_log(p_action, p_target_type, p_target_id, p_target_name, p_summary)` |
| `GET /v1/admin/settings` | platform `View` | the panel's `app_settings.select('*')` |
| `PATCH /v1/admin/settings` | platform `SettingsManage`, then owner only (service) | `app_settings.update(...)` (RLS "owner edits app settings") + trigger `t_touch` |
| `GET /v1/settings` | public | the app's `app_settings.select('pay_methods, pay_note, pay_whatsapp')` (RLS: anyone reads app settings) |
| `GET /v1/public/site-config` | public | `public_site_config()` (web_site/site.js, web_site/download/index.html) |
| `GET /v1/admin/announcements` | platform `View` | `announcements.select('*').order('created_at', desc)` |
| `POST /v1/admin/announcements` | platform `AnnouncementsManage` (owner, support) | `announcements.insert(...)` + trigger `announcements_notify` |
| `PATCH /v1/admin/announcements/:announcementId` | platform `AnnouncementsManage` | `announcements.update(...)` + trigger `announcements_notify` |
| `DELETE /v1/admin/announcements/:announcementId` | platform `AnnouncementsManage` | `announcements.delete()` |

Not here, by design: `/v1/admin/clubs/:clubId/plan` and `/trial` (billing),
`/v1/admin/users/:userId/sessions` (auth), `/v1/admin/announcements/:announcementId/reach` and
`/test` (notifications).

## Legacy -> new

### Functions

| Legacy | New |
|---|---|
| `admin_add_admin(p_email, p_role)` | `POST /v1/admin/admins` -> `AdminTeamService.add`. Owner only. Same checks in the same order: `Unknown role` (400 `UNKNOWN_ROLE`), the account by `lower(email) = lower(trim(p_email))` (404 `ACCOUNT_NOT_FOUND` "No account with this e-mail. Ask them to sign in once first."), the last owner can't get another role (422 `LAST_OWNER` "There must always be one owner."), then insert or change the role and log `admin.add` (`target_name` = the e-mail as typed, `summary` = `Role: <role>`). Owner rows are locked while checking, so two owners can't demote each other at once. Returns the team row. |
| `admin_remove_admin(p_user)` | `DELETE /v1/admin/admins/:userId` -> `AdminTeamService.remove`. Owner only; `LAST_OWNER` as before; new: 422 `CANNOT_REMOVE_SELF` "You can't remove yourself from the admin team." (the panel never showed Remove on your own row). Logs `admin.remove` with the account's e-mail (or '') and "Removed from the admin panel", also when the person wasn't an admin (as before). The app account stays. |
| `admin_team()` | `GET /v1/admin/admins`: `userId, email, name, role, createdAt, lastSignInAt`, oldest first. |
| `admin_clubs()` | `GET /v1/admin/clubs` -> `AdminClubsRepository.list`: every column of the legacy rows (owner name and e-mail, active members, active ledger entries, money in and out, matches, matches this month (from the 1st, midnight UTC, as on Supabase), tournaments, last activity, notes, pending payments) plus `inviteCode` and `ownerPhone`, which the panel read from `clubs` beside it, and `suspendedReason`. Newest first, cursor-paged (`PageQuery`). |
| `admin_dashboard(p_days)` | `GET /v1/admin/dashboard` -> `DashboardRepository.numbers`: the same SQL, in a read-only transaction with `set local time zone 'UTC'` so days start at midnight UTC as on Supabase. `days` is kept within 1..365 (as before) and returned. Adds `queues.supportToAnswer` (open tickets, or an unread reply on a ticket that isn't closed: the panel's own count). |
| `admin_set_status(p_club, p_status, p_reason)` | `PUT /v1/admin/clubs/:clubId/status` -> `AdminClubsService.setStatus`. Owner and support. A blank reason is stored as null (the panel sent `reason \|\| null`). Emits `club.status.changed` after commit, only when the status really changed (legacy `on_club_status` told the club once per change). 404 `CLUB_NOT_FOUND` for an unknown club (legacy updated nothing silently). |
| `admin_set_notes(p_club, p_notes)` | `PUT /v1/admin/clubs/:clubId/notes`. Every admin (legacy `is_platform_admin()` with no role list); null clears them (`coalesce(p_notes, '')`). 404 `CLUB_NOT_FOUND` for an unknown club. |
| `admin_delete_club(p_club)` | `DELETE /v1/admin/clubs/:clubId?confirm=DELETE` -> `AdminClubsService.delete`. Owner only. New: `?confirm=DELETE` is required (400 `CONFIRMATION_REQUIRED` "Type DELETE to confirm deleting the club."; the panel already made people type DELETE). 404 `CLUB_NOT_FOUND` "Club not found". Deletes the club (everything in it goes by foreign-key cascade), then the club's `audit_log` rows (no foreign key), and logs `club.delete` with the club's name, all in one transaction. The `app.deleting_club` flag is not needed: nothing guards ledger deletes in the database any more. |
| `admin_log(...)` | `POST /v1/admin/log` -> `AdminLogService.record`: any admin, as the caller; blanks become '', the summary keeps its first 500 characters. The panel keeps logging its direct edits here (`club.update`, `club.notes`, `club.suspend`, `club.reactivate`, `settings.*`, `announcement.*`), as before; the API writes `admin_actions` itself only where the legacy functions did (`admin.add`, `admin.remove`, `club.delete`). |
| `admin_users()` | `GET /v1/admin/users` -> `AdminUsersRepository.list`: same columns (`id` for `user_id`), same name fallbacks (profile, metadata name, full_name, first roster name, e-mail's first part), devices = live `auth.sessions`, `isAdmin`, clubs (owner first, then by name). `providers` from the app metadata as before; accounts made by this API have none, so they show `['email']` (they sign in with their e-mail). Newest first, cursor-paged. |
| `public_site_config()` | `GET /v1/public/site-config`: `apkUrl, playUrl, version, apkSize, updatedAt, plans.{free,pro}` (same fields, camelCase). |
| `app_settings_touch()` (trigger `t_touch`) | `updatedAt` updates itself (`$onUpdate`); `SettingsRepository.update` sets `updatedBy` to the caller. |
| `is_platform_admin(roles)` | `@RequirePlatform(PlatformPermission.X)` (access module) on every route; `GET /v1/admin/me` for the panel's own check. |
| `admin_streams()`, `admin_stop_stream()` | Not here: live area. |
| `admin_support_tickets()`, `admin_support_thread()`, `admin_support_reply()`, `admin_support_set()` | Not here: support area. |

### Policies (RLS)

| Legacy | New |
|---|---|
| `platform_admins`: admins read | `GET /v1/admin/admins`, `GET /v1/admin/me` (`View`) |
| `platform_admins`: owner manages | `POST`/`DELETE /v1/admin/admins` (`AdminsManage`) |
| `admin_actions`: admins read | `GET /v1/admin/log` (`View`); rows are only written by the service (no other insert route) |
| `announcements`: owner and support write | `AnnouncementsManage` on create, edit, delete |
| `announcements`: read when published, or by an admin | Admins: `GET /v1/admin/announcements` (`View`). Published ones for everyone: not needed, no client read the table (people get them as notifications). |
| `app_settings`: anyone reads | `GET /v1/settings` (public; without `updatedBy`), `GET /v1/admin/settings` (`View`) |
| `app_settings`: owner edits | `PATCH /v1/admin/settings`: `SettingsManage` on the route, then `SettingsService.update` refuses anyone but an owner (403 `PLATFORM_PERMISSION_REQUIRED` "Only an owner can change payment accounts." / "the website settings." / "invite rewards." / "the app settings."), because `SettingsManage` also includes support. |
| `clubs`: platform reads | `GET /v1/admin/clubs`, `GET /v1/admin/clubs/:clubId` (`View`) |
| `clubs`: platform edits (owner, support) | `PATCH /v1/admin/clubs/:clubId` (`ClubsManage`): name and city, what the panel edits. Plan and trial are billing's routes. |
| platform reads `club_members`, `matches`, `payment_requests`, `tournaments`, `billing_events`, `teams`, `players` (club page) | `GET /v1/admin/clubs/:clubId` (`View`). The panel's cross-club pages (members, matches, money, ...) belong to those areas. |

### Triggers, crons, buckets, defaults

| Legacy | New |
|---|---|
| `announcements_notify` (after insert or update of `published`, `notify_private.on_announcement`) | `AnnouncementsService` emits `platform.announcement.published { announcementId }` after commit when one is created published or goes from unpublished to published. The notifications area sends it (once per person, key `ann:<id>`) and fills `sent_count`/`sent_at`. |
| `clubs_status_notify` (`notify_private.on_club_status`) | `club.status.changed { clubId, status, previousStatus, reason }` from `AdminClubsService.setStatus` (the only place a club's status changes); the notifications area tells the club. |
| `t_touch` on `app_settings` | see `app_settings_touch` above |
| `admin_actions_billing` (`admin_actions_from_billing`) | Not here: billing area. |
| cron `cron-log-trim` | Not needed: it trimmed pg_cron's own run log (`cron.job_run_details`); the API's jobs don't write that table. |
| `admin_actions.actor` default `auth.uid()` | the service passes the caller's id |
| `app_settings.updated_by` default `auth.uid()` | the service passes the caller's id |
| buckets | none in this area |

## Writes to other areas' tables

Only where the legacy SQL did the same:

- `clubs` (clubs area): name and city (RLS "platform edits clubs"), `status`/`suspended_reason`
  (`admin_set_status`), `notes` (`admin_set_notes`), delete (`admin_delete_club`).
- `audit_log` (clubs area): a deleted club's rows (`admin_delete_club`).

## Events, realtime, jobs

- Emits `club.status.changed` and `platform.announcement.published`, after commit.
- Listens to nothing; no realtime rooms; no jobs.

## Different from before

- Lists that grow without bound (clubs, users, audit log) are cursor-paged (`?limit=&cursor=`,
  `{ items, nextCursor }`); before, the panel fetched everything (`admin_actions` up to its limit).
- Money keys end in `Pkr`: dashboard `revenue` -> `revenuePkr`, `mrr` -> `mrrPkr`; clubs
  `money_in`/`money_out` -> `moneyInPkr`/`moneyOutPkr`. The dashboard also returns `days`, and
  `generatedAt` comes from the API's clock.
- Refusals by role use the access guard's 403 `PLATFORM_PERMISSION_REQUIRED` ("Only platform admins
  with this permission can do this") instead of "Only an owner can add admins", "Only an owner can
  remove admins", "Only an owner can delete a club", "Not allowed" (the panel hides those actions).
- Deleting a club needs `?confirm=DELETE`; removing yourself from the team is refused; status,
  notes and rename answer 404 for a club that doesn't exist.
- `pay_methods` is stored with the app's snake_case keys (`account_name`, `account_number`) as before,
  and sent and accepted in camelCase (`accountName`, `accountNumber`).
- Announcements: the panel's form rules are checked by the API too (title 1..80, body 1..400,
  promo code letters, numbers, `_` and `-` up to 24, saved in capitals as the panel did, a "web
  page" button needs an `https://` link, 400 `INVALID_URL` "Use a full https:// link"). The link is
  only kept with a "web page" button.
- App settings: links must be `https://` (the panel's check, 400 "Use a full https:// link"),
  invite rewards within the database's ranges (0..365 days, 0..90 %, 0..100 a year).
