import { Body, Controller, Get, Param, Post, Put } from '@nestjs/common';
import { ApiOperation, ApiTags } from '@nestjs/swagger';
import { CurrentClub, RequireClub } from '../access/access.decorators.js';
import type { ClubAccess } from '../access/auth-user.js';
import { ClubPermission, PlatformPermission } from '../access/permissions.js';
import {
  CreateTournamentDto,
  SaveTournamentDto,
} from './dto/tournament.dto.js';
import { IdPipe } from './id.pipe.js';
import type {
  ClubTournamentView,
  TournamentWithParts,
} from './tournament.views.js';
import { TournamentsService } from './tournaments.service.js';

/** A club's tournaments (the app's sync; the admin panel's club page and form). */
@ApiTags('tournaments')
@Controller('clubs/:clubId/tournaments')
export class ClubTournamentsController {
  constructor(private readonly tournaments: TournamentsService) {}

  @Get()
  @RequireClub(ClubPermission.View, {}, PlatformPermission.View)
  @ApiOperation({
    summary:
      "The club's tournaments with their teams, fixtures and match counts",
  })
  list(@CurrentClub() club: ClubAccess): Promise<ClubTournamentView[]> {
    return this.tournaments.listForClub(club.clubId);
  }

  @Post()
  @RequireClub(
    ClubPermission.TournamentsManage,
    {},
    PlatformPermission.ClubsManage,
  )
  @ApiOperation({ summary: 'Make a tournament' })
  create(
    @CurrentClub() club: ClubAccess,
    @Body() dto: CreateTournamentDto,
  ): Promise<TournamentWithParts> {
    return this.tournaments.create(club, dto);
  }

  @Put(':tournamentId')
  @RequireClub(
    ClubPermission.TournamentsManage,
    {},
    PlatformPermission.ClubsManage,
  )
  @ApiOperation({
    summary:
      "Save a whole tournament (the app's sync): made when new; the teams and fixtures lists replace the old ones",
  })
  save(
    @CurrentClub() club: ClubAccess,
    @Param('tournamentId', IdPipe) tournamentId: string,
    @Body() dto: SaveTournamentDto,
  ): Promise<TournamentWithParts> {
    return this.tournaments.save(club, tournamentId, dto);
  }
}
