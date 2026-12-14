import {
  Body,
  Controller,
  Delete,
  Get,
  HttpCode,
  Param,
  Patch,
  Post,
  Put,
  Query,
} from '@nestjs/common';
import {
  ApiNoContentResponse,
  ApiOperation,
  ApiTags,
} from '@nestjs/swagger';
import type { Page } from '../../common/http/pagination.js';
import { PageQuery } from '../../common/http/pagination.js';
import {
  CurrentClub,
  RequireClub,
  RequirePlatform,
} from '../access/access.decorators.js';
import type { ClubAccess } from '../access/auth-user.js';
import { ClubPermission, PlatformPermission } from '../access/permissions.js';
import { inClub, ParseIdPipe } from './cricket.util.js';
import type { AdminTeamView, TeamView } from './cricket.views.js';
import { AdminListQuery } from './dto/common.dto.js';
import { TeamFieldsDto } from './dto/teams.dto.js';
import { TeamsService } from './teams.service.js';

const byTeam = { param: 'teamId', via: 'team' };

@ApiTags('teams')
@Controller()
export class TeamsController {
  constructor(private readonly teams: TeamsService) {}

  @Get('clubs/:clubId/teams')
  @RequireClub(ClubPermission.View, {}, PlatformPermission.View)
  @ApiOperation({ summary: "The club's teams, in the order they were made" })
  list(
    @CurrentClub() club: ClubAccess,
    @Query() q: PageQuery,
  ): Promise<Page<TeamView>> {
    return this.teams.list(inClub(club).clubId, q);
  }

  @Post('clubs/:clubId/teams')
  @RequireClub(
    ClubPermission.SquadManage,
    {},
    PlatformPermission.ClubsManage,
  )
  @ApiOperation({ summary: 'Add a team (needs a name)' })
  create(
    @CurrentClub() club: ClubAccess,
    @Body() dto: TeamFieldsDto,
  ): Promise<TeamView> {
    return this.teams.create(inClub(club).clubId, dto);
  }

  @Put('clubs/:clubId/teams/:teamId')
  @RequireClub(
    ClubPermission.SquadManage,
    {},
    PlatformPermission.ClubsManage,
  )
  @ApiOperation({
    summary:
      'Save a team with the id made on the phone: creates it, or updates the fields sent',
  })
  upsert(
    @CurrentClub() club: ClubAccess,
    @Param('teamId', ParseIdPipe) teamId: string,
    @Body() dto: TeamFieldsDto,
  ): Promise<TeamView> {
    return this.teams.upsert(inClub(club).clubId, teamId, dto);
  }

  @Get('teams')
  @RequirePlatform(PlatformPermission.View)
  @ApiOperation({
    summary:
      "Admin panel: every club's teams, newest first, with club name and squad size",
  })
  adminList(@Query() q: AdminListQuery): Promise<Page<AdminTeamView>> {
    return this.teams.adminList(q);
  }

  @Get('teams/:teamId')
  @RequireClub(ClubPermission.View, byTeam, PlatformPermission.View)
  @ApiOperation({ summary: 'One team' })
  get(
    @CurrentClub() club: ClubAccess,
    @Param('teamId', ParseIdPipe) teamId: string,
  ): Promise<TeamView> {
    return this.teams.get(club.clubId, teamId);
  }

  @Patch('teams/:teamId')
  @RequireClub(
    ClubPermission.SquadManage,
    byTeam,
    PlatformPermission.ClubsManage,
  )
  @ApiOperation({ summary: 'Change the fields sent' })
  update(
    @CurrentClub() club: ClubAccess,
    @Param('teamId', ParseIdPipe) teamId: string,
    @Body() dto: TeamFieldsDto,
  ): Promise<TeamView> {
    return this.teams.update(club.clubId, teamId, dto);
  }

  @Delete('teams/:teamId')
  @RequireClub(
    ClubPermission.SquadDelete,
    byTeam,
    PlatformPermission.ClubsManage,
  )
  @HttpCode(204)
  @ApiOperation({
    summary: 'Delete a team (its players stay, without a squad)',
  })
  @ApiNoContentResponse()
  async remove(
    @CurrentClub() club: ClubAccess,
    @Param('teamId', ParseIdPipe) teamId: string,
  ): Promise<void> {
    await this.teams.remove(club.clubId, teamId);
  }
}
