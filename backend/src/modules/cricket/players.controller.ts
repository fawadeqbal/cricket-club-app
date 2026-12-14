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
import type { AdminPlayerView, PlayerView } from './cricket.views.js';
import {
  AdminPlayersQuery,
  PlayerFieldsDto,
  UpsertPlayersDto,
} from './dto/players.dto.js';
import { PlayersService } from './players.service.js';

const byPlayer = { param: 'playerId', via: 'player' };

@ApiTags('players')
@Controller()
export class PlayersController {
  constructor(private readonly players: PlayersService) {}

  @Get('clubs/:clubId/players')
  @RequireClub(ClubPermission.View, {}, PlatformPermission.View)
  @ApiOperation({
    summary: "The club's squad players, in the order they were made",
  })
  list(
    @CurrentClub() club: ClubAccess,
    @Query() q: PageQuery,
  ): Promise<Page<PlayerView>> {
    return this.players.list(inClub(club).clubId, q);
  }

  @Post('clubs/:clubId/players')
  @RequireClub(
    ClubPermission.SquadManage,
    {},
    PlatformPermission.ClubsManage,
  )
  @ApiOperation({ summary: 'Add a player (needs a name)' })
  create(
    @CurrentClub() club: ClubAccess,
    @Body() dto: PlayerFieldsDto,
  ): Promise<PlayerView> {
    return this.players.create(inClub(club).clubId, dto);
  }

  @Put('clubs/:clubId/players')
  @RequireClub(
    ClubPermission.SquadManage,
    {},
    PlatformPermission.ClubsManage,
  )
  @ApiOperation({
    summary:
      'Save several players with the ids made on the phone: creates them, or updates the fields sent',
  })
  upsertMany(
    @CurrentClub() club: ClubAccess,
    @Body() dto: UpsertPlayersDto,
  ): Promise<PlayerView[]> {
    return this.players.upsertMany(inClub(club).clubId, dto.players);
  }

  @Get('players')
  @RequirePlatform(PlatformPermission.View)
  @ApiOperation({
    summary:
      "Admin panel: every club's players (merged ones left out), newest first",
  })
  adminList(@Query() q: AdminPlayersQuery): Promise<Page<AdminPlayerView>> {
    return this.players.adminList(q);
  }

  @Get('players/:playerId')
  @RequireClub(ClubPermission.View, byPlayer, PlatformPermission.View)
  @ApiOperation({ summary: 'One player' })
  get(
    @CurrentClub() club: ClubAccess,
    @Param('playerId', ParseIdPipe) playerId: string,
  ): Promise<PlayerView> {
    return this.players.get(club.clubId, playerId);
  }

  @Patch('players/:playerId')
  @RequireClub(
    ClubPermission.SquadManage,
    byPlayer,
    PlatformPermission.ClubsManage,
  )
  @ApiOperation({ summary: 'Change the fields sent' })
  update(
    @CurrentClub() club: ClubAccess,
    @Param('playerId', ParseIdPipe) playerId: string,
    @Body() dto: PlayerFieldsDto,
  ): Promise<PlayerView> {
    return this.players.update(club.clubId, playerId, dto);
  }

  @Delete('players/:playerId')
  @RequireClub(
    ClubPermission.SquadDelete,
    byPlayer,
    PlatformPermission.ClubsManage,
  )
  @HttpCode(204)
  @ApiOperation({ summary: 'Delete a player' })
  @ApiNoContentResponse()
  async remove(
    @CurrentClub() club: ClubAccess,
    @Param('playerId', ParseIdPipe) playerId: string,
  ): Promise<void> {
    await this.players.remove(club.clubId, playerId);
  }
}
