import { Module } from '@nestjs/common';
import { AvailabilityController } from './availability.controller.js';
import { AvailabilityRepository } from './availability.repository.js';
import { AvailabilityService } from './availability.service.js';
import { BallsController } from './balls.controller.js';
import { BallsRepository } from './balls.repository.js';
import { BallsService } from './balls.service.js';
import { MatchRealtime } from './match-realtime.service.js';
import { MatchesController } from './matches.controller.js';
import { MatchesRepository } from './matches.repository.js';
import { MatchesService } from './matches.service.js';
import { PlayersController } from './players.controller.js';
import { PlayersRepository } from './players.repository.js';
import { PlayersService } from './players.service.js';
import { PublicMatchesController } from './public-matches.controller.js';
import { PublicMatchesService } from './public-matches.service.js';
import { PublicRepository } from './public.repository.js';
import { TeamsController } from './teams.controller.js';
import { TeamsRepository } from './teams.repository.js';
import { TeamsService } from './teams.service.js';

/**
 * The cricket area: teams, players, matches, the ball-by-ball log,
 * availability and the public match pages. See README.md for what it ports
 * from Supabase.
 */
@Module({
  controllers: [
    TeamsController,
    PlayersController,
    MatchesController,
    BallsController,
    AvailabilityController,
    PublicMatchesController,
  ],
  providers: [
    TeamsRepository,
    PlayersRepository,
    MatchesRepository,
    BallsRepository,
    AvailabilityRepository,
    PublicRepository,
    TeamsService,
    PlayersService,
    MatchesService,
    BallsService,
    AvailabilityService,
    PublicMatchesService,
    MatchRealtime,
  ],
  exports: [MatchesService],
})
export class CricketModule {}
