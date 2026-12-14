import {
  Body,
  Controller,
  Delete,
  Get,
  HttpCode,
  Param,
  Put,
} from '@nestjs/common';
import {
  ApiNoContentResponse,
  ApiOperation,
  ApiTags,
} from '@nestjs/swagger';
import {
  CurrentClub,
  CurrentUser,
  RequireClub,
} from '../access/access.decorators.js';
import type { AuthUser, ClubAccess } from '../access/auth-user.js';
import { ClubPermission } from '../access/permissions.js';
import { AvailabilityService } from './availability.service.js';
import { ParseIdPipe } from './cricket.util.js';
import type { AvailabilityView } from './cricket.views.js';
import { PutAvailabilityDto } from './dto/availability.dto.js';

const byMatch = { param: 'matchId', via: 'match' };

@ApiTags('matches')
@Controller('matches/:matchId/availability')
export class AvailabilityController {
  constructor(private readonly availability: AvailabilityService) {}

  @Get()
  @RequireClub(ClubPermission.View, byMatch)
  @ApiOperation({ summary: "Members' answers: can they play this match?" })
  list(
    @CurrentClub() club: ClubAccess,
    @Param('matchId', ParseIdPipe) matchId: string,
  ): Promise<AvailabilityView[]> {
    return this.availability.list(club, matchId);
  }

  // Every member answers for themselves; answering for others needs
  // AvailabilityManage (owner, admin), checked in the service.
  @Put()
  @RequireClub(ClubPermission.View, byMatch)
  @HttpCode(200)
  @ApiOperation({
    summary:
      'Answer yes / no / maybe (for yourself; owners and admins for any member)',
  })
  put(
    @CurrentUser() user: AuthUser,
    @CurrentClub() club: ClubAccess,
    @Param('matchId', ParseIdPipe) matchId: string,
    @Body() dto: PutAvailabilityDto,
  ): Promise<AvailabilityView[]> {
    return this.availability.put(user, club, matchId, dto.answers);
  }

  @Delete(':memberId')
  @RequireClub(ClubPermission.View, byMatch)
  @HttpCode(204)
  @ApiOperation({ summary: 'Take an answer back' })
  @ApiNoContentResponse()
  async remove(
    @CurrentUser() user: AuthUser,
    @CurrentClub() club: ClubAccess,
    @Param('matchId', ParseIdPipe) matchId: string,
    @Param('memberId', ParseIdPipe) memberId: string,
  ): Promise<void> {
    await this.availability.remove(user, club, matchId, memberId);
  }
}
