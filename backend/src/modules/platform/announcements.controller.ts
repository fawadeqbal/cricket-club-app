import {
  Body,
  Controller,
  Delete,
  Get,
  HttpCode,
  Param,
  ParseUUIDPipe,
  Patch,
  Post,
} from '@nestjs/common';
import { ApiNoContentResponse, ApiOperation, ApiTags } from '@nestjs/swagger';
import { RequirePlatform } from '../access/access.decorators.js';
import { PlatformPermission } from '../access/permissions.js';
import {
  type AnnouncementView,
  AnnouncementsService,
} from './announcements.service.js';
import {
  CreateAnnouncementDto,
  UpdateAnnouncementDto,
} from './dto/announcements.dto.js';

/** News and offers sent to clubs (the panel's Announcements page). */
@ApiTags('admin: announcements')
@Controller('admin/announcements')
export class AnnouncementsController {
  constructor(private readonly announcements: AnnouncementsService) {}

  @Get()
  @RequirePlatform(PlatformPermission.View)
  @ApiOperation({ summary: 'Every announcement, newest first' })
  list(): Promise<AnnouncementView[]> {
    return this.announcements.list();
  }

  @Post()
  @RequirePlatform(PlatformPermission.AnnouncementsManage)
  @ApiOperation({
    summary: 'Write an announcement; published ones are sent to clubs',
  })
  create(@Body() dto: CreateAnnouncementDto): Promise<AnnouncementView> {
    return this.announcements.create(dto);
  }

  @Patch(':announcementId')
  @RequirePlatform(PlatformPermission.AnnouncementsManage)
  @ApiOperation({
    summary: 'Edit, publish or unpublish an announcement',
  })
  update(
    @Param('announcementId', ParseUUIDPipe) id: string,
    @Body() dto: UpdateAnnouncementDto,
  ): Promise<AnnouncementView> {
    return this.announcements.update(id, dto);
  }

  @Delete(':announcementId')
  @RequirePlatform(PlatformPermission.AnnouncementsManage)
  @HttpCode(204)
  @ApiOperation({ summary: 'Delete an announcement' })
  @ApiNoContentResponse()
  async remove(
    @Param('announcementId', ParseUUIDPipe) id: string,
  ): Promise<void> {
    await this.announcements.remove(id);
  }
}
