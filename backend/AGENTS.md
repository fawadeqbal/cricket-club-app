# Backend conventions (read before changing anything here)

The NestJS API that replaces the Supabase backend (database rules, RPC functions,
auth, realtime, storage, Edge Functions). Architecture: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).
What each area ports and its status: [docs/PORTING.md](docs/PORTING.md).

## Stack

NestJS 12 (ESM), TypeScript 6, Express 5, Drizzle ORM on PostgreSQL (`pg`),
class-validator DTOs, Socket.IO, Vitest. Node 22.12+.

- ESM: relative imports end in `.js` (`import { X } from './x.service.js'`); no `__dirname` (use `import.meta.dirname`).
- Never `import type` a class you inject (DI needs the runtime class). Plain types in decorated signatures (`Request`) do use `import type`.
- Tests use Vitest: `vi.fn()`, not `jest.fn()`.

## Layout

```
src/
  main.ts, app.module.ts, app.setup.ts   bootstrap and the request pipeline
  config/            env.ts (every setting, validated with zod), AppConfig
  common/            errors (AppException, Errors), filters, decorators, utils, pagination
  database/          DatabaseModule (@InjectDb), schema/<area>.ts (Drizzle tables), migrate.ts
  infra/             events (DomainEvents), notify (NotifyService), mail, storage, realtime (Socket.IO), jobs (crons)
  modules/
    access/          roles -> permissions, AccessGuard, @RequireClub/@RequirePlatform/@Public...
    auth/            sign-in (emailed code, password), sessions, refresh tokens, /me
    entitlements/    what a club's plan allows (EntitlementsService)
    <area>/          one folder per business area (clubs, cricket, tournaments, billing,
                     platform, live, facebook, notifications, support)
drizzle/             SQL migrations (generated from src/database/schema)
test/e2e/            end-to-end tests, one database per file
```

## How an area is built

```
modules/<area>/
  <area>.module.ts
  <thing>.controller.ts     HTTP only: route, access rule, DTO in, DTO/view out. No queries.
  <thing>.service.ts        Business rules (what the SQL functions and RLS did). Throws Errors.*.
  <thing>.repository.ts     Drizzle queries for its tables. Takes `db: DbOrTx` to join transactions.
  dto/<thing>.dto.ts        class-validator request classes (+ @ApiProperty for OpenAPI).
  README.md                 legacy -> new mapping for this area (see docs/PORTING.md).
```

- Controllers stay thin; services hold the rules; repositories hold SQL. A service may use
  several repositories inside `this.db.transaction(async (tx) => ...)`.
- Reading another area's tables directly is fine (the schema is shared). Writing them: only when
  the legacy SQL did the same, inside your repository, and say so in your README.
- Calling another area's service: import its module and inject the exported service. Avoid cycles;
  prefer a domain event when the other area only needs to react.

## Access rules (deny by default)

Every route must have exactly one of these, or it answers 403 and the `access rules` e2e test fails:

| Decorator | Who |
|---|---|
| `@Public()` | anyone (public match pages, site tracking, sign-in) |
| `@Authenticated()` | any signed-in person |
| `@RequireClub(ClubPermission.X, { param, via }, PlatformPermission.Y?)` | members of the route's club whose role has X; write permissions also need an active club; optional platform permission lets admins in |
| `@RequirePlatform(PlatformPermission.X)` | platform admins (the admin panel) |
| `@ServiceOnly()` | the camera relay, with `x-relay-secret` |

- Roles and permissions: `src/modules/access/permissions.ts` (mirrors the old RLS policies).
- `via` finds the club from another record: `match`, `tournament`, `fixture`, `tournamentTeam`, `team`,
  `player`, `member`, `transaction`, `supporter`, `fundGoal`, `feePlan`, `due`, `camera`,
  `destination`, `paymentRequest`. Add kinds with `ClubResolver.register()` in your module's `onModuleInit`.
- In handlers: `@CurrentUser() user: AuthUser`, `@CurrentClub() club: ClubAccess`, `@OptionalUser()`,
  `@ReqMeta() meta` (ip, userAgent, requestId).
- Finer checks inside services: `AccessService.can()/assertCan()`, `EntitlementsService.has()/limit()/assertFeature()`.
- Scope every query by the club (or user) in the WHERE clause, so another club's row is simply "not found".

## Errors

Throw `Errors.*` from `common/errors/app.exception.ts`: `{ statusCode, code, message, details?, requestId }`.
`code` is stable UPPER_SNAKE (clients branch on it); `message` is shown to people: keep the legacy
wording where the app showed the database's message (e.g. `Invite code not found`).
400 bad input, 401 not signed in, 403 not allowed / plan (`Errors.planRequired`), 404 not found
(also for other clubs' rows), 409 conflict, 422 business rule (`Errors.rule`), 429 too many.
Unique/FK/check violations from Postgres map to 409/422 automatically; still prefer explicit rules.

## API style

- Base path `/v1`. Resources under their club: `/v1/clubs/:clubId/matches`, `/v1/matches/:matchId/balls`.
  Admin panel: `/v1/admin/...`. Relay: `/v1/relay/...`. Public pages: `/v1/public/...`.
- JSON in camelCase. Dates as ISO strings. Money in whole rupees (integers, `...Pkr`).
- POST that creates: 201 with the created resource. POST actions: `@HttpCode(200)`. DELETE: 204 (or 200 with a result).
- DTOs: `whitelist` + `forbidNonWhitelisted` are on, so every accepted field needs a decorator.
  `@IsOptional()` lets `null` through: use `@ValidateIf((_, v) => v !== undefined)` when null is not allowed.
- Lists that can grow without bound take `PageQuery` and return `Page<T>` (cursor paging).
- `bigint` and `count(*)` come back from pg as strings: use Drizzle's `count()` or `sql<number>\`count(*)::int\``.

## Events, realtime, jobs, files, mail

- `DomainEvents.emit(name, payload)` after the transaction commits; names and payloads are in
  `infra/events/domain-events.ts` (they replace the database's notify triggers). Listen with `@OnEvent(name)`.
- In-app notifications from any area: `NotifyService.send()/toClub()/toPlatformAdmins()` (legacy
  `notify_private.send/club`, with the once-per-key rule). Call it after your transaction commits; it fires
  `notifications.created`, and the notifications area pushes to devices.
- `RealtimeService.publish('match:<id>', 'ball.added', data)`; rooms `match`, `club`, `user` exist; add
  more with `registerRoom(kind, authorizer)`.
- Crons (replacing pg_cron): `@Cron(...)` methods that call `JobRunner.exclusive(name, fn)`. Tests call the method directly.
- Files: `StorageService.put/get/delete(bucket, key)`; buckets in `infra/storage/buckets.ts`.
- Email: `MailService.send()`; tests read `MailService.sent`.
- Outbound HTTP (Facebook Graph, FCM, web push): plain `fetch` with `AbortSignal.timeout()`, behind a small
  client class so tests can replace it (`overrideProvider`).

## Database

- Tables live in `src/database/schema/<area>.ts`, generated from the Supabase schema (same tables and
  columns, so data imports with a plain copy). No triggers, functions or RLS: that logic lives in services.
- Change a table: edit the schema file, then `npm run db:generate -- --name <what>` and commit the SQL in `drizzle/`.
- `updatedAt` columns update themselves on `db.update()` (`$onUpdate`).

## Tests

```bash
npm run test:e2e        # whole API on a real PostgreSQL (starts a local one with scripts/local-db.sh)
npm test                # unit tests (src/**/*.spec.ts)
npm run typecheck && npm run lint
```

- e2e: `const t = await createTestApp()` in `beforeAll`, `t.close()` in `afterAll`. `await t.settle()` waits for
  event listeners before you check what they did. Replace outbound clients with
  `createTestApp({ configure: (b) => b.overrideProvider(GraphClient).useValue(fake) })`; extra settings with
  `createTestApp({ env: { ... } })`. Factories in
  `test/support/factories.ts` (`createUser`, `createClub`, `addMember`). One file per area or feature:
  `test/e2e/<area>.e2e-spec.ts` (or `<area>-<feature>.e2e-spec.ts`).
- Port the behaviour, not the SQL: each legacy function gets tests for its rules (roles, plan limits,
  validation, state changes). The SQL tests in `supabase/tests/*_test.sql` list cases worth keeping.
- Cover access: at least one "allowed" and one "refused" case per permission you use.
