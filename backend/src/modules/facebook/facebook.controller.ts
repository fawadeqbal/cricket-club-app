import {
  Body,
  Controller,
  Get,
  HttpCode,
  Param,
  ParseUUIDPipe,
  Post,
} from '@nestjs/common';
import {
  ApiNoContentResponse,
  ApiOkResponse,
  ApiOperation,
  ApiTags,
} from '@nestjs/swagger';
import {
  CurrentClub,
  CurrentUser,
  RequireClub,
} from '../access/access.decorators.js';
import type { AuthUser, ClubAccess } from '../access/auth-user.js';
import { ClubPermission } from '../access/permissions.js';
import {
  CheckLiveDto,
  ChooseConnectDto,
  FanActDto,
  PhoneLiveDto,
  PhoneModeDto,
  PhoneSeenDto,
  StartConnectDto,
  StreamUrlDto,
} from './dto/facebook.dto.js';
import {
  type ConnectChooseView,
  type ConnectOptionsView,
  type ConnectResultView,
  type ConnectStartView,
  FbConnect,
  type LiveAccountView,
} from './fb-connect.service.js';
import { type FanActResult, FbFans } from './fb-fans.service.js';
import {
  FbPhone,
  type PhoneLiveView,
  type PhoneModeView,
  type PhoneSeenView,
} from './fb-phone.service.js';

/** What the app calls: connecting Facebook, checks, phone lives, fans' comments. */
@ApiTags('facebook')
@Controller()
export class FacebookController {
  constructor(
    private readonly connect: FbConnect,
    private readonly phone: FbPhone,
    private readonly fans: FbFans,
  ) {}

  // ------------------------------------------------------- connecting

  @Post('clubs/:clubId/facebook/connect')
  @RequireClub(ClubPermission.LiveManage)
  @ApiOperation({
    summary:
      'Start connecting Facebook (owner or admin, Pro): a one-time code and the login links (legacy fb_connect_start)',
  })
  start(
    @CurrentClub() club: ClubAccess,
    @CurrentUser() user: AuthUser,
    @Body() dto: StartConnectDto,
  ): Promise<ConnectStartView> {
    return this.connect.start(club, user.id, dto.kind);
  }

  @Get('clubs/:clubId/facebook/connect/states/:state')
  @RequireClub(ClubPermission.LiveManage)
  @ApiOperation({
    summary:
      'What a login on another device came to: ok (with the choice), waiting or expired (legacy fb_connect_result)',
  })
  result(
    @CurrentClub() club: ClubAccess,
    @Param('state') state: string,
  ): Promise<ConnectResultView> {
    return this.connect.result(club, state);
  }

  @Get('clubs/:clubId/facebook/connect/choices/:choice')
  @RequireClub(ClubPermission.LiveManage)
  @ApiOperation({
    summary:
      'The profile and pages a login found, to pick from (legacy fb_connect_options)',
  })
  options(
    @CurrentClub() club: ClubAccess,
    @Param('choice') choice: string,
  ): Promise<ConnectOptionsView> {
    return this.connect.options(club, choice);
  }

  @Post('clubs/:clubId/facebook/connect/choices/:choice')
  @HttpCode(200)
  @RequireClub(ClubPermission.LiveManage)
  @ApiOperation({
    summary:
      'Use the picked profile and pages as stream destinations; the others stop being destinations (legacy fb_connect_choose)',
  })
  choose(
    @CurrentClub() club: ClubAccess,
    @Param('choice') choice: string,
    @Body() dto: ChooseConnectDto,
  ): Promise<ConnectChooseView> {
    return this.connect.choose(club, choice, dto.ids);
  }

  @Get('clubs/:clubId/facebook/accounts')
  @RequireClub(ClubPermission.LiveManage)
  @ApiOperation({
    summary:
      'The Facebook accounts and pages the club streams to (legacy live_accounts)',
  })
  accounts(@CurrentClub() club: ClubAccess): Promise<LiveAccountView[]> {
    return this.connect.liveAccounts(club.clubId);
  }

  // ------------------------------------------------------------ checks

  @Post('clubs/:clubId/facebook/check-lives')
  @HttpCode(200)
  @RequireClub(ClubPermission.LiveManage)
  @ApiOperation({
    summary:
      "Check up to 6 of the club's pages not checked in 12 hours (legacy fb_check_lives)",
  })
  async checkLives(
    @CurrentClub() club: ClubAccess,
  ): Promise<{ checked: number }> {
    return { checked: await this.connect.checkLives(club.clubId) };
  }

  @Post('facebook/destinations/:destinationId/check')
  @HttpCode(200)
  @RequireClub(ClubPermission.LiveManage, {
    param: 'destinationId',
    via: 'destination',
  })
  @ApiOperation({
    summary:
      'Whether a page or profile may go live: {ok, reason, n, at, cap, message} (legacy fb_check_live)',
  })
  check(
    @Param('destinationId', ParseUUIDPipe) destinationId: string,
    @Body() dto: CheckLiveDto,
  ): Promise<unknown> {
    return this.connect.checkLive(destinationId, dto.force ?? false);
  }

  // ------------------------------------------------------- phone lives

  @Post('facebook/destinations/:destinationId/stream-url')
  @HttpCode(200)
  @RequireClub(ClubPermission.LiveManage, {
    param: 'destinationId',
    via: 'destination',
  })
  @ApiOperation({
    summary:
      "A new live video's stream address for a phone (older apps; legacy fb_stream_url)",
  })
  async streamUrl(
    @Param('destinationId', ParseUUIDPipe) destinationId: string,
    @Body() dto: StreamUrlDto,
  ): Promise<{ url: string }> {
    return {
      url: await this.phone.streamUrl(
        destinationId,
        dto.title,
        dto.description,
      ),
    };
  }

  @Post('facebook/destinations/:destinationId/phone-lives')
  @HttpCode(200)
  @RequireClub(ClubPermission.LiveManage, {
    param: 'destinationId',
    via: 'destination',
  })
  @ApiOperation({
    summary:
      "The phone's live video for a match: resumed while Facebook takes it, else new (older apps; legacy fb_phone_live)",
  })
  phoneLive(
    @Param('destinationId', ParseUUIDPipe) destinationId: string,
    @Body() dto: PhoneLiveDto,
    @CurrentUser() user: AuthUser,
  ): Promise<PhoneLiveView> {
    return this.phone.phoneLive(
      destinationId,
      dto.matchId,
      dto.title,
      dto.description,
      user.id,
    );
  }

  @Post('clubs/:clubId/facebook/phone-lives/:liveId/seen')
  @HttpCode(200)
  @RequireClub(ClubPermission.LiveManage)
  @ApiOperation({
    summary:
      'The app still wants this phone live (legacy fb_phone_seen): what the relay does for it',
  })
  seen(
    @CurrentClub() club: ClubAccess,
    @Param('liveId') liveId: string,
    @Body() dto: PhoneSeenDto,
  ): Promise<PhoneSeenView> {
    return this.phone.seen(club.clubId, liveId, dto.away, dto.overlay);
  }

  @Post('clubs/:clubId/facebook/phone-lives/:liveId/mode')
  @HttpCode(200)
  @RequireClub(ClubPermission.LiveManage)
  @ApiOperation({
    summary:
      "auto (the phone's camera) or score (the score screen from the relay) (legacy fb_phone_mode)",
  })
  mode(
    @CurrentClub() club: ClubAccess,
    @Param('liveId') liveId: string,
    @Body() dto: PhoneModeDto,
  ): Promise<PhoneModeView> {
    return this.phone.mode(club.clubId, liveId, dto.mode, dto.overlay);
  }

  @Post('clubs/:clubId/facebook/phone-lives/:liveId/end')
  @HttpCode(204)
  @RequireClub(ClubPermission.LiveManage)
  @ApiNoContentResponse({ description: 'Ended (or already gone)' })
  @ApiOperation({ summary: 'End a phone live now (legacy fb_phone_end)' })
  async end(
    @CurrentClub() club: ClubAccess,
    @Param('liveId') liveId: string,
  ): Promise<void> {
    await this.phone.end(club.clubId, liveId);
  }

  // --------------------------------------------------- fans' comments

  @Post('cameras/:cameraId/facebook/fan-actions')
  @HttpCode(200)
  @RequireClub(ClubPermission.LiveManage, { param: 'cameraId', via: 'camera' })
  @ApiOkResponse({ description: '{ok: true, id} or {ok: false, error}' })
  @ApiOperation({
    summary:
      "Like, hide, answer or post a comment as the club on the camera's Facebook live (legacy fan_act)",
  })
  fanAct(
    @Param('cameraId', ParseUUIDPipe) cameraId: string,
    @Body() dto: FanActDto,
  ): Promise<FanActResult> {
    return this.fans.act(cameraId, dto.action, dto.comment, dto.message);
  }

  @Get('cameras/:cameraId/facebook/live-url')
  @RequireClub(ClubPermission.LiveManage, { param: 'cameraId', via: 'camera' })
  @ApiOperation({
    summary: "The camera's live video on Facebook (legacy fan_live_url)",
  })
  async liveUrl(
    @Param('cameraId', ParseUUIDPipe) cameraId: string,
  ): Promise<{ url: string | null }> {
    return { url: await this.fans.liveUrl(cameraId) };
  }
}
