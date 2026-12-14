import { Body, Controller, Get, HttpCode, Post } from '@nestjs/common';
import { ApiOperation, ApiTags } from '@nestjs/swagger';
import { Authenticated, CurrentUser } from '../access/access.decorators.js';
import type { AuthUser } from '../access/auth-user.js';
import { PushTokenDto, RegisterPushTokenDto } from './dto/notifications.dto.js';
import { InboxService, type PushTokenView } from './inbox.service.js';

/** My phones' Firebase tokens (legacy register_push_token, unregister_push_token). */
@ApiTags('notifications')
@Controller('push-tokens')
export class PushTokensController {
  constructor(private readonly inbox: InboxService) {}

  @Get()
  @Authenticated()
  @ApiOperation({ summary: 'My registered phones' })
  list(@CurrentUser() user: AuthUser): Promise<PushTokenView[]> {
    return this.inbox.tokens(user);
  }

  @Post()
  @Authenticated()
  @HttpCode(200)
  @ApiOperation({
    summary:
      "Register this phone's token after sign-in (it moves to whoever signed in last on the phone)",
  })
  register(
    @CurrentUser() user: AuthUser,
    @Body() dto: RegisterPushTokenDto,
  ): Promise<PushTokenView> {
    return this.inbox.registerToken(user, dto.token, dto.device);
  }

  @Post('unregister')
  @Authenticated()
  @HttpCode(200)
  @ApiOperation({
    summary: "Before sign-out: this phone stops getting this person's alerts",
  })
  async unregister(
    @CurrentUser() user: AuthUser,
    @Body() dto: PushTokenDto,
  ): Promise<{ removed: boolean }> {
    return { removed: await this.inbox.unregisterToken(user, dto.token) };
  }
}
