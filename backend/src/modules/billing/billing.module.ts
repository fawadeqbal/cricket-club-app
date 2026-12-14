import { Module } from '@nestjs/common';
import {
  AdminBillingEventsController,
  AdminClubBillingController,
  AdminPaymentsController,
  AdminPlansController,
  AdminPromoCodesController,
  AdminReferralsController,
} from './admin-billing.controller.js';
import { AdminBillingService } from './admin-billing.service.js';
import { BillingEventsRepository } from './billing-events.repository.js';
import { ClubBillingController } from './club-billing.controller.js';
import { ClubBillingRepository } from './club-billing.repository.js';
import { ClubBillingService } from './club-billing.service.js';
import { CodesRepository } from './codes.repository.js';
import { PaymentsRepository } from './payments.repository.js';
import { PlansController, SignupCodesController } from './plans.controller.js';
import { PlansRepository } from './plans.repository.js';
import { PlansService } from './plans.service.js';
import { QuoteService } from './quote.service.js';
import { ReceiptsService } from './receipts.service.js';

/**
 * The billing area: plans, Pro quotes and payments with receipts, trials,
 * promo codes, invite codes and rewards, signup codes, subscriptions, the
 * club's billing history and the admin panel's billing. See README.md.
 */
@Module({
  controllers: [
    PlansController,
    SignupCodesController,
    ClubBillingController,
    AdminPaymentsController,
    AdminBillingEventsController,
    AdminPlansController,
    AdminPromoCodesController,
    AdminReferralsController,
    AdminClubBillingController,
  ],
  providers: [
    ClubBillingRepository,
    PaymentsRepository,
    BillingEventsRepository,
    CodesRepository,
    PlansRepository,
    QuoteService,
    PlansService,
    ClubBillingService,
    AdminBillingService,
    ReceiptsService,
  ],
  exports: [QuoteService],
})
export class BillingModule {}
