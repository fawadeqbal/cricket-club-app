import {
  Body,
  Controller,
  Delete,
  Get,
  HttpCode,
  Param,
  ParseUUIDPipe,
  Patch,
  Post,
  Query,
  Res,
} from '@nestjs/common';
import { ApiNoContentResponse, ApiOperation, ApiTags } from '@nestjs/swagger';
import type { Response } from 'express';
import { CurrentUser, RequirePlatform } from '../access/access.decorators.js';
import type { AuthUser } from '../access/auth-user.js';
import { PlatformPermission } from '../access/permissions.js';
import { AdminBillingService } from './admin-billing.service.js';
import {
  AdminBillingEventsQuery,
  AdminPaymentsQuery,
  CodeAttemptsQuery,
  CreatePromoDto,
  ExtendTrialDto,
  RecordBillingEventDto,
  RejectPaymentDto,
  SetPlanDto,
  UpdatePlanDto,
  UpdatePromoDto,
} from './dto/admin-billing.dto.js';
import { PlansService } from './plans.service.js';
import { ReceiptsService } from './receipts.service.js';
import { sendFile } from './send-file.js';

const uuid = new ParseUUIDPipe();

/** admin → Payments: Pro payments to check. */
@ApiTags('admin: billing')
@Controller('admin/payments')
export class AdminPaymentsController {
  constructor(
    private readonly billing: AdminBillingService,
    private readonly receipts: ReceiptsService,
  ) {}

  @Get()
  @RequirePlatform(PlatformPermission.View)
  @ApiOperation({ summary: "Every club's Pro payments, newest first" })
  list(@Query() q: AdminPaymentsQuery) {
    return this.billing.listPayments(
      { status: q.status, clubId: q.clubId?.toLowerCase() },
      q.limit,
      q.cursor,
    );
  }

  @Get(':paymentId')
  @RequirePlatform(PlatformPermission.View)
  @ApiOperation({ summary: 'One payment' })
  one(@Param('paymentId', uuid) id: string) {
    return this.billing.payment(id);
  }

  @Get(':paymentId/receipt')
  @RequirePlatform(PlatformPermission.View)
  @ApiOperation({ summary: 'The receipt photo of a payment' })
  async receipt(
    @Param('paymentId', uuid) id: string,
    @Res() res: Response,
  ): Promise<void> {
    sendFile(res, await this.receipts.forPayment(id));
  }

  @Post(':paymentId/approve')
  @HttpCode(200)
  @RequirePlatform(PlatformPermission.BillingManage)
  @ApiOperation({
    summary:
      'Approve: Pro for the period (after a running one), and the inviting club’s reward',
  })
  approve(
    @CurrentUser() admin: AuthUser,
    @Param('paymentId', uuid) id: string,
  ) {
    return this.billing.approvePayment(admin, id);
  }

  @Post(':paymentId/reject')
  @HttpCode(200)
  @RequirePlatform(PlatformPermission.BillingManage)
  @ApiOperation({ summary: 'Reject, with a reason shown to the club' })
  reject(
    @CurrentUser() admin: AuthUser,
    @Param('paymentId', uuid) id: string,
    @Body() dto: RejectPaymentDto,
  ) {
    return this.billing.rejectPayment(admin, id, dto.reason);
  }
}

/** admin → Billing history. */
@ApiTags('admin: billing')
@Controller('admin/billing-events')
export class AdminBillingEventsController {
  constructor(private readonly billing: AdminBillingService) {}

  @Get()
  @RequirePlatform(PlatformPermission.View)
  @ApiOperation({
    summary: 'Payments, plan changes, trials and rewards, newest first',
  })
  list(@Query() q: AdminBillingEventsQuery) {
    return this.billing.listBillingEvents(
      { clubId: q.clubId?.toLowerCase(), kind: q.kind },
      q.limit,
      q.cursor,
    );
  }

  @Post()
  @RequirePlatform(PlatformPermission.BillingManage)
  @ApiOperation({
    summary: 'Record a billing event, e.g. a payment received outside the app',
  })
  record(@CurrentUser() admin: AuthUser, @Body() dto: RecordBillingEventDto) {
    return this.billing.recordBillingEvent(admin, dto);
  }
}

/** admin → Plans: the plan catalogue. */
@ApiTags('admin: billing')
@Controller('admin/plans')
export class AdminPlansController {
  constructor(private readonly plans: PlansService) {}

  @Get()
  @RequirePlatform(PlatformPermission.View)
  @ApiOperation({ summary: 'Plans, with how many clubs are on each' })
  list() {
    return this.plans.adminList();
  }

  @Patch(':planId')
  @RequirePlatform(PlatformPermission.PlansManage)
  @ApiOperation({
    summary: 'Change prices, limits, Pro features, trial or grace days',
  })
  update(@Param('planId') id: string, @Body() dto: UpdatePlanDto) {
    return this.plans.update(id, dto);
  }
}

/** admin → Promo codes. */
@ApiTags('admin: billing')
@Controller('admin/promo-codes')
export class AdminPromoCodesController {
  constructor(private readonly billing: AdminBillingService) {}

  @Get()
  @RequirePlatform(PlatformPermission.View)
  @ApiOperation({
    summary: 'Promo codes with their uses (legacy admin_promo_uses)',
  })
  list() {
    return this.billing.listPromos();
  }

  @Get('attempts')
  @RequirePlatform(PlatformPermission.View)
  @ApiOperation({
    summary: 'Codes typed in the app that didn’t work, newest first',
  })
  attempts(@Query() q: CodeAttemptsQuery) {
    return this.billing.codeAttempts(q.limit, q.cursor);
  }

  @Post()
  @RequirePlatform(PlatformPermission.BillingManage)
  @ApiOperation({ summary: 'Make a promo code' })
  create(@CurrentUser() admin: AuthUser, @Body() dto: CreatePromoDto) {
    return this.billing.createPromo(admin, dto);
  }

  @Patch(':promoId')
  @RequirePlatform(PlatformPermission.BillingManage)
  @ApiOperation({ summary: 'Change a promo code' })
  update(@Param('promoId', uuid) id: string, @Body() dto: UpdatePromoDto) {
    return this.billing.updatePromo(id, dto);
  }

  @Delete(':promoId')
  @HttpCode(204)
  @RequirePlatform(PlatformPermission.BillingManage)
  @ApiOperation({ summary: 'Delete a promo code' })
  @ApiNoContentResponse()
  async remove(@Param('promoId', uuid) id: string): Promise<void> {
    await this.billing.deletePromo(id);
  }
}

/** admin → Invite rewards. */
@ApiTags('admin: billing')
@Controller('admin/referrals')
export class AdminReferralsController {
  constructor(private readonly billing: AdminBillingService) {}

  @Get()
  @RequirePlatform(PlatformPermission.View)
  @ApiOperation({
    summary:
      'Clubs that paid with another club’s invite code, and the rewards (legacy admin_referrals)',
  })
  list() {
    return this.billing.referrals();
  }
}

/** A club's plan and trial, from the admin panel's club page. */
@ApiTags('admin: billing')
@Controller('admin/clubs/:clubId')
export class AdminClubBillingController {
  constructor(private readonly billing: AdminBillingService) {}

  @Post('plan')
  @HttpCode(200)
  @RequirePlatform(PlatformPermission.BillingManage)
  @ApiOperation({
    summary: 'Give Pro until a date (or no end), or move the club to Free',
  })
  setPlan(
    @CurrentUser() admin: AuthUser,
    @Param('clubId', uuid) clubId: string,
    @Body() dto: SetPlanDto,
  ) {
    return this.billing.setPlan(admin, clubId.toLowerCase(), dto);
  }

  @Post('trial')
  @HttpCode(200)
  @RequirePlatform(PlatformPermission.View)
  @ApiOperation({
    summary: 'Give or extend a Pro trial (every admin role, as before)',
  })
  extendTrial(
    @CurrentUser() admin: AuthUser,
    @Param('clubId', uuid) clubId: string,
    @Body() dto: ExtendTrialDto,
  ) {
    return this.billing.extendTrial(admin, clubId.toLowerCase(), dto.days);
  }
}
