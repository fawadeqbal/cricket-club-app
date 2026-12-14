import { Injectable } from '@nestjs/common';
import { NotifyService } from '../../infra/notify/notify.service.js';
import { RelayConfigRepository } from './relay-config.repository.js';

/**
 * Every minute (cron studio-watch): with the studio on and not seen for 3
 * minutes, each platform admin gets one alert for that outage; when it is
 * seen again, one more. Legacy relay_private.studio_watch (the once-per-outage
 * keys studio_down:<seen> and studio_back:<alerted> are kept as they were).
 */
@Injectable()
export class StudioWatchService {
  constructor(
    private readonly relayConfig: RelayConfigRepository,
    private readonly notify: NotifyService,
  ) {}

  async run(): Promise<'alerted' | 'back' | 'quiet'> {
    const c = await this.relayConfig.watchState();
    if (!c || !c.studio) return 'quiet';
    if (!c.alertedAt && c.quiet) {
      await this.notify.toPlatformAdmins({
        kind: 'studio_down',
        title: 'Live studio is not responding',
        body:
          "The relay's studio hasn't checked in since " +
          (c.seenClock ?? 'it was turned on') +
          '. Live streams may not reach Facebook. Check the relay server.',
        link: '',
        data: {},
        key: `studio_down:${c.seenText ?? 'never'}`,
      });
      await this.relayConfig.setAlerted(true);
      return 'alerted';
    }
    if (c.alertedAt && c.backSinceAlert) {
      await this.notify.toPlatformAdmins({
        kind: 'studio_down',
        title: 'Live studio is back',
        body: "The relay's studio is checking in again.",
        link: '',
        data: {},
        key: `studio_back:${c.alertedText}`,
      });
      await this.relayConfig.setAlerted(false);
      return 'back';
    }
    return 'quiet';
  }
}
