import { Injectable } from '@nestjs/common';
import { Errors } from '../../common/errors/app.exception.js';
import {
  decodeCursor,
  encodeCursor,
  type Page,
  type PageQuery,
} from '../../common/http/pagination.js';
import { InjectDb } from '../../database/database.module.js';
import type { Db, DbOrTx } from '../../database/database.types.js';
import { AccessService } from '../access/access.service.js';
import type { AuthUser, ClubAccess } from '../access/auth-user.js';
import { PlatformPermission } from '../access/permissions.js';
import type {
  CreateFixtureDto,
  SaveFixtureDto,
  UpdateFixtureDto,
} from './dto/fixture.dto.js';
import type {
  CreateTeamDto,
  SaveTeamDto,
  UpdateTeamDto,
} from './dto/team.dto.js';
import type {
  CreateTournamentDto,
  SaveTournamentDto,
  UpdateTournamentDto,
} from './dto/tournament.dto.js';
import {
  type AdminTournamentView,
  type ClubTournamentView,
  type FixtureRow,
  type FixtureView,
  type PointsRow,
  type PublicTournamentView,
  type TournamentRow,
  type TournamentTeamRow,
  type TournamentTeamView,
  type TournamentWithParts,
  toFixtureView,
  toTeamView,
  toTournamentView,
} from './tournament.views.js';
import { TournamentsRealtime } from './tournaments.realtime.js';
import {
  type FixtureValues,
  type TeamValues,
  type TournamentValues,
  TournamentsRepository,
} from './tournaments.repository.js';

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const DATE_ONLY = /^\d{4}-\d{2}-\d{2}$/;
const HAS_ZONE = /(?:Z|[+-]\d{2}(?::?\d{2})?)$/i;

/**
 * An ISO date-time as an instant. Without a time zone it is UTC, as the
 * legacy database read it (the app sends local times without one).
 */
export function toInstant(value: string, field = 'startsAt'): Date {
  let s = value.trim();
  if (DATE_ONLY.test(s)) s += 'T00:00:00Z';
  else if (!HAS_ZONE.test(s)) s += 'Z';
  const d = new Date(s);
  if (Number.isNaN(d.getTime()))
    throw Errors.badRequest(
      `${field} is not a valid date and time`,
      'INVALID_DATE',
    );
  return d;
}

const tournamentNotFound = () =>
  Errors.notFound('Tournament not found', 'TOURNAMENT_NOT_FOUND');
const teamNotFound = () => Errors.notFound('Team not found', 'TEAM_NOT_FOUND');
const fixtureNotFound = () =>
  Errors.notFound('Fixture not found', 'FIXTURE_NOT_FOUND');

const tournamentValues = (
  d: CreateTournamentDto | UpdateTournamentDto | SaveTournamentDto,
): TournamentValues => ({
  name: d.name,
  format: d.format,
  overs: d.overs,
  ballType: d.ballType,
  startDate: d.startDate,
  organiser: d.organiser,
  organiserName: d.organiserName,
  entryFeePkr: d.entryFeePkr,
  isPublic: d.isPublic,
  groupCount: d.groupCount,
  qualify: d.qualify,
  open: d.open,
  awards: d.awards,
  awardsPublished: d.awardsPublished,
  publicCard: d.publicCard,
  schedule:
    d.schedule === undefined
      ? undefined
      : d.schedule === null
        ? null
        : { times: d.schedule.times, rest: d.schedule.rest ?? [] },
});

const teamValues = (
  d: CreateTeamDto | UpdateTeamDto | SaveTeamDto,
): TeamValues => ({
  name: d.name,
  groupName: d.groupName,
  entryPaid: d.entryPaid,
});

const fixtureValues = (
  d: CreateFixtureDto | UpdateFixtureDto | SaveFixtureDto,
): FixtureValues => ({
  teamA: d.teamA,
  teamB: d.teamB,
  startsAt: d.startsAt === undefined ? undefined : toInstant(d.startsAt),
  ground: d.ground,
  stage: d.stage,
  groupName: d.groupName,
  status: d.status,
  aRuns: d.aRuns,
  aWkts: d.aWkts,
  aBalls: d.aBalls,
  aAllOut: d.aAllOut,
  bRuns: d.bRuns,
  bWkts: d.bWkts,
  bBalls: d.bBalls,
  bAllOut: d.bAllOut,
  winner: d.winner,
  matchId: d.matchId,
  srcA: d.srcA,
  srcB: d.srcB,
  round: d.round,
  noDate: d.noDate,
});

function assertUnique(ids: string[] | undefined, what: 'team' | 'fixture') {
  if (ids && new Set(ids).size !== ids.length)
    throw Errors.badRequest(
      `The same ${what} id is listed twice`,
      what === 'team' ? 'DUPLICATE_TEAM_ID' : 'DUPLICATE_FIXTURE_ID',
    );
}

/**
 * Tournaments, their teams and fixtures, the points table and the public
 * tournament page. Ports the row-level security of tournaments,
 * tournament_teams and fixtures (organisers write: owner and admin for
 * tournaments and teams, plus scorers for fixtures; members, platform admins
 * and, for public tournaments, anyone read), the `points_table` view and
 * public_tournament().
 */
@Injectable()
export class TournamentsService {
  constructor(
    @InjectDb() private readonly db: Db,
    private readonly repo: TournamentsRepository,
    private readonly access: AccessService,
    private readonly live: TournamentsRealtime,
  ) {}

  // ---------------------------------------------------------------- reading

  /**
   * Legacy "read tournaments" / "read teams" / "read fixtures" policies (the
   * points_table view used them too): a public tournament for anyone, else
   * the club's active members and platform admins.
   */
  async canSee(
    user: AuthUser | undefined,
    t: { clubId: string; isPublic: boolean },
  ): Promise<boolean> {
    if (t.isPublic) return true;
    if (!user) return false;
    if (this.access.platformCan(user, PlatformPermission.View)) return true;
    return !!(await this.access.membership(user.id, t.clubId));
  }

  /** May this caller (or nobody) follow `tournament:<id>`? */
  async canFollow(
    user: AuthUser | undefined,
    tournamentId: string,
  ): Promise<boolean> {
    if (!UUID.test(tournamentId)) return false;
    const t = await this.repo.visibilityOf(tournamentId);
    return !!t && (await this.canSee(user, t));
  }

  private async visible(
    user: AuthUser | undefined,
    tournamentId: string,
  ): Promise<TournamentRow> {
    const t = UUID.test(tournamentId)
      ? await this.repo.findById(tournamentId)
      : undefined;
    if (!t || !(await this.canSee(user, t))) throw tournamentNotFound();
    return t;
  }

  /** The app's sync and the admin panel's club page: every tournament of the club, whole. */
  async listForClub(clubId: string): Promise<ClubTournamentView[]> {
    const rows = await this.repo.listByClub(clubId);
    const [parts, counts, clubName] = await Promise.all([
      this.withParts(rows),
      this.repo.countsOf(rows.map((r) => r.id)),
      this.repo.clubName(clubId),
    ]);
    return parts.map((p) => ({
      ...p,
      clubName: clubName ?? '',
      ...counts.get(p.id)!,
    }));
  }

  async get(
    user: AuthUser | undefined,
    tournamentId: string,
  ): Promise<TournamentWithParts> {
    const [one] = await this.withParts([
      await this.visible(user, tournamentId),
    ]);
    return one!;
  }

  async teams(
    user: AuthUser | undefined,
    tournamentId: string,
  ): Promise<TournamentTeamView[]> {
    const t = await this.visible(user, tournamentId);
    return (await this.repo.teamsOf([t.id])).map(toTeamView);
  }

  async fixtures(
    user: AuthUser | undefined,
    tournamentId: string,
  ): Promise<FixtureView[]> {
    const t = await this.visible(user, tournamentId);
    return (await this.repo.fixturesOf([t.id])).map(toFixtureView);
  }

  async fixture(
    user: AuthUser | undefined,
    fixtureId: string,
  ): Promise<FixtureView> {
    const f = UUID.test(fixtureId)
      ? await this.repo.findFixture(fixtureId)
      : undefined;
    const t = f && (await this.repo.visibilityOf(f.tournamentId));
    if (!f || !t || !(await this.canSee(user, t))) throw fixtureNotFound();
    return toFixtureView(f);
  }

  /** The legacy `points_table` view for one tournament. */
  async pointsTable(
    user: AuthUser | undefined,
    tournamentId: string,
  ): Promise<PointsRow[]> {
    const t = await this.visible(user, tournamentId);
    return this.repo.pointsTable(t.id);
  }

  /** The admin panel's list of every club's tournaments, newest start date first. */
  async adminList(q: PageQuery): Promise<Page<AdminTournamentView>> {
    let after: { d: string; id: string } | undefined;
    if (q.cursor) {
      const c = decodeCursor<{ d?: unknown; id?: unknown }>(q.cursor);
      if (
        !c ||
        typeof c.d !== 'string' ||
        !DATE_ONLY.test(c.d) ||
        typeof c.id !== 'string' ||
        !UUID.test(c.id)
      )
        throw Errors.badRequest(
          'This page link is not valid',
          'INVALID_CURSOR',
        );
      after = { d: c.d, id: c.id };
    }
    const rows = await this.repo.adminPage(q.limit + 1, after);
    const items = rows.slice(0, q.limit);
    const last = items.at(-1);
    return {
      items,
      nextCursor:
        rows.length > q.limit && last
          ? encodeCursor({ d: last.startDate, id: last.id })
          : null,
    };
  }

  /** Legacy public_tournament(code): the public page of a tournament, by its short code or id. */
  async publicPage(code: string): Promise<PublicTournamentView> {
    const t = await this.repo.findByCode(code);
    if (!t) return { state: 'missing' };
    if (!t.isPublic) return { state: 'private', club: t.clubName };
    return {
      state: 'ok',
      id: t.id,
      code: t.shortId,
      updatedAt: t.updatedAt,
      club: t.clubName,
      card: t.publicCard,
      matches: await this.repo.publicMatches(t.id),
    };
  }

  // ------------------------------------------------------------ tournaments

  async create(
    club: ClubAccess,
    dto: CreateTournamentDto,
  ): Promise<TournamentWithParts> {
    const row = await this.repo.insert({
      ...tournamentValues(dto),
      id: dto.id,
      clubId: club.clubId,
      name: dto.name,
    });
    this.live.changed(row, true);
    return { ...toTournamentView(row), teams: [], fixtures: [] };
  }

  async update(
    club: ClubAccess,
    tournamentId: string,
    dto: UpdateTournamentDto,
  ): Promise<TournamentWithParts> {
    const row = await this.repo.update(
      tournamentId,
      club.clubId,
      tournamentValues(dto),
    );
    if (!row) throw tournamentNotFound();
    this.live.changed(row, false);
    const [one] = await this.withParts([row]);
    return one!;
  }

  /**
   * The app's save of a whole tournament, in one transaction: the row (made
   * if new), then, when given, the complete lists of teams and fixtures:
   * listed ones are written whole, missing ones deleted. As before, a
   * fixture that still plays a removed team goes with that team.
   */
  async save(
    club: ClubAccess,
    tournamentId: string,
    dto: SaveTournamentDto,
  ): Promise<TournamentWithParts> {
    const teamIds = dto.teams?.map((x) => x.id);
    const fixtureRows = dto.fixtures?.map((f) => ({
      ...fixtureValues(f),
      id: f.id,
      startsAt: toInstant(f.startsAt),
    }));
    assertUnique(teamIds, 'team');
    assertUnique(
      fixtureRows?.map((f) => f.id),
      'fixture',
    );

    const created = await this.db.transaction(async (tx) => {
      const existing = await this.repo.findById(tournamentId, tx, true);
      if (existing && existing.clubId !== club.clubId)
        throw Errors.conflict(
          'This tournament id is already used by another club',
          'TOURNAMENT_ID_TAKEN',
        );
      if (existing)
        await this.repo.update(
          tournamentId,
          club.clubId,
          tournamentValues(dto),
          tx,
        );
      else
        await this.repo.insert(
          {
            ...tournamentValues(dto),
            id: tournamentId,
            clubId: club.clubId,
            name: dto.name,
          },
          tx,
        );

      // Teams first: fixtures point at them.
      if (dto.teams) {
        const written = await this.repo.upsertTeams(
          tournamentId,
          dto.teams.map((x) => ({ ...teamValues(x), id: x.id, name: x.name })),
          tx,
        );
        if (written !== dto.teams.length)
          throw Errors.conflict(
            'A team id is already used by another tournament',
            'TEAM_ID_TAKEN',
          );
      }
      if (fixtureRows) {
        await this.checkLinks(tx, club.clubId, tournamentId, fixtureRows);
        const going = await this.repo.fixtureIdsGoing(
          tournamentId,
          { notIn: fixtureRows.map((f) => f.id) },
          tx,
        );
        await this.repo.unlinkFixtureMatches(going, tx);
        await this.repo.deleteFixtures(going, tx);
        const written = await this.repo.upsertFixtures(
          tournamentId,
          fixtureRows,
          tx,
        );
        if (written !== fixtureRows.length)
          throw Errors.conflict(
            'A fixture id is already used by another tournament',
            'FIXTURE_ID_TAKEN',
          );
      }
      // Teams the organiser took out.
      if (teamIds) {
        const keep = new Set(teamIds);
        const removed = [
          ...(await this.repo.teamIdsOf(tournamentId, tx)),
        ].filter((id) => !keep.has(id));
        if (removed.length) {
          const going = await this.repo.fixtureIdsGoing(
            tournamentId,
            { teams: removed },
            tx,
          );
          await this.repo.unlinkFixtureMatches(going, tx);
          await this.repo.deleteTeams(removed, tx);
        }
      }
      return !existing;
    });

    const saved = await this.loadWhole(tournamentId);
    this.live.changed(saved, created);
    return saved;
  }

  /** Deletes the tournament with its teams and fixtures; its matches stay, unlinked (legacy cascades). */
  async remove(club: ClubAccess, tournamentId: string): Promise<void> {
    const id = await this.db.transaction(async (tx) => {
      const t = await this.repo.findById(tournamentId, tx, true);
      if (!t || t.clubId !== club.clubId) throw tournamentNotFound();
      await this.repo.unlinkTournamentMatches(t.id, tx);
      await this.repo.delete(t.id, tx);
      return t.id;
    });
    this.live.deleted(id);
  }

  // ------------------------------------------------------------------ teams

  async addTeam(
    club: ClubAccess,
    tournamentId: string,
    dto: CreateTeamDto,
  ): Promise<TournamentTeamView> {
    const t = await this.inClub(club, tournamentId);
    const row = await this.repo.insertTeam({
      ...teamValues(dto),
      id: dto.id,
      tournamentId: t.id,
      name: dto.name,
    });
    this.live.teamChanged(t.id, row.id, true);
    return toTeamView(row);
  }

  async updateTeam(
    club: ClubAccess,
    teamId: string,
    dto: UpdateTeamDto,
  ): Promise<TournamentTeamView> {
    const team = await this.teamInClub(club, teamId);
    const row = await this.repo.updateTeam(team.id, teamValues(dto));
    if (!row) throw teamNotFound();
    this.live.teamChanged(row.tournamentId, row.id, false);
    return toTeamView(row);
  }

  /** Removes a team; the fixtures it plays go with it (legacy foreign key cascade). */
  async removeTeam(club: ClubAccess, teamId: string): Promise<void> {
    const { team, fixtureIds } = await this.db.transaction(async (tx) => {
      const team = await this.teamInClub(club, teamId, tx);
      const going = await this.repo.fixtureIdsGoing(
        team.tournamentId,
        { teams: [team.id] },
        tx,
      );
      await this.repo.unlinkFixtureMatches(going, tx);
      await this.repo.deleteTeams([team.id], tx);
      return { team, fixtureIds: going };
    });
    this.live.teamDeleted(team.tournamentId, team.id, fixtureIds);
  }

  // --------------------------------------------------------------- fixtures

  async addFixture(
    club: ClubAccess,
    tournamentId: string,
    dto: CreateFixtureDto,
  ): Promise<FixtureView> {
    const values = { ...fixtureValues(dto), startsAt: toInstant(dto.startsAt) };
    const row = await this.db.transaction(async (tx) => {
      const t = await this.inClub(club, tournamentId, tx);
      await this.checkLinks(tx, club.clubId, t.id, [values]);
      return this.repo.insertFixture(
        { ...values, id: dto.id, tournamentId: t.id },
        tx,
      );
    });
    this.live.fixtureChanged(row, true);
    return toFixtureView(row);
  }

  async updateFixture(
    club: ClubAccess,
    fixtureId: string,
    dto: UpdateFixtureDto,
  ): Promise<FixtureView> {
    const values = fixtureValues(dto);
    const row = await this.db.transaction(async (tx) => {
      const f = await this.fixtureInClub(club, fixtureId, tx);
      await this.checkLinks(tx, club.clubId, f.tournamentId, [values]);
      return this.repo.updateFixture(f.id, values, tx);
    });
    if (!row) throw fixtureNotFound();
    this.live.fixtureChanged(row, false);
    return toFixtureView(row);
  }

  async removeFixture(club: ClubAccess, fixtureId: string): Promise<void> {
    const f = await this.db.transaction(async (tx) => {
      const f = await this.fixtureInClub(club, fixtureId, tx);
      await this.repo.unlinkFixtureMatches([f.id], tx);
      await this.repo.deleteFixtures([f.id], tx);
      return f;
    });
    this.live.fixtureDeleted(f.tournamentId, f.id);
  }

  // ---------------------------------------------------------------- helpers

  /** Rows with their teams and fixtures, each list in the order it was last saved. */
  private async withParts(
    rows: TournamentRow[],
    db: DbOrTx = this.db,
  ): Promise<TournamentWithParts[]> {
    const ids = rows.map((r) => r.id);
    const [teams, fixtures] = await Promise.all([
      this.repo.teamsOf(ids, db),
      this.repo.fixturesOf(ids, db),
    ]);
    const byTournament = <T extends { tournamentId: string }, V>(
      list: T[],
      view: (x: T) => V,
    ) => {
      const m = new Map<string, V[]>(ids.map((id) => [id, []]));
      for (const x of list) m.get(x.tournamentId)?.push(view(x));
      return m;
    };
    const teamMap = byTournament(teams, toTeamView);
    const fixtureMap = byTournament(fixtures, toFixtureView);
    return rows.map((r) => ({
      ...toTournamentView(r),
      teams: teamMap.get(r.id) ?? [],
      fixtures: fixtureMap.get(r.id) ?? [],
    }));
  }

  private async loadWhole(tournamentId: string): Promise<TournamentWithParts> {
    const row = await this.repo.findById(tournamentId);
    if (!row) throw tournamentNotFound();
    const [one] = await this.withParts([row]);
    return one!;
  }

  /** The club's tournament, or 404 (another club's tournament is simply not found). */
  private async inClub(
    club: ClubAccess,
    tournamentId: string,
    db: DbOrTx = this.db,
  ): Promise<TournamentRow> {
    const t = await this.repo.findById(tournamentId, db);
    if (!t || t.clubId !== club.clubId) throw tournamentNotFound();
    return t;
  }

  private async teamInClub(
    club: ClubAccess,
    teamId: string,
    db: DbOrTx = this.db,
  ): Promise<TournamentTeamRow> {
    const team = await this.repo.findTeam(teamId, db);
    const t = team && (await this.repo.visibilityOf(team.tournamentId, db));
    if (!team || !t || t.clubId !== club.clubId) throw teamNotFound();
    return team;
  }

  private async fixtureInClub(
    club: ClubAccess,
    fixtureId: string,
    db: DbOrTx = this.db,
  ): Promise<FixtureRow> {
    const f = await this.repo.findFixture(fixtureId, db);
    const t = f && (await this.repo.visibilityOf(f.tournamentId, db));
    if (!f || !t || t.clubId !== club.clubId) throw fixtureNotFound();
    return f;
  }

  /**
   * A fixture is played by teams of its own tournament, and is linked to one
   * of the club's matches. (The legacy foreign keys only checked that they
   * existed somewhere.)
   */
  private async checkLinks(
    db: DbOrTx,
    clubId: string,
    tournamentId: string,
    rows: Pick<FixtureValues, 'teamA' | 'teamB' | 'matchId'>[],
  ): Promise<void> {
    const teamIds = rows
      .flatMap((r) => [r.teamA, r.teamB])
      .filter((x): x is string => !!x);
    if (teamIds.length) {
      const have = await this.repo.teamIdsOf(tournamentId, db);
      if (teamIds.some((id) => !have.has(id)))
        throw Errors.rule(
          'A fixture can only be played by teams of its tournament',
          'FIXTURE_TEAM_NOT_IN_TOURNAMENT',
        );
    }
    const matchIds = [
      ...new Set(rows.map((r) => r.matchId).filter((x): x is string => !!x)),
    ];
    if (matchIds.length) {
      const ok = await this.repo.matchIdsInClub(clubId, matchIds, db);
      if (matchIds.some((id) => !ok.has(id)))
        throw Errors.rule(
          "A fixture can only be linked to one of the club's matches",
          'FIXTURE_MATCH_NOT_IN_CLUB',
        );
    }
  }
}
