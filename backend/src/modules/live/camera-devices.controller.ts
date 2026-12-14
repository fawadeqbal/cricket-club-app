import { Body, Controller, HttpCode, Param, Post } from '@nestjs/common';
import { ApiOperation, ApiTags } from '@nestjs/swagger';
import {
  CurrentClub,
  CurrentUser,
  RequireClub,
} from '../access/access.decorators.js';
import type { AuthUser, ClubAccess } from '../access/auth-user.js';
import { ClubPermission } from '../access/permissions.js';
import { CameraDevicesService } from './camera-devices.service.js';
import { DecideDeviceDto } from './dto/camera.dto.js';
import type { CameraDeviceView } from './live.views.js';

const viaDevice = { param: 'deviceId', via: 'cameraDevice' };

/** Allow, deny or remove a camera device (owner, admin, scorer). */
@ApiTags('live: cameras')
@Controller('camera-devices/:deviceId')
export class CameraDevicesController {
  constructor(private readonly devices: CameraDevicesService) {}

  @Post('decide')
  @RequireClub(ClubPermission.LiveManage, viaDevice)
  @HttpCode(200)
  @ApiOperation({
    summary:
      'Allow or deny a waiting device (ok: false, reason taken, when another may film)',
  })
  decide(
    @CurrentUser() user: AuthUser,
    @CurrentClub() club: ClubAccess,
    @Param('deviceId') id: string,
    @Body() dto: DecideDeviceDto,
  ): Promise<{ ok: true } | { ok: false; reason: 'taken' }> {
    return this.devices.decide(user, club.clubId, id, dto.allow);
  }

  @Post('remove')
  @RequireClub(ClubPermission.LiveManage, viaDevice)
  @HttpCode(200)
  @ApiOperation({ summary: "End a device's pass: it stops filming at once" })
  remove(
    @CurrentUser() user: AuthUser,
    @CurrentClub() club: ClubAccess,
    @Param('deviceId') id: string,
  ): Promise<CameraDeviceView> {
    return this.devices.remove(user, club.clubId, id);
  }
}
