import { Injectable } from '@nestjs/common';
import { InjectDb } from '../../database/database.module.js';
import type { Db } from '../../database/database.types.js';
import { DomainEvents } from '../../infra/events/domain-events.service.js';
import { CamerasRepository } from './cameras.repository.js';
import { LiveCommon, type PlanCache } from './live-common.service.js';

/**
 * Every minute (cron end-stale-links): ends the links left behind. A link's
 * state comes from its camera page; when the page was gone by the time the
 * link stopped (tab closed, phone locked or dead, no signal), nothing reported
 * and the link stayed "live" or "waiting" for good. This ends the links that
 * can't stream any more (stopped, past their end time, nobody there for 2
 * hours, the club's plan ended) and whose camera has been quiet for 2 minutes:
 * a camera that is still there is told to stop and ends the link itself.
 * Legacy relay_private.end_stale_links.
 */
@Injectable()
export class StaleLinksService {
  constructor(
    @InjectDb() private readonly db: Db,
    private readonly cameras: CamerasRepository,
    private readonly common: LiveCommon,
    private readonly events: DomainEvents,
  ) {}

  /** Ends the links left behind; returns how many it ended. */
  async run(): Promise<number> {
    const ended = await this.db.transaction(async (tx) => {
      const cache: PlanCache = new Map();
      const stale: string[] = [];
      for (const c of await this.cameras.quietOpenLinks(tx))
        if (!(await this.common.usable(c, tx, cache))) stale.push(c.id);
      return this.cameras.endStale(stale, tx);
    });
    // As when a link stops: its Facebook videos end (facebook area).
    for (const c of ended)
      this.events.emit('live.camera.stopped', {
        cameraId: c.id,
        clubId: c.clubId,
        reason: 'stale',
      });
    return ended.length;
  }
}
