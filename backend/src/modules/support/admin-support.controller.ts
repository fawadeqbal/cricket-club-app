import {
  Body,
  Controller,
  Get,
  Header,
  Param,
  ParseUUIDPipe,
  Patch,
  Post,
  Query,
  StreamableFile,
  UploadedFile,
} from '@nestjs/common';
import { ApiOperation, ApiTags } from '@nestjs/swagger';
import { CurrentUser, RequirePlatform } from '../access/access.decorators.js';
import type { AuthUser } from '../access/auth-user.js';
import { PlatformPermission } from '../access/permissions.js';
import {
  AdminReplyDto,
  AdminSetDto,
  AdminTicketsQuery,
} from './dto/tickets.dto.js';
import { SupportFileUpload, fileAnswer, joinPath } from './support.upload.js';
import type { UploadedFile as Upload } from './ticket-files.service.js';
import { TicketsService } from './tickets.service.js';

/** The admin panel's Help and support: every ticket, answered by support. */
@ApiTags('admin: support')
@Controller('admin/support')
export class AdminSupportController {
  constructor(private readonly tickets: TicketsService) {}

  @Get('tickets')
  @RequirePlatform(PlatformPermission.SupportManage)
  @ApiOperation({
    summary:
      'Every ticket, latest activity first, with counts and a preview (admin_support_tickets)',
  })
  list(@Query() q: AdminTicketsQuery) {
    return this.tickets.adminList(q);
  }

  @Get('summary')
  @RequirePlatform(PlatformPermission.SupportManage)
  @ApiOperation({
    summary:
      "Tickets to answer: open, or an unread reply on one that isn't closed (the sidebar badge)",
  })
  summary() {
    return this.tickets.adminSummary();
  }

  @Get('tickets/:ticketId')
  @RequirePlatform(PlatformPermission.SupportManage)
  @ApiOperation({
    summary:
      'A ticket with its whole conversation; opening it marks it read (admin_support_thread)',
  })
  view(@Param('ticketId', ParseUUIDPipe) ticketId: string) {
    return this.tickets.adminView(ticketId);
  }

  @Post('tickets/:ticketId/replies')
  @RequirePlatform(PlatformPermission.SupportManage)
  @ApiOperation({
    summary:
      'Answer; open and in-progress tickets move to waiting on the person unless a status is given (admin_support_reply)',
  })
  reply(
    @CurrentUser() admin: AuthUser,
    @Param('ticketId', ParseUUIDPipe) ticketId: string,
    @Body() dto: AdminReplyDto,
  ) {
    return this.tickets.adminReply(admin, ticketId, dto);
  }

  @Patch('tickets/:ticketId')
  @RequirePlatform(PlatformPermission.SupportManage)
  @ApiOperation({
    summary: "Change a ticket's status or priority (admin_support_set)",
  })
  set(
    @CurrentUser() admin: AuthUser,
    @Param('ticketId', ParseUUIDPipe) ticketId: string,
    @Body() dto: AdminSetDto,
  ) {
    return this.tickets.adminSet(admin, ticketId, dto);
  }

  @Post('tickets/:ticketId/files')
  @RequirePlatform(PlatformPermission.SupportManage)
  @SupportFileUpload()
  @ApiOperation({
    summary:
      "Upload a file into the ticket's folder (not when closed); then list it in a reply",
  })
  upload(
    @Param('ticketId', ParseUUIDPipe) ticketId: string,
    @UploadedFile() file: Upload | undefined,
  ) {
    return this.tickets.adminUpload(ticketId, file);
  }

  @Get('files/*path')
  @RequirePlatform(PlatformPermission.SupportManage)
  @Header('Cache-Control', 'private, max-age=300')
  @ApiOperation({ summary: "Any ticket's file (t/<fileKey>/<name>)" })
  async file(@Param('path') path: string | string[]): Promise<StreamableFile> {
    return fileAnswer(await this.tickets.adminReadFile(joinPath(path)));
  }
}
