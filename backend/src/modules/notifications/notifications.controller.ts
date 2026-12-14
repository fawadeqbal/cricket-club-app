import {
  Body,
  Controller,
  Delete,
  Get,
  HttpCode,
  Param,
  ParseUUIDPipe,
  Post,
  Query,
} from '@nestjs/common';
import { ApiNoContentResponse, ApiOperation, ApiTags } from '@nestjs/swagger';
import { PageQuery, type Page } from '../../common/http/pagination.js';
import { Authenticated, CurrentUser } from '../access/access.decorators.js';
import type { AuthUser } from '../access/auth-user.js';
import { MarkReadDto, MarkUnreadDto } from './dto/notifications.dto.js';
import { InboxService, type NotificationView } from './inbox.service.js';

/** The inbox behind the bell (legacy: the notifications table and mark_notifications_read). */
@ApiTags('notifications')
@Controller('notifications')
export class NotificationsController {
  constructor(private readonly inbox: InboxService) {}

  @Get()
  @Authenticated()
  @ApiOperation({
    summary:
      'My notifications, newest first. Live: realtime room user:<myId>, event notification.created',
  })
  list(
    @CurrentUser() user: AuthUser,
    @Query() q: PageQuery,
  ): Promise<Page<NotificationView>> {
    return this.inbox.list(user, q.limit, q.cursor);
  }

  @Get('unread-count')
  @Authenticated()
  @ApiOperation({ summary: 'How many are unread (the bell badge)' })
  async unreadCount(
    @CurrentUser() user: AuthUser,
  ): Promise<{ unread: number }> {
    return { unread: await this.inbox.unreadCount(user) };
  }

  @Post('read')
  @Authenticated()
  @HttpCode(200)
  @ApiOperation({
    summary: 'Mark these read, or all of them without ids',
  })
  async markRead(
    @CurrentUser() user: AuthUser,
    @Body() dto: MarkReadDto,
  ): Promise<{ marked: number }> {
    return { marked: await this.inbox.markRead(user, dto.ids ?? null) };
  }

  @Post('unread')
  @Authenticated()
  @HttpCode(200)
  @ApiOperation({ summary: 'Mark these unread again' })
  async markUnread(
    @CurrentUser() user: AuthUser,
    @Body() dto: MarkUnreadDto,
  ): Promise<{ marked: number }> {
    return { marked: await this.inbox.markUnread(user, dto.ids) };
  }

  @Delete(':notificationId')
  @Authenticated()
  @HttpCode(204)
  @ApiOperation({ summary: 'Delete one of my notifications' })
  @ApiNoContentResponse()
  async remove(
    @CurrentUser() user: AuthUser,
    @Param('notificationId', ParseUUIDPipe) id: string,
  ): Promise<void> {
    await this.inbox.remove(user, id);
  }
}
