import { Body, Controller, Get, Put } from '@nestjs/common';
import { ApiOperation, ApiTags } from '@nestjs/swagger';
import { CurrentClub, RequireClub } from '../access/access.decorators.js';
import type { ClubAccess } from '../access/auth-user.js';
import { ClubPermission } from '../access/permissions.js';
import { ClubLiveService } from './club-live.service.js';
import { SaveClubLiveDto } from './dto/club-live.dto.js';
import type { ClubLiveView } from './live.views.js';

/** The club's live settings and its always-on camera link. */
@ApiTags('live: club live')
@Controller('clubs/:clubId/club-live')
export class ClubLiveController {
  constructor(private readonly clubLive: ClubLiveService) {}

  @Get()
  @RequireClub(ClubPermission.LiveManage)
  @ApiOperation({
    summary: "The club's live settings (clubLive is null until saved once)",
  })
  get(
    @CurrentClub() club: ClubAccess,
  ): Promise<{ clubLive: ClubLiveView | null }> {
    return this.clubLive.get(club.clubId);
  }

  @Put()
  @RequireClub(ClubPermission.LiveManage)
  @ApiOperation({
    summary: 'Save the given settings, adding them the first time (Pro: Live)',
  })
  save(
    @CurrentClub() club: ClubAccess,
    @Body() dto: SaveClubLiveDto,
  ): Promise<ClubLiveView> {
    return this.clubLive.save(club.clubId, dto);
  }
}
