import { Global, Module } from '@nestjs/common';
import { AccessGuard } from './access.guard.js';
import { AccessService } from './access.service.js';
import { ClubResolver } from './club-resolver.js';

@Global()
@Module({
  providers: [AccessService, ClubResolver, AccessGuard],
  exports: [AccessService, ClubResolver, AccessGuard],
})
export class AccessModule {}
