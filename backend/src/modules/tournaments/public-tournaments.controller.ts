import { Controller, Get, Param } from '@nestjs/common';
import { ApiOperation, ApiTags } from '@nestjs/swagger';
import { Public } from '../access/access.decorators.js';
import type { PublicTournamentView } from './tournament.views.js';
import { TournamentsService } from './tournaments.service.js';

/** The public tournament page (/t/<code>), for anyone with the link. */
@ApiTags('public')
@Controller('public/tournaments')
export class PublicTournamentsController {
  constructor(private readonly tournaments: TournamentsService) {}

  @Get(':code')
  @Public()
  @ApiOperation({
    summary:
      "A tournament's public page by its short code or id: state ok (card and public matches), private (club name) or missing",
  })
  page(@Param('code') code: string): Promise<PublicTournamentView> {
    return this.tournaments.publicPage(code);
  }
}
