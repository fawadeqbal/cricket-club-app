import { Controller, Get, HttpCode, Param, Post } from '@nestjs/common';
import { ApiOperation, ApiTags } from '@nestjs/swagger';
import { CurrentUser, RequirePlatform } from '../access/access.decorators.js';
import type { AuthUser } from '../access/auth-user.js';
import { PlatformPermission } from '../access/permissions.js';
import { AdminStreamsService } from './admin-streams.service.js';
import { PgUuidPipe } from './dto/validation.js';
import type { AdminStreamView } from './live.views.js';

/** The admin panel's Streams page. */
@ApiTags('admin: streams')
@Controller('admin/streams')
export class AdminStreamsController {
  constructor(private readonly streams: AdminStreamsService) {}

  @Get()
  @RequirePlatform(PlatformPermission.View)
  @ApiOperation({
    summary: "Every club's camera links: on air first, newest first (300)",
  })
  list(): Promise<AdminStreamView[]> {
    return this.streams.list();
  }

  @Post(':cameraId/stop')
  @RequirePlatform(PlatformPermission.StreamsManage)
  @HttpCode(200)
  @ApiOperation({ summary: 'Ask the camera to stop streaming (logged)' })
  stop(
    @CurrentUser() user: AuthUser,
    @Param('cameraId', PgUuidPipe) id: string,
  ): Promise<AdminStreamView> {
    return this.streams.stop(user, id);
  }
}
