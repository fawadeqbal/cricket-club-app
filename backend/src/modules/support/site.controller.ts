import {
  Body,
  Controller,
  Get,
  Headers,
  HttpCode,
  Post,
  Query,
} from '@nestjs/common';
import {
  ApiBody,
  ApiNoContentResponse,
  ApiOperation,
  ApiTags,
} from '@nestjs/swagger';
import { Throttle } from '@nestjs/throttler';
import type { IncomingHttpHeaders } from 'node:http';
import { Public, RequirePlatform } from '../access/access.decorators.js';
import { PlatformPermission } from '../access/permissions.js';
import {
  SiteReportQuery,
  SiteTrackDoc,
  SiteVisitsQuery,
} from './dto/site.dto.js';
import { SiteAnalyticsService } from './site-analytics.service.js';

const header = (h: IncomingHttpHeaders, ...names: string[]): string => {
  for (const n of names) {
    const v = h[n];
    if (v !== undefined) return Array.isArray(v) ? (v[0] ?? '') : v;
  }
  return '';
};

/** The marketing website's visit counter (no cookies, no sign-in). */
@ApiTags('site')
@Controller('public/site')
export class SiteController {
  constructor(private readonly site: SiteAnalyticsService) {}

  @Post('track')
  @Public()
  @HttpCode(204)
  @Throttle({ default: { limit: 120, ttl: 60_000 } })
  @ApiOperation({
    summary:
      'Count a page view, a Download / Google Play press or time on the site (site_track). Junk and bots are dropped.',
  })
  @ApiBody({ type: SiteTrackDoc })
  @ApiNoContentResponse()
  async track(
    @Body() body: Record<string, unknown>,
    @Headers() headers: IncomingHttpHeaders,
  ): Promise<void> {
    await this.site.track(body, {
      userAgent: header(headers, 'user-agent'),
      country: header(headers, 'cf-ipcountry', 'x-vercel-ip-country'),
      region: header(headers, 'cf-region', 'x-vercel-ip-country-region'),
      city: header(headers, 'cf-ipcity', 'x-vercel-ip-city'),
    });
  }
}

/** admin → Marketing site. */
@ApiTags('admin: marketing site')
@Controller('admin/site')
export class AdminSiteController {
  constructor(private readonly site: SiteAnalyticsService) {}

  @Get('report')
  @RequirePlatform(PlatformPermission.View)
  @ApiOperation({
    summary:
      'Visits, sources, pages, buttons, places, devices and who is on the site now (admin_site_report)',
  })
  report(@Query() q: SiteReportQuery) {
    return this.site.report(q);
  }

  @Get('visits')
  @RequirePlatform(PlatformPermission.View)
  @ApiOperation({
    summary:
      'One page of visits, newest first, with what each did (admin_site_visits)',
  })
  visits(@Query() q: SiteVisitsQuery) {
    return this.site.visits(q);
  }
}
