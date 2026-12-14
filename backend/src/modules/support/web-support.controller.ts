import {
  Body,
  Controller,
  Header,
  Headers,
  HttpCode,
  Post,
  StreamableFile,
  UploadedFile,
} from '@nestjs/common';
import { ApiOperation, ApiTags } from '@nestjs/swagger';
import { Throttle } from '@nestjs/throttler';
import {
  ReqMeta,
  type RequestMeta,
} from '../../common/decorators/request-meta.decorator.js';
import { Public } from '../access/access.decorators.js';
import {
  WebAttachDto,
  WebFileDto,
  WebOpenDto,
  WebReplyDto,
  WebTokenDto,
  WebUploadDto,
} from './dto/tickets.dto.js';
import { SupportFileUpload, fileAnswer } from './support.upload.js';
import type { UploadedFile as Upload } from './ticket-files.service.js';
import { TicketsService } from './tickets.service.js';

/**
 * The website's Contact us form and the ticket page behind its private link.
 * The link token always travels in the body, never in the address, so it
 * stays out of server logs (as the legacy page kept it in the #hash).
 */
@ApiTags('support: website')
@Controller('public/support')
export class WebSupportController {
  constructor(private readonly tickets: TicketsService) {}

  @Post('tickets')
  @Public()
  @Throttle({ default: { limit: 10, ttl: 60_000 } })
  @ApiOperation({
    summary:
      'Open a ticket from the Contact us form; answers the private link token, shown once (support_web_open)',
  })
  open(
    @Body() dto: WebOpenDto,
    @ReqMeta() meta: RequestMeta,
    @Headers('user-agent') userAgent: string | undefined,
  ) {
    return this.tickets.webOpen(dto, {
      ip: meta.ip,
      userAgent: userAgent ?? '',
    });
  }

  @Post('tickets/view')
  @Public()
  @HttpCode(200)
  @Throttle({ default: { limit: 60, ttl: 60_000 } })
  @ApiOperation({
    summary:
      "The link's ticket with its messages, without the email and phone (support_web_ticket)",
  })
  view(@Body() dto: WebTokenDto) {
    return this.tickets.webView(dto.token);
  }

  @Post('tickets/replies')
  @Public()
  @Throttle({ default: { limit: 30, ttl: 60_000 } })
  @ApiOperation({
    summary:
      'Write again; reopens a ticket waiting on the visitor or resolved (support_web_reply)',
  })
  reply(@Body() dto: WebReplyDto) {
    return this.tickets.webReply(dto);
  }

  @Post('tickets/attach')
  @Public()
  @HttpCode(200)
  @Throttle({ default: { limit: 30, ttl: 60_000 } })
  @ApiOperation({
    summary:
      "Add uploaded files to the visitor's message, within 30 minutes of sending it (support_web_attach)",
  })
  attach(@Body() dto: WebAttachDto) {
    return this.tickets.webAttach(dto.token, dto.messageId, dto.files);
  }

  @Post('tickets/close')
  @Public()
  @HttpCode(200)
  @Throttle({ default: { limit: 30, ttl: 60_000 } })
  @ApiOperation({ summary: 'Close the ticket (support_web_close)' })
  close(@Body() dto: WebTokenDto) {
    return this.tickets.webClose(dto.token);
  }

  @Post('files')
  @Public()
  @Throttle({ default: { limit: 30, ttl: 60_000 } })
  @SupportFileUpload({ token: "The ticket's link token" })
  @ApiOperation({
    summary:
      "Upload a file into the link's ticket folder (not when closed); then list it in a reply or attach it",
  })
  upload(@Body() dto: WebUploadDto, @UploadedFile() file: Upload | undefined) {
    return this.tickets.webUpload(dto.token, file);
  }

  @Post('files/download')
  @Public()
  @HttpCode(200)
  @Throttle({ default: { limit: 120, ttl: 60_000 } })
  @Header('Cache-Control', 'private, no-store')
  @ApiOperation({ summary: "A file of the link's ticket" })
  async file(@Body() dto: WebFileDto): Promise<StreamableFile> {
    return fileAnswer(await this.tickets.webReadFile(dto.token, dto.path));
  }
}
