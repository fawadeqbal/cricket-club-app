import { Body, Controller, Get, HttpCode, Post } from '@nestjs/common';
import { ApiNoContentResponse, ApiOperation, ApiTags } from '@nestjs/swagger';
import { SkipThrottle } from '@nestjs/throttler';
import { ServiceOnly } from '../access/access.decorators.js';
import {
  DroneCheckDto,
  RelayCheckDto,
  StudioReportDto,
  StudioTokenDto,
} from './dto/relay.dto.js';
import { RelayService, type StudioFeed } from './relay.service.js';

/**
 * The camera relay's worker and studio, with the shared secret in
 * x-relay-secret. Not rate limited: the studio polls every link each second.
 */
@ApiTags('relay')
@SkipThrottle()
@Controller('relay')
export class RelayController {
  constructor(private readonly relay: RelayService) {}

  @Post('check')
  @ServiceOnly()
  @HttpCode(200)
  @ApiOperation({ summary: 'May this camera page publish video now?' })
  check(@Body() dto: RelayCheckDto): Promise<{ allowed: boolean }> {
    return this.relay.check(dto);
  }

  @Post('drones/check')
  @ServiceOnly()
  @HttpCode(200)
  @ApiOperation({ summary: 'May this drone key stream now?' })
  droneCheck(@Body() dto: DroneCheckDto): Promise<{ allowed: boolean }> {
    return this.relay.droneCheck(dto);
  }

  @Get('studio/links')
  @ServiceOnly()
  @ApiOperation({
    summary: 'The links that should be on air now (notes the studio heartbeat)',
  })
  studioLinks(): Promise<{ tokens: string[] }> {
    return this.relay.studioLinks();
  }

  @Post('studio/feed')
  @ServiceOnly()
  @HttpCode(200)
  @ApiOperation({ summary: 'Everything the studio draws for a link' })
  studioFeed(@Body() dto: StudioTokenDto): Promise<StudioFeed> {
    return this.relay.studioFeed(dto);
  }

  @Post('studio/report')
  @ServiceOnly()
  @HttpCode(204)
  @ApiOperation({ summary: "What the studio shows, for the scorer's phone" })
  @ApiNoContentResponse()
  async studioReport(@Body() dto: StudioReportDto): Promise<void> {
    await this.relay.studioReport(dto);
  }
}
