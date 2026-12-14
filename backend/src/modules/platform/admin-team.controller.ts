import {
  Body,
  Controller,
  Delete,
  Get,
  HttpCode,
  Param,
  ParseUUIDPipe,
  Post,
} from '@nestjs/common';
import { ApiNoContentResponse, ApiOperation, ApiTags } from '@nestjs/swagger';
import { CurrentUser, RequirePlatform } from '../access/access.decorators.js';
import type { AuthUser } from '../access/auth-user.js';
import { PlatformPermission } from '../access/permissions.js';
import {
  type AdminMeView,
  AdminTeamService,
  type AdminView,
} from './admin-team.service.js';
import { AddAdminDto } from './dto/admin-team.dto.js';

/** The signed-in admin and the admin team (the panel's Admins page). */
@ApiTags('admin: team')
@Controller('admin')
export class AdminTeamController {
  constructor(private readonly team: AdminTeamService) {}

  @Get('me')
  @RequirePlatform(PlatformPermission.View)
  @ApiOperation({
    summary: "The signed-in admin's role and what it lets them do",
  })
  me(@CurrentUser() user: AuthUser): Promise<AdminMeView> {
    return this.team.me(user);
  }

  @Get('admins')
  @RequirePlatform(PlatformPermission.View)
  @ApiOperation({ summary: 'Everyone on the admin team (legacy admin_team)' })
  list(): Promise<AdminView[]> {
    return this.team.list();
  }

  @Post('admins')
  @RequirePlatform(PlatformPermission.AdminsManage)
  @ApiOperation({
    summary:
      'Add an admin by e-mail, or change their role (legacy admin_add_admin)',
  })
  add(
    @CurrentUser() user: AuthUser,
    @Body() dto: AddAdminDto,
  ): Promise<AdminView> {
    return this.team.add(user, dto);
  }

  @Delete('admins/:userId')
  @RequirePlatform(PlatformPermission.AdminsManage)
  @HttpCode(204)
  @ApiOperation({
    summary: 'Take someone off the admin team (legacy admin_remove_admin)',
  })
  @ApiNoContentResponse()
  async remove(
    @CurrentUser() user: AuthUser,
    @Param('userId', ParseUUIDPipe) userId: string,
  ): Promise<void> {
    await this.team.remove(user, userId);
  }
}
