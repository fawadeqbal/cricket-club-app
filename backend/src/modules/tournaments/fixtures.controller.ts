import {
  Body,
  Controller,
  Delete,
  Get,
  HttpCode,
  Param,
  Patch,
} from '@nestjs/common';
import { ApiNoContentResponse, ApiOperation, ApiTags } from '@nestjs/swagger';
import {
  CurrentClub,
  OptionalUser,
  Public,
  RequireClub,
} from '../access/access.decorators.js';
import type { AuthUser, ClubAccess } from '../access/auth-user.js';
import { ClubPermission, PlatformPermission } from '../access/permissions.js';
import { UpdateFixtureDto } from './dto/fixture.dto.js';
import type { FixtureView } from './tournament.views.js';
import { TournamentsService } from './tournaments.service.js';

const viaFixture = { param: 'fixtureId', via: 'fixture' };

/** A fixture: the owner, admins and scorers write it (legacy "organisers write fixtures"). */
@ApiTags('tournaments')
@Controller('fixtures')
export class FixturesController {
  constructor(private readonly tournaments: TournamentsService) {}

  @Get(':fixtureId')
  @Public()
  @ApiOperation({ summary: 'A fixture (of a public tournament, or your club)' })
  get(
    @OptionalUser() user: AuthUser | undefined,
    @Param('fixtureId') fixtureId: string,
  ): Promise<FixtureView> {
    return this.tournaments.fixture(user, fixtureId);
  }

  @Patch(':fixtureId')
  @RequireClub(
    ClubPermission.FixturesManage,
    viaFixture,
    PlatformPermission.ClubsManage,
  )
  @ApiOperation({
    summary:
      'Change a fixture: date, ground, teams, result, the match played for it',
  })
  update(
    @CurrentClub() club: ClubAccess,
    @Param('fixtureId') fixtureId: string,
    @Body() dto: UpdateFixtureDto,
  ): Promise<FixtureView> {
    return this.tournaments.updateFixture(club, fixtureId, dto);
  }

  @Delete(':fixtureId')
  @RequireClub(
    ClubPermission.FixturesManage,
    viaFixture,
    PlatformPermission.ClubsManage,
  )
  @HttpCode(204)
  @ApiOperation({ summary: 'Delete a fixture (its match stays, unlinked)' })
  @ApiNoContentResponse()
  async remove(
    @CurrentClub() club: ClubAccess,
    @Param('fixtureId') fixtureId: string,
  ): Promise<void> {
    await this.tournaments.removeFixture(club, fixtureId);
  }
}
