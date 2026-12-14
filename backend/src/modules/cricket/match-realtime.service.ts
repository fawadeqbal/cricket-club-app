import { Injectable } from '@nestjs/common';
import { RealtimeService } from '../../infra/realtime/realtime.service.js';

/** What open pages get when a match changes: enough to know they should fetch it again. */
export interface MatchRealtimeData {
  matchId: string;
  status: string;
  updatedAt: Date;
  tournamentId: string | null;
}

/**
 * Live updates for open match and tournament pages (replaces Supabase
 * Realtime on `matches` and `ball_events`). Rooms: `match:<id>` (public
 * matches for anyone, others for the club) and `tournament:<id>` (registered
 * by the tournaments area), which refreshes when one of its matches changes.
 * Payloads are small on purpose: a page refetches what it may see.
 */
@Injectable()
export class MatchRealtime {
  constructor(private readonly realtime: RealtimeService) {}

  /** A match row was created or saved (`previousTournamentId`: when it moved out of a tournament). */
  matchSaved(
    m: {
      id: string;
      status: string;
      updatedAt: Date;
      tournamentId: string | null;
    },
    created: boolean,
    previousTournamentId: string | null = null,
  ): void {
    const type = created ? 'match.created' : 'match.updated';
    const data: MatchRealtimeData = {
      matchId: m.id,
      status: m.status,
      updatedAt: m.updatedAt,
      tournamentId: m.tournamentId,
    };
    this.realtime.publish(`match:${m.id}`, type, data);
    for (const t of new Set([m.tournamentId, previousTournamentId]))
      if (t) this.realtime.publish(`tournament:${t}`, type, data);
  }

  matchDeleted(m: { id: string; tournamentId: string | null }): void {
    const data = { matchId: m.id, tournamentId: m.tournamentId };
    this.realtime.publish(`match:${m.id}`, 'match.deleted', data);
    if (m.tournamentId)
      this.realtime.publish(
        `tournament:${m.tournamentId}`,
        'match.deleted',
        data,
      );
  }

  /** Balls were added, fixed or undone (a tournament's page hears its matches' balls too). */
  ballsChanged(
    m: { id: string; tournamentId: string | null },
    change: { saved: number; deleted: number; innings: number[] },
  ): void {
    const data = { matchId: m.id, tournamentId: m.tournamentId, ...change };
    this.realtime.publish(`match:${m.id}`, 'balls.changed', data);
    if (m.tournamentId)
      this.realtime.publish(
        `tournament:${m.tournamentId}`,
        'balls.changed',
        data,
      );
  }
}
