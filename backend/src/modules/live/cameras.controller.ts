import {
  Body,
  Controller,
  Delete,
  Get,
  HttpCode,
  Param,
  Patch,
  Post,
  Query,
} from '@nestjs/common';
import { ApiNoContentResponse, ApiOperation, ApiTags } from '@nestjs/swagger';
import {
  CurrentClub,
  CurrentUser,
  RequireClub,
} from '../access/access.decorators.js';
import type { AuthUser, ClubAccess } from '../access/auth-user.js';
import { ClubPermission } from '../access/permissions.js';
import type { BroadcastView } from './broadcast.view.js';
import { CameraDevicesService } from './camera-devices.service.js';
import {
  CamerasService,
  type DirectAnswer,
  type DroneAddress,
  type SelfAnswer,
} from './cameras.service.js';
import {
  CameraSelfDto,
  CreateCameraDto,
  DirectCameraDto,
  MatchCamerasQuery,
  UpdateCameraDto,
} from './dto/camera.dto.js';
import type { CameraDeviceView, CameraView } from './live.views.js';

const viaCamera = { param: 'cameraId', via: 'camera' };

/** Camera links in the scorer's app (owner, admin, scorer). */
@ApiTags('live: cameras')
@Controller()
export class CamerasController {
  constructor(
    private readonly cameras: CamerasService,
    private readonly devices: CameraDevicesService,
  ) {}

  @Get('clubs/:clubId/cameras')
  @RequireClub(ClubPermission.LiveManage)
  @ApiOperation({ summary: "A match's camera links, oldest first" })
  list(
    @CurrentClub() club: ClubAccess,
    @Query() q: MatchCamerasQuery,
  ): Promise<CameraView[]> {
    return this.cameras.listForMatch(club.clubId, q.matchId);
  }

  @Get('clubs/:clubId/cameras/active')
  @RequireClub(ClubPermission.LiveManage)
  @ApiOperation({
    summary:
      "The match's newest link that isn't stopped or ended, from the last day",
  })
  active(
    @CurrentClub() club: ClubAccess,
    @Query() q: MatchCamerasQuery,
  ): Promise<{ camera: CameraView | null }> {
    return this.cameras.active(club.clubId, q.matchId);
  }

  @Post('clubs/:clubId/cameras')
  @RequireClub(ClubPermission.LiveManage)
  @ApiOperation({ summary: 'Make a camera link for a match (Pro: Live)' })
  create(
    @CurrentUser() user: AuthUser,
    @CurrentClub() club: ClubAccess,
    @Body() dto: CreateCameraDto,
  ): Promise<CameraView> {
    return this.cameras.create(user, club.clubId, dto);
  }

  @Get('cameras/:cameraId')
  @RequireClub(ClubPermission.LiveManage, viaCamera)
  @ApiOperation({
    summary: 'A camera link as it is now (state, camera, relay ...)',
  })
  get(
    @CurrentClub() club: ClubAccess,
    @Param('cameraId') id: string,
  ): Promise<CameraView> {
    return this.cameras.get(club.clubId, id);
  }

  @Patch('cameras/:cameraId')
  @RequireClub(ClubPermission.LiveManage, viaCamera)
  @ApiOperation({
    summary:
      'Change a link: note, strip, background, drone, Go live, end time, stop',
  })
  update(
    @CurrentClub() club: ClubAccess,
    @Param('cameraId') id: string,
    @Body() dto: UpdateCameraDto,
  ): Promise<CameraView> {
    return this.cameras.update(club.clubId, id, dto);
  }

  @Delete('cameras/:cameraId')
  @RequireClub(ClubPermission.LiveManage, viaCamera)
  @HttpCode(204)
  @ApiOperation({ summary: 'Delete a camera link' })
  @ApiNoContentResponse()
  async remove(
    @CurrentClub() club: ClubAccess,
    @Param('cameraId') id: string,
  ): Promise<void> {
    await this.cameras.remove(club.clubId, id);
  }

  @Post('cameras/:cameraId/direct')
  @RequireClub(ClubPermission.LiveManage, viaCamera)
  @HttpCode(200)
  @ApiOperation({
    summary:
      "Send the strip as the link's director (one scorer's phone at a time)",
  })
  direct(
    @CurrentUser() user: AuthUser,
    @CurrentClub() club: ClubAccess,
    @Param('cameraId') id: string,
    @Body() dto: DirectCameraDto,
  ): Promise<DirectAnswer> {
    return this.cameras.direct(user, club.clubId, id, dto);
  }

  @Post('cameras/:cameraId/retry')
  @RequireClub(ClubPermission.LiveManage, viaCamera)
  @HttpCode(200)
  @ApiOperation({
    summary: 'Ask Facebook again, now, for every place that failed',
  })
  retry(
    @CurrentClub() club: ClubAccess,
    @Param('cameraId') id: string,
  ): Promise<{ retryAt: Date }> {
    return this.cameras.retry(club.clubId, id);
  }

  @Post('cameras/:cameraId/self')
  @RequireClub(ClubPermission.LiveManage, viaCamera)
  @HttpCode(200)
  @ApiOperation({
    summary: "This phone films the link: it gets the relay's RTMP address",
  })
  self(
    @CurrentUser() user: AuthUser,
    @CurrentClub() club: ClubAccess,
    @Param('cameraId') id: string,
    @Body() dto: CameraSelfDto,
  ): Promise<SelfAnswer> {
    return this.cameras.self(user, club.clubId, id, dto);
  }

  @Get('cameras/:cameraId/drone-address')
  @RequireClub(ClubPermission.LiveManage, viaCamera)
  @ApiOperation({
    summary:
      'Where the drone streams (address is null until the relay has one)',
  })
  droneAddress(
    @CurrentClub() club: ClubAccess,
    @Param('cameraId') id: string,
  ): Promise<{ address: DroneAddress | null }> {
    return this.cameras.droneAddress(club.clubId, id);
  }

  @Post('cameras/:cameraId/pair-code')
  @RequireClub(ClubPermission.LiveManage, viaCamera)
  @HttpCode(200)
  @ApiOperation({
    summary: 'A pairing code for the QR: works once, for 2 minutes',
  })
  pairCode(
    @CurrentClub() club: ClubAccess,
    @Param('cameraId') id: string,
  ): Promise<{ code: string; until: Date }> {
    return this.cameras.pairCode(club.clubId, id);
  }

  @Get('cameras/:cameraId/devices')
  @RequireClub(ClubPermission.LiveManage, viaCamera)
  @ApiOperation({ summary: "A secure link's known cameras, newest first (20)" })
  listDevices(
    @CurrentClub() club: ClubAccess,
    @Param('cameraId') id: string,
  ): Promise<CameraDeviceView[]> {
    return this.devices.list(club.clubId, id);
  }

  @Get('cameras/:cameraId/broadcast')
  @RequireClub(ClubPermission.LiveManage, viaCamera)
  @ApiOperation({
    summary: 'The live as its parts: broadcast, sources, studio and outputs',
  })
  broadcast(
    @CurrentClub() club: ClubAccess,
    @Param('cameraId') id: string,
  ): Promise<BroadcastView> {
    return this.cameras.broadcast(club.clubId, id);
  }
}
