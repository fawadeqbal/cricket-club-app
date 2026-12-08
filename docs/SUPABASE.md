# Connecting Supabase

The app runs without a backend: on first launch, **Try with demo data** opens a sample club stored on the phone. To use real, shared data, connect a Supabase project.

## 1. Create the project

1. Sign in at https://supabase.com and create a new project (region: closest to Pakistan, e.g. Mumbai `ap-south-1`).
2. Keep the database password somewhere safe.

## 2. Apply the schema

The schema, row-level security and helper functions are in
[`supabase/migrations/20261208000000_init.sql`](../supabase/migrations/20261208000000_init.sql).

**Option A, SQL editor (easiest):** open *SQL Editor > New query*, paste the whole file, press *Run*.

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

1. *Authentication > Sign In / Providers > Email*: enabled.
2. *Authentication > Emails > Magic Link* template: make sure the body contains `{{ .Token }}` so the email shows the code, for example:
   ```html
   <h2>Your Cricket Club code</h2>
   <p>Enter this code in the app: <b>{{ .Token }}</b></p>
   ```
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

## How sync works

Every write is saved on the phone first, then sent to Supabase. If the phone is offline, the change waits in an outbox and is retried on the next start or when you pull to refresh on Home. A banner shows when changes are waiting.

## Not wired yet

- Google Play Billing: *Start 14-day free trial* sets the trial locally. Production needs the `verify-purchase` edge function to set `clubs.plan`.
- Push notifications (FCM) and the scheduled `send-reminders` job. Reminders currently go through WhatsApp from the Dues screen.
- Receipt photo upload to the `receipts` storage bucket.
