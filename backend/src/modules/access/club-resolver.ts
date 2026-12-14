import { Injectable } from '@nestjs/common';
import { eq } from 'drizzle-orm';
import type { PgColumn, PgTable } from 'drizzle-orm/pg-core';
import { InjectDb } from '../../database/database.module.js';
import type { Db } from '../../database/database.types.js';
import {
  clubMembers,
  dues,
  feePlans,
  fixtures,
  fundGoals,
  liveCameras,
  liveDestinations,
  matches,
  paymentRequests,
  players,
  supporters,
  teams,
  tournaments,
  tournamentTeams,
  transactions,
} from '../../database/schema/index.js';

export type ClubLookup = (id: string) => Promise<string | null>;

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/**
 * Finds the club a record belongs to, for @RequireClub(..., { via }).
 * Modules add their own kinds in onModuleInit: `resolver.register('ticket', id => ...)`.
 */
@Injectable()
export class ClubResolver {
  private readonly lookups = new Map<string, ClubLookup>();

  constructor(@InjectDb() private readonly db: Db) {
    this.register('club', async (id) => id);
    this.byColumn('match', matches, matches.id, matches.clubId);
    this.byColumn(
      'tournament',
      tournaments,
      tournaments.id,
      tournaments.clubId,
    );
    this.byColumn('team', teams, teams.id, teams.clubId);
    this.byColumn('player', players, players.id, players.clubId);
    this.byColumn('member', clubMembers, clubMembers.id, clubMembers.clubId);
    this.byColumn(
      'transaction',
      transactions,
      transactions.id,
      transactions.clubId,
    );
    this.byColumn('supporter', supporters, supporters.id, supporters.clubId);
    this.byColumn('fundGoal', fundGoals, fundGoals.id, fundGoals.clubId);
    this.byColumn('feePlan', feePlans, feePlans.id, feePlans.clubId);
    this.byColumn('due', dues, dues.id, dues.clubId);
    this.byColumn('camera', liveCameras, liveCameras.id, liveCameras.clubId);
    this.byColumn(
      'destination',
      liveDestinations,
      liveDestinations.id,
      liveDestinations.clubId,
    );
    this.byColumn(
      'paymentRequest',
      paymentRequests,
      paymentRequests.id,
      paymentRequests.clubId,
    );
    this.register('fixture', async (id) => {
      const [row] = await this.db
        .select({ clubId: tournaments.clubId })
        .from(fixtures)
        .innerJoin(tournaments, eq(tournaments.id, fixtures.tournamentId))
        .where(eq(fixtures.id, id))
        .limit(1);
      return row?.clubId ?? null;
    });
    this.register('tournamentTeam', async (id) => {
      const [row] = await this.db
        .select({ clubId: tournaments.clubId })
        .from(tournamentTeams)
        .innerJoin(
          tournaments,
          eq(tournaments.id, tournamentTeams.tournamentId),
        )
        .where(eq(tournamentTeams.id, id))
        .limit(1);
      return row?.clubId ?? null;
    });
  }

  register(kind: string, lookup: ClubLookup): void {
    this.lookups.set(kind, lookup);
  }

  has(kind: string): boolean {
    return this.lookups.has(kind);
  }

  /** The club id, or null when the record doesn't exist (or the id isn't a uuid). */
  async resolve(kind: string, id: string): Promise<string | null> {
    const lookup = this.lookups.get(kind);
    if (!lookup) throw new Error(`No club lookup registered for "${kind}"`);
    if (!UUID.test(id)) return null;
    return lookup(id);
  }

  private byColumn(
    kind: string,
    table: PgTable,
    idCol: PgColumn,
    clubCol: PgColumn,
  ): void {
    this.register(kind, async (id) => {
      const [row] = await this.db
        .select({ clubId: clubCol })
        .from(table)
        .where(eq(idCol, id))
        .limit(1);
      return (row?.clubId as string | undefined) ?? null;
    });
  }
}
