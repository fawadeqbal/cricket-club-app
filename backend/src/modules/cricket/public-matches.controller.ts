import { Controller, Get, Param, Query } from '@nestjs/common';
import { ApiOperation, ApiTags } from '@nestjs/swagger';
import { Public } from '../access/access.decorators.js';
import type {
  PublicMatchView,
  PublicRecentItem,
  PublicWatchView,
} from './cricket.views.js';
import { PublicRecentQuery } from './dto/public.dto.js';
import { PublicMatchesService } from './public-matches.service.js';

/** The public match pages: no sign-in; public matches only, and only their card. */
@ApiTags('public')
@Controller('public')
export class PublicMatchesController {
  constructor(private readonly pub: PublicMatchesService) {}

  @Get('matches/:code')
  @Public()
  @ApiOperation({
    summary:
      'A match by its short code (first 8 hex digits of the id) or full id: state ok | private | missing, with the card when ok',
  })
  match(@Param('code') code: string): Promise<PublicMatchView> {
    return this.pub.match(code);
  }

  @Get('watch/:code')
  @Public()
  @ApiOperation({
    summary:
      "The studio's live picture of a public match (WHEP address), or nulls when nothing is sent",
  })
  watch(@Param('code') code: string): Promise<PublicWatchView> {
    return this.pub.watch(code);
  }

  @Get('recent')
  @Public()
  @ApiOperation({
    summary:
      'Public match (m) and tournament (t) cards changed since a time (link previews)',
  })
  recent(@Query() q: PublicRecentQuery): Promise<PublicRecentItem[]> {
    return this.pub.recent(q.since);
  }
}
