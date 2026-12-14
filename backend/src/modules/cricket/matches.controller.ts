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
import {
  CurrentClub,
  CurrentUser,
  RequireClub,
  RequirePlatform,
} from '../access/access.decorators.js';
import type { AuthUser, ClubAccess } from '../access/auth-user.js';
import { ClubPermission, PlatformPermission } from '../access/permissions.js';
import { inClub, ParseIdPipe } from './cricket.util.js';
import type { AdminMatchView, MatchView } from './cricket.views.js';
import { AdminListQuery, MatchIncludeQuery } from './dto/common.dto.js';
import { ListMatchesQuery, MatchFieldsDto } from './dto/matches.dto.js';
import { MatchesService } from './matches.service.js';

const byMatch = { param: 'matchId', via: 'match' };

@ApiTags('matches')
@Controller()
export class MatchesController {
  constructor(private readonly matches: MatchesService) {}

  @Get('clubs/:clubId/matches')
  @RequireClub(ClubPermission.View, {}, PlatformPermission.View)
  @ApiOperation({
    summary:
      "The club's matches, latest start first; withBalls / withAvailability add the ball log and answers",
  })
  list(
    @CurrentClub() club: ClubAccess,
    @Query() q: ListMatchesQuery,
  ): Promise<Page<MatchView>> {
    return this.matches.list(inClub(club), q);
  }

  @Post('clubs/:clubId/matches')
  @RequireClub(
    ClubPermission.MatchesScore,
    {},
    PlatformPermission.ClubsManage,
  )
  @ApiOperation({
    summary:
      'Add a match (needs teamA and teamB). Starting a scored match counts against the plan’s monthly limit',
  })
  create(
    @CurrentUser() user: AuthUser,
    @CurrentClub() club: ClubAccess,
    @Body() dto: MatchFieldsDto,
  ): Promise<MatchView> {
    return this.matches.create(user, inClub(club), dto);
  }

  @Put('clubs/:clubId/matches/:matchId')
  @RequireClub(
    ClubPermission.MatchesScore,
    {},
    PlatformPermission.ClubsManage,
  )
  @ApiOperation({
    summary:
      'Save a match with the id made on the phone: creates it, or updates the fields sent',
  })
  upsert(
    @CurrentUser() user: AuthUser,
    @CurrentClub() club: ClubAccess,
    @Param('matchId', ParseIdPipe) matchId: string,
    @Body() dto: MatchFieldsDto,
  ): Promise<MatchView> {
    return this.matches.upsert(user, inClub(club), matchId, dto);
  }

  @Get('matches')
  @RequirePlatform(PlatformPermission.View)
  @ApiOperation({
    summary:
      "Admin panel: every club's matches, latest start first, with club and tournament names and the card's summary",
  })
  adminList(@Query() q: AdminListQuery): Promise<Page<AdminMatchView>> {
    return this.matches.adminList(q);
  }

  @Get('matches/:matchId')
  @RequireClub(ClubPermission.View, byMatch, PlatformPermission.View)
  @ApiOperation({ summary: 'One match (anyone: /public/matches/:code)' })
  get(
    @CurrentClub() club: ClubAccess,
    @Param('matchId', ParseIdPipe) matchId: string,
    @Query() q: MatchIncludeQuery,
  ): Promise<MatchView> {
    return this.matches.get(club, matchId, q);
  }

  @Patch('matches/:matchId')
  @RequireClub(
    ClubPermission.MatchesScore,
    byMatch,
    PlatformPermission.ClubsManage,
  )
  @ApiOperation({ summary: 'Change the fields sent' })
  update(
    @CurrentUser() user: AuthUser,
    @CurrentClub() club: ClubAccess,
    @Param('matchId', ParseIdPipe) matchId: string,
    @Body() dto: MatchFieldsDto,
  ): Promise<MatchView> {
    return this.matches.update(user, club, matchId, dto);
  }

  @Delete('matches/:matchId')
  @RequireClub(
    ClubPermission.MatchesDelete,
    byMatch,
    PlatformPermission.ClubsManage,
  )
  @HttpCode(204)
  @ApiOperation({ summary: 'Delete a match with its balls and availability' })
  @ApiNoContentResponse()
  async remove(
    @CurrentClub() club: ClubAccess,
    @Param('matchId', ParseIdPipe) matchId: string,
  ): Promise<void> {
    await this.matches.remove(club, matchId);
  }
}
