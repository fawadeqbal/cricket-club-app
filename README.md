# Cricket Club Manager

A Flutter Android app for local cricket clubs: team money, a ball-by-ball live scorer that follows the MCC Laws and the international scorecard, and tournaments with fixtures and points tables. English and Urdu (right to left), Free and Pro tiers, Supabase backend with an offline-first local copy.

## Download

Every push to `main` builds the APK and publishes it under **Releases** (latest: https://github.com/fawadeqbal/cricket-club-app/releases/latest/download/cricket-club-manager.apk).

## Website

The marketing site is at https://cricket.fawadiqbal.dev/ (Urdu: `/ur/`), built from `web_site/`. Every Download button, the `/download` short link and the "Get the app" buttons on public match pages use the download link set in the admin panel under **Website and download** (Supabase `app_settings`). Plan prices and limits on the site come from the Plans page.

## Admin panel (SaaS)

A back office for running the app as a service, in [`admin_web/`](admin_web/README.md) (Next.js, the same design system as the Vibe admin): dashboard, live now, clubs with a page per club, members, players, teams, matches, tournaments, streams, payments to check, billing, plans and prices, payment accounts, club fees and funds, announcements, the website's download link, admins with roles, and the audit log. Every list can be searched and filtered, and every record can be added, changed or deleted from the panel. Every push to `main` deploys it with the website: https://cricket.fawadiqbal.dev/admin/. Setup: [docs/SUPABASE.md](docs/SUPABASE.md#6-admin-panel-saas-owner).

![Admin dashboard](admin_web/docs/dashboard.png)

## Modules

| Module | Screens |
|---|---|
| Home | match-day weather (Open-Meteo forecast for the club city, cricket verdict, 7-day sheet), cash in hand, pending dues, live match, next match with countdown, forecast and "I'm in", club form, stars of the month, milestone nudge, playing streak, fund goal |
| Money | ledger (All / In / Out), add entry with validation, void with reason, dues and WhatsApp reminders, members and profiles, club statement, export to PDF, PNG and Excel, share to WhatsApp, fund goals (Pro) |
| Matches | Live / Upcoming / Completed, new match in 3 steps (teams and format, playing XI, toss), scoring keypad, wicket / no ball / wide / bye sheets, more options (run out, retire, penalty runs, change bowler, end innings), undo, scorecard, partnerships, fall of wickets, commentary, availability poll |
| Tournaments | league, groups + knockout or knockout, any overs (5 to 50 or custom); round-robin fixtures then a seeded bracket (byes when needed) through quarter-finals, semis and the final, with winners moving forward on their own and a super over / toss pick for tied knockouts; ground clash warning, reschedule, results from the scorer or by hand, points table with NRR, knockout bracket (Pro), stats, tournament report and per-player report (PDF and WhatsApp) |
| Live stream (Pro) | Go live on Facebook from the scoring screen: the phone films, draws a TV-style score strip (score, batters, bowler, this over, runs needed, pop-ups for 4, 6 and wickets, innings break and result cards) into the video and sends it over RTMPS to the page or profile connected with Facebook Login. Upright or sideways on a tripod; without a stream the space shows recent overs |
| More | members, language, exports history, notifications, backend settings, Pro paywall |

## Scoring rules (lib/scoring/engine.dart)

The match is an append-only list of events; the scorecard is derived by replaying it, so undo is exact. Implemented Laws: wides and no balls are 1-run penalties and not legal balls; no balls count as balls faced, wides do not; byes and leg byes are not charged to the bowler; bowler credited only for bowled, caught, LBW, stumped and hit wicket; dismissals allowed off no balls, wides and free hits; maidens; strike rotation on runs and at the over; no bowler bowls consecutive overs; penalty runs (5) to either side; retired hurt / retired out; chase ends at the target; optional "last man bats" for tape-ball cricket.

## Project layout

```
lib/
  theme/        design tokens (pitch green), ThemeData
  widgets/      design-system components (cards, badges, tables, chips, keypad balls)
  l10n/         English and Urdu strings
  scoring/      ball-by-ball engine
  models/       club, members, ledger, matches, tournaments, points table
  data/         AppState, LocalRepository (demo), SupabaseRepository (+ outbox), demo seed
  services/     PDF, Excel, PNG export, sharing, WhatsApp
  screens/      auth, home, money, matches, tournaments, more
admin_web/      SaaS admin panel (Next.js), deployed at /admin/
supabase/migrations/   schema, RLS, helper functions, platform admin
supabase/tests/        migrations and admin rights on a local Postgres
docs/SUPABASE.md       how to connect Supabase
```

## Develop

```bash
flutter pub get
flutter test --exclude-tags screenshots
flutter run
cd admin_web && npm ci && npm run dev   # admin panel, sample data
# re-render screenshots in test/shots/
flutter test test/screenshot_test.dart --update-goldens
```

## Release signing

Published APKs are signed with the club's release key, so a new version installs over the old one. The key comes from four GitHub secrets: `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS` and `ANDROID_KEY_PASSWORD`. A push to `main` fails without them, rather than publishing an APK signed with a throwaway debug key that phones refuse to update ("package conflicts with an existing package"). Keep a backup of the keystore file: if it is lost, every phone has to uninstall once to move to a new key. Local builds without `android/key.properties` still use the debug key.

## Supabase

See [docs/SUPABASE.md](docs/SUPABASE.md).
