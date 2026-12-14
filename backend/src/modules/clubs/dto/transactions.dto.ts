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
import { IsDay, IsId, MAX_INT, NotNull } from './common.js';

const DIRECTIONS = ['in', 'out'] as const;
const PARTY_TYPES = [
  'member',
  'donor',
  'sponsor',
  'vendor',
  'team',
  'other',
] as const;
const STATUSES = ['active', 'void'] as const;

/** Ledger fields every write may send. */
class TransactionFieldsDto {
  @ApiPropertyOptional({ example: '2026-12-14', description: 'Default: today' })
  @NotNull()
  @IsDay()
  date?: string;

  @ApiPropertyOptional({ format: 'uuid', nullable: true })
  @IsOptional()
  @IsId()
  memberId?: string | null;

  @ApiPropertyOptional({ format: 'uuid', nullable: true })
  @IsOptional()
  @IsId()
  supporterId?: string | null;

  @ApiPropertyOptional({ enum: PARTY_TYPES, default: 'other' })
  @NotNull()
  @IsIn(PARTY_TYPES)
  partyType?: (typeof PARTY_TYPES)[number];

  @ApiPropertyOptional({ maxLength: 120, default: '' })
  @NotNull()
  @IsString()
  @MaxLength(120)
  partyName?: string;

  @ApiPropertyOptional({ format: 'uuid', nullable: true })
  @IsOptional()
  @IsId()
  fundGoalId?: string | null;

  @ApiPropertyOptional({ maxLength: 40, default: 'Cash', example: 'JazzCash' })
  @NotNull()
  @IsString()
  @MaxLength(40)
  method?: string;

  @ApiPropertyOptional({ maxLength: 2000, default: '' })
  @NotNull()
  @IsString()
  @MaxLength(2000)
  note?: string;

  @ApiPropertyOptional({ nullable: true, maxLength: 300 })
  @IsOptional()
  @IsString()
  @MaxLength(300)
  receiptPath?: string | null;

  @ApiPropertyOptional({ enum: STATUSES, default: 'active' })
  @NotNull()
  @IsIn(STATUSES)
  status?: (typeof STATUSES)[number];

  @ApiPropertyOptional({ nullable: true, maxLength: 500 })
  @IsOptional()
  @IsString()
  @MaxLength(500)
  voidReason?: string | null;
}

export class CreateTransactionDto extends TransactionFieldsDto {
  @ApiPropertyOptional({
    description:
      'Id made by the client (the app makes ids on the phone, so a retry still makes one entry)',
    format: 'uuid',
  })
  @NotNull()
  @IsId()
  id?: string;

  @ApiProperty({ enum: DIRECTIONS })
  @IsIn(DIRECTIONS)
  direction: (typeof DIRECTIONS)[number];

  @ApiProperty({ minimum: 1, description: 'Whole rupees' })
  @IsInt()
  @Min(1)
  @Max(MAX_INT)
  amountPkr: number;

  @ApiProperty({ maxLength: 80, example: 'Monthly fee' })
  @IsString()
  @MaxLength(80)
  category: string;
}

export class UpdateTransactionDto extends TransactionFieldsDto {
  @ApiPropertyOptional({ enum: DIRECTIONS })
  @NotNull()
  @IsIn(DIRECTIONS)
  direction?: (typeof DIRECTIONS)[number];

  @ApiPropertyOptional({ minimum: 1 })
  @NotNull()
  @IsInt()
  @Min(1)
  @Max(MAX_INT)
  amountPkr?: number;

  @ApiPropertyOptional({ maxLength: 80 })
  @NotNull()
  @IsString()
  @MaxLength(80)
  category?: string;
}

export class VoidTransactionDto {
  @ApiProperty({ maxLength: 500, example: 'Entered twice' })
  @IsString()
  @Length(1, 500)
  reason: string;
}
