import {
  Body,
  Controller,
  Delete,
  Get,
  HttpCode,
  Param,
  Patch,
  Put,
} from '@nestjs/common';
import { ApiNoContentResponse, ApiOperation, ApiTags } from '@nestjs/swagger';
import {
  CurrentClub,
  CurrentUser,
  RequireClub,
} from '../access/access.decorators.js';
import type { AuthUser, ClubAccess } from '../access/auth-user.js';
import { ClubPermission } from '../access/permissions.js';
import { DestinationsService } from './destinations.service.js';
import {
  SaveDestinationDto,
  UpdateDestinationDto,
} from './dto/destination.dto.js';
import { PgUuidPipe } from './dto/validation.js';
import type { DestinationView } from './live.views.js';

const viaDestination = { param: 'destinationId', via: 'destination' };

/** Saved stream destinations (stream keys: owner, admin and scorers only). */
@ApiTags('live: destinations')
@Controller()
export class DestinationsController {
  constructor(private readonly destinations: DestinationsService) {}

  @Get('clubs/:clubId/destinations')
  @RequireClub(ClubPermission.LiveManage)
  @ApiOperation({ summary: "The club's saved destinations, oldest first" })
  list(@CurrentClub() club: ClubAccess): Promise<DestinationView[]> {
    return this.destinations.list(club.clubId);
  }

  @Put('clubs/:clubId/destinations/:destinationId')
  @RequireClub(ClubPermission.LiveManage)
  @ApiOperation({
    summary:
      "Add a destination with the app's id, or replace its fields (Pro: Live)",
  })
  save(
    @CurrentUser() user: AuthUser,
    @CurrentClub() club: ClubAccess,
    @Param('destinationId', PgUuidPipe) id: string,
    @Body() dto: SaveDestinationDto,
  ): Promise<DestinationView> {
    return this.destinations.save(user, club.clubId, id, dto);
  }

  @Patch('destinations/:destinationId')
  @RequireClub(ClubPermission.LiveManage, viaDestination)
  @ApiOperation({ summary: "Change some of a destination's fields" })
  update(
    @CurrentClub() club: ClubAccess,
    @Param('destinationId') id: string,
    @Body() dto: UpdateDestinationDto,
  ): Promise<DestinationView> {
    return this.destinations.update(club.clubId, id, dto);
  }

  @Delete('destinations/:destinationId')
  @RequireClub(ClubPermission.LiveManage, viaDestination)
  @HttpCode(204)
  @ApiOperation({
    summary:
      'Delete a destination (links and settings using it lose it; Facebook forgets the page)',
  })
  @ApiNoContentResponse()
  async remove(
    @CurrentClub() club: ClubAccess,
    @Param('destinationId') id: string,
  ): Promise<void> {
    await this.destinations.remove(club.clubId, id);
  }
}
