import { Body, Controller, Get, HttpCode, Post } from '@nestjs/common';
import { ApiOperation, ApiTags } from '@nestjs/swagger';
import { OptionalUser, Public } from '../access/access.decorators.js';
import type { AuthUser } from '../access/auth-user.js';
import {
  FollowingDto,
  FollowMatchDto,
  UnfollowMatchDto,
} from './dto/notifications.dto.js';
import { type FollowResult, LiveFollowService } from './live-follow.service.js';
import { VapidKeys } from './vapid-keys.service.js';

/**
 * Following a public match's live score, from the app (Firebase token) or a
 * web page (push subscription), no sign-in needed (legacy follow_match,
 * unfollow_match, match_following, web_push_key). Tokens travel in the body,
 * never in URLs (they end up in logs).
 */
@ApiTags('live follow')
@Controller('public')
export class LiveFollowsController {
  constructor(
    private readonly follows: LiveFollowService,
    private readonly vapid: VapidKeys,
  ) {}

  @Post('live-follows')
  @Public()
  @HttpCode(200)
  @ApiOperation({
    summary:
      'Follow a public match that has not ended (at most 10 per phone or browser; the oldest goes)',
  })
  follow(
    @Body() dto: FollowMatchDto,
    @OptionalUser() user: AuthUser | undefined,
  ): Promise<FollowResult> {
    return this.follows.follow(dto, user?.id ?? null);
  }

  @Post('live-follows/unfollow')
  @Public()
  @HttpCode(200)
  @ApiOperation({ summary: 'Stop following a match' })
  async unfollow(@Body() dto: UnfollowMatchDto): Promise<{ removed: number }> {
    return { removed: await this.follows.unfollow(dto.code, dto.token) };
  }

  @Post('live-follows/following')
  @Public()
  @HttpCode(200)
  @ApiOperation({
    summary:
      'The matches this phone or browser follows (short codes, newest first)',
  })
  async following(@Body() dto: FollowingDto): Promise<{ codes: string[] }> {
    return { codes: await this.follows.following(dto.token) };
  }

  @Get('web-push-key')
  @Public()
  @ApiOperation({
    summary: "The web push public key (VAPID) for the browser's subscription",
  })
  async webPushKey(): Promise<{ publicKey: string }> {
    return { publicKey: await this.vapid.publicKey() };
  }
}
