import {
  Body,
  Controller,
  Delete,
  HttpCode,
  Param,
  Patch,
} from '@nestjs/common';
import { ApiNoContentResponse, ApiOperation, ApiTags } from '@nestjs/swagger';
import { CurrentClub, RequireClub } from '../access/access.decorators.js';
import type { ClubAccess } from '../access/auth-user.js';
import { ClubPermission, PlatformPermission } from '../access/permissions.js';
import { UpdateTeamDto } from './dto/team.dto.js';
import type { TournamentTeamView } from './tournament.views.js';
import { TournamentsService } from './tournaments.service.js';

const viaTeam = { param: 'tournamentTeamId', via: 'tournamentTeam' };

/** A team of a tournament: the owner and admins (legacy "admins write teams"). */
@ApiTags('tournaments')
@Controller('tournament-teams')
export class TournamentTeamsController {
  constructor(private readonly tournaments: TournamentsService) {}

  @Patch(':tournamentTeamId')
  @RequireClub(
    ClubPermission.TournamentsManage,
    viaTeam,
    PlatformPermission.ClubsManage,
  )
  @ApiOperation({ summary: "Change a team's name, group or entry fee paid" })
  update(
    @CurrentClub() club: ClubAccess,
    @Param('tournamentTeamId') teamId: string,
    @Body() dto: UpdateTeamDto,
  ): Promise<TournamentTeamView> {
    return this.tournaments.updateTeam(club, teamId, dto);
  }

  @Delete(':tournamentTeamId')
  @RequireClub(
    ClubPermission.TournamentsManage,
    viaTeam,
    PlatformPermission.ClubsManage,
  )
  @HttpCode(204)
  @ApiOperation({
    summary: 'Take a team out of a tournament (its fixtures go too)',
  })
  @ApiNoContentResponse()
  async remove(
    @CurrentClub() club: ClubAccess,
    @Param('tournamentTeamId') teamId: string,
  ): Promise<void> {
    await this.tournaments.removeTeam(club, teamId);
  }
}
