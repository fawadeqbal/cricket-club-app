import { Controller, Get, Query } from '@nestjs/common';
import { ApiOperation, ApiTags } from '@nestjs/swagger';
import type { Page } from '../../common/http/pagination.js';
import { PageQuery } from '../../common/http/pagination.js';
import { RequirePlatform } from '../access/access.decorators.js';
import { PlatformPermission } from '../access/permissions.js';
import { AdminUsersService, type AppUserView } from './admin-users.service.js';

/** Everyone with an account (the panel's Users page). Sessions are auth's. */
@ApiTags('admin: users')
@Controller('admin/users')
export class AdminUsersController {
  constructor(private readonly users: AdminUsersService) {}

  @Get()
  @RequirePlatform(PlatformPermission.View)
  @ApiOperation({
    summary:
      'Every account with its clubs, devices and sign-in methods, newest first (legacy admin_users)',
  })
  list(@Query() q: PageQuery): Promise<Page<AppUserView>> {
    return this.users.list(q);
  }
}
