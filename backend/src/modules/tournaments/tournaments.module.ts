import { Module, type OnModuleInit } from '@nestjs/common';
import { RealtimeService } from '../../infra/realtime/realtime.service.js';
import { ClubTournamentsController } from './club-tournaments.controller.js';
import { FixturesController } from './fixtures.controller.js';
import { PublicTournamentsController } from './public-tournaments.controller.js';
import { TournamentTeamsController } from './tournament-teams.controller.js';
import { TournamentsController } from './tournaments.controller.js';
import { TournamentsRealtime } from './tournaments.realtime.js';
import { TournamentsRepository } from './tournaments.repository.js';
import { TournamentsService } from './tournaments.service.js';

/**
 * The tournaments area: tournaments, their teams and fixtures (knockout
 * brackets included), the points table and the public tournament page.
 * See README.md for what it ports from Supabase.
 */
@Module({
  controllers: [
    ClubTournamentsController,
    TournamentsController,
    TournamentTeamsController,
    FixturesController,
    PublicTournamentsController,
  ],
  providers: [TournamentsService, TournamentsRepository, TournamentsRealtime],
})
export class TournamentsModule implements OnModuleInit {
  constructor(
    private readonly realtime: RealtimeService,
    private readonly tournaments: TournamentsService,
  ) {}

  /**
   * `tournament:<id>`: open tournament pages. Public tournaments for anyone
   * (as the legacy public page's realtime allowed), others for the club's
   * members and platform admins (legacy RLS on tournaments).
   */
  onModuleInit(): void {
    this.realtime.registerRoom('tournament', (user, id) =>
      this.tournaments.canFollow(user, id),
    );
  }
}
