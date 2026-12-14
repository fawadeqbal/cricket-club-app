import { ApiProperty, ApiPropertyOptional } from '@nestjs/swagger';
import {
  IsIn,
  IsInt,
  IsOptional,
  IsString,
  Length,
  Max,
  MaxLength,
  Min,
} from 'class-validator';
import { PageQuery } from '../../../common/http/pagination.js';
import { IsDay, IsId, MAX_INT, NotNull } from './common.js';

const SUPPORTER_TYPES = ['donor', 'sponsor'] as const;
const FEE_PLAN_TYPES = ['monthly', 'per_match'] as const;
const DUE_STATUSES = ['pending', 'paid', 'waived'] as const;

export class CreateSupporterDto {
  @ApiPropertyOptional({ format: 'uuid', description: 'Id made by the client' })
  @NotNull()
  @IsId()
  id?: string;

  @ApiProperty({ maxLength: 120 })
  @IsString()
  @MaxLength(120)
  name: string;

  @ApiPropertyOptional({ nullable: true, maxLength: 40 })
  @IsOptional()
  @IsString()
  @MaxLength(40)
  phone?: string | null;

  @ApiPropertyOptional({ enum: SUPPORTER_TYPES, default: 'donor' })
  @NotNull()
  @IsIn(SUPPORTER_TYPES)
  type?: (typeof SUPPORTER_TYPES)[number];
}

export class UpdateSupporterDto {
  @ApiPropertyOptional({ maxLength: 120 })
  @NotNull()
  @IsString()
  @MaxLength(120)
  name?: string;

  @ApiPropertyOptional({ nullable: true, maxLength: 40 })
  @IsOptional()
  @IsString()
  @MaxLength(40)
  phone?: string | null;

  @ApiPropertyOptional({ enum: SUPPORTER_TYPES })
  @NotNull()
  @IsIn(SUPPORTER_TYPES)
  type?: (typeof SUPPORTER_TYPES)[number];
}

export class CreateCategoryDto {
  @ApiProperty({ maxLength: 80, example: 'Umpire fees' })
  @IsString()
  @Length(1, 80)
  name: string;

  @ApiProperty({ enum: ['in', 'out'] })
  @IsIn(['in', 'out'])
  direction: 'in' | 'out';
}

export class CategoriesQuery {
  @ApiPropertyOptional({ enum: ['in', 'out'] })
  @IsOptional()
  @IsIn(['in', 'out'])
  direction?: 'in' | 'out';
}

export class CreateFeePlanDto {
  @ApiProperty({ enum: FEE_PLAN_TYPES })
  @IsIn(FEE_PLAN_TYPES)
  type: (typeof FEE_PLAN_TYPES)[number];

  @ApiProperty({ minimum: 0, description: 'Whole rupees' })
  @IsInt()
  @Min(0)
  @Max(MAX_INT)
  amountPkr: number;
}

export class UpdateFeePlanDto {
  @ApiPropertyOptional({ enum: FEE_PLAN_TYPES })
  @NotNull()
  @IsIn(FEE_PLAN_TYPES)
  type?: (typeof FEE_PLAN_TYPES)[number];

  @ApiPropertyOptional({ minimum: 0 })
  @NotNull()
  @IsInt()
  @Min(0)
  @Max(MAX_INT)
  amountPkr?: number;
}

export class CreateDueDto {
  @ApiProperty({ format: 'uuid' })
  @IsId()
  memberId: string;

  @ApiProperty({ example: '2026-12-01', description: 'The period (a date)' })
  @IsDay()
  period: string;

  @ApiProperty({ minimum: 0 })
  @IsInt()
  @Min(0)
  @Max(MAX_INT)
  amountPkr: number;

  @ApiPropertyOptional({ enum: DUE_STATUSES, default: 'pending' })
  @NotNull()
  @IsIn(DUE_STATUSES)
  status?: (typeof DUE_STATUSES)[number];
}

export class UpdateDueDto {
  @ApiPropertyOptional({ format: 'uuid' })
  @NotNull()
  @IsId()
  memberId?: string;

  @ApiPropertyOptional({ example: '2026-12-01' })
  @NotNull()
  @IsDay()
  period?: string;

  @ApiPropertyOptional({ minimum: 0 })
  @NotNull()
  @IsInt()
  @Min(0)
  @Max(MAX_INT)
  amountPkr?: number;

  @ApiPropertyOptional({ enum: DUE_STATUSES })
  @NotNull()
  @IsIn(DUE_STATUSES)
  status?: (typeof DUE_STATUSES)[number];
}

export class DuesQuery extends PageQuery {
  @ApiPropertyOptional({ format: 'uuid' })
  @IsOptional()
  @IsId()
  memberId?: string;

  @ApiPropertyOptional({ enum: DUE_STATUSES })
  @IsOptional()
  @IsIn(DUE_STATUSES)
  status?: (typeof DUE_STATUSES)[number];
}
