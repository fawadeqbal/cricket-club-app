# Cricket admin (Vibe design system)

The back office for Cricket Club Manager, built on the same design system as the Vibe admin panel: the same tokens (surface, line, muted, primary, trust, money, bad), sidebar and top bar shell, ⌘K search, `DataTable` with filters kept in the URL and a bulk bar, KPI cards with ▲▼ against the period before, right-hand sheets for every add and edit, and one confirm dialog for every "are you sure" (with a reason or a typed DELETE where it matters). The primary colour is the app's club green; everything else matches Vibe, in light and dark.

![Dashboard](docs/dashboard.png)

## What it manages

| Menu | Screens |
|---|---|
| Overview | Dashboard (active clubs, matches, new clubs, paying clubs, revenue, charts, what needs someone), Live now, Support (help desk for tickets from the app and the website's Contact us form: needs reply / in progress / waiting / resolved / closed, search and filters, a page per ticket with the conversation, photos and PDFs both ways, reply, reply and resolve, status and priority; `admin_support_*` in [`20270118000000_support_tickets.sql`](../supabase/migrations/20270118000000_support_tickets.sql)), Marketing site (Vibe's website analytics: visit → download steps, notes, day by day, channels, campaigns and a tracked-link maker, landing pages, buttons, countries and cities, devices, latest visits, all visits, "See all" lists, Export JSON) |
| Clubs | Clubs (search, filters, CSV, bulk trial), a page per club (owner, plan, members, matches, tournaments, teams, payments, billing, notes; Give Pro, trial, record a payment, edit, suspend, delete), Users (every account that signed up, with the clubs each one is in and their role, sign-up and last sign-in, devices; `admin_users()`), Members (with their signed-in devices: sign out one or all, recent sign-ins), Players, Teams |
| Cricket | Matches, Tournaments, Streams and cameras (Facebook viewers, stop a stream) |
| Money | Payments to check (receipt, approve, reject), Billing history, Plans and prices, Payment accounts, Club fees and funds (void an entry) |
| Operations | Announcements, Website and download link, Integrations (owner: email, push and Facebook keys, on the API only), Settings |
| Team | Admins (roles), Audit log |

Every list is searchable, and every record can be added, changed or deleted. Roles: `owner` does everything; `billing` handles Pro, trials, payments and voiding money entries; `support` handles clubs, people, cricket, streams and announcements. Every admin sees everything. The database enforces the roles (row-level security and the `admin_*` functions in [`20261231000000_admin_panel.sql`](../supabase/migrations/20261231000000_admin_panel.sql)), and the panel shows read-only forms where a role can't change something.

## Marketing site analytics

The website counts its own visits, like Vibe's landing page: `web_site/site.js` sends a page view, each press of a Download or Google Play button (named by `data-b`) and time on the site to `site_track()` in Supabase. No cookies and no third parties; a random visitor id and the current visit stay in the visitor's browser. Bots, link previews and `?notrack=1` browsers (the **Ignore my visits** button) are not counted. Where a visit came from, the device and the bot check are worked out in the database ([`20270102000000_site_analytics.sql`](../supabase/migrations/20270102000000_site_analytics.sql), tested in `supabase/tests/site_analytics_test.sql`); the panel reads `admin_site_report()` and `admin_site_visits()`.

## How it runs

Next.js 16 static export, served from GitHub Pages at `/admin/` by the *Website* workflow, talking to Supabase from the browser with the publishable key and the admin's own sign-in (email code). Built without Supabase keys it runs on sample data (`src/lib/data/demo.ts`), and every action works on that data until the page reloads.

```bash
npm ci
npm run dev                # sample data, http://localhost:3001
NEXT_PUBLIC_SUPABASE_URL=https://<ref>.supabase.co NEXT_PUBLIC_SUPABASE_ANON_KEY=<publishable key> npm run dev
npm run build              # static site in out/ (BASE_PATH=/admin NEXT_PUBLIC_BASE_PATH=/admin for the website)
```

### Supabase or the new NestJS API

The panel runs on Supabase by default. It also has a backend for the new NestJS API (`backend/`): the same screens, sign-in with the same e-mailed code, every role checked by the API. Build with

```bash
NEXT_PUBLIC_BACKEND=api NEXT_PUBLIC_API_URL=https://<api host> npm run build   # the API's address, without /v1
```

and add the panel's address to the API's `CORS_ORIGINS`. On the website this is one switch: `backend/scripts/switch-backend.sh api https://<api host>` sets the repository variables `BACKEND=api` and `API_URL` and reruns the *Website* workflow (`switch-backend.sh supabase` goes back). Setting those two variables by hand and rerunning *Website* does the same for the panel alone. When a build has both, `?backend=api` or `?backend=supabase` in the address (or the button under Settings → Database) switches just this browser, to try the API on the live panel before everyone moves.

`src/lib/data/api-backend.ts` maps the API's camelCase JSON (`amountPkr`, paged lists) to the panel's types; `api-client.ts` keeps the tokens, refreshes them, and reads paged lists up to the newest 1,000 rows. `./scripts/api-test.sh` starts the API on a throwaway database and runs every screen's reads and writes through it as each admin role.

| Folder | |
|---|---|
| `src/app/(panel)/` | one route per menu item; the pages live in `src/features/` |
| `src/components/` | the Vibe design system: `ui/`, `data-table/`, `common/`, `layout/`, `charts/` |
| `src/lib/data/` | `Backend` (every read and write), with `supabase-backend.ts` and the sample `demo-backend.ts` |

## Checks

```bash
npm run lint && npm run typecheck && npm test && npm run build
../supabase/tests/run_local.sh   # every migration on a local Postgres 16, then what each admin role can and can't do
./scripts/db-test.sh             # this panel's Supabase code against that database, through PostgREST
./scripts/api-test.sh            # this panel's NestJS API code against the real API (backend/) on a throwaway database
python3 -m http.server 3001 -d out &   # serve the sample-data build for the two below
npm run smoke                    # every add, edit, delete and approve in Chromium
npm run screenshots              # every screen in light and dark, into shots/
```

The *Admin panel checks* workflow runs all but the screenshots on every pull request.
