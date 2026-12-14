import { Injectable } from '@nestjs/common';
import { Errors } from '../../common/errors/app.exception.js';
import { InjectDb } from '../../database/database.module.js';
import type { Db } from '../../database/database.types.js';
import { DomainEvents } from '../../infra/events/domain-events.service.js';
import type { AuthUser } from '../access/auth-user.js';
import { AdminActionsRepository } from './admin-actions.repository.js';
import { CamerasRepository } from './cameras.repository.js';
import { type AdminStreamView, toAdminStreamView } from './live.views.js';

/** The admin panel's Streams page. Legacy admin_streams and admin_stop_stream. */
@Injectable()
export class AdminStreamsService {
  constructor(
    @InjectDb() private readonly db: Db,
    private readonly cameras: CamerasRepository,
    private readonly adminActions: AdminActionsRepository,
    private readonly events: DomainEvents,
  ) {}

  /** Every club's camera links: on air first, newest first (300 at most). */
  async list(): Promise<AdminStreamView[]> {
    return (await this.cameras.adminStreams()).map(toAdminStreamView);
  }

  /** Asks the camera to stop streaming (its page stops within seconds), and logs it. */
  async stop(user: AuthUser, id: string): Promise<AdminStreamView> {
    const before = await this.db.transaction(async (tx) => {
      const c = await this.cameras.findById(id, tx, true);
      if (!c) throw Errors.notFound('Stream not found', 'STREAM_NOT_FOUND');
      await this.cameras.update(id, { stopRequested: true }, tx);
      await this.adminActions.log(tx, {
        actor: user.id,
        action: 'stream.stop',
        targetType: 'stream',
        targetId: id,
        targetName: c.title,
        summary: 'Asked the camera to stop streaming',
      });
      return c;
    });
    if (!before.stopRequested)
      this.events.emit('live.camera.stopped', {
        cameraId: before.id,
        clubId: before.clubId,
        reason: 'admin',
      });
    const [row] = await this.cameras.adminStreams(id);
    return toAdminStreamView(row!);
  }
}
