import {
  Body,
  Controller,
  Delete,
  Get,
  HttpCode,
  Param,
  Post,
  Put,
} from '@nestjs/common';
import { ApiOperation, ApiTags } from '@nestjs/swagger';
import { Errors } from '../../common/errors/app.exception.js';
import { CurrentUser, RequirePlatform } from '../access/access.decorators.js';
import type { AuthUser } from '../access/auth-user.js';
import { PlatformPermission } from '../access/permissions.js';
import {
  SaveEmailDto,
  SaveFacebookDto,
  SavePushDto,
  TestEmailDto,
} from './dto/integrations.dto.js';
import type { CheckResult } from './integration-checks.js';
import {
  INTEGRATION_KINDS,
  type IntegrationKind,
} from './integrations.repository.js';
import {
  type IntegrationsView,
  IntegrationsService,
} from './integrations.service.js';

/** The admin panel's Integrations page (platform owners only). Keys are never sent back. */
@ApiTags('integrations')
@Controller('admin/integrations')
export class IntegrationsController {
  constructor(private readonly integrations: IntegrationsService) {}

  @Get()
  @RequirePlatform(PlatformPermission.IntegrationsManage)
  @ApiOperation({
    summary:
      'Email, push and Facebook: where their keys come from, without the secrets',
  })
  view(): IntegrationsView {
    return this.integrations.view();
  }

  @Put('email')
  @RequirePlatform(PlatformPermission.IntegrationsManage)
  @ApiOperation({
    summary: 'The SMTP server for sign-in codes and other email',
  })
  saveEmail(
    @CurrentUser() user: AuthUser,
    @Body() dto: SaveEmailDto,
  ): Promise<IntegrationsView> {
    return this.integrations.saveEmail(user, dto);
  }

  @Put('push')
  @RequirePlatform(PlatformPermission.IntegrationsManage)
  @ApiOperation({
    summary: 'The Firebase service account for push notifications',
  })
  savePush(
    @CurrentUser() user: AuthUser,
    @Body() dto: SavePushDto,
  ): Promise<IntegrationsView> {
    return this.integrations.savePush(user, dto);
  }

  @Put('facebook')
  @RequirePlatform(PlatformPermission.IntegrationsManage)
  @ApiOperation({ summary: "The Meta app's id and secret" })
  saveFacebook(
    @CurrentUser() user: AuthUser,
    @Body() dto: SaveFacebookDto,
  ): Promise<IntegrationsView> {
    return this.integrations.saveFacebook(user, dto);
  }

  @Delete(':kind')
  @RequirePlatform(PlatformPermission.IntegrationsManage)
  @ApiOperation({
    summary: "Forget this page's keys: the server's settings apply again",
  })
  clear(
    @CurrentUser() user: AuthUser,
    @Param('kind') kind: string,
  ): Promise<IntegrationsView> {
    if (!INTEGRATION_KINDS.includes(kind as IntegrationKind))
      throw Errors.notFound('No such integration');
    return this.integrations.clear(user, kind as IntegrationKind);
  }

  @Post('email/test')
  @HttpCode(200)
  @RequirePlatform(PlatformPermission.IntegrationsManage)
  @ApiOperation({ summary: 'Send a test email (to you, unless `to` is given)' })
  testEmail(
    @CurrentUser() user: AuthUser,
    @Body() dto: TestEmailDto,
  ): Promise<CheckResult> {
    return this.integrations.testEmail(user, dto);
  }

  @Post('push/test')
  @HttpCode(200)
  @RequirePlatform(PlatformPermission.IntegrationsManage)
  @ApiOperation({
    summary: 'Sign in to Google with the push key (sends nothing)',
  })
  testPush(): Promise<CheckResult> {
    return this.integrations.testPush();
  }

  @Post('facebook/test')
  @HttpCode(200)
  @RequirePlatform(PlatformPermission.IntegrationsManage)
  @ApiOperation({ summary: "Ask Facebook for the app's token" })
  testFacebook(): Promise<CheckResult> {
    return this.integrations.testFacebook();
  }
}
