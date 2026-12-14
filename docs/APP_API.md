# The app on the new API

The Flutter app talks to Supabase (the default) or to our own API (`backend/`).
Everything below `lib/data/` decides which; screens don't care.

| Piece | Supabase | API |
|---|---|---|
| Club data, offline outbox | `SupabaseRepository` | `ApiRepository` |
| Shared outbox and phone copy | `SyncedRepository` | same |
| Sign-in, clubs, join | `SupabaseAuth` | `ApiAuth` (emailed code, `/v1/auth/*`) |
| Security & devices | `SupabaseSecurity` | `ApiSecurity` |
| Live notifications | Supabase Realtime | Socket.IO `/realtime`, room `user:<id>` (`ApiRealtime`) |
| Push tokens, live follow, support, public match | RPCs | `/v1/push-tokens`, `/v1/public/live-follows`, `/v1/support`, `/v1/public/matches` |

`Backend` and `Auth` (`lib/data/backend.dart`) pick the right one from `Env.backend`.

Field names: the API answers camelCase, the models read snake_case. `Keys` renames the top level
of each row only; JSON columns (squads, overlays, ball payloads) pass through as stored.
`ApiClient` adds the bearer token, refreshes it (one refresh at a time, each refresh token works
once), reads paged lists to the end, and turns errors into `ApiException` (`status`, `code`,
`message`). A 4xx other than 401/408/429 is a refusal: the outbox drops it after 6 tries so it
can't block later writes, as on Supabase.

## Choosing the server

In order, the first that applies:

1. **This phone's choice**: More > Backend > "Use the new server" (or "Go back to Supabase").
   Release builds hide the row until a phone is on the API.
2. **The server switch**: `app_settings.backend` and `api_url` (on Supabase, and in the API's
   `/v1/settings` as `backend` and `apiUrl`). The app reads it at start, on resume, and when
   Supabase refuses a write with `PT503`/`PT410` (moving/moved). On `api` with an address it moves
   at once: it trades the Supabase sign-in for an API one (`/v1/auth/exchange-supabase`), reopens
   the club from the API and sends what was waiting in the outbox there. Anything else
   (`supabase`, `moving`) keeps it on Supabase. The command: `backend/scripts/switch-backend.sh`.
3. **The build**: `--dart-define=BACKEND=api --dart-define=API_URL=https://api.example.com`.
   The Android workflow passes these from the repository variables `BACKEND` and `API_URL` (the
   pair the Website workflow reads), so once they say `api` a new install starts on the API and
   never asks Supabase. Without them a new install starts on Supabase and follows its switch.

Going back from the API to Supabase takes effect the next time the app starts.

## Testing against a running API

```bash
cd backend && bash scripts/local-db.sh && npm run build && node dist/database/migrate.js
DATABASE_URL=postgres://postgres@localhost:54330/cricket JWT_ACCESS_SECRET=<32+ chars> PORT=3300 node dist/main.js
# sign in once (the code is in the API's log with MAIL_DRIVER=log) and keep the refreshToken
API_TEST_URL=http://localhost:3300 API_TEST_REFRESH=<refreshToken> flutter test test/api_live_test.dart
```
