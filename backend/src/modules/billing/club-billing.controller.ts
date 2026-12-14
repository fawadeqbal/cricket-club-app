import {
  Body,
  Controller,
  Get,
  HttpCode,
  Param,
  Post,
  Query,
  Res,
  UploadedFile,
  UseFilters,
  UseInterceptors,
} from '@nestjs/common';
import { FileInterceptor } from '@nestjs/platform-express';
import { ApiBody, ApiConsumes, ApiOperation, ApiTags } from '@nestjs/swagger';
import type { Response } from 'express';
import { PageQuery } from '../../common/http/pagination.js';
import { BUCKETS } from '../../infra/storage/buckets.js';
import {
  CurrentClub,
  CurrentUser,
  RequireClub,
} from '../access/access.decorators.js';
import type { AuthUser, ClubAccess } from '../access/auth-user.js';
import { ClubPermission, PlatformPermission } from '../access/permissions.js';
import { ClubBillingService } from './club-billing.service.js';
import { CodeDto, QuoteDto, SubmitPaymentDto } from './dto/billing.dto.js';
import {
  ReceiptsService,
  RECEIPTS,
  type UploadedReceipt,
} from './receipts.service.js';
import { RoleRefusal } from './role-refusal.filter.js';
import { sendFile } from './send-file.js';

const PAY_FOR_PRO =
  'Only the club owner, an admin or the treasurer can pay for Pro.';
const idOf = (club: ClubAccess) => club.clubId.toLowerCase();

/** A club's plan: quotes, Pro payments and receipts, trial, codes, invites, history. */
@ApiTags('billing')
@Controller('clubs/:clubId/billing')
export class ClubBillingController {
  constructor(
    private readonly billing: ClubBillingService,
    private readonly receipts: ReceiptsService,
  ) {}

  @Get('plan')
  @RequireClub(ClubPermission.View)
  @ApiOperation({
    summary: "The club's plan, trial and what it gets now (Free or Pro)",
  })
  plan(@CurrentClub() club: ClubAccess) {
    return this.billing.planOf(idOf(club));
  }

  @Post('quote')
  @HttpCode(200)
  @RequireClub(ClubPermission.PaymentsManage)
  @UseFilters(new RoleRefusal(PAY_FOR_PRO))
  @ApiOperation({
    summary:
      'What Pro costs for a period and code (legacy quote_pro). A code that can’t be used counts as a wrong code.',
  })
  quote(
    @CurrentUser() user: AuthUser,
    @CurrentClub() club: ClubAccess,
    @Body() dto: QuoteDto,
  ) {
    return this.billing.quote(user, idOf(club), dto.period, dto.code);
  }

  @Get('payments')
  @RequireClub(ClubPermission.View, {}, PlatformPermission.View)
  @ApiOperation({
    summary:
      "The club's Pro payments, newest first (empty for members who don't manage payments)",
  })
  payments(
    @CurrentUser() user: AuthUser,
    @CurrentClub() club: ClubAccess,
    @Query() q: PageQuery,
  ) {
    return this.billing.listPayments(user, club, q.limit, q.cursor);
  }

  @Post('payments')
  @RequireClub(ClubPermission.PaymentsManage)
  @UseFilters(new RoleRefusal(PAY_FOR_PRO))
  @ApiOperation({
    summary:
      'Send a Pro payment to check: receipt (uploaded first), payer, period and code (legacy submit_payment)',
  })
  submitPayment(
    @CurrentUser() user: AuthUser,
    @CurrentClub() club: ClubAccess,
    @Body() dto: SubmitPaymentDto,
  ) {
    return this.billing.submitPayment(user, idOf(club), dto);
  }

  @Post('receipts')
  @RequireClub(ClubPermission.PaymentsManage)
  @UseInterceptors(
    FileInterceptor('file', {
      limits: { fileSize: BUCKETS[RECEIPTS].maxBytes * 2, files: 1 },
    }),
  )
  @ApiConsumes('multipart/form-data')
  @ApiBody({
    schema: {
      type: 'object',
      required: ['file'],
      properties: { file: { type: 'string', format: 'binary' } },
    },
  })
  @ApiOperation({
    summary:
      'Upload a receipt photo; returns the path to send with the payment',
  })
  uploadReceipt(
    @CurrentClub() club: ClubAccess,
    @UploadedFile() file: UploadedReceipt | undefined,
  ) {
    return this.receipts.upload(idOf(club), file);
  }

  @Get('receipts/*name')
  @RequireClub(ClubPermission.PaymentsManage, {}, PlatformPermission.View)
  @ApiOperation({ summary: "A receipt photo from the club's folder" })
  async receipt(
    @CurrentClub() club: ClubAccess,
    @Param('name') name: string | string[],
    @Res() res: Response,
  ): Promise<void> {
    const file = await this.receipts.read(
      idOf(club),
      Array.isArray(name) ? name.join('/') : name,
    );
    sendFile(res, file);
  }

  @Post('trial')
  @HttpCode(200)
  @RequireClub(ClubPermission.PaymentsManage)
  @UseFilters(
    new RoleRefusal('Only the club owner or an admin can start the trial.'),
  )
  @ApiOperation({ summary: "Start the club's one free Pro trial" })
  startTrial(@CurrentUser() user: AuthUser, @CurrentClub() club: ClubAccess) {
    return this.billing.startTrial(user, idOf(club));
  }

  @Post('promo')
  @HttpCode(200)
  @RequireClub(ClubPermission.PaymentsManage)
  @UseFilters(
    new RoleRefusal(
      'Only the club owner, an admin or the treasurer can use a code.',
    ),
  )
  @ApiOperation({
    summary: 'Use a free-days promo code: Pro turns on straight away',
  })
  redeemPromo(
    @CurrentUser() user: AuthUser,
    @CurrentClub() club: ClubAccess,
    @Body() dto: CodeDto,
  ) {
    return this.billing.redeemPromoDays(user, idOf(club), dto.code);
  }

  @Post('referrer')
  @HttpCode(200)
  @RequireClub(ClubPermission.PaymentsManage)
  @UseFilters(
    new RoleRefusal(
      'Only the club owner, an admin or the treasurer can add an invite code.',
    ),
  )
  @ApiOperation({
    summary:
      'Save the invite code of the club that invited this one (until its first payment)',
  })
  setReferrer(
    @CurrentUser() user: AuthUser,
    @CurrentClub() club: ClubAccess,
    @Body() dto: CodeDto,
  ) {
    return this.billing.setReferrer(user, idOf(club), dto.code);
  }

  @Get('referrals')
  @RequireClub(ClubPermission.View)
  @UseFilters(new RoleRefusal('Not allowed'))
  @ApiOperation({
    summary:
      "The club's invite code, its rewards and the clubs it brought (not for supporters)",
  })
  referrals(@CurrentClub() club: ClubAccess) {
    return this.billing.referrals(club);
  }

  @Get('history')
  @RequireClub(ClubPermission.PaymentsManage)
  @UseFilters(
    new RoleRefusal(
      'Only the club owner, an admin or the treasurer can see billing.',
    ),
  )
  @ApiOperation({
    summary:
      'Plan history that isn’t a payment: trial, free days, rewards, admin changes (newest 100)',
  })
  history(@CurrentClub() club: ClubAccess) {
    return this.billing.history(idOf(club));
  }

  @Get('subscription')
  @RequireClub(ClubPermission.SubscriptionsView, {}, PlatformPermission.View)
  @ApiOperation({ summary: "The club's app-store subscriptions (owner)" })
  subscriptions(
    @CurrentUser() user: AuthUser,
    @CurrentClub() club: ClubAccess,
  ) {
    return this.billing.subscriptions(user, club);
  }
}
