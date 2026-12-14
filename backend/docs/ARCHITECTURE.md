# Architecture

The Cricket Club Manager API: one NestJS service with a PostgreSQL database, replacing
Supabase (database rules, RPC functions, Auth, Realtime, Storage, Edge Functions, pg_cron).
It runs on our own server next to the camera relay.

## Shape: a modular monolith

One deployable app, split into modules with clear owners. Each business area of the old
backend is one module (clubs, cricket, tournaments, billing, platform, live, facebook,
notifications, support), on top of shared modules (auth, access, entitlements) and
infrastructure (database, events, mail, storage, realtime, jobs).

```
              ┌──────────────── NestJS API (/v1) ────────────────┐
 Flutter app ─┤ auth · access · entitlements                      │
 Admin panel ─┤ clubs · cricket · tournaments · billing · platform├── PostgreSQL
 Websites ────┤ live · facebook · notifications · support         │   (same tables as Supabase)
 Camera relay ┤ events · realtime (Socket.IO) · jobs · mail · files│
              └───────────────────────────────────────────────────┘
```

Why not microservices: one team, one database, strong consistency between areas (a ball
scored updates the match, the public card and the followers' pushes). Modules keep the
boundaries, so an area can be split out later if it ever needs to scale alone.

## Layers inside a module

| Layer      | Does                                                                         | Doesn't         |
| ---------- | ---------------------------------------------------------------------------- | --------------- |
| Controller | route, access rule, validate DTO, call one service method, shape the answer  | queries, rules  |
| Service    | business rules ported from SQL functions and RLS; transactions; emits events | HTTP details    |
| Repository | Drizzle queries for the module's tables; takes `db` or a transaction         | decide anything |
| DTO / view | request validation (class-validator) and documented response shapes          | logic           |

## The request pipeline

```
request
 → helmet (security headers) → CORS allow-list → JSON body limit (1 MB)
 → pino-http logger (x-request-id in and out, secrets redacted)
 → ThrottlerGuard (rate limit per IP; tighter on sign-in routes)
 → AuthGuard (bearer JWT → session + user + platform role loaded from the DB)
 → AccessGuard (the route's rule: Public / Authenticated / RequireClub / RequirePlatform / ServiceOnly;
                no rule = 403)
 → ValidationPipe (whitelist, forbid unknown fields, transform)
 → controller → service → repository → PostgreSQL
 → response JSON (camelCase)    errors → AllExceptionsFilter → { statusCode, code, message, details?, requestId }
```

## Auth

- Sign-in with an emailed six-digit code (as today), or a password (Play Store reviewer, staff).
  Codes are stored as HMAC, expire, allow 5 tries and have a resend wait.
- Tokens: a 15-minute access JWT (HS256: user id + session id) and a rotating refresh token
  (random, stored as SHA-256). Each refresh token works once; a reused one after a 10 s grace
  period ends the whole session (theft detection).
- Every request loads the session and user from the database, so signing a device out, blocking
  a person or removing an admin takes effect immediately, not when the token expires.
- Device sessions keep the "Security & devices" features: device names, places, new-device
  alerts ("Was this you?"), sign out other devices, 90-day history, admin view of a person's devices.
- Passwords: argon2id; bcrypt hashes imported from Supabase keep working and are upgraded on sign-in.
- Users keep their Supabase ids, so every table that referenced `auth.users` still matches.

## Authorization: roles and permissions

Two scopes, both deny by default:

- **Club roles** (per membership): owner, admin, treasurer, scorer, member, supporter.
- **Platform roles** (the people who run the service): owner, billing, support.

Roles map to permissions in one file (`src/modules/access/permissions.ts`), mirroring the old
row-level security rules one for one. Routes declare the permission they need; the guard finds
the club from the route (directly or through the match, tournament, camera, ...), checks the
membership and the club's status (suspended clubs are read-only), and lets platform admins in
where the route allows. Plan limits and Pro features are a separate check
(`EntitlementsService`), as in the old `club_has` / `club_limit`.

## Data

- PostgreSQL 16+, accessed with Drizzle ORM. The schema in `src/database/schema` was generated
  from the final Supabase schema: same tables, columns, constraints and indexes, so the data moves
  with a plain copy. Row-level security, triggers and SQL functions are gone; their logic is in services.
- Migrations: SQL files in `drizzle/`, applied by `node dist/database/migrate.js` (one-off container
  on deploy; an advisory lock makes concurrent runs safe).
- Money is whole rupees in integers; times are `timestamptz`; calendar dates are `date` strings.

## Events, realtime and jobs

- Domain events (in-process, `@nestjs/event-emitter`) replace the notify triggers: an area emits
  `match.changed` after its transaction commits; notifications, admin alerts and realtime listen.
  Every event and its payload is declared in `src/infra/events/domain-events.ts`.
- In-app notifications: any area calls `NotifyService` (`src/infra/notify/`, the old
  `notify_private.send` and `notify_club`) after its commit; it writes the rows once per key and emits
  `notifications.created`, which the notifications area turns into pushes (FCM, web push).
- Realtime: Socket.IO at `/realtime` replaces Supabase Realtime. Clients join rooms like
  `match:<id>`; who may join is decided per room kind (public matches for anyone, club rooms for members).
  Sockets close when their session ends.
- Scheduled jobs replace pg_cron: `@nestjs/schedule` crons that take a Postgres advisory lock, so
  only one instance runs each job. `JOBS_ENABLED` turns them on per instance.
- When the API runs on more than one instance, add the Socket.IO Redis adapter (and later
  BullMQ for heavy background work). One instance is enough for now.

## Files, mail, outbound calls

- Files: `StorageService` with buckets `logos` (public), `payment-receipts` and `support-files`
  (private, checked by their areas). Local disk on a volume, or any S3-compatible store.
- Mail: SMTP (any provider), with a log driver for development and a memory driver for tests.
- Facebook Graph, FCM and web push: small client classes with timeouts, replaceable in tests.
  The camera relay calls `/v1/relay/*` with a shared secret header.

## Security checklist

helmet headers; CORS allow-list; rate limits (strict on sign-in); validated and whitelisted input;
parameterised SQL only (Drizzle); deny-by-default access with a test that every route declares a
rule; secrets only from the environment (validated at startup, 32+ byte JWT key); hashed codes,
refresh tokens and passwords; timing-safe comparisons; no stack traces in answers; request ids in
logs and answers; authorization headers redacted from logs; non-root container.

## Testing

- e2e (Vitest + supertest) boot the whole app against a real PostgreSQL: each test file gets its
  own database copied from a migrated template, so files run in parallel and stay isolated.
- Unit tests for pure logic (`*.spec.ts` next to the code).
- CI runs typecheck, lint, unit, e2e and the production build on every change to `backend/`.

## Moving off Supabase (phases)

1. **Build** (done): every area ported with tests; the API runs beside Supabase, unused.
2. **Data** (done): `src/database/copy-from-supabase.ts` copies the public and private schemas as
   they are and the auth users with their ids, emails and password hashes, in one transaction with
   row counts compared, plus the three buckets' files. Rehearsed on a Supabase-shaped copy.
3. **Clients**: admin panel gets a NestJS backend next to its Supabase one (it already has a
   backend interface); the relay switches its RPC calls to `/v1/relay/*`; the Flutter app
   swaps `SupabaseRepository` for an API repository. Ship behind a setting, test with one club.
4. **Switch** (built): one command, `scripts/switch-backend.sh api <url>` (README, "Moving off
   Supabase"): Supabase read-only and its crons paused, final data copy, `app_settings.backend`
   = api on both sides (every client reads it), GitHub variables for the websites, the relay's own
   switch. `scripts/switch-backend.sh supabase` goes back; Supabase stays as the fallback.
