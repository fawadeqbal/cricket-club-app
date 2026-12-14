import type { MatchRow } from './matches.repository.js';
import type { PlayerRow } from './players.repository.js';
import type { TeamRow } from './teams.repository.js';

/** A team (columns of `teams`, camelCase). */
export type TeamView = TeamRow;

/** A team in the admin panel's list: with its club's name and squad size. */
export interface AdminTeamView extends TeamView {
  clubName: string;
  players: number;
}

/** A squad player (columns of `players`, camelCase). */
export type PlayerView = PlayerRow;

/** A player in the admin panel's list: with club and team names. */
export interface AdminPlayerView extends PlayerView {
  clubName: string;
  teamName: string | null;
}

/** One ball of the log. The app rebuilds each innings from its balls in `seq` order. */
export interface BallView {
  id: string;
  inningsNo: number;
  seq: number;
  payload: unknown;
  createdAt: Date;
}

export interface AvailabilityView {
  memberId: string;
  answer: string;
  updatedAt: Date;
}

/** A match (columns of `matches`, camelCase), optionally with its balls and availability. */
export interface MatchView extends MatchRow {
  balls?: BallView[];
  availability?: AvailabilityView[];
}

/** A match in the admin panel's lists. `summary` is the public card's summary (scores). */
export interface AdminMatchView {
  id: string;
  clubId: string;
  clubName: string;
  tournamentId: string | null;
  tournamentName: string | null;
  kind: string;
  teamA: string;
  teamB: string;
  format: string;
  overs: number;
  ballType: string;
  venue: string;
  startsAt: Date;
  status: string;
  result: string;
  isPublic: boolean;
  shortId: string | null;
  summary: unknown;
  createdAt: Date;
  updatedAt: Date;
}

/** Legacy public_match: `state` ok | private | missing; the rest only when ok (club also when private). */
export interface PublicMatchView {
  state: 'ok' | 'private' | 'missing';
  id?: string;
  code?: string | null;
  status?: string;
  updatedAt?: Date;
  club?: string | null;
  card?: unknown;
}

/** Legacy public_watch: the relay's WHEP address of the studio's picture, or nulls. */
export interface PublicWatchView {
  whep: string | null;
  showing: string | null;
}

/** Legacy public_recent: one public card (m = match, t = tournament). */
export interface PublicRecentItem {
  code: string | null;
  kind: 'm' | 't';
  status: string | null;
  updatedAt: Date;
  card: unknown;
}
