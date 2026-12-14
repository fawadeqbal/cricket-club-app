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
