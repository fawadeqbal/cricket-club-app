# Connecting Supabase

> **Status:** the project `anyrtgkbfhvmkgavyamw` (https://anyrtgkbfhvmkgavyamw.supabase.co) has the migrations applied, and the CI builds of the APK and the admin point at it. Steps 3 and 6.2 below (email code template, first platform admin) are still done by hand.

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

The admin panel is a web app in the same repo ([`admin_web/`](../admin_web/README.md), Next.js). Every push to `main` builds it into the website at `https://cricket.fawadiqbal.dev/admin/` (the *Website* workflow). Built without Supabase keys it shows sample data.

1. Apply [`20261231000000_admin_panel.sql`](../supabase/migrations/20261231000000_admin_panel.sql): admin edit rights, the dashboard numbers, streams and the audit log.
2. Sign in once in the app with your email so your user exists.
3. Make yourself a platform admin in the SQL editor:
   ```sql
   insert into platform_admins (user_id, role)
   select id, 'owner' from auth.users where email = 'you@example.com';
   ```
   After that, add other admins from the panel (*Team › Admins*). Roles: `owner` (everything, including prices, payment accounts, the download link, admins and deleting a club), `billing` (Pro, trials, payments, voiding money entries), `support` (clubs, members, players, teams, matches, tournaments, streams, announcements). Every admin can see everything; the roles limit changes, and the database enforces them.
4. Open `/admin/` and sign in with the email code.

What it covers: dashboard, live now, clubs and a page per club (owner, plan, members, matches, tournaments, teams, payments, billing, notes; Give Pro, trials, record a payment, suspend, delete), members (and the devices they are signed in on, once the account sessions migration is applied), players, teams, matches, tournaments, streams and cameras (stop a stream), payments to check (receipt, approve or reject), billing history, plans and prices, payment accounts, club fees and funds (void an entry), announcements, website and download link, admins and the audit log. A suspended club becomes read-only for its members; this is enforced by RLS.

Run it locally:

```bash
cd admin_web && npm ci
npm run dev                      # sample data on http://localhost:3001
NEXT_PUBLIC_SUPABASE_URL=https://<ref>.supabase.co NEXT_PUBLIC_SUPABASE_ANON_KEY=<publishable key> npm run dev
```

Test the database side on a local copy (Postgres 16): `supabase/tests/run_local.sh` applies every migration and checks what each admin role can and can't do; `admin_web/scripts/db-test.sh` runs the panel's own Supabase code against it.

## 7. Logos on the live stream

Apply [`20270102000000_logos.sql`](../supabase/migrations/20270102000000_logos.sql). It makes the public `logos` storage bucket: one folder per club, written by its owner, admins, treasurer and scorers, read by anyone (the camera page loads logos without signing in).

Until it is applied, every picture stays on the phone and the stream shows initials. After it, club, team, tournament and sponsor logos are uploaded when picked (and any picked before, the next time the club opens), and the camera page shows them on the club chip and the sponsor card. Photos of people never leave the phone. The relay's studio still draws initials: it has no image loader yet.

## 8. Promo codes and invite rewards

Apply [`20270104000000_promo_referrals.sql`](../supabase/migrations/20270104000000_promo_referrals.sql). It adds promo codes (made in the admin panel under **Promo codes**), an invite code for every club, invite rewards (settings under **Invite rewards**), and the club's own billing history in the app.

The server works out every price: the app asks `quote_pro` and sends the code with `submit_payment`, which stores the plan price, the discount and the code, so the admin checks the receipt against the right amount. Protection against abuse:

- A reward is given only when the admin approves the invited club's payment, once per invited club, and at most `referral_max_per_year` times a year per club (12 by default).
- Clubs that share an owner, admin, treasurer or their phone number can't invite each other; a club can't use its own code or the code of a club it invited; an invite code works on the first payment only.
- Each promo code works once per club, and can be limited to monthly or yearly, to first payments, to a number of uses and to a last day.
- After 10 wrong codes in an hour (`code_attempts`), a person can't try codes for an hour.
- A club can't write its own plan or invite fields; payments carry review notes for the admin (the same payer number as another club, a payer who is in the inviting club, a club made less than a day before).

## How sync works

Every write is saved on the phone first, then sent to Supabase. If the phone is offline, the change waits in an outbox and is retried on the next start or when you pull to refresh on Home. A banner shows when changes are waiting.

## Not wired yet

- Google Play Billing: *Start 14-day free trial* sets the trial locally. Production needs the `verify-purchase` edge function to set `clubs.plan`.
- Push notifications (FCM) and the scheduled `send-reminders` job. Reminders currently go through WhatsApp from the Dues screen.
- Receipt photo upload to the `receipts` storage bucket.
