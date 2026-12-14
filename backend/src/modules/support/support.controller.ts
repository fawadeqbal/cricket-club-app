import {
  Body,
  Controller,
  Get,
  Header,
  HttpCode,
  Param,
  ParseUUIDPipe,
  Post,
  StreamableFile,
  UploadedFile,
} from '@nestjs/common';
import { ApiOperation, ApiTags } from '@nestjs/swagger';
import { Authenticated, CurrentUser } from '../access/access.decorators.js';
import type { AuthUser } from '../access/auth-user.js';
import { AttachDto, OpenTicketDto, ReplyDto } from './dto/tickets.dto.js';
import { SupportFileUpload, fileAnswer, joinPath } from './support.upload.js';
import type { UploadedFile as Upload } from './ticket-files.service.js';
import { TicketsService } from './tickets.service.js';

/** Help and support in the app: the signed-in person's own tickets. */
@ApiTags('support')
@Controller('support')
export class SupportController {
  constructor(private readonly tickets: TicketsService) {}

  @Get('tickets')
  @Authenticated()
  @ApiOperation({
    summary: 'My tickets, latest activity first (support_my_tickets)',
  })
  mine(@CurrentUser() user: AuthUser) {
    return this.tickets.mine(user);
  }

  @Post('tickets')
  @Authenticated()
  @ApiOperation({
    summary:
      'Open a ticket with its first message (support_open). Add files to that message afterwards.',
  })
  open(@CurrentUser() user: AuthUser, @Body() dto: OpenTicketDto) {
    return this.tickets.open(user, dto);
  }

  @Get('tickets/:ticketId')
  @Authenticated()
  @ApiOperation({
    summary:
      'One of my tickets with its messages; reading it clears its unread count (support_ticket)',
  })
  view(
    @CurrentUser() user: AuthUser,
    @Param('ticketId', ParseUUIDPipe) ticketId: string,
  ) {
    return this.tickets.view(user, ticketId);
  }

  @Post('tickets/:ticketId/replies')
  @Authenticated()
  @ApiOperation({
    summary:
      'Write again; reopens a ticket waiting on me or resolved (support_reply). Answers the ticket.',
  })
  reply(
    @CurrentUser() user: AuthUser,
    @Param('ticketId', ParseUUIDPipe) ticketId: string,
    @Body() dto: ReplyDto,
  ) {
    return this.tickets.reply(user, ticketId, dto);
  }

  @Post('tickets/:ticketId/messages/:messageId/files')
  @Authenticated()
  @HttpCode(200)
  @ApiOperation({
    summary:
      'Add uploaded files to my message, within 30 minutes of sending it (support_attach)',
  })
  attach(
    @CurrentUser() user: AuthUser,
    @Param('ticketId', ParseUUIDPipe) ticketId: string,
    @Param('messageId', ParseUUIDPipe) messageId: string,
    @Body() dto: AttachDto,
  ) {
    return this.tickets.attach(user, ticketId, messageId, dto.files);
  }

  @Post('tickets/:ticketId/close')
  @Authenticated()
  @HttpCode(200)
  @ApiOperation({ summary: 'Close my ticket (support_close)' })
  close(
    @CurrentUser() user: AuthUser,
    @Param('ticketId', ParseUUIDPipe) ticketId: string,
  ) {
    return this.tickets.close(user, ticketId);
  }

  @Post('tickets/:ticketId/files')
  @Authenticated()
  @SupportFileUpload()
  @ApiOperation({
    summary:
      "Upload a file into my ticket's folder (not when closed); then list it in a reply or add it to a message",
  })
  upload(
    @CurrentUser() user: AuthUser,
    @Param('ticketId', ParseUUIDPipe) ticketId: string,
    @UploadedFile() file: Upload | undefined,
  ) {
    return this.tickets.upload(user, ticketId, file);
  }

  @Get('files/*path')
  @Authenticated()
  @Header('Cache-Control', 'private, max-age=300')
  @ApiOperation({
    summary: 'A file of one of my tickets (t/<fileKey>/<name>)',
  })
  async file(
    @CurrentUser() user: AuthUser,
    @Param('path') path: string | string[],
  ): Promise<StreamableFile> {
    return fileAnswer(await this.tickets.readFile(user, joinPath(path)));
  }
}
