import {
  Body,
  Controller,
  Delete,
  Get,
  HttpCode,
  Param,
  Put,
  Query,
} from '@nestjs/common';
import { ApiOperation, ApiTags } from '@nestjs/swagger';
import {
  CurrentClub,
  CurrentUser,
  RequireClub,
} from '../access/access.decorators.js';
import type { AuthUser, ClubAccess } from '../access/auth-user.js';
import { ClubPermission, PlatformPermission } from '../access/permissions.js';
import { BallsService } from './balls.service.js';
import { ParseIdPipe } from './cricket.util.js';
import type { BallView } from './cricket.views.js';
import { PutBallsDto, TrimBallsQuery } from './dto/balls.dto.js';

const byMatch = { param: 'matchId', via: 'match' };

@ApiTags('matches')
@Controller('matches/:matchId/balls')
export class BallsController {
  constructor(private readonly balls: BallsService) {}

  @Get()
  @RequireClub(ClubPermission.View, byMatch, PlatformPermission.View)
  @ApiOperation({
    summary: 'The ball-by-ball log, in order (innings, then ball number)',
  })
  list(
    @CurrentClub() club: ClubAccess,
    @Param('matchId', ParseIdPipe) matchId: string,
  ): Promise<BallView[]> {
    return this.balls.list(club, matchId);
  }

  @Put()
  @RequireClub(ClubPermission.MatchesScore, byMatch)
  @HttpCode(200)
  @ApiOperation({
    summary:
      'Add balls, or replace those with the same id (a ball sent twice stays one row)',
  })
  put(
    @CurrentUser() user: AuthUser,
    @CurrentClub() club: ClubAccess,
    @Param('matchId', ParseIdPipe) matchId: string,
    @Body() dto: PutBallsDto,
  ): Promise<{ saved: number }> {
    return this.balls.put(user, club, matchId, dto.balls);
  }

  @Delete()
  @RequireClub(ClubPermission.MatchesScore, byMatch)
  @HttpCode(200)
  @ApiOperation({
    summary:
      'Undo: drop the end of an innings (inningsNo + fromSeq) or whole innings (fromInnings)',
  })
  trim(
    @CurrentClub() club: ClubAccess,
    @Param('matchId', ParseIdPipe) matchId: string,
    @Query() q: TrimBallsQuery,
  ): Promise<{ deleted: number }> {
    return this.balls.trim(club, matchId, q);
  }
}
