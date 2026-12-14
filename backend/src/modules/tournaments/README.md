# tournaments

Tournaments, their teams and fixtures (knockout brackets included), the points table and the
public tournament page. Ports the Supabase side of: init (tournaments, tournament_teams,
fixtures, `points_table`), tournament_brackets, custom_tournaments, public_pages
(`public_tournament`), and the tournament parts of platform_admin / admin_panel (platform policies).

| File | What |
|---|---|
| `club-tournaments.controller.ts` | `/v1/clubs/:clubId/tournaments`: the club's list, make one, the app's whole save |
| `tournaments.controller.ts` | `/v1/tournaments`: admin list, one tournament, settings, delete, its teams, fixtures, points table |
| `tournament-teams.controller.ts` | `/v1/tournament-teams/:tournamentTeamId`: change or remove a team |
| `fixtures.controller.ts` | `/v1/fixtures/:fixtureId`: read, change (results, schedule, match link) or delete a fixture |
| `public-tournaments.controller.ts` | `/v1/public/tournaments/:code`: the public page |
| `tournaments.service.ts` | the rules (legacy RLS, whole save, public page) |
| `tournaments.repository.ts` | SQL for tournaments, tournament_teams, fixtures (and the two legacy writes to `matches`) |
| `tournaments.realtime.ts` | what is published to `tournament:<id>` |
| `tournament.views.ts` | response shapes |

## Endpoints

| Method and path | Access | Replaces |
|---|---|---|
| `GET /v1/clubs/:clubId/tournaments` | club `View` (+ platform `View`) | app `_fetch`: `tournaments.select('*, tournament_teams(*), fixtures(*)').eq('club_id')`; admin club page `tournaments.select(TOURNAMENT_COLS).eq('club_id')` (adds `clubName`, `teamCount`, `matchesPlayed`, `matchesTotal`) |
| `POST /v1/clubs/:clubId/tournaments` | club `TournamentsManage` (+ platform `ClubsManage`) | admin `saveTournament` insert; RLS "admins write tournaments" / "platform manages tournaments" |
| `PUT /v1/clubs/:clubId/tournaments/:tournamentId` | club `TournamentsManage` (+ platform `ClubsManage`) | app `_pushTournament`: upsert the row, delete fixtures not in the list, upsert teams, upsert fixtures, delete teams not in the list |
| `GET /v1/tournaments` | platform `View` | admin `tournaments()` (every club's, newest start date first; now cursor-paged) |
| `GET /v1/tournaments/:tournamentId` | public (rule in service) | RLS "read tournaments" (+ "platform reads tournaments") |
| `PATCH /v1/tournaments/:tournamentId` | club `TournamentsManage` (+ platform `ClubsManage`) | admin `saveTournament` update |
| `DELETE /v1/tournaments/:tournamentId` | club `TournamentsManage` (+ platform `ClubsManage`) | app `deleteRow(DeleteKind.tournament)`, admin `deleteTournament` |
| `GET /v1/tournaments/:tournamentId/teams` | public (rule in service) | RLS "read teams" (+ "platform reads tournament teams") |
| `POST /v1/tournaments/:tournamentId/teams` | club `TournamentsManage` (+ platform `ClubsManage`) | RLS "admins write teams" / "platform manages tournament_teams" (insert) |
| `PATCH /v1/tournament-teams/:tournamentTeamId` | club `TournamentsManage` (+ platform `ClubsManage`) | same policies (update) |
| `DELETE /v1/tournament-teams/:tournamentTeamId` | club `TournamentsManage` (+ platform `ClubsManage`) | same policies (delete; its fixtures go by FK cascade) |
| `GET /v1/tournaments/:tournamentId/fixtures` | public (rule in service) | RLS "read fixtures" (+ "platform reads fixtures") |
| `GET /v1/fixtures/:fixtureId` | public (rule in service) | same |
| `POST /v1/tournaments/:tournamentId/fixtures` | club `FixturesManage` (+ platform `ClubsManage`) | RLS "organisers write fixtures" / "platform manages fixtures" (insert) |
| `PATCH /v1/fixtures/:fixtureId` | club `FixturesManage` (+ platform `ClubsManage`) | same policies (update: results, schedule, `matchId`) |
| `DELETE /v1/fixtures/:fixtureId` | club `FixturesManage` (+ platform `ClubsManage`) | same policies (delete) |
| `GET /v1/tournaments/:tournamentId/points-table` | public (rule in service) | the `points_table` view (security_invoker, so the read rules above) |
| `GET /v1/public/tournaments/:code` | public | `public_tournament(code)` (web_public/pub/app.js) |

"Public (rule in service)" = the legacy read policies: a public tournament for anyone, otherwise
active members of its club (any role, suspended clubs too) and every platform admin; anyone else
gets 404 `TOURNAMENT_NOT_FOUND` (RLS hid the row). Write routes also need an active club
(`CLUB_SUSPENDED`), as `has_club_role` did; platform admins with `ClubsManage` (owner, support)
write in any club, as the "platform manages ..." policies allowed.

## Legacy -> new

| Legacy | New |
|---|---|
| `public_tournament(code)` | `GET /v1/public/tournaments/:code` -> `TournamentsService.publicPage`. Same lookup (`short_id = lower(left(replace(code,'-',''),8))`, a 36+ character code must equal the id, oldest first), same answers: `{state:'missing'}`, `{state:'private', club}`, `{state:'ok', id, code, updatedAt, club, card, matches:[{code, status, updatedAt, summary}]}` (public matches of the tournament by start time, `summary` = `public_card->'summary'`). Always 200, like the RPC. |
| `tournament_club(tid)` | Not an endpoint (an RLS helper; granted to anon but no client calls it): `ClubResolver` kinds `tournament`, `fixture`, `tournamentTeam` (access module) for routes, `TournamentsRepository.visibilityOf` inside the service. |
| view `points_table` | `GET /v1/tournaments/:tournamentId/points-table` -> `TournamentsRepository.pointsTable`: the view's SQL as is. Every team of the tournament, left join on done `group`-stage fixtures where it is team A or B; `played` = count, `won` = winner is the team, `lost` = winner not the team and not `tie`/`nr`, `noResult` = winner `tie` or `nr`, `points` = 2 x won + noResult. A done fixture with no winner counts as played only. No NRR or tie-break in the view; rows are ordered by group, points (desc), name. (The app still draws its own tables with NRR and Super leagues from the fixtures, as before.) |
| RLS "read tournaments" / "read teams" / "read fixtures" | `TournamentsService.canSee` on every public-access read; `RequireClub(View)` on the club list. |
| RLS "admins write tournaments", "admins write teams" (owner, admin) | `ClubPermission.TournamentsManage` |
| RLS "organisers write fixtures" (owner, admin, scorer) | `ClubPermission.FixturesManage` |
| RLS "platform manages tournaments / tournament_teams / fixtures" (owner, support) | `PlatformPermission.ClubsManage` on every write route |
| RLS "platform reads tournaments / tournament teams / fixtures" (every admin) | `PlatformPermission.View` (club list, admin list, and `canSee`) |
| trigger `t_touch` on tournaments | Drizzle `$onUpdate` on `updated_at`: every update, including each whole save (the public page compares `updatedAt`). |
| FK cascades: tournament -> teams, fixtures; team -> fixtures | Kept by the schema's foreign keys; the whole save and `DELETE /v1/tournament-teams/:id` keep the legacy outcome (a fixture still playing a removed team goes with it). |
| FK `matches.tournament_id` / `matches.fixture_id` `on delete set null`, plus `t_touch` on matches | `TournamentsRepository.unlinkTournamentMatches` / `unlinkFixtureMatches` set them to null first, which also moves the match's `updated_at` as the legacy trigger did. **Writes the cricket area's `matches` table**, only where the legacy database did (these two columns). |
| Realtime: `tournaments` in the supabase_realtime publication (public page listens by id) | Room `tournament:<id>`, registered in `TournamentsModule.onModuleInit`: public tournaments for anyone (with or without a token), private ones for active members and platform admins. Published after each commit: `tournament.changed` `{tournamentId, updatedAt, created}`, `tournament.deleted` `{tournamentId}`, `team.changed` `{tournamentId, teamId, created}`, `team.deleted` `{tournamentId, teamId, fixtureIds}`, `fixture.changed` `{tournamentId, fixtureId, status, created}`, `fixture.deleted` `{tournamentId, fixtureId}`. |
| Realtime: `matches` filtered by `tournament_id` (public page) | The cricket area publishes the tournament's match changes to the same `tournament:<id>` room. |
| Crons, storage buckets | None in this area (tournament logos live in the clubs area's `logos` bucket). |
| Domain events | None: the legacy database had no notify triggers on these tables. |

## Client calls

| Client call | New |
|---|---|
| app `SupabaseRepository._fetch` (tournaments with teams and fixtures) | `GET /v1/clubs/:clubId/tournaments` |
| app `saveTournament` -> `_pushTournament` | `PUT /v1/clubs/:clubId/tournaments/:tournamentId` with `teams` and `fixtures` (one transaction instead of five requests) |
| app `deleteRow(DeleteKind.tournament)` | `DELETE /v1/tournaments/:tournamentId` |
| admin `tournaments()` | `GET /v1/tournaments?limit=&cursor=` |
| admin `club(id)` (tournaments part) | `GET /v1/clubs/:clubId/tournaments` |
| admin `saveTournament` (insert / update) | `POST /v1/clubs/:clubId/tournaments` / `PATCH /v1/tournaments/:tournamentId` |
| admin `deleteTournament` | `DELETE /v1/tournaments/:tournamentId` (the panel keeps writing its own `admin_log` row through the platform area, as today) |
| public web `rpc('public_tournament', {code})` | `GET /v1/public/tournaments/:code` |
| public web realtime (`tournaments` id=eq, `matches` tournament_id=eq) | Socket.IO `/realtime`, `subscribe { room: 'tournament:<id>' }`, then refetch on any `event` |

## Plan rules (EntitlementsService)

Not enforced here, as today: the legacy SQL and RLS never checked them; only the app does.

- `brackets`: app only (`create_tournament_screen.dart` asks for Pro before a groups or knockout format; `tournament_screen.dart` before the bracket view).
- `maxActiveTournaments`: app only (`tournaments_screen.dart`, counting organiser tournaments that are not past).
- `maxTournamentTeams`: app only (`create_tournament_screen.dart`).

## Where it differs from the legacy backend (on purpose)

- The whole save runs in one transaction; the app's five requests could stop half way.
- A scorer's whole save is refused (403), as it was: the tournament row's policy was owner and admin
  only, so the app's push stopped at its first step. Scorers write fixtures through `/v1/fixtures`.
- Fixtures must be played by teams of their own tournament (422 `FIXTURE_TEAM_NOT_IN_TOURNAMENT`)
  and linked to one of the club's matches (422 `FIXTURE_MATCH_NOT_IN_CLUB`); the legacy foreign keys
  only checked that they existed. A tournament, team or fixture id already used by another club or
  tournament is a 409 (`TOURNAMENT_ID_TAKEN`, `TEAM_ID_TAKEN`, `FIXTURE_ID_TAKEN`) instead of an RLS
  error (or, within one club, quietly moving the row).
- In the whole save, settings left out keep their value (as PostgREST's upsert did); each listed team
  or fixture is written whole, so its fields left out take their defaults (the app always sends every
  column). `teams` / `fixtures` left out are not touched; empty lists remove them all.
- Teams and fixtures come back in the order they were last saved (physical order, as PostgREST
  returned them); the club list is ordered by start date, newest first.
- `startsAt` without a time zone (the app sends local times) is read as UTC, as the legacy database
  (session time zone UTC) did.
- Text fields got generous length limits (names and grounds 200, groups 50, rounds and sources 100,
  `winner` 64, `ballType` 50) and numbers the PostgreSQL integer ranges, so bad input is a 400.
- The club list needs membership: legacy RLS also let anyone list another club's public tournaments
  by `club_id` (no client did); public ones stay readable by id, through the public page and the room.
- Realtime messages carry ids only. A page that joined while the tournament was public keeps getting
  these id-only messages if it turns private (legacy realtime re-checked RLS per message); fetching
  then answers 404 / `private`.
- The admin list is cursor-paged (50 by default, 200 at most) instead of the newest 1,000 rows.
