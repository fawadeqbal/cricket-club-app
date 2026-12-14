import { Controller, Get, Query } from '@nestjs/common';
import { ApiOperation, ApiTags } from '@nestjs/swagger';
import { RequirePlatform } from '../access/access.decorators.js';
import { PlatformPermission } from '../access/permissions.js';
import { DashboardService, type DashboardView } from './dashboard.service.js';
import { DashboardQuery } from './dto/dashboard.dto.js';

@ApiTags('admin: dashboard')
@Controller('admin/dashboard')
export class AdminDashboardController {
  constructor(private readonly dashboard: DashboardService) {}

  @Get()
  @RequirePlatform(PlatformPermission.View)
  @ApiOperation({
    summary:
      'The panel home: totals, this period against the one before, queues, the last 30 days (legacy admin_dashboard)',
  })
  get(@Query() q: DashboardQuery): Promise<DashboardView> {
    return this.dashboard.get(q.days);
  }
}
