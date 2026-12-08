# Connecting Supabase

> **Status:** the project `anyrtgkbfhvmkgavyamw` (https://anyrtgkbfhvmkgavyamw.supabase.co) has all three migrations applied, and the CI builds of the APK and the admin point at it. Steps 3 and 6.2 below (email code template, first platform admin) are still done by hand.

The app runs without a backend: on first launch, **Try with demo data** opens a sample club stored on the phone. To use real, shared data, connect a Supabase project.

## 1. Create the project

1. Sign in at https://supabase.com and create a new project (region: closest to Pakistan, e.g. Mumbai `ap-south-1`).
2. Keep the database password somewhere safe.

## 2. Apply the schema

Three migration files, applied in order:

1. [`20261208000000_init.sql`](../supabase/migrations/20261208000000_init.sql): the app schema, row-level security and helper functions.
2. [`20261208010000_platform_admin.sql`](../supabase/migrations/20261208010000_platform_admin.sql): the SaaS layer for the admin panel (platform admins, plans, billing events, announcements, club suspension).
3. [`20261208020000_function_grants.sql`](../supabase/migrations/20261208020000_function_grants.sql): limits which functions anon and signed-in users can call.

**Option A, SQL editor (easiest):** open *SQL Editor > New query*, paste each file in order and press *Run*.

**Option B, Supabase CLI:**

```bash
npm i -g supabase          # or brew install supabase/tap/supabase
supabase login
supabase link --project-ref <your-project-ref>
supabase db push
```

What it creates:

| Area | Tables |
|---|---|
| Clubs and people | `profiles`, `clubs`, `club_members` (roles: owner, admin, treasurer, scorer, member, supporter) |
| Money | `transactions` (never deleted, only voided), `fund_goals`, `dues`, `fee_plans`, `categories`, `supporters`, `audit_log` |
| Scoring | `matches`, `ball_events` (one row per event, client UUIDs so offline replays are idempotent), `availability` |
| Tournaments | `tournaments`, `tournament_teams`, `fixtures`, view `points_table` |
| Billing | `subscriptions` |

RLS is on for every table. `has_club_role(club_id, roles[])` decides who may write: owner/admin/treasurer write money, owner/admin/scorer write matches and balls, everyone in the club reads. Public matches and tournaments (`is_public = true`) are readable without login, for the live scorecard link. Pro-only rules (fund goals, custom categories, more than 25 members) are enforced in the database, not only in the app.

## 3. Turn on email sign-in with a code

The app signs in with a 6-digit code sent by email (no SMS cost).

1. *Authentication > Sign In / Providers > Email*: enabled. Set **Email OTP Length** to 6 (some projects start at 8) and **Email OTP Expiration** to 600 seconds.
2. *Authentication > Emails*: put the code, and no link, in **both** the *Magic Link* and the *Confirm sign up* templates. Existing users get *Magic Link*; a new email gets *Confirm sign up* on its first sign-in. Remove `{{ .ConfirmationURL }}` so the email only carries the code:
   ```html
   <h2>Your sign-in code</h2>
   <p>Enter this code in the Cricket Club app:</p>
   <p style="font-size:32px;font-weight:700;letter-spacing:6px">{{ .Token }}</p>
   <p>It expires in 10 minutes. If you didn't ask for it, ignore this email.</p>
   ```
   Subject: `Your Cricket Club sign-in code`.
3. The built-in email sender is rate-limited; for real use add your own SMTP under *Authentication > Emails > SMTP settings*.

Phone OTP can be added later by enabling the Phone provider with Twilio and switching `SupabaseAuth.sendCode` to `signInWithOtp(phone: ...)`.

## 4. Point the app at your project

Get the **Project URL** and the **anon / publishable key** from *Project Settings > API* (never use the `service_role` key in the app).

Either:

- **No rebuild:** open the app, go to *More > Backend (Supabase)* (or *Get started* on the welcome screen), paste the URL and key, tap *Connect*, then close and reopen the app.
- **Baked into the APK:** add repository secrets `SUPABASE_URL` and `SUPABASE_ANON_KEY` on GitHub (*Settings > Secrets and variables > Actions*) and re-run the *Android APK* workflow, or build locally:
  ```bash
  flutter build apk --release \
    --dart-define=SUPABASE_URL=https://xxxx.supabase.co \
    --dart-define=SUPABASE_ANON_KEY=eyJ...
  ```

## 5. First run

1. Sign in with your email and the code.
2. Choose **Create a club**. You become its owner; the club gets a 14-day Pro trial.
3. Add members under *More > Members*. Share the invite code (*More > Invite members*); a member who joins with the same phone number is linked to their existing member record.

## 6. Admin panel (SaaS owner)

The admin panel is a web app in the same repo (`lib/admin/`). It is deployed to GitHub Pages on every push to `main` by the *Admin panel (web)* workflow, at `https://<user>.github.io/cricket-club-app/admin/`. Without Supabase it shows demo data.

1. Sign in once (in the app or the admin) with your email so your user exists.
2. Make yourself a platform admin in the SQL editor:
   ```sql
   insert into platform_admins (user_id, role)
   select id, 'owner' from auth.users where email = 'you@example.com';
   ```
   Roles: `owner` (everything), `billing` (plans, payments, trials), `support` (read, notes, suspend).
3. Open the admin, go to *Settings > Backend*, paste the same URL and anon key (or add the repo secrets so the build has them), reload and sign in with the email code.

What it does: dashboard (clubs, paying Pro, trials, MRR, activity), a clubs table with search and filters, a club panel (give Pro, extend trial, move to Free, record a manual payment, support notes, suspend or reactivate), billing history, plan prices and limits, announcements shown in the app, and the audit log. A suspended club becomes read-only for its members; this is enforced by RLS.

Run it locally with `flutter run -d chrome -t lib/admin/admin_main.dart`.

## How sync works

Every write is saved on the phone first, then sent to Supabase. If the phone is offline, the change waits in an outbox and is retried on the next start or when you pull to refresh on Home. A banner shows when changes are waiting.

## Not wired yet

- Google Play Billing: *Start 14-day free trial* sets the trial locally. Production needs the `verify-purchase` edge function to set `clubs.plan`.
- Push notifications (FCM) and the scheduled `send-reminders` job. Reminders currently go through WhatsApp from the Dues screen.
- Receipt photo upload to the `receipts` storage bucket.
