import { Body, Controller, Get, Patch } from '@nestjs/common';
import { ApiOperation, ApiTags } from '@nestjs/swagger';
import {
  CurrentUser,
  Public,
  RequirePlatform,
} from '../access/access.decorators.js';
import type { AuthUser } from '../access/auth-user.js';
import { PlatformPermission } from '../access/permissions.js';
import { UpdateSettingsDto } from './dto/settings.dto.js';
import {
  type AdminSettingsView,
  type AppSettingsView,
  type SiteConfigView,
  SettingsService,
} from './settings.service.js';

/** App settings: the panel's Settings page, what the app reads, the website's config. */
@ApiTags('settings')
@Controller()
export class SettingsController {
  constructor(private readonly settings: SettingsService) {}

  @Get('admin/settings')
  @RequirePlatform(PlatformPermission.View)
  @ApiOperation({ summary: 'The app settings as the panel edits them' })
  forAdmin(): Promise<AdminSettingsView> {
    return this.settings.forAdmin();
  }

  @Patch('admin/settings')
  @RequirePlatform(PlatformPermission.SettingsManage)
  @ApiOperation({
    summary:
      'Change download links, payment accounts or invite rewards (platform owners only)',
  })
  update(
    @CurrentUser() user: AuthUser,
    @Body() dto: UpdateSettingsDto,
  ): Promise<AdminSettingsView> {
    return this.settings.update(user, dto);
  }

  @Get('settings')
  @Public()
  @ApiOperation({
    summary:
      'The app settings anyone may read: payment accounts, download links, invite rewards',
  })
  forApp(): Promise<AppSettingsView> {
    return this.settings.forApp();
  }

  @Get('public/site-config')
  @Public()
  @ApiOperation({
    summary:
      'Download details and the plan catalogue for the website (legacy public_site_config)',
  })
  siteConfig(): Promise<SiteConfigView> {
    return this.settings.siteConfig();
  }
}
