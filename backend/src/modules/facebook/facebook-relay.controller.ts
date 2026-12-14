import {
  Body,
  Controller,
  Get,
  HttpCode,
  Param,
  ParseIntPipe,
  Post,
} from '@nestjs/common';
import { ApiOperation, ApiTags } from '@nestjs/swagger';
import { ServiceOnly } from '../access/access.decorators.js';
import {
  AccountsClaimDto,
  AccountsDoneDto,
  CameraTokenDto,
  RelayReportDto,
  StandInReportDto,
  StudioCommentsDto,
} from './dto/facebook.dto.js';
import { type ClaimedJob, FbAccounts } from './fb-accounts.service.js';
import { FbFans } from './fb-fans.service.js';
import { FbPhone } from './fb-phone.service.js';
import { FbRelay, type RelayTarget } from './fb-relay.service.js';
import { camelKeys } from './fb-text.js';

/**
 * What the camera relay calls (x-relay-secret): where to send a camera's
 * stream, what it is doing, fans and comments for its studio, stand-ins for
 * phone lives, and the accounts service's Graph queue.
 */
@ApiTags('relay')
@Controller('relay')
export class FacebookRelayController {
  constructor(
    private readonly relay: FbRelay,
    private readonly fans: FbFans,
    private readonly phone: FbPhone,
    private readonly accounts: FbAccounts,
  ) {}

  @Post('facebook/target')
  @HttpCode(200)
  @ServiceOnly()
  @ApiOperation({
    summary: "The camera's main stream address, or null (legacy relay_target)",
  })
  async target(@Body() dto: CameraTokenDto): Promise<{ url: string | null }> {
    return { url: await this.relay.target(dto.token) };
  }

  @Post('facebook/targets')
  @HttpCode(200)
  @ServiceOnly()
  @ApiOperation({
    summary:
      "Every place's stream address, [{dest, url, main}], the main one first (legacy relay_targets)",
  })
  targets(@Body() dto: CameraTokenDto): Promise<RelayTarget[]> {
    return this.relay.targets(dto.token);
  }

  @Post('facebook/report')
  @HttpCode(204)
  @ServiceOnly()
  @ApiOperation({
    summary:
      'What the relay is doing for a camera: sending, retrying or idle (legacy relay_report)',
  })
  async report(@Body() dto: RelayReportDto): Promise<void> {
    await this.relay.report(dto.token, dto.state, dto.note);
  }

  @Post('facebook/comments')
  @HttpCode(204)
  @ServiceOnly()
  @ApiOperation({
    summary:
      'Comments as Facebook streams them to the studio (legacy studio_comments)',
  })
  async comments(@Body() dto: StudioCommentsDto): Promise<void> {
    await this.fans.studioComments(dto.token, dto.items);
  }

  @Post('facebook/fans')
  @HttpCode(200)
  @ServiceOnly()
  @ApiOperation({
    summary:
      "The camera's viewers, reactions and comments, read again when due (legacy studio_fans)",
  })
  async studioFans(@Body() dto: CameraTokenDto): Promise<{ fans: unknown }> {
    return { fans: camelKeys(await this.fans.studioFans(dto.token)) };
  }

  @Post('facebook/comment-source')
  @HttpCode(200)
  @ServiceOnly()
  @ApiOperation({
    summary:
      'The live video to follow comments on and the token to read them with, pages only (legacy studio_comment_source)',
  })
  async commentSource(
    @Body() dto: CameraTokenDto,
  ): Promise<{ source: { liveId: string; accessToken: string } | null }> {
    return { source: await this.fans.commentSource(dto.token) };
  }

  @Get('facebook/stand-ins')
  @ServiceOnly()
  @ApiOperation({
    summary:
      'Phone lives the relay sends the score screen to now (legacy studio_stand_ins)',
  })
  standIns(): Promise<
    { id: string; url: string | null; overlay: unknown; mode: string }[]
  > {
    return this.phone.standIns();
  }

  @Post('facebook/stand-ins/:liveId/report')
  @HttpCode(204)
  @ServiceOnly()
  @ApiOperation({
    summary:
      'What the relay is doing for a phone live (legacy studio_stand_in_report)',
  })
  async standInReport(
    @Param('liveId') liveId: string,
    @Body() dto: StandInReportDto,
  ): Promise<void> {
    await this.phone.standInReport(liveId, dto.state, dto.note);
  }

  @Post('accounts/claim')
  @HttpCode(200)
  @ServiceOnly()
  @ApiOperation({
    summary:
      'Queued Graph calls for the accounts service, each with its token (legacy accounts_claim)',
  })
  claim(
    @Body() dto: AccountsClaimDto,
  ): Promise<{ graph: string; jobs: ClaimedJob[] }> {
    return this.accounts.claim(dto.max);
  }

  @Post('accounts/jobs/:id/done')
  @HttpCode(204)
  @ServiceOnly()
  @ApiOperation({
    summary:
      "Facebook's answer to one queued call, and its usage headers (legacy accounts_done)",
  })
  async done(
    @Param('id', ParseIntPipe) id: number,
    @Body() dto: AccountsDoneDto,
  ): Promise<void> {
    await this.accounts.done(id, dto.status, dto.body, dto.usage);
  }
}
