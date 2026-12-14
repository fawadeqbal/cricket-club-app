import { ApiProperty, ApiPropertyOptional } from '@nestjs/swagger';
import { Transform } from 'class-transformer';
import {
  IsIn,
  IsInt,
  IsOptional,
  IsString,
  IsUrl,
  Length,
  Max,
  MaxLength,
  Min,
} from 'class-validator';
import { PageQuery } from '../../../common/http/pagination.js';
import { IsId, MAX_INT, NotNull } from './common.js';

const trim = ({ value }: { value: unknown }) =>
  typeof value === 'string' ? value.trim() : value;

export class CreateClubDto {
  @ApiProperty({ minLength: 2, maxLength: 80, example: 'Lahore Lions' })
  @Transform(trim)
  @IsString()
  @Length(2, 80)
  name: string;

  @ApiPropertyOptional({ default: '', maxLength: 80, example: 'Lahore' })
  @NotNull()
  @Transform(trim)
  @IsString()
  @MaxLength(80)
  city?: string;

  @ApiPropertyOptional({
    description: "The owner's name in the member list (default Owner)",
    maxLength: 120,
  })
  @NotNull()
  @Transform(trim)
  @IsString()
  @MaxLength(120)
  ownerName?: string;
}

export class JoinClubDto {
  @ApiProperty({ description: "The club's invite code", example: 'K7QX2M9P' })
  @IsString()
  @Length(1, 40)
  code: string;

  @ApiPropertyOptional({
    description: 'Your name in the member list (default Member)',
    maxLength: 120,
  })
  @NotNull()
  @IsString()
  @MaxLength(120)
  name?: string;

  @ApiPropertyOptional({
    description:
      'Your phone: a member row without a sign-in that has exactly this phone becomes yours',
    maxLength: 40,
  })
  @NotNull()
  @IsString()
  @MaxLength(40)
  phone?: string;
}

/** The club's own settings. Plan, trial, status, notes and referral fields are not accepted. */
export class UpdateClubDto {
  @ApiPropertyOptional({ minLength: 2, maxLength: 80 })
  @NotNull()
  @Transform(trim)
  @IsString()
  @Length(2, 80)
  name?: string;

  @ApiPropertyOptional({ maxLength: 80 })
  @NotNull()
  @Transform(trim)
  @IsString()
  @MaxLength(80)
  city?: string;

  @ApiPropertyOptional({
    nullable: true,
    description: 'Address of the club logo (set by the logo upload)',
  })
  @IsOptional()
  @IsUrl({
    require_protocol: true,
    protocols: ['http', 'https'],
    require_tld: false,
  })
  @MaxLength(500)
  logoUrl?: string | null;

  @ApiPropertyOptional({ description: 'Admission fee for new members (PKR)' })
  @NotNull()
  @IsInt()
  @Min(0)
  @Max(MAX_INT)
  admissionFeePkr?: number;

  @ApiPropertyOptional({ enum: ['monthly', 'weekly'] })
  @NotNull()
  @IsIn(['monthly', 'weekly'])
  defaultFeePeriod?: 'monthly' | 'weekly';

  @ApiPropertyOptional({ description: 'Monthly fee for new members (PKR)' })
  @NotNull()
  @IsInt()
  @Min(0)
  @Max(MAX_INT)
  monthlyFeePkr?: number;

  @ApiPropertyOptional({ description: 'Weekly fee for new members (PKR)' })
  @NotNull()
  @IsInt()
  @Min(0)
  @Max(MAX_INT)
  weeklyFeePkr?: number;
}

export class AuditQuery extends PageQuery {
  @ApiPropertyOptional({ enum: ['club_members', 'transactions'] })
  @IsOptional()
  @IsIn(['club_members', 'transactions'])
  table?: 'club_members' | 'transactions';

  @ApiPropertyOptional({ description: 'Only changes of this row' })
  @IsOptional()
  @IsId()
  rowId?: string;
}
