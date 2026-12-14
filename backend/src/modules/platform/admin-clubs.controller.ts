import {
  Body,
  Controller,
  Delete,
  Get,
  HttpCode,
  Param,
  ParseUUIDPipe,
  Patch,
  Put,
  Query,
} from '@nestjs/common';
import { ApiNoContentResponse, ApiOperation, ApiTags } from '@nestjs/swagger';
import type { Page } from '../../common/http/pagination.js';
import { PageQuery } from '../../common/http/pagination.js';
import { CurrentUser, RequirePlatform } from '../access/access.decorators.js';
import type { AuthUser } from '../access/auth-user.js';
import { PlatformPermission } from '../access/permissions.js';
import {
  type AdminClubDetail,
  AdminClubsService,
  type AdminClubView,
} from './admin-clubs.service.js';
import {
  DeleteClubQuery,
  SetClubNotesDto,
  SetClubStatusDto,
  AdminUpdateClubDto,
} from './dto/admin-clubs.dto.js';

/** Every club, as the panel's Clubs pages show them. Plans and trials are billing's. */
@ApiTags('admin: clubs')
@Controller('admin/clubs')
export class AdminClubsController {
  constructor(private readonly clubs: AdminClubsService) {}

  @Get()
  @RequirePlatform(PlatformPermission.View)
  @ApiOperation({
    summary: 'Every club with its numbers, newest first (legacy admin_clubs)',
  })
  list(@Query() q: PageQuery): Promise<Page<AdminClubView>> {
    return this.clubs.list(q);
  }

  @Get(':clubId')
  @RequirePlatform(PlatformPermission.View)
  @ApiOperation({
    summary:
      "One club's page: numbers, members, matches, payments, tournaments, billing, teams",
  })
  detail(
    @Param('clubId', ParseUUIDPipe) clubId: string,
  ): Promise<AdminClubDetail> {
    return this.clubs.detail(clubId);
  }

  @Patch(':clubId')
  @RequirePlatform(PlatformPermission.ClubsManage)
  @ApiOperation({ summary: "Change a club's name or city" })
  update(
    @Param('clubId', ParseUUIDPipe) clubId: string,
    @Body() dto: AdminUpdateClubDto,
  ): Promise<{ id: string; name: string; city: string }> {
    return this.clubs.update(clubId, dto);
  }

  @Put(':clubId/status')
  @RequirePlatform(PlatformPermission.ClubsManage)
  @ApiOperation({
    summary: 'Suspend a club or turn it back on (legacy admin_set_status)',
  })
  setStatus(
    @Param('clubId', ParseUUIDPipe) clubId: string,
    @Body() dto: SetClubStatusDto,
  ): Promise<{ id: string; status: string; suspendedReason: string | null }> {
    return this.clubs.setStatus(clubId, dto);
  }

  @Put(':clubId/notes')
  @RequirePlatform(PlatformPermission.View)
  @ApiOperation({
    summary: 'Notes about a club that only admins see (legacy admin_set_notes)',
  })
  setNotes(
    @Param('clubId', ParseUUIDPipe) clubId: string,
    @Body() dto: SetClubNotesDto,
  ): Promise<{ id: string; notes: string }> {
    return this.clubs.setNotes(clubId, dto);
  }

  @Delete(':clubId')
  @RequirePlatform(PlatformPermission.ClubsDelete)
  @HttpCode(204)
  @ApiOperation({
    summary:
      'Delete a club and everything in it; needs ?confirm=DELETE (legacy admin_delete_club)',
  })
  @ApiNoContentResponse()
  async remove(
    @CurrentUser() user: AuthUser,
    @Param('clubId', ParseUUIDPipe) clubId: string,
    @Query() q: DeleteClubQuery,
  ): Promise<void> {
    await this.clubs.delete(user, clubId, q.confirm);
  }
}
