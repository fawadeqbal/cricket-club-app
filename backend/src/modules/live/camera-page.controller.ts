import { Body, Controller, Get, HttpCode, Post } from '@nestjs/common';
import { ApiOperation, ApiTags } from '@nestjs/swagger';
import { Throttle } from '@nestjs/throttler';
import { Public } from '../access/access.decorators.js';
import {
  type ClubReportAnswer,
  CameraPageService,
  type JoinAnswer,
  type PairAnswer,
  type ReportAnswer,
} from './camera-page.service.js';
import {
  CameraJoinDto,
  CameraPairDto,
  CameraReportDto,
  ClubCameraReportDto,
} from './dto/camera-page.dto.js';

/**
 * The public camera page (/cam/#<token>). No sign-in: the camera token in
 * the link (and, on secure links, an allowed device key) is the permission.
 * Tokens travel in the body, never in the URL (access logs).
 */
@ApiTags('public: camera page')
@Controller('public/cameras')
export class CameraPageController {
  constructor(private readonly page: CameraPageService) {}

  @Post('join')
  @Public()
  @HttpCode(200)
  @Throttle({ default: { limit: 60, ttl: 60_000 } })
  @ApiOperation({
    summary:
      'Open a camera link: what the page needs to start (never the stream key)',
  })
  join(@Body() dto: CameraJoinDto): Promise<JoinAnswer> {
    return this.page.join(dto);
  }

  @Post('pair')
  @Public()
  @HttpCode(200)
  @Throttle({ default: { limit: 30, ttl: 60_000 } })
  @ApiOperation({ summary: "Pair with the scorer's QR code: allowed at once" })
  pair(@Body() dto: CameraPairDto): Promise<PairAnswer> {
    return this.page.pair(dto);
  }

  @Post('report')
  @Public()
  @HttpCode(200)
  @Throttle({ default: { limit: 240, ttl: 60_000 } })
  @ApiOperation({
    summary: 'How the stream is going; the strip comes back when it changed',
  })
  report(@Body() dto: CameraReportDto): Promise<ReportAnswer> {
    return this.page.report(dto);
  }

  @Get('studio')
  @Public()
  @Throttle({ default: { limit: 120, ttl: 60_000 } })
  @ApiOperation({
    summary:
      "Whether the relay's studio draws the strip (the page sends a clean picture)",
  })
  studio(): Promise<{ studio: boolean; website: boolean }> {
    return this.page.studio();
  }

  @Post('club-report')
  @Public()
  @HttpCode(200)
  @Throttle({ default: { limit: 120, ttl: 60_000 } })
  @ApiOperation({
    summary:
      "The club's always-on camera checks in and gets the match link to join",
  })
  clubReport(@Body() dto: ClubCameraReportDto): Promise<ClubReportAnswer> {
    return this.page.clubReport(dto);
  }
}
