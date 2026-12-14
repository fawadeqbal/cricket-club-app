import { Body, Controller, Get, Put } from '@nestjs/common';
import { ApiOperation, ApiTags } from '@nestjs/swagger';
import { Authenticated, CurrentUser } from '../access/access.decorators.js';
import type { AuthUser } from '../access/auth-user.js';
import { SavePrefsDto } from './dto/notifications.dto.js';
import { InboxService, type PrefsView } from './inbox.service.js';

/** What buzzes my phones (legacy: the notification_prefs table, own row only). */
@ApiTags('notifications')
@Controller('notification-prefs')
export class NotificationPrefsController {
  constructor(private readonly inbox: InboxService) {}

  @Get()
  @Authenticated()
  @ApiOperation({
    summary: 'My notification settings (the defaults until I save them)',
  })
  get(@CurrentUser() user: AuthUser): Promise<PrefsView> {
    return this.inbox.prefs(user);
  }

  @Put()
  @Authenticated()
  @ApiOperation({
    summary: 'Save my notification settings (fields left out keep their value)',
  })
  save(
    @CurrentUser() user: AuthUser,
    @Body() dto: SavePrefsDto,
  ): Promise<PrefsView> {
    return this.inbox.savePrefs(user, dto);
  }
}
