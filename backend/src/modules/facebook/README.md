# facebook

Facebook for the club's live streams: connecting pages and profiles (one Facebook Login, the
owner picks what to use), the live videos a camera link streams to (its main place and up to two
more), checks that a page or profile may go live, fans on the stream (viewers, reactions, comments,
poll votes) and the scorer's actions on comments, phone lives of older apps and the relay's
stand-ins for them, the relay's Graph queue (the accounts service), the stale-lives sweep and the
login watch. Ports `fb_private.*` and the public fb\_/fan\_/relay/studio functions of the
migrations fb_connect, fb_profile, fb_audience, fb_profile_privacy, fb_live_timeout,
fb_live_retry_wait, fb_fans, fb_accounts, fan_actions, fb_login_elsewhere, fan_commentary,
live_everywhere, lives_kept, phone_score_screen, web_first, accounts_service, live_hardening (login
watch), and the `fb-oauth` Edge Function.

| File                                     | What                                                                                                                                  |
| ---------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------- |
| `facebook.controller.ts`                 | what the app calls: connecting, accounts, checks, phone lives, fan actions, the live's link                                           |
| `facebook-relay.controller.ts`           | `/v1/relay/...` (`x-relay-secret`): stream targets, reports, studio fans and comments, stand-ins, the accounts service queue          |
| `facebook-public.controller.ts`          | the camera page's fans (by camera token) and Facebook Login's redirect (`GET /v1/facebook/oauth`, HTML and redirects)                 |
| `graph.client.ts`                        | the only code that talks to Facebook (`fetch`, timeout, usage headers); tests replace it                                              |
| `fb-graph.service.ts`                    | `call()` (now or queued), the after-step registry, `finish()`, usage (`note_usage`, `usage_pct`)                                      |
| `fb-lives.service.ts`                    | a camera's live videos: make, check, end, on air, and the after-steps `live_made`, `live_status`, `permalink`, `first_comment`, `cap` |
| `fb-relay.service.ts`                    | `relay_target`, `relay_targets`, `relay_report`                                                                                       |
| `fb-fans.service.ts`                     | fans and comments, the after-step `fans_read`, `fan_act`, `fan_live_url`                                                              |
| `fb-phone.service.ts`                    | phone lives, `fb_stream_url`, stand-ins                                                                                               |
| `fb-connect.service.ts`                  | connect start/offer/save/result/options/choose, `live_accounts`, `fb_check_live(s)`, forgetting pages and people                      |
| `fb-oauth.service.ts`                    | the `fb-oauth` Edge Function: Facebook Login, token exchange, the pages and profile found                                             |
| `fb-accounts.service.ts`                 | `accounts_claim`, `accounts_done`                                                                                                     |
| `fb-jobs.service.ts`                     | the crons (end-stale-lives, fb-login-watch) and the event listeners                                                                   |
| `fb.repository.ts`, `fb-*.repository.ts` | SQL for `fb_private.*` and the live area's rows these functions wrote (see "Writes to other areas")                                   |
| `fb-text.ts`                             | pure helpers: `error_text`, `is_busy`, `busy_wait`, `busy_text`, `live_verdict`, `profile_privacy`, `fans_fields`, text casts         |
| `facebook.config.ts`                     | the area's settings (env, below)                                                                                                      |

## How Facebook is called now

- **One transport.** `GraphClient.request(base, method, path, params)` is the only place that
  calls Facebook: GET with the params in the query, POST as a form; strings as they are, anything
  else as JSON (as `extensions.urlencode` did); `FB_GRAPH_TIMEOUT_MS` per call (legacy curl timeout
  5 s). It never throws: no answer is `status 0` with "Facebook didn't answer: ...", as the relay's
  accounts service says it. It returns Facebook's `x-app-usage` / `x-business-use-case-usage`
  headers.
- **Page calls** use the Graph address in `fb_private.config.graph` (still a database row, as
  today). Every answer goes through `note_usage`: usage headers into `fb_private.config.usage`, and
  a request-limit answer (`#4, #17, #32, #613, #80001`) sets `busy_until` 5 minutes ahead.
  `usage_pct()` is 100 while busy, else the highest share of any allowance from the last 15
  minutes. Fans reads slow down at 50%, stop at 75%; checks stop at 75% (`fb_check_lives` at 50%);
  fan actions stop at 90%.
- **Now or queued (`FbGraph.call`).** As `fb_private.call`: while the relay's accounts service has
  been heard from in the last 30 s (`relay_private.config.accounts_seen_at`), the call is written to
  `fb_private.jobs` (one open job per `key`, e.g. `make:<camera>`, `status:<camera>`,
  `fans:<live>`, `end:<live>`; the page token is never stored) and the caller returns; otherwise it
  is made now with the page's token. Either way the named **after-step** finishes it with
  Facebook's answer, so each step is written once: `live_made`, `live_status`, `permalink`,
  `first_comment`, `cap` (registered by `FbLives`) and `fans_read` (`FbFans`), in
  `onModuleInit` (legacy `run_after` called `fb_private.after_<name>` by name). An unknown name
  fails with `bad handler <name>`.
- **The accounts service** (`relay/accounts/accounts.js`) claims jobs (`POST
/v1/relay/accounts/claim`: queued ones, or running ones nobody answered for 60 s; each with the
  page token added; a job whose page token is gone is finished at once as Facebook's code 190;
  jobs tried three times are given up with status 0; done jobs older than a day are deleted), makes
  the calls, and hands each answer back (`POST /v1/relay/accounts/jobs/:id/done`, with the usage
  headers). `finish()` stores the answer once (`running` -> `done`) and runs the after-step; a step
  that fails is noted on the job (`note`) and never undoes the answer.
- **Waits after refusals** stay per place: a new video is asked for again 30 s after a refusal,
  2/4/8/15 minutes after request limits (`busy_count`), 10 minutes for an extra place that can't go
  live yet (followers, age); a live video is re-checked at most every 90 s.
- **Login (OAuth)** calls use `FB_OAUTH_GRAPH_URL` and refuse on any error, like the Edge
  Function (Facebook's own words only, never the URL: it holds the secret and tokens).

## Endpoints

| Method and path                                                                                                                                 | Access                                                                                                                          | Replaces                                                                                                                                            |
| ----------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------- |
| `POST /v1/clubs/:clubId/facebook/connect` `{kind?: page\|profile\|all}` -> 201 `{state, url, elsewhereUrl}`                                     | club `LiveManage`, then owner or admin (403 "Only the club owner or an admin can connect Facebook."), Pro (403 `PLAN_REQUIRED`) | `fb_connect_start` (+ the app's `fbConnectUrl` / `fbConnectElsewhereUrl`: `url` ends in `.x` for `all`, `.u` for a profile; `elsewhereUrl` in `.r`) |
| `GET /v1/facebook/oauth?state=&code=&error=&for=`                                                                                               | public (the one-time state is the check)                                                                                        | the `fb-oauth` Edge Function (HTML pages and 302s, `Cache-Control: no-store`)                                                                       |
| `GET /v1/clubs/:clubId/facebook/connect/states/:state` -> `{state: ok, choice}` \| `{state: waiting}` \| `{state: expired}`                     | club `LiveManage`, owner or admin once found                                                                                    | `fb_connect_result`                                                                                                                                 |
| `GET /v1/clubs/:clubId/facebook/connect/choices/:choice` -> `{state: ok, account, items[{id, name, kind, category, on}]}` \| `{state: expired}` | club `LiveManage`, owner or admin once found                                                                                    | `fb_connect_options`                                                                                                                                |
| `POST /v1/clubs/:clubId/facebook/connect/choices/:choice` `{ids}` -> `{state: ok, names}` \| `{state: expired}`                                 | club `LiveManage`, owner or admin, Pro when anything is picked                                                                  | `fb_connect_choose`                                                                                                                                 |
| `GET /v1/clubs/:clubId/facebook/accounts` -> `[{provider, accountId, name, places, loginEnds}]`                                                 | club `LiveManage` (owner, admin, scorer)                                                                                        | `live_accounts`                                                                                                                                     |
| `POST /v1/clubs/:clubId/facebook/check-lives` -> `{checked}`                                                                                    | club `LiveManage`                                                                                                               | `fb_check_lives` (returned nothing)                                                                                                                 |
| `POST /v1/facebook/destinations/:destinationId/check` `{force?}` -> the verdict `{ok, reason?, n?, at, cap?, message?}`                         | club `LiveManage` via `destination`                                                                                             | `fb_check_live`                                                                                                                                     |
| `POST /v1/facebook/destinations/:destinationId/stream-url` `{title?, description?}` -> `{url}`                                                  | club `LiveManage` via `destination`, Pro                                                                                        | `fb_stream_url` (older apps)                                                                                                                        |
| `POST /v1/facebook/destinations/:destinationId/phone-lives` `{matchId?, title?, description?}` -> `{url, liveId, resumed, mode, wait}`          | club `LiveManage` via `destination`, Pro                                                                                        | `fb_phone_live` (older apps)                                                                                                                        |
| `POST /v1/clubs/:clubId/facebook/phone-lives/:liveId/seen` `{away?, overlay?}` -> `{standIn, mode}` \| `{ended: true}`                          | club `LiveManage`; another club's live 404 `PHONE_LIVE_NOT_FOUND`                                                               | both `fb_phone_seen` versions (without `away`: the older one, time only)                                                                            |
| `POST /v1/clubs/:clubId/facebook/phone-lives/:liveId/mode` `{mode: auto\|score, overlay?}` -> `{mode, standIn, wait}` \| `{ended: true}`        | club `LiveManage`                                                                                                               | `fb_phone_mode`                                                                                                                                     |
| `POST /v1/clubs/:clubId/facebook/phone-lives/:liveId/end` -> 204                                                                                | club `LiveManage`                                                                                                               | `fb_phone_end`                                                                                                                                      |
| `POST /v1/cameras/:cameraId/facebook/fan-actions` `{action, comment?, message?}` -> `{ok: true, id}` \| `{ok: false, error}`                    | club `LiveManage` via `camera`                                                                                                  | `fan_act`                                                                                                                                           |
| `GET /v1/cameras/:cameraId/facebook/live-url` -> `{url}`                                                                                        | club `LiveManage` via `camera`                                                                                                  | `fan_live_url`                                                                                                                                      |
| `GET /v1/public/facebook/cameras/:token/fans` -> `{fans}`                                                                                       | public (camera token; unknown token: `{fans: null}`)                                                                            | `camera_fans` (web_public/pub/cam.js)                                                                                                               |
| `POST /v1/relay/facebook/target` `{token}` -> `{url}`                                                                                           | relay (`x-relay-secret`)                                                                                                        | `relay_target`                                                                                                                                      |
| `POST /v1/relay/facebook/targets` `{token}` -> `[{dest, url, main}]`                                                                            | relay                                                                                                                           | `relay_targets`                                                                                                                                     |
| `POST /v1/relay/facebook/report` `{token, state: sending\|retrying\|idle, note?}` -> 204                                                        | relay                                                                                                                           | `relay_report`                                                                                                                                      |
| `POST /v1/relay/facebook/fans` `{token}` -> `{fans}`                                                                                            | relay                                                                                                                           | `studio_fans`                                                                                                                                       |
| `POST /v1/relay/facebook/comments` `{token, items}` -> 204                                                                                      | relay                                                                                                                           | `studio_comments`                                                                                                                                   |
| `POST /v1/relay/facebook/comment-source` `{token}` -> `{source: {liveId, accessToken} \| null}`                                                 | relay                                                                                                                           | `studio_comment_source`                                                                                                                             |
| `GET /v1/relay/facebook/stand-ins` -> `[{id, url, overlay, mode}]`                                                                              | relay                                                                                                                           | `studio_stand_ins`                                                                                                                                  |
| `POST /v1/relay/facebook/stand-ins/:liveId/report` `{state, note?}` -> 204                                                                      | relay                                                                                                                           | `studio_stand_in_report`                                                                                                                            |
| `POST /v1/relay/accounts/claim` `{max?}` -> `{graph, jobs[{id, method, path, params}]}`                                                         | relay                                                                                                                           | `accounts_claim`                                                                                                                                    |
| `POST /v1/relay/accounts/jobs/:id/done` `{status, body, usage?}` -> 204                                                                         | relay                                                                                                                           | `accounts_done`                                                                                                                                     |

`LiveManage` is owner, admin and scorer, and (as a write permission) needs an active club, exactly
what `has_club_role(club, array['owner', 'admin', 'scorer'])` checked (it required
`clubs.status = 'active'`). Routes found through a camera or destination answer 404 for an unknown
id and 403 for another club's.

## Legacy -> new

### Public functions

| Legacy                                                       | New                                                                                                                                                                                                                                                                                                                                                                                                                           |
| ------------------------------------------------------------ | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `fb_connect_start(club, kind)`                               | `FbConnect.start`: owner/admin, Pro, kind `page`/`profile`/`all` (400 `BAD_KIND`); states older than an hour are deleted; a 48-hex one-time code.                                                                                                                                                                                                                                                                             |
| `fb_connect_offer(state, account, items)`                    | `FbConnect.offer` (called by the OAuth callback): uses up a state from the last 30 minutes; `nothing` without an account id or items; choices older than an hour are deleted; the items (with tokens) are kept under a new choice code.                                                                                                                                                                                       |
| `fb_connect_save(state, user, pages)`                        | `FbConnect.save` (older apps' pages-only / profile-only logins): saves only the kind the login was started for; tokens into `fb_private.pages`, a destination per page (new ones: empty stream key; a profile's `fb_account_id` is its id), the first becomes the default unless a connected place already is; `no_pages` when nothing fit. Pro when anything is saved.                                                       |
| `fb_connect_result(state)`                                   | `FbConnect.result`: the newest choice of the code (30 minutes) -> `ok`, else a waiting state -> `waiting`, else `expired`.                                                                                                                                                                                                                                                                                                    |
| `fb_connect_options(choice)`                                 | `FbConnect.options`: the account and items (profile first, then pages by name), `on` when already a destination; never the tokens.                                                                                                                                                                                                                                                                                            |
| `fb_connect_choose(choice, ids)`                             | `FbConnect.choose` (one transaction): the choice is used up; picked items saved as in `save`; items not picked stop being destinations (their tokens go); the default moves to the first picked unless it already is a connected place; returns the picked names.                                                                                                                                                             |
| `live_accounts(club)`                                        | `FbConnect.liveAccounts`: one row per Facebook account (else page, else destination id), places counted, the earliest login end, ordered by name.                                                                                                                                                                                                                                                                             |
| `fb_check_live(destination, force)`                          | `FbConnect.checkLive`: no token -> `{ok: false, reason: expired}`; usage >= 75% -> what was known; a page: `followers_count` (100 needed; an `age` refusal stands until a live works; `expired` kept; other errors keep what was known); a profile: only when forced or never checked, an unpublished test video, its real audience (`read_cap`), then deleted; an unnamed refusal is `{ok: null, reason: unknown, message}`. |
| `fb_check_lives(club)`                                       | `FbConnect.checkLives`: not at usage >= 50%; up to 6 connected pages (not profiles) not checked in 12 hours, oldest destination first; one failure doesn't stop the others.                                                                                                                                                                                                                                                   |
| `fb_stream_url(destination, title, description)`             | `FbPhone.streamUrl`: Pro; 422 `FB_NOT_CONNECTED` ("The Facebook page isn't connected. Connect it in More › Facebook live."); 422 `FACEBOOK_REFUSED` ("Facebook said: ...").                                                                                                                                                                                                                                                   |
| `fb_phone_live(destination, match, title, description)`      | `FbPhone.phoneLive`: the open live of that match on that page is resumed while Facebook says LIVE / LIVE_STOPPED / UNPUBLISHED (new address kept), or when Facebook is out of reach (not 200/400/404) with the old address; `wait` when the relay was standing in; otherwise it is ended ("Facebook had ended it") and a new one made.                                                                                        |
| `fb_phone_seen(live)` / `fb_phone_seen(live, away, overlay)` | `FbPhone.seen`: without `away` only the time; with it `away`, `hands_over` (set once `away` is given, true or false), the overlay when sent; `{ended: true}` once ended.                                                                                                                                                                                                                                                      |
| `fb_phone_mode(live, mode, overlay)`                         | `FbPhone.mode`: `auto`/`score` (400 `BAD_MODE` "unknown mode x"), hands over, `wait` while the relay stands in.                                                                                                                                                                                                                                                                                                               |
| `fb_phone_end(live)`                                         | `FbPhone.end` -> `end_phone_live` ("Ended in the app").                                                                                                                                                                                                                                                                                                                                                                       |
| `fan_act(camera, action, comment, message)`                  | `FbFans.act`: like/unlike/hide/unhide/reply/post/edit/delete with the same checks and messages (400 `BAD_ACTION`, `NO_SUCH_COMMENT`, `EMPTY_MESSAGE`; 403 "not the club's comment"); `{ok: false, error}` at usage >= 90%, without a live on a connected page, or when Facebook refuses; a comment from another place uses that page's token; the club's new comments are kept as `mine`.                                     |
| `fan_live_url(camera)`                                       | `FbFans.liveUrl`: asked once (`permalink_url`, made absolute) and kept.                                                                                                                                                                                                                                                                                                                                                       |
| `camera_fans(token)`                                         | `FbFans.cameraFans`: stored fans unless usable and `state = 'live'`; then `refresh_fans` and `fans_touch`; never fails. Keys camelCased (`allViewers`).                                                                                                                                                                                                                                                                       |
| `studio_fans(token, secret)`                                 | `FbFans.studioFans`: as `camera_fans` for any usable link; null otherwise.                                                                                                                                                                                                                                                                                                                                                    |
| `studio_comments(token, secret, items)`                      | `FbFans.studioComments`: at most 200, ignored otherwise; kept (message and name updated), then `fans_touch`.                                                                                                                                                                                                                                                                                                                  |
| `studio_comment_source(token, secret)`                       | `FbFans.commentSource`: the main live video and the page's token, never for a profile or an ended video.                                                                                                                                                                                                                                                                                                                      |
| `relay_target(token, secret)`                                | `FbRelay.target` / `targetFor`: usable link; a connected page or profile -> `live_target`; else the destination's stream key (`rtmp(s)://` as given, else Facebook's RTMPS server). A failure is noted "Couldn't reach Facebook (...)".                                                                                                                                                                                       |
| `relay_targets(token, secret)`                               | `FbRelay.targets`: the main place first, then the link's extra Facebook places in order (not the main destination or its page again), via `extra_target`.                                                                                                                                                                                                                                                                     |
| `relay_report(token, secret, state, note)`                   | `FbRelay.report`: 400 `BAD_STATE`; `retrying` shows Facebook's reason from the last 2 minutes; `sending` clears the error and runs `on_air`; `idle` for an unusable link ends its lives.                                                                                                                                                                                                                                      |
| `studio_stand_ins(secret)`                                   | `FbPhone.standIns`: only while the studio is on; open, with an address, made in 12 hours, seen; score mode, or handed over and away or quiet for 20 s; clubs with live streaming; oldest first.                                                                                                                                                                                                                               |
| `studio_stand_in_report(secret, live, state, note)`          | `FbPhone.standInReport`: state (20 chars) and time; `retrying` with a note writes "Relay: ..." into the live's note.                                                                                                                                                                                                                                                                                                          |
| `accounts_claim(secret, max)`                                | `FbAccounts.claim` (see "How Facebook is called now").                                                                                                                                                                                                                                                                                                                                                                        |
| `accounts_done(secret, id, status, body, usage)`             | `FbAccounts.done`: `note_usage`, then `finish`.                                                                                                                                                                                                                                                                                                                                                                               |

### fb_private

| Legacy                                                                                              | New                                                                                                                                                                        |
| --------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `graph`                                                                                             | `FbGraph.graph` -> `GraphClient.request` + `note_usage`                                                                                                                    |
| `call`                                                                                              | `FbGraph.call`                                                                                                                                                             |
| `run_after`                                                                                         | `FbGraph.runAfter` (+ `onAfter` registry)                                                                                                                                  |
| `finish`                                                                                            | `FbGraph.finish`                                                                                                                                                           |
| `accounts_on`                                                                                       | `FbGraph.accountsOn` / `FbRepository.accountsOn`                                                                                                                           |
| `note_usage`                                                                                        | `FbGraph.noteUsage`                                                                                                                                                        |
| `usage_pct`                                                                                         | `FbGraph.usagePct`                                                                                                                                                         |
| `is_busy`, `busy_wait`, `busy_text`, `error_text`, `live_verdict`, `profile_privacy`, `fans_fields` | `fb-text.ts` (`isBusy`, `busyWait`, `busyText`, `errorText`, `liveVerdict`, `profilePrivacy`, `fansFields`)                                                                |
| `live_target`, `extra_target`                                                                       | `FbLives.liveTarget`, `FbLives.extraTarget`                                                                                                                                |
| `live_params`, `post_text`                                                                          | `FbLives.liveParams`, `FbLives.postText`                                                                                                                                   |
| `place`, `note`, `extra_note`, `record_check`                                                       | `FbLives.place` / `note` / `extraNote`, `FbRepository.recordCheck`                                                                                                         |
| `end_live`                                                                                          | `FbLives.endLive` (never fails)                                                                                                                                            |
| `on_air`                                                                                            | `FbLives.onAir`                                                                                                                                                            |
| `after_live_made`, `after_live_status`, `after_permalink`, `after_first_comment`, `after_cap`       | `FbLives.afterLiveMade` / `afterLiveStatus` / `afterPermalink` / `afterFirstComment` / `afterCap`                                                                          |
| `read_cap`                                                                                          | `FbConnect.readCap`                                                                                                                                                        |
| `new_live`                                                                                          | `FbPhone.newLive`                                                                                                                                                          |
| `end_phone_live`                                                                                    | `FbPhone.endPhoneLive`                                                                                                                                                     |
| `stand_in_of`                                                                                       | `FbPhone.standInOf`                                                                                                                                                        |
| `refresh_fans`                                                                                      | `FbFans.refresh` (one read a minute per camera through `fb_private.fan_reads`, two minutes at usage >= 50%)                                                                |
| `after_fans_read`                                                                                   | `FbFans.afterFansRead` (a refused read is asked again once with the old fields, `fans2:` key)                                                                              |
| `fans_compute`, `fans_latest`, `fans_touch`                                                         | `FbFans.compute` + `FbFansRepository.writeFans` / `latest` / `touch` (same JSON: `viewers`, `all_viewers`, `peak`, `reactions`, `comments`, `latest`, `top`, `poll`, `at`) |
| `read_video`                                                                                        | not needed: no caller in the final schema (replaced by the queued `refresh_fans` + `after_fans_read`).                                                                     |
| `forget_page` (trigger `t_forget_fb_page`)                                                          | listener on `live.destination.deleted` -> `FbConnect.forgetPage`                                                                                                           |
| `sweep_lives` (cron `end-stale-lives`)                                                              | `FbJobs.sweepLives`                                                                                                                                                        |
| `login_watch` (cron `fb-login-watch`), `login_ends`                                                 | `FbJobs.loginWatch` (login end = `expires_at`, else connected + 60 days)                                                                                                   |

### Triggers, crons, grants, Edge Function

| Legacy                                                                              | New                                                                                                                                                                                                                                                                                                   |
| ----------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| trigger `t_forget_fb_page` (after delete on `live_destinations`)                    | the live area emits `live.destination.deleted` after the delete commits; `FbJobs.onDestinationDeleted` deletes the page's token unless the page has a destination again. `fb_connect_choose` emits it for the destinations it removes.                                                                |
| triggers `live_destinations_pro`, `club_live_pro` (`require_live_stream` on insert) | for this area's inserts: the Pro check in `choose` / `save` whenever something is picked or saved (the `club_live` upsert fired it on every such call).                                                                                                                                               |
| trigger `live_cameras_ended` (`fb_private.link_ended`)                              | `FbJobs.onCameraStopped` on `live.camera.stopped` (the live area emits it whenever a link stops or ends, the end-stale-links sweep included) -> `FbLives.endIfUnusable` -> `endLive`: queued for the accounts service when it runs, else a direct call after the answer (see the live area's README). |
| cron `end-stale-lives` (every minute)                                               | `@Cron('0 * * * * *')` `FbJobs.endStaleLives` -> `JobRunner.exclusive` -> `sweepLives`: up to 5 links done (unusable) with a live made in the last 12 hours, and up to 5 phone lives nothing was sent to (never seen for 5 minutes, or not seen for 30).                                              |
| cron `fb-login-watch` (05:00 daily)                                                 | `@Cron('0 0 5 * * *', UTC)` `FbJobs.fbLoginWatch` -> `loginWatch`: owners and admins hear 7 days and 1 day before a profile's login ends (Pakistan days) and once in the 3 days after it ended; once per login (`fbsoon7:`, `fbsoon1:`, `fbend:` keys with the end date).                             |
| `relay_private.secret_ok(secret)` on relay functions                                | `@ServiceOnly()`: header `x-relay-secret` = `RELAY_SECRET`.                                                                                                                                                                                                                                           |
| revoke/grant on `fb_private.*` and the public functions                             | not needed: no database access for clients; each route has its access rule.                                                                                                                                                                                                                           |
| Edge Function `fb-oauth`                                                            | `GET /v1/facebook/oauth` -> `FbOAuth.handle`: same states (`<code>`, `.u`, `.x`, `.r`), scopes, pages, redirects back to the app (`FB_APP_RETURN_URL?choice=` / `?error=`, "cancelled") and the same HTML pages and status codes.                                                                     |
| `delete_my_account` (its Facebook part)                                             | the auth area deletes the person's profile destinations, their tokens and pending logins in its transaction; `FbJobs.onUserDeleted` also removes their pending logins, choices and profile tokens.                                                                                                    |
| `camera_retry` (its Facebook part: clear the waits)                                 | in the live area (writes `fb_private.lives` / `extra_lives` `error_at`); `FbLives.clearErrors` does the same for callers of this module.                                                                                                                                                              |

### Client calls

| Client call                                                                           | New                                                                              |
| ------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------- |
| app `fbCheckLive` -> `rpc('fb_check_live')`                                           | `POST /v1/facebook/destinations/:id/check`                                       |
| app `rpc('fb_check_lives')`                                                           | `POST /v1/clubs/:clubId/facebook/check-lives`                                    |
| app `rpc('fb_connect_start', p_kind: 'all')`, `fbConnectUrl`, `fbConnectElsewhereUrl` | `POST /v1/clubs/:clubId/facebook/connect {kind: 'all'}` -> `url`, `elsewhereUrl` |
| app `rpc('fb_connect_result')`                                                        | `GET /v1/clubs/:clubId/facebook/connect/states/:state`                           |
| app `rpc('fb_connect_options')`                                                       | `GET /v1/clubs/:clubId/facebook/connect/choices/:choice`                         |
| app `rpc('fb_connect_choose')`                                                        | `POST /v1/clubs/:clubId/facebook/connect/choices/:choice`                        |
| app `rpc('fan_act')`                                                                  | `POST /v1/cameras/:cameraId/facebook/fan-actions`                                |
| app `rpc('fan_live_url')`                                                             | `GET /v1/cameras/:cameraId/facebook/live-url`                                    |
| app `rpc('live_accounts')`                                                            | `GET /v1/clubs/:clubId/facebook/accounts`                                        |
| app / browser `functions/v1/fb-oauth`                                                 | `GET /v1/facebook/oauth`                                                         |
| public web `pub/cam.js` `rpc('camera_fans')`                                          | `GET /v1/public/facebook/cameras/:token/fans`                                    |
| relay `studio.js` `relay_target`, `relay_targets`, `relay_report`                     | `POST /v1/relay/facebook/target`, `/targets`, `/report`                          |
| relay `studio.js` `studio_fans`, `studio_comments`, `studio_comment_source`           | `POST /v1/relay/facebook/fans`, `/comments`, `/comment-source`                   |
| relay `accounts.js` `accounts_claim`, `accounts_done`                                 | `POST /v1/relay/accounts/claim`, `/v1/relay/accounts/jobs/:id/done`              |
| `fb_stream_url`, `fb_phone_*`, `studio_stand_ins`, `studio_stand_in_report`           | kept for older apps and relays (no current client calls them): the routes above  |

## Writes to other areas

Only where the legacy functions wrote the same rows:

- `live_destinations` (live area): connect save/choose insert, rename and delete Facebook places;
  checks and after-steps write `live_check`, `followers`, `cap`.
- `club_live.destination_id` (live area): the default after connecting.
- `live_cameras.lives`, `.relay`, `.fans` (live area): each place's state (`place`), what the relay
  reports, the fans summary.
- `relay_private.config.accounts_seen_at`: the accounts service's heartbeat.

## Events

- Emits `live.destination.deleted` (after commit) for each destination `fb_connect_choose` removed.
- Listens to `live.destination.deleted` (forget the page's token), `live.camera.stopped` (end the
  link's Facebook lives if it can't be used any more) and `auth.user.deleted`.
- The login watch sends in-app notifications through `NotifyService.toClub` (`notifications.created`).

## Jobs

| Name              | When            | What                |
| ----------------- | --------------- | ------------------- |
| `end-stale-lives` | every minute    | `FbJobs.sweepLives` |
| `fb-login-watch`  | 05:00 UTC daily | `FbJobs.loginWatch` |

## Settings

Read by `facebook.config.ts` (module-local zod schema; the API and the tests run without any of them):

| Variable                | Meaning                                                                                                           | Default                                       |
| ----------------------- | ----------------------------------------------------------------------------------------------------------------- | --------------------------------------------- |
| `FB_APP_ID`             | the Meta app (public: it is in every login link)                                                                  | `1834097141073592`                            |
| `FB_APP_SECRET`         | the Meta app's secret, to turn a login code into a token; empty = connecting is off ("Facebook isn't set up yet") | empty                                         |
| `FB_OAUTH_REDIRECT_URL` | where Facebook Login sends the browser back; must be a Valid OAuth Redirect URI of the Meta app                   | `${APP_PUBLIC_URL}/v1/facebook/oauth`         |
| `FB_APP_RETURN_URL`     | where the in-app login tab returns to (the Android app's link scheme)                                             | `com.cricketclubmanager.app://facebook`       |
| `FB_OAUTH_GRAPH_URL`    | Graph API base for the login calls                                                                                | `https://graph.facebook.com/v26.0`            |
| `FB_DIALOG_URL`         | Facebook Login dialog                                                                                             | `https://www.facebook.com/v26.0/dialog/oauth` |
| `FB_GRAPH_TIMEOUT_MS`   | timeout of one Graph call                                                                                         | `5000`                                        |

Also used: `APP_PUBLIC_URL` and `RELAY_SECRET` (shared settings), and the database rows
`fb_private.config` (Graph base for page calls, usage, busy) and `relay_private.config` (`studio`,
`accounts_seen_at`).

## Where it differs from the legacy backend (on purpose)

- REST shapes: camelCase keys (`liveId`, `standIn`, `accessToken`, fans' `allViewers`); single
  values wrapped (`{url}`, `{fans}`, `{source}`); `fb_check_lives` answers `{checked}`; the older
  `fb_phone_seen` answers `{standIn, mode}` too (it returned nothing).
- Errors carry stable codes (`BAD_KIND`, `BAD_STATE`, `BAD_MODE`, `BAD_ACTION`, `NO_SUCH_COMMENT`,
  `NOT_CLUBS_COMMENT`, `EMPTY_MESSAGE`, `FB_NOT_CONNECTED`, `FACEBOOK_REFUSED`, `PLAN_REQUIRED`,
  `DESTINATION_NOT_FOUND`, `PHONE_LIVE_NOT_FOUND`) with the legacy wording; "not allowed" (42501) is
  the access guard's 403. Facebook's refusals for phone lives are 422 (an exception was 400).
- Another club's login state or choice answers `expired` and another club's phone live is not found
  (seen: 404, mode: `{ended: true}`, end: no-op), instead of "not allowed"; a member without
  `LiveManage` gets 403 from `live_accounts` instead of an empty list.
- The relay is authorized by the `x-relay-secret` header against `RELAY_SECRET` (legacy: a hash in
  `relay_private.config.secret_hash`).
- The login callback moves from `${SUPABASE_URL}/functions/v1/fb-oauth` to
  `${APP_PUBLIC_URL}/v1/facebook/oauth`: add it to the Meta app's redirect URIs before the switch.
- `forget_page` runs after the delete commits and keeps a token saved again since (a page connected
  again); the trigger deleted it unconditionally inside the delete.
- A stopped link's Facebook lives end at once (`live.camera.stopped`), not at the relay's next idle
  report or the next sweep. A deleted link's videos end by themselves on Facebook, as before (its
  rows go with it).
- Deleting an account also removes that person's pending choices (they hold tokens; legacy kept them
  until they expired).
- No savepoints: when a step fails half way (the database, not Facebook), what it wrote before stays
  (legacy rolled the sub-transaction back before noting the error). Legacy statement timeouts
  (10 to 30 s per function) are replaced by the per-call `FB_GRAPH_TIMEOUT_MS`.
- Pakistan time for the login watch is UTC+5 (no daylight saving there, as `Asia/Karachi`).
