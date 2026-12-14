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
import {
  ApiNoContentResponse,
  ApiOkResponse,
  ApiOperation,
  ApiTags,
} from '@nestjs/swagger';
import { Throttle } from '@nestjs/throttler';
import {
  ReqMeta,
  type RequestMeta,
} from '../../common/decorators/request-meta.decorator.js';
import {
  Authenticated,
  CurrentUser,
  Public,
} from '../access/access.decorators.js';
import type { AuthUser } from '../access/auth-user.js';
import { AuthService } from './auth.service.js';
import {
  EndSessionQuery,
  HistoryQuery,
  ExchangeSupabaseDto,
  PasswordSignInDto,
  RefreshDto,
  RequestCodeDto,
  TokenPairDto,
  TouchSessionDto,
  VerifyCodeDto,
} from './dto/auth.dto.js';
import { toDeviceInfo } from './dto/device.dto.js';
import { IpPlaceService } from './ip-place.service.js';
import { SessionService } from './session.service.js';

@ApiTags('auth')
@Controller('auth')
export class AuthController {
  constructor(
    private readonly auth: AuthService,
    private readonly sessions: SessionService,
    private readonly places: IpPlaceService,
  ) {}

  @Post('otp')
  @Public()
  @HttpCode(202)
  @Throttle({ default: { limit: 5, ttl: 60_000 } })
  @ApiOperation({ summary: 'Email a six-digit sign-in code' })
  async requestCode(
    @Body() dto: RequestCodeDto,
    @ReqMeta() meta: RequestMeta,
  ): Promise<{ sent: true }> {
    await this.auth.requestCode(dto, meta);
    return { sent: true };
  }

  @Post('otp/verify')
  @Public()
  @HttpCode(200)
  @Throttle({ default: { limit: 10, ttl: 60_000 } })
  @ApiOperation({
    summary:
      'Sign in with the emailed code (makes the account on first sign-in)',
  })
  @ApiOkResponse({ type: TokenPairDto })
  verifyCode(
    @Body() dto: VerifyCodeDto,
    @ReqMeta() meta: RequestMeta,
  ): Promise<TokenPairDto> {
    return this.auth.verifyCode(dto, meta);
  }

  @Post('password')
  @Public()
  @HttpCode(200)
  @Throttle({ default: { limit: 10, ttl: 60_000 } })
  @ApiOperation({ summary: 'Sign in with email and password' })
  @ApiOkResponse({ type: TokenPairDto })
  passwordSignIn(
    @Body() dto: PasswordSignInDto,
    @ReqMeta() meta: RequestMeta,
  ): Promise<TokenPairDto> {
    return this.auth.passwordSignIn(dto, meta);
  }

  @Post('exchange-supabase')
  @Public()
  @HttpCode(200)
  @Throttle({ default: { limit: 10, ttl: 60_000 } })
  @ApiOperation({
    summary:
      'Moving from Supabase: swap the Supabase sign-in for one here (same account)',
  })
  @ApiOkResponse({ type: TokenPairDto })
  exchangeSupabase(
    @Body() dto: ExchangeSupabaseDto,
    @ReqMeta() meta: RequestMeta,
  ): Promise<TokenPairDto> {
    return this.auth.exchangeSupabase(dto, meta);
  }

  @Post('refresh')
  @Public()
  @HttpCode(200)
  @Throttle({ default: { limit: 30, ttl: 60_000 } })
  @ApiOperation({
    summary:
      'Swap the refresh token for a new pair (each refresh token works once)',
  })
  @ApiOkResponse({ type: TokenPairDto })
  refresh(
    @Body() dto: RefreshDto,
    @ReqMeta() meta: RequestMeta,
  ): Promise<TokenPairDto> {
    return this.auth.refresh(dto.refreshToken, meta);
  }

  @Post('sign-out')
  @Authenticated()
  @HttpCode(204)
  @ApiOperation({ summary: 'Sign this device out' })
  @ApiNoContentResponse()
  async signOut(
    @CurrentUser() user: AuthUser,
    @ReqMeta() meta: RequestMeta,
  ): Promise<void> {
    await this.sessions.signOut(user, meta.ip);
  }

  @Get('sessions')
  @Authenticated()
  @ApiOperation({ summary: 'Signed-in devices, this one first' })
  listSessions(@CurrentUser() user: AuthUser) {
    return this.sessions.listMine(user);
  }

  @Post('sessions/touch')
  @Authenticated()
  @HttpCode(200)
  @ApiOperation({
    summary:
      'Check in (on open, on resume, every minute): updates the device, returns new-device alerts',
  })
  touch(
    @CurrentUser() user: AuthUser,
    @Body() dto: TouchSessionDto,
    @ReqMeta() meta: RequestMeta,
  ) {
    return this.sessions.touch(user, toDeviceInfo(dto.device), meta.ip);
  }

  @Post('sessions/end-others')
  @Authenticated()
  @HttpCode(200)
  @ApiOperation({ summary: 'Sign out every other device' })
  async endOthers(@CurrentUser() user: AuthUser): Promise<{ ended: number }> {
    return { ended: await this.sessions.endOthers(user) };
  }

  @Delete('sessions/:sessionId')
  @Authenticated()
  @HttpCode(200)
  @ApiOperation({
    summary: 'Sign out another device ("This wasn\'t me" with reason=not_me)',
  })
  async endSession(
    @CurrentUser() user: AuthUser,
    @Param('sessionId', ParseUUIDPipe) sessionId: string,
    @Query() q: EndSessionQuery,
  ): Promise<{ ended: boolean }> {
    return { ended: await this.sessions.endMine(user, sessionId, q.reason) };
  }

  @Post('sessions/:sessionId/confirm')
  @Authenticated()
  @HttpCode(204)
  @ApiOperation({ summary: '"Yes, it was me" for a new-device alert' })
  async confirm(
    @CurrentUser() user: AuthUser,
    @Param('sessionId', ParseUUIDPipe) sessionId: string,
  ): Promise<void> {
    await this.sessions.confirm(user, sessionId);
  }

  @Get('history')
  @Authenticated()
  @ApiOperation({
    summary: 'Sign-ins, sign-outs, codes sent and wrong codes (90 days)',
  })
  history(@CurrentUser() user: AuthUser, @Query() q: HistoryQuery) {
    return this.sessions.history(user, q.limit);
  }

  @Get('ip-place')
  @Public()
  @Throttle({ default: { limit: 20, ttl: 60_000 } })
  @ApiOperation({
    summary: "The town of the caller's own IP (shown on the sign-in screen)",
  })
  async ipPlace(@ReqMeta() meta: RequestMeta) {
    const place = await this.places.place(meta.ip);
    return { ip: meta.ip, ...place };
  }
}
