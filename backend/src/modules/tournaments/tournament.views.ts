import type {
  fixtures,
  tournamentTeams,
  tournaments,
} from '../../database/schema/index.js';

export type TournamentRow = typeof tournaments.$inferSelect;
export type TournamentTeamRow = typeof tournamentTeams.$inferSelect;
export type FixtureRow = typeof fixtures.$inferSelect;

/** A tournament row, as the app and the admin panel read it (legacy `tournaments.*`). */
export interface TournamentView {
  id: string;
  clubId: string;
  name: string;
  /** league, double_league, groups_knockout, knockout, double_knockout, ipl, super, custom */
  format: string;
  overs: number;
  ballType: string;
  /** Calendar date, YYYY-MM-DD. */
  startDate: string;
  /** false: the club plays in someone else's tournament (organiserName runs it). */
  organiser: boolean;
  organiserName: string;
  entryFeePkr: number;
  isPublic: boolean;
  /** Groups in the group stage. */
  groupCount: number;
  /** Teams that go through to the knockouts: per group, or the top N of a league (0 = none). */
  qualify: number;
  /** Built as it goes ("Start now"). */
  open: boolean;
  /** Organiser overrides for awards ('pot', 'top_runs', ...) mapped to player ids. */
  awards: unknown;
  awardsPublished: boolean;
  /** The ready-made public page data the app writes (shown by the public tournament page). */
  publicCard: unknown;
  /** Match days: `{ times: ['10:00', '14:00'], rest: [5] }`, or null. */
  schedule: unknown;
  /** First 8 hex digits of the id: the public link code. */
  shortId: string | null;
  createdAt: Date;
  updatedAt: Date;
}

export interface TournamentTeamView {
  id: string;
  tournamentId: string;
  name: string;
  groupName: string;
  entryPaid: boolean;
}

export interface FixtureView {
  id: string;
  tournamentId: string;
  /** Tournament team ids; null while a knockout team is not known yet. */
  teamA: string | null;
  teamB: string | null;
  startsAt: Date;
  ground: string;
  /** group, super, r32, r16, quarter, semi, final, ko */
  stage: string;
  groupName: string;
  /** scheduled, live, done */
  status: string;
  aRuns: number;
  aWkts: number;
  aBalls: number;
  aAllOut: boolean;
  bRuns: number;
  bWkts: number;
  bBalls: number;
  bAllOut: boolean;
  /** A tournament team id, 'tie' or 'nr'. */
  winner: string | null;
  /** The scored match played for this fixture. */
  matchId: string | null;
  /** Knockouts: where each team comes from ('T:<team>', 'G:<group>:<place>', 'W:<fixture>', 'L:<fixture>'). */
  srcA: string;
  srcB: string;
  /** The organiser's name for the round ("Qualifier 1"); empty for older fixtures. */
  round: string;
  /** The date is not fixed yet. */
  noDate: boolean;
}

/** One tournament with its teams and fixtures (legacy `tournaments.select('*, tournament_teams(*), fixtures(*)')`). */
export interface TournamentWithParts extends TournamentView {
  teams: TournamentTeamView[];
  fixtures: FixtureView[];
}

/** Counts the admin panel shows next to each tournament. */
export interface TournamentCounts {
  clubName: string;
  teamCount: number;
  /** Matches of the tournament that are completed. */
  matchesPlayed: number;
  /** Every match linked to the tournament. */
  matchesTotal: number;
}

/** The club's tournaments: everything the app syncs, plus the admin panel's counts. */
export type ClubTournamentView = TournamentWithParts & TournamentCounts;

/** A row of the admin panel's list of every club's tournaments. */
export interface AdminTournamentView extends TournamentCounts {
  id: string;
  clubId: string;
  name: string;
  format: string;
  overs: number;
  ballType: string;
  startDate: string;
  organiser: boolean;
  organiserName: string;
  entryFeePkr: number;
  isPublic: boolean;
  shortId: string | null;
  createdAt: Date;
  updatedAt: Date;
}

/** One row of the legacy `points_table` view (ICC: 2 for a win, 1 for a tie or no result). */
export interface PointsRow {
  tournamentId: string;
  teamId: string;
  name: string;
  groupName: string;
  played: number;
  won: number;
  lost: number;
  noResult: number;
  points: number;
}

/** A public match of the tournament, as the public page lists it (legacy public_tournament). */
export interface PublicTournamentMatch {
  code: string | null;
  status: string;
  updatedAt: Date;
  summary: unknown;
}

/**
 * The public tournament page (legacy public_tournament): `missing` when no
 * tournament has the code, `private` (with the club's name) when it isn't
 * public, else the ready-made card and the summary of each public match.
 */
export type PublicTournamentView =
  | { state: 'missing' }
  | { state: 'private'; club: string | null }
  | {
      state: 'ok';
      id: string;
      code: string | null;
      updatedAt: Date;
      club: string | null;
      card: unknown;
      matches: PublicTournamentMatch[];
    };

export const toTournamentView = (r: TournamentRow): TournamentView => ({
  id: r.id,
  clubId: r.clubId,
  name: r.name,
  format: r.format,
  overs: r.overs,
  ballType: r.ballType,
  startDate: r.startDate,
  organiser: r.organiser,
  organiserName: r.organiserName,
  entryFeePkr: r.entryFeePkr,
  isPublic: r.isPublic,
  groupCount: r.groupCount,
  qualify: r.qualify,
  open: r.open,
  awards: r.awards,
  awardsPublished: r.awardsPublished,
  publicCard: r.publicCard,
  schedule: r.schedule,
  shortId: r.shortId,
  createdAt: r.createdAt,
  updatedAt: r.updatedAt,
});

export const toTeamView = (r: TournamentTeamRow): TournamentTeamView => ({
  id: r.id,
  tournamentId: r.tournamentId,
  name: r.name,
  groupName: r.groupName,
  entryPaid: r.entryPaid,
});

export const toFixtureView = (r: FixtureRow): FixtureView => ({
  id: r.id,
  tournamentId: r.tournamentId,
  teamA: r.teamA,
  teamB: r.teamB,
  startsAt: r.startsAt,
  ground: r.ground,
  stage: r.stage,
  groupName: r.groupName,
  status: r.status,
  aRuns: r.aRuns,
  aWkts: r.aWkts,
  aBalls: r.aBalls,
  aAllOut: r.aAllOut,
  bRuns: r.bRuns,
  bWkts: r.bWkts,
  bBalls: r.bBalls,
  bAllOut: r.bAllOut,
  winner: r.winner,
  matchId: r.matchId,
  srcA: r.srcA,
  srcB: r.srcB,
  round: r.round,
  noDate: r.noDate,
});
