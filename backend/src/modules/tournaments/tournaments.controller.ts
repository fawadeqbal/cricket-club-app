import {
  Body,
  Controller,
  Delete,
  Get,
  HttpCode,
  Param,
  Patch,
  Post,
  Query,
} from '@nestjs/common';
import { ApiNoContentResponse, ApiOperation, ApiTags } from '@nestjs/swagger';
import { type Page, PageQuery } from '../../common/http/pagination.js';
import {
  CurrentClub,
  OptionalUser,
  Public,
  RequireClub,
  RequirePlatform,
} from '../access/access.decorators.js';
import type { AuthUser, ClubAccess } from '../access/auth-user.js';
import { ClubPermission, PlatformPermission } from '../access/permissions.js';
import { CreateFixtureDto } from './dto/fixture.dto.js';
import { CreateTeamDto } from './dto/team.dto.js';
import { UpdateTournamentDto } from './dto/tournament.dto.js';
import type {
  AdminTournamentView,
  FixtureView,
  PointsRow,
  TournamentTeamView,
  TournamentWithParts,
} from './tournament.views.js';
import { TournamentsService } from './tournaments.service.js';

const viaTournament = { param: 'tournamentId', via: 'tournament' };

/**
 * One tournament: read by anyone when it is public (else by its club and
 * platform admins), changed by its organisers.
 */
@ApiTags('tournaments')
@Controller('tournaments')
export class TournamentsController {
  constructor(private readonly tournaments: TournamentsService) {}

  @Get()
  @RequirePlatform(PlatformPermission.View)
  @ApiOperation({
    summary: "Every club's tournaments, newest start date first (admin panel)",
  })
  adminList(@Query() q: PageQuery): Promise<Page<AdminTournamentView>> {
    return this.tournaments.adminList(q);
  }

  @Get(':tournamentId')
  @Public()
  @ApiOperation({
    summary:
      'A tournament with its teams and fixtures (public ones for anyone)',
  })
  get(
    @OptionalUser() user: AuthUser | undefined,
    @Param('tournamentId') tournamentId: string,
  ): Promise<TournamentWithParts> {
    return this.tournaments.get(user, tournamentId);
  }

  @Patch(':tournamentId')
  @RequireClub(
    ClubPermission.TournamentsManage,
    viaTournament,
    PlatformPermission.ClubsManage,
  )
  @ApiOperation({ summary: "Change a tournament's settings" })
  update(
    @CurrentClub() club: ClubAccess,
    @Param('tournamentId') tournamentId: string,
    @Body() dto: UpdateTournamentDto,
  ): Promise<TournamentWithParts> {
    return this.tournaments.update(club, tournamentId, dto);
  }

  @Delete(':tournamentId')
  @RequireClub(
    ClubPermission.TournamentsManage,
    viaTournament,
    PlatformPermission.ClubsManage,
  )
  @HttpCode(204)
  @ApiOperation({
    summary:
      'Delete a tournament with its teams and fixtures (its matches stay)',
  })
  @ApiNoContentResponse()
  async remove(
    @CurrentClub() club: ClubAccess,
    @Param('tournamentId') tournamentId: string,
  ): Promise<void> {
    await this.tournaments.remove(club, tournamentId);
  }

  @Get(':tournamentId/teams')
  @Public()
  @ApiOperation({ summary: "A tournament's teams" })
  teams(
    @OptionalUser() user: AuthUser | undefined,
    @Param('tournamentId') tournamentId: string,
  ): Promise<TournamentTeamView[]> {
    return this.tournaments.teams(user, tournamentId);
  }

  @Post(':tournamentId/teams')
  @RequireClub(
    ClubPermission.TournamentsManage,
    viaTournament,
    PlatformPermission.ClubsManage,
  )
  @ApiOperation({ summary: 'Add a team to a tournament' })
  addTeam(
    @CurrentClub() club: ClubAccess,
    @Param('tournamentId') tournamentId: string,
    @Body() dto: CreateTeamDto,
  ): Promise<TournamentTeamView> {
    return this.tournaments.addTeam(club, tournamentId, dto);
  }

  @Get(':tournamentId/fixtures')
  @Public()
  @ApiOperation({ summary: "A tournament's fixtures (and knockout bracket)" })
  fixtures(
    @OptionalUser() user: AuthUser | undefined,
    @Param('tournamentId') tournamentId: string,
  ): Promise<FixtureView[]> {
    return this.tournaments.fixtures(user, tournamentId);
  }

  @Post(':tournamentId/fixtures')
  @RequireClub(
    ClubPermission.FixturesManage,
    viaTournament,
    PlatformPermission.ClubsManage,
  )
  @ApiOperation({ summary: 'Add a fixture to a tournament' })
  addFixture(
    @CurrentClub() club: ClubAccess,
    @Param('tournamentId') tournamentId: string,
    @Body() dto: CreateFixtureDto,
  ): Promise<FixtureView> {
    return this.tournaments.addFixture(club, tournamentId, dto);
  }

  @Get(':tournamentId/points-table')
  @Public()
  @ApiOperation({
    summary:
      'The points table: done group-stage fixtures, 2 points a win, 1 a tie or no result',
  })
  pointsTable(
    @OptionalUser() user: AuthUser | undefined,
    @Param('tournamentId') tournamentId: string,
  ): Promise<PointsRow[]> {
    return this.tournaments.pointsTable(user, tournamentId);
  }
}
