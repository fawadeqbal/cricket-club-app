import { ApiProperty, ApiPropertyOptional } from '@nestjs/swagger';
import { Transform, Type } from 'class-transformer';
import {
  IsBoolean,
  IsDateString,
  IsIn,
  IsInt,
  IsOptional,
  IsString,
  IsUUID,
  Matches,
  Max,
  MaxLength,
  Min,
  ValidateIf,
} from 'class-validator';
import { PageQuery } from '../../../common/http/pagination.js';

export const BILLING_EVENT_KINDS = [
  'payment',
  'refund',
  'manual_grant',
  'trial_extended',
  'plan_changed',
  'trial_started',
  'payment_rejected',
  'payment_sent',
  'promo_days',
  'referral_reward',
] as const;

export const PROMO_KINDS = ['percent', 'amount', 'days'] as const;
export const PROMO_APPLIES_TO = ['month', 'year', 'both'] as const;

const INT_MAX = 2_147_483_647;
const defined = (_: unknown, v: unknown) => v !== undefined;
const trimUpper = ({ value }: { value: unknown }) =>
  typeof value === 'string' ? value.trim().toUpperCase() : value;

export class AdminPaymentsQuery extends PageQuery {
  @ApiPropertyOptional({ enum: ['pending', 'approved', 'rejected'] })
  @IsOptional()
  @IsIn(['pending', 'approved', 'rejected'])
  status?: 'pending' | 'approved' | 'rejected';

  @ApiPropertyOptional({ description: 'Only this club' })
  @IsOptional()
  @IsUUID()
  clubId?: string;
}

export class RejectPaymentDto {
  @ApiPropertyOptional({
    description: 'Why, shown to the club',
    example: 'The receipt is not readable',
  })
  @IsOptional()
  @IsString()
  @MaxLength(400)
  reason?: string;
}

export class AdminBillingEventsQuery extends PageQuery {
  @ApiPropertyOptional({ description: 'Only this club' })
  @IsOptional()
  @IsUUID()
  clubId?: string;

  @ApiPropertyOptional({ enum: BILLING_EVENT_KINDS })
  @IsOptional()
  @IsIn(BILLING_EVENT_KINDS)
  kind?: string;
}

/** A billing event written by an admin (the panel's "Record a payment"). */
export class RecordBillingEventDto {
  @ApiProperty()
  @IsUUID()
  clubId: string;

  @ApiPropertyOptional({ enum: BILLING_EVENT_KINDS, default: 'payment' })
  @ValidateIf(defined)
  @IsIn(BILLING_EVENT_KINDS)
  kind?: (typeof BILLING_EVENT_KINDS)[number];

  @ApiPropertyOptional({ default: 0, example: 2500 })
  @ValidateIf(defined)
  @IsInt()
  @Min(-INT_MAX)
  @Max(INT_MAX)
  amountPkr?: number;

  @ApiPropertyOptional({ example: 'Cash · Ahmed' })
  @ValidateIf(defined)
  @IsString()
  @MaxLength(400)
  note?: string;
}

export class SetPlanDto {
  @ApiProperty({ enum: ['free', 'pro'] })
  @IsString()
  @MaxLength(20)
  plan: string;

  @ApiPropertyOptional({
    description: 'When Pro ends (null: no end). Ignored for Free.',
    nullable: true,
  })
  @IsOptional()
  @IsDateString()
  expiresAt?: string | null;

  @ApiPropertyOptional({ description: 'Kept in the billing history' })
  @IsOptional()
  @IsString()
  @MaxLength(400)
  note?: string | null;
}

export class ExtendTrialDto {
  @ApiProperty({ minimum: 1, maximum: 366, example: 7 })
  @IsInt()
  @Min(1)
  @Max(366)
  days: number;
}

export class UpdatePlanDto {
  @ApiPropertyOptional()
  @ValidateIf(defined)
  @IsString()
  @MaxLength(60)
  name?: string;

  @ApiPropertyOptional()
  @ValidateIf(defined)
  @IsInt()
  @Min(0)
  @Max(INT_MAX)
  priceMonthPkr?: number;

  @ApiPropertyOptional()
  @ValidateIf(defined)
  @IsInt()
  @Min(0)
  @Max(INT_MAX)
  priceYearPkr?: number;

  @ApiPropertyOptional({ minimum: 0, maximum: 90 })
  @ValidateIf(defined)
  @IsInt()
  @Min(0)
  @Max(90)
  trialDays?: number;

  @ApiPropertyOptional({ minimum: 0, maximum: 14 })
  @ValidateIf(defined)
  @IsInt()
  @Min(0)
  @Max(14)
  graceDays?: number;

  @ApiPropertyOptional({ nullable: true, description: 'null = unlimited' })
  @IsOptional()
  @IsInt()
  @Min(0)
  @Max(INT_MAX)
  maxMembers?: number | null;

  @ApiPropertyOptional({ nullable: true })
  @IsOptional()
  @IsInt()
  @Min(0)
  @Max(INT_MAX)
  maxMatchesMonth?: number | null;

  @ApiPropertyOptional({ nullable: true })
  @IsOptional()
  @IsInt()
  @Min(0)
  @Max(INT_MAX)
  maxActiveTournaments?: number | null;

  @ApiPropertyOptional({ nullable: true })
  @IsOptional()
  @IsInt()
  @Min(0)
  @Max(INT_MAX)
  maxTournamentTeams?: number | null;

  @ApiPropertyOptional()
  @ValidateIf(defined)
  @IsBoolean()
  exports?: boolean;

  @ApiPropertyOptional()
  @ValidateIf(defined)
  @IsBoolean()
  fundGoals?: boolean;

  @ApiPropertyOptional()
  @ValidateIf(defined)
  @IsBoolean()
  autoReminders?: boolean;

  @ApiPropertyOptional()
  @ValidateIf(defined)
  @IsBoolean()
  liveStream?: boolean;

  @ApiPropertyOptional()
  @ValidateIf(defined)
  @IsBoolean()
  playerStats?: boolean;

  @ApiPropertyOptional()
  @ValidateIf(defined)
  @IsBoolean()
  brackets?: boolean;
}

export class CreatePromoDto {
  @ApiProperty({
    description: '3 to 20 letters and digits (saved in capitals)',
    example: 'WINTER20',
  })
  @Transform(trimUpper)
  @IsString()
  @Matches(/^[A-Z0-9]{3,20}$/, {
    message: 'code must be 3 to 20 letters and digits',
  })
  code: string;

  @ApiProperty({ enum: PROMO_KINDS })
  @IsIn(PROMO_KINDS)
  kind: (typeof PROMO_KINDS)[number];

  @ApiProperty({
    description: 'Percent off (1-90), PKR off, or free days (up to 366)',
  })
  @IsInt()
  @Min(1)
  @Max(INT_MAX)
  value: number;

  @ApiPropertyOptional({ enum: PROMO_APPLIES_TO, default: 'both' })
  @ValidateIf(defined)
  @IsIn(PROMO_APPLIES_TO)
  appliesTo?: (typeof PROMO_APPLIES_TO)[number];

  @ApiPropertyOptional({ default: false })
  @ValidateIf(defined)
  @IsBoolean()
  firstPaymentOnly?: boolean;

  @ApiPropertyOptional({ nullable: true, description: 'null = no limit' })
  @IsOptional()
  @IsInt()
  @Min(1)
  @Max(INT_MAX)
  maxUses?: number | null;

  @ApiPropertyOptional({ nullable: true })
  @IsOptional()
  @IsDateString()
  expiresAt?: string | null;

  @ApiPropertyOptional({ default: true })
  @ValidateIf(defined)
  @IsBoolean()
  active?: boolean;

  @ApiPropertyOptional({ maxLength: 200 })
  @ValidateIf(defined)
  @Transform(({ value }: { value: unknown }) =>
    typeof value === 'string' ? value.trim() : value,
  )
  @IsString()
  @MaxLength(200)
  note?: string;
}

export class UpdatePromoDto {
  @ApiPropertyOptional({ example: 'WINTER20' })
  @ValidateIf(defined)
  @Transform(trimUpper)
  @IsString()
  @Matches(/^[A-Z0-9]{3,20}$/, {
    message: 'code must be 3 to 20 letters and digits',
  })
  code?: string;

  @ApiPropertyOptional({ enum: PROMO_KINDS })
  @ValidateIf(defined)
  @IsIn(PROMO_KINDS)
  kind?: (typeof PROMO_KINDS)[number];

  @ApiPropertyOptional()
  @ValidateIf(defined)
  @IsInt()
  @Min(1)
  @Max(INT_MAX)
  value?: number;

  @ApiPropertyOptional({ enum: PROMO_APPLIES_TO })
  @ValidateIf(defined)
  @IsIn(PROMO_APPLIES_TO)
  appliesTo?: (typeof PROMO_APPLIES_TO)[number];

  @ApiPropertyOptional()
  @ValidateIf(defined)
  @IsBoolean()
  firstPaymentOnly?: boolean;

  @ApiPropertyOptional({ nullable: true })
  @IsOptional()
  @IsInt()
  @Min(1)
  @Max(INT_MAX)
  maxUses?: number | null;

  @ApiPropertyOptional({ nullable: true })
  @IsOptional()
  @IsDateString()
  expiresAt?: string | null;

  @ApiPropertyOptional()
  @ValidateIf(defined)
  @IsBoolean()
  active?: boolean;

  @ApiPropertyOptional({ maxLength: 200 })
  @ValidateIf(defined)
  @Transform(({ value }: { value: unknown }) =>
    typeof value === 'string' ? value.trim() : value,
  )
  @IsString()
  @MaxLength(200)
  note?: string;
}

export class CodeAttemptsQuery {
  @ApiPropertyOptional({ minimum: 1, maximum: 200, default: 50 })
  @IsOptional()
  @Type(() => Number)
  @IsInt()
  @Min(1)
  @Max(200)
  limit: number = 50;

  @ApiPropertyOptional({ description: 'nextCursor from the previous page' })
  @IsOptional()
  @IsString()
  @Matches(/^\d{1,19}$/)
  cursor?: string;
}
