# Cricket Club Manager API

NestJS backend replacing Supabase. Conventions: [AGENTS.md](AGENTS.md) · Design:
[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) · Porting status: [docs/PORTING.md](docs/PORTING.md)

## Run locally

```bash
cd backend
npm ci
bash scripts/local-db.sh                 # PostgreSQL on :54330 (or use docker compose up db)
cp .env.example .env                     # then set JWT_ACCESS_SECRET
npm run build && npm run db:migrate      # apply migrations
npm run start:dev                        # http://localhost:3000, API docs at /docs
```

## Test

```bash
npm run test:e2e     # whole API on a real PostgreSQL, one database per test file
npm test             # unit tests
npm run typecheck && npm run lint
```

## Deploy

`Dockerfile` builds a small production image (runs as `node`, port 3000).

```bash
docker compose up -d db                                  # or your own PostgreSQL
docker compose run --rm api node dist/database/migrate.js  # on every deploy
docker compose up -d api
```

Liveness `GET /health`, readiness `GET /health/ready` (checks the database). Every setting is
listed and checked in `src/config/env.ts`; `.env.example` has the full list.

## Moving off Supabase

Run these on the API server, in `backend/`, once the API is up there (see Deploy). Supabase is
only read until the switch, so rehearsing changes nothing for anyone.

```bash
# Rehearse the data copy as often as you like (checks every row count, keeps nothing):
docker compose run --rm -T api node dist/database/copy-from-supabase.js --dry-run
# Really copy, to try the API on real data (wipes what this database holds):
docker compose run --rm -T api node dist/database/copy-from-supabase.js --replace

# The one switch, for the app, the admin panel, the websites and the camera relay:
scripts/switch-backend.sh check https://api.example.com   # every check, changes nothing
scripts/switch-backend.sh api https://api.example.com     # everything moves to this API
scripts/switch-backend.sh supabase                        # everything moves back
scripts/switch-backend.sh status                          # where everything points
```

What `api` does, in order. It stops before changing anything if a check fails, and puts Supabase
back if a step fails before phones are told to move; running it again finishes a half-done switch
without copying again over newer data.

1. Checks: the API answers at that address from this database and lets the website in (CORS);
   `APP_PUBLIC_URL` is that address; Supabase has the switch (below); no match is live (or
   `--force`); GitHub can be updated; the relay accepts the API (`RELAY_SECRET`).
2. Copies the files (logos, payment receipts, support files) while everything still runs.
3. Makes Supabase read-only and pauses its cron jobs (`app_settings.backend = moving`). Writes there
   are refused with `PT503` (MOVING) and, after the switch, `PT410` (MOVED), so nothing written
   on Supabase gets left behind and old app versions can't keep writing to it.
4. The final data copy: every table of `public`, `fb_private`, `notify_private`, `relay_private`,
   and the accounts with their ids, emails and password hashes, in one transaction, with row
   counts compared before it commits; then the files added since. Logo links are pointed at this
   API. Sign-in sessions are not copied; phones keep their sign-in through
   `POST /v1/auth/exchange-supabase` (their Supabase token for one here), others sign in again.
5. `app_settings.backend = api` and `api_url` on both sides: phones read it (from Supabase, then
   from `GET /v1/settings`) and move. The API restarts on the copied data.
6. GitHub repository variables `BACKEND=api` and `API_URL`, then the Website workflow: the admin
   panel and websites rebuild on the API. The relay switches with its own
   `/opt/cricket-relay/switch-backend.sh` (on this machine, or `RELAY_SSH=user@relay-host`).

`supabase` flips the same switches back. What was written on the API since the switch stays there
(it lists the tables that differ) and is not copied back.

A fresh start, `api https://api.example.com --fresh`, copies nothing: for when Supabase holds
nothing worth keeping. The API keeps the database it has (a new one: no accounts or clubs yet) and
needs no Supabase settings. It sets the camera relay's address here from `RELAY_URL` (a new
database has none; `RELAY_STUDIO=0` leaves the relay's studio off), says `api` here (its jobs
start), then does step 6. Supabase is only made read-only and told to send phones over when
`SUPABASE_DB_URL` is set; otherwise it is left running as it is. People sign up again on the API.

Before the first switch:

- Apply [`supabase/migrations/20270120000000_backend_switch.sql`](../supabase/migrations/20270120000000_backend_switch.sql)
  on Supabase. It adds the switch and changes nothing until `switch_backend()` is called.
- In `.env`: `SUPABASE_DB_URL` (Project Settings > Database > Connect > Session pooler, port 5432),
  `SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY`, `SUPABASE_JWT_SECRET` (only for projects on the legacy
  JWT secret), `GH_TOKEN` (fine-grained, this repository, Variables and Actions read and write) and
  `CORS_ORIGINS` with the website. For Supabase's certificate, save its CA certificate
  (Database settings > SSL) as `backend/supabase-ca.crt` and end `SUPABASE_DB_URL` with
  `?sslmode=verify-full&sslrootcert=/run/supabase-ca.crt`: the switch mounts it there. With the
  `pg` driver, `sslmode=require` already means verify-full and fails without the CA.
- Release the app version that reads the switch, so phones can move.
