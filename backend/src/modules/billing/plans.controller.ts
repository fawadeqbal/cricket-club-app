import { Body, Controller, Get, HttpCode, Post } from '@nestjs/common';
import { ApiOperation, ApiTags } from '@nestjs/swagger';
import {
  Authenticated,
  CurrentUser,
  Public,
} from '../access/access.decorators.js';
import type { AuthUser } from '../access/auth-user.js';
import type { PlanView } from './billing.views.js';
import { ClubBillingService } from './club-billing.service.js';
import { CodeDto } from './dto/billing.dto.js';
import { PlansService } from './plans.service.js';

/** The plan catalogue: anyone may read it (the app, the website). */
@ApiTags('billing')
@Controller('plans')
export class PlansController {
  constructor(private readonly plans: PlansService) {}

  @Get()
  @Public()
  @ApiOperation({ summary: 'Plans with prices, limits and Pro features' })
  list(): Promise<PlanView[]> {
    return this.plans.list();
  }
}

/** A code typed while making a club, before the club exists. */
@ApiTags('billing')
@Controller('signup-codes')
export class SignupCodesController {
  constructor(private readonly billing: ClubBillingService) {}

  @Post('check')
  @HttpCode(200)
  @Authenticated()
  @ApiOperation({
    summary:
      'What a code is: an invite from another club, a promo code, or a club join code (legacy check_signup_code)',
  })
  check(@CurrentUser() user: AuthUser, @Body() dto: CodeDto) {
    return this.billing.checkSignupCode(user, dto.code);
  }
}
