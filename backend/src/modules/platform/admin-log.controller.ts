import { Body, Controller, Get, Post, Query } from '@nestjs/common';
import { ApiOperation, ApiTags } from '@nestjs/swagger';
import type { Page } from '../../common/http/pagination.js';
import { PageQuery } from '../../common/http/pagination.js';
import { CurrentUser, RequirePlatform } from '../access/access.decorators.js';
import type { AuthUser } from '../access/auth-user.js';
import { PlatformPermission } from '../access/permissions.js';
import { type AdminActionView, AdminLogService } from './admin-log.service.js';
import { LogActionDto } from './dto/admin-log.dto.js';

/** The panel's Audit log: who did what. */
@ApiTags('admin: log')
@Controller('admin/log')
export class AdminLogController {
  constructor(private readonly log: AdminLogService) {}

  @Get()
  @RequirePlatform(PlatformPermission.View)
  @ApiOperation({ summary: 'What admins did, newest first' })
  list(@Query() q: PageQuery): Promise<Page<AdminActionView>> {
    return this.log.list(q);
  }

  @Post()
  @RequirePlatform(PlatformPermission.View)
  @ApiOperation({
    summary: 'Record something the signed-in admin did (legacy admin_log)',
  })
  record(
    @CurrentUser() user: AuthUser,
    @Body() dto: LogActionDto,
  ): Promise<AdminActionView> {
    return this.log.record(user, dto);
  }
}
