import { Module } from '@nestjs/common';
import { AuditRepository } from './audit.repository.js';
import { AuditService } from './audit.service.js';
import {
  ClubsController,
  PublicInvitesController,
} from './clubs.controller.js';
import { ClubsRepository } from './clubs.repository.js';
import { ClubsService } from './clubs.service.js';
import { FundGoalsController } from './fund-goals.controller.js';
import { FundGoalsRepository } from './fund-goals.repository.js';
import { FundGoalsService } from './fund-goals.service.js';
import { LogosController } from './logos.controller.js';
import { LogosService } from './logos.service.js';
import { MembersController } from './members.controller.js';
import { MembersRepository } from './members.repository.js';
import { MembersService } from './members.service.js';
import {
  CategoriesController,
  DuesController,
  FeePlansController,
  SupportersController,
} from './money.controller.js';
import { MoneyRepository } from './money.repository.js';
import { MoneyService } from './money.service.js';
import { ReferralCodeService } from './referral-code.service.js';
import { TransactionsController } from './transactions.controller.js';
import { TransactionsRepository } from './transactions.repository.js';
import { TransactionsService } from './transactions.service.js';

/**
 * The clubs area: clubs, members and invite codes, the money side (ledger,
 * dues, fee plans, categories, supporters, fund goals), the audit log and
 * logos. See README.md for what it ports from Supabase.
 */
@Module({
  controllers: [
    ClubsController,
    PublicInvitesController,
    MembersController,
    TransactionsController,
    FundGoalsController,
    SupportersController,
    CategoriesController,
    FeePlansController,
    DuesController,
    LogosController,
  ],
  providers: [
    AuditRepository,
    ClubsRepository,
    FundGoalsRepository,
    MembersRepository,
    MoneyRepository,
    TransactionsRepository,
    AuditService,
    ClubsService,
    FundGoalsService,
    LogosService,
    MembersService,
    MoneyService,
    ReferralCodeService,
    TransactionsService,
  ],
  // ClubsService.sharePeople is legacy clubs_share_people, for billing's referral rules.
  exports: [ClubsService, ReferralCodeService],
})
export class ClubsModule {}
