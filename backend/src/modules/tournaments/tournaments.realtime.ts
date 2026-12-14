import { Injectable } from '@nestjs/common';
import { RealtimeService } from '../../infra/realtime/realtime.service.js';

/** The room open tournament pages follow (legacy: realtime on `tournaments` by id). */
export const tournamentRoom = (tournamentId: string) =>
  `tournament:${tournamentId}`;

/**
 * What this area publishes to `tournament:<id>`. Payloads carry ids only: a
 * page refetches what it shows (as the public page did after each legacy
 * realtime message), and nothing leaks if the tournament turns private while
 * someone is in the room. The cricket area publishes the tournament's match
 * changes to the same room.
 */
export const TournamentRealtimeEvent = {
  /** Made, changed or saved whole (teams and fixtures may have changed too). */
  Changed: 'tournament.changed',
  Deleted: 'tournament.deleted',
  TeamChanged: 'team.changed',
  /** A team went, and with it the fixtures it played. */
  TeamDeleted: 'team.deleted',
  FixtureChanged: 'fixture.changed',
  FixtureDeleted: 'fixture.deleted',
} as const;

@Injectable()
export class TournamentsRealtime {
  constructor(private readonly realtime: RealtimeService) {}

  changed(t: { id: string; updatedAt: Date }, created: boolean): void {
    this.realtime.publish(
      tournamentRoom(t.id),
      TournamentRealtimeEvent.Changed,
      { tournamentId: t.id, updatedAt: t.updatedAt.toISOString(), created },
    );
  }

  deleted(tournamentId: string): void {
    this.realtime.publish(
      tournamentRoom(tournamentId),
      TournamentRealtimeEvent.Deleted,
      { tournamentId },
    );
  }

  teamChanged(tournamentId: string, teamId: string, created: boolean): void {
    this.realtime.publish(
      tournamentRoom(tournamentId),
      TournamentRealtimeEvent.TeamChanged,
      { tournamentId, teamId, created },
    );
  }

  teamDeleted(
    tournamentId: string,
    teamId: string,
    fixtureIds: string[],
  ): void {
    this.realtime.publish(
      tournamentRoom(tournamentId),
      TournamentRealtimeEvent.TeamDeleted,
      { tournamentId, teamId, fixtureIds },
    );
  }

  fixtureChanged(
    f: { id: string; tournamentId: string; status: string },
    created: boolean,
  ): void {
    this.realtime.publish(
      tournamentRoom(f.tournamentId),
      TournamentRealtimeEvent.FixtureChanged,
      {
        tournamentId: f.tournamentId,
        fixtureId: f.id,
        status: f.status,
        created,
      },
    );
  }

  fixtureDeleted(tournamentId: string, fixtureId: string): void {
    this.realtime.publish(
      tournamentRoom(tournamentId),
      TournamentRealtimeEvent.FixtureDeleted,
      { tournamentId, fixtureId },
    );
  }
}
