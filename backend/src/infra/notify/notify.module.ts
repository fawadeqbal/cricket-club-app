import { Global, Module } from '@nestjs/common';
import { NotifyService } from './notify.service.js';

/** In-app notifications any area can send (see NotifyService). */
@Global()
@Module({
  providers: [NotifyService],
  exports: [NotifyService],
})
export class NotifyModule {}
