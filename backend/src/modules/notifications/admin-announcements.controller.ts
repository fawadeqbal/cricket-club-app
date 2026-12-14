import {
  Body,
  Controller,
  Get,
  HttpCode,
  Param,
  Post,
  Query,
} from '@nestjs/common';
import { ApiOperation, ApiParam, ApiTags } from '@nestjs/swagger';
import { CurrentUser, RequirePlatform } from '../access/access.decorators.js';
import type { AuthUser } from '../access/auth-user.js';
import { PlatformPermission } from '../access/permissions.js';
import { AnnouncementsService } from './announcements.service.js';
import { ReachQuery, TestAnnouncementDto } from './dto/notifications.dto.js';

const ID = {
  name: 'announcementId',
  description: 'A saved announcement, or `new` for one not saved yet',
};

/**
 * The admin panel's announcement form: who it reaches and a test to yourself
 * (legacy admin_announcement_reach, admin_test_announcement). The rest of
 * announcements belongs to the platform area.
 */
@ApiTags('admin: announcements')
@Controller('admin/announcements/:announcementId')
export class AdminAnnouncementsController {
  constructor(private readonly announcements: AnnouncementsService) {}

  @Get('reach')
  @RequirePlatform(PlatformPermission.View)
  @ApiParam(ID)
  @ApiOperation({
    summary:
      'How many people it would reach (audience and ownersOnly from the form, else the saved ones)',
  })
  async reach(
    @Param('announcementId') id: string,
    @Query() q: ReachQuery,
  ): Promise<{ reach: number }> {
    return { reach: await this.announcements.reach(id, q) };
  }

  @Post('test')
  @RequirePlatform(PlatformPermission.AnnouncementsManage)
  @HttpCode(200)
  @ApiParam(ID)
  @ApiOperation({
    summary:
      'Send it to me only, marked [Test] (fields from the form, else the saved ones)',
  })
  async test(
    @CurrentUser() user: AuthUser,
    @Param('announcementId') id: string,
    @Body() dto: TestAnnouncementDto,
  ): Promise<{ sent: boolean }> {
    return { sent: await this.announcements.sendTest(user, id, dto) };
  }
}
