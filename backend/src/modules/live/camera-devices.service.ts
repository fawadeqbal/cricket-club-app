import { Injectable } from '@nestjs/common';
import { Errors } from '../../common/errors/app.exception.js';
import { InjectDb } from '../../database/database.module.js';
import type { Db } from '../../database/database.types.js';
import type { AuthUser } from '../access/auth-user.js';
import { CamerasRepository } from './cameras.repository.js';
import { DevicesRepository } from './devices.repository.js';
import { LiveCommon } from './live-common.service.js';
import { type CameraDeviceView, toDeviceView } from './live.views.js';

const deviceNotFound = () =>
  Errors.notFound('Camera device not found', 'CAMERA_DEVICE_NOT_FOUND');

/**
 * Known cameras of a secure link: who allowed, denied or removed which
 * device. Legacy: camera_devices (RLS "streamers read camera devices"),
 * camera_decide and camera_remove.
 */
@Injectable()
export class CameraDevicesService {
  constructor(
    @InjectDb() private readonly db: Db,
    private readonly devices: DevicesRepository,
    private readonly cameras: CamerasRepository,
    private readonly common: LiveCommon,
  ) {}

  /** A link's devices, newest first (20). */
  async list(clubId: string, cameraId: string): Promise<CameraDeviceView[]> {
    return (await this.devices.listForLink(cameraId, clubId)).map(toDeviceView);
  }

  /**
   * Allows or denies a waiting device. One allowed device per link: a second
   * one is refused (ok: false, reason 'taken'), never swapped in.
   */
  async decide(
    user: AuthUser,
    clubId: string,
    deviceId: string,
    allow: boolean,
  ): Promise<{ ok: true } | { ok: false; reason: 'taken' }> {
    return this.db.transaction(async (tx) => {
      const dev = await this.devices.findInClub(deviceId, clubId, tx);
      if (!dev) throw deviceNotFound();
      await this.cameras.findInClub(dev.linkId, clubId, tx, true);
      if (allow && (await this.devices.hasAllowed(dev.linkId, tx, dev.id)))
        return { ok: false, reason: 'taken' };
      await this.devices.update(
        dev.id,
        {
          status: allow ? 'allowed' : 'denied',
          decidedAt: new Date(),
          decidedBy: user.id,
          decidedName: await this.common.scorerName(user.id, clubId, tx),
        },
        tx,
      );
      return { ok: true };
    });
  }

  /** Ends a device's pass (lost phone, wrong phone): the relay drops its stream, another may join. */
  async remove(
    user: AuthUser,
    clubId: string,
    deviceId: string,
  ): Promise<CameraDeviceView> {
    return this.db.transaction(async (tx) => {
      const dev = await this.devices.findInClub(deviceId, clubId, tx);
      if (!dev) throw deviceNotFound();
      const row = await this.devices.update(
        dev.id,
        {
          status: 'removed',
          decidedAt: new Date(),
          decidedBy: user.id,
          decidedName: await this.common.scorerName(user.id, clubId, tx),
        },
        tx,
      );
      return toDeviceView(row);
    });
  }
}
