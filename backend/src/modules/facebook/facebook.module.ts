import { Module } from '@nestjs/common';
import './facebook.events.js';
import { FacebookConfig } from './facebook.config.js';
import { FacebookPublicController } from './facebook-public.controller.js';
import { FacebookRelayController } from './facebook-relay.controller.js';
import { FacebookController } from './facebook.controller.js';
import { FbAccounts } from './fb-accounts.service.js';
import { FbConnectRepository } from './fb-connect.repository.js';
import { FbConnect } from './fb-connect.service.js';
import { FbFansRepository } from './fb-fans.repository.js';
import { FbFans } from './fb-fans.service.js';
import { FbGraph } from './fb-graph.service.js';
import { FbJobs } from './fb-jobs.service.js';
import { FbLives } from './fb-lives.service.js';
import { FbOAuth } from './fb-oauth.service.js';
import { FbPhoneRepository } from './fb-phone.repository.js';
import { FbPhone } from './fb-phone.service.js';
import { FbRelay } from './fb-relay.service.js';
import { FbRepository } from './fb.repository.js';
import { GraphClient } from './graph.client.js';

/**
 * The facebook area: connecting pages and profiles, live videos on them for
 * camera links and phones, fans and comments, the relay's Graph queue, and
 * the background sweep and login watch. See README.md for the legacy
 * mapping.
 */
@Module({
  controllers: [
    FacebookController,
    FacebookRelayController,
    FacebookPublicController,
  ],
  providers: [
    FacebookConfig,
    GraphClient,
    FbRepository,
    FbFansRepository,
    FbPhoneRepository,
    FbConnectRepository,
    FbGraph,
    FbAccounts,
    FbLives,
    FbFans,
    FbPhone,
    FbRelay,
    FbConnect,
    FbOAuth,
    FbJobs,
  ],
  exports: [FbLives, FbPhone, FbConnect, FbRelay],
})
export class FacebookModule {}
