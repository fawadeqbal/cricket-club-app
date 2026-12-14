import { ApiProperty, ApiPropertyOptional } from '@nestjs/swagger';
import {
  ArrayMaxSize,
  IsArray,
  IsBoolean,
  IsIn,
  IsInt,
  IsObject,
  IsString,
  Max,
  MaxLength,
  Min,
} from 'class-validator';
import { CLUB_ROLES, type ClubRole } from '../../access/permissions.js';
import { IsDay, IsId, MAX_INT, NotNull } from './common.js';

const FEE_PERIODS = ['monthly', 'weekly', 'none'] as const;
const MEMBER_STATUSES = ['active', 'inactive'] as const;

/** Member fields every write may send. */
class MemberFieldsDto {
  @ApiPropertyOptional({ maxLength: 40, default: '' })
  @NotNull()
  @IsString()
  @MaxLength(40)
  phone?: string;

  @ApiPropertyOptional({ enum: CLUB_ROLES, default: 'member' })
  @NotNull()
  @IsIn(CLUB_ROLES)
  role?: ClubRole;

  @ApiPropertyOptional({ enum: MEMBER_STATUSES, default: 'active' })
  @NotNull()
  @IsIn(MEMBER_STATUSES)
  status?: (typeof MEMBER_STATUSES)[number];

  @ApiPropertyOptional({
    description:
      'Amount of the newest fee plan (PKR). Only the owner changes fees of an existing member.',
  })
  @NotNull()
  @IsInt()
  @Min(0)
  @Max(MAX_INT)
  monthlyFee?: number;

  @ApiPropertyOptional({ enum: FEE_PERIODS })
  @NotNull()
  @IsIn(FEE_PERIODS)
  feePeriod?: (typeof FEE_PERIODS)[number];

  @ApiPropertyOptional({
    description:
      'The fee timeline as the app keeps it: [{period, amount, from?, set_on?}], oldest first',
    type: 'array',
    items: { type: 'object' },
  })
  @NotNull()
  @IsArray()
  @ArrayMaxSize(200)
  @IsObject({ each: true })
  feePlans?: Record<string, unknown>[];

  @ApiPropertyOptional({
    description: 'One-time admission fee (PKR), 0 = none',
  })
  @NotNull()
  @IsInt()
  @Min(0)
  @Max(MAX_INT)
  admissionFee?: number;

  @ApiPropertyOptional()
  @NotNull()
  @IsBoolean()
  admissionWaived?: boolean;

  @ApiPropertyOptional({ example: '2026-12-01' })
  @NotNull()
  @IsDay()
  joinedOn?: string;
}

export class CreateMemberDto extends MemberFieldsDto {
  @ApiPropertyOptional({
    description:
      'Id made by the client (the app makes ids on the phone, so a retry still makes one row)',
    format: 'uuid',
  })
  @NotNull()
  @IsId()
  id?: string;

  @ApiProperty({ maxLength: 120 })
  @IsString()
  @MaxLength(120)
  name: string;
}

export class UpdateMemberDto extends MemberFieldsDto {
  @ApiPropertyOptional({ maxLength: 120 })
  @NotNull()
  @IsString()
  @MaxLength(120)
  name?: string;
}
