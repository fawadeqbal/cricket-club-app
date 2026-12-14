import { Controller, Get, Param, Req, Res } from '@nestjs/common';
import { ApiExcludeEndpoint, ApiOperation, ApiTags } from '@nestjs/swagger';
import type { Request, Response } from 'express';
import { Public } from '../access/access.decorators.js';
import { FbFans } from './fb-fans.service.js';
import { FbOAuth } from './fb-oauth.service.js';
import { camelKeys } from './fb-text.js';

/** Calls without a sign-in: the camera page's fans (by camera token) and Facebook's OAuth redirect. */
@ApiTags('facebook')
@Controller()
export class FacebookPublicController {
  constructor(
    private readonly fans: FbFans,
    private readonly oauth: FbOAuth,
  ) {}

  @Get('public/facebook/cameras/:token/fans')
  @Public()
  @ApiOperation({
    summary:
      "The camera page's fans on Facebook (viewers, reactions, comments, poll), by camera token (legacy camera_fans)",
  })
  async cameraFans(@Param('token') token: string): Promise<{ fans: unknown }> {
    return { fans: camelKeys(await this.fans.cameraFans(token)) };
  }

  /**
   * Facebook Login's redirect (legacy fb-oauth Edge Function): HTML pages and
   * redirects, never JSON. The one-time state code is the check.
   */
  @Get('facebook/oauth')
  @Public()
  @ApiExcludeEndpoint()
  async callback(@Req() req: Request, @Res() res: Response): Promise<void> {
    const query = new URL(req.originalUrl, 'http://localhost').searchParams;
    const reply = await this.oauth.handle(query);
    res.setHeader('Cache-Control', 'no-store');
    if (reply.kind === 'redirect') {
      res.redirect(302, reply.location);
      return;
    }
    res.status(reply.status).type('html').send(reply.html);
  }
}
