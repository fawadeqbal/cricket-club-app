import { ApiProperty, ApiPropertyOptional } from '@nestjs/swagger';
import { Transform, Type } from 'class-transformer';
import {
  ArrayMaxSize,
  IsArray,
  IsBoolean,
  IsInt,
  IsOptional,
  IsString,
  Matches,
  Max,
  MaxLength,
  Min,
  ValidateIf,
  ValidateNested,
} from 'class-validator';
import { present, trim } from './transforms.js';

const HTTPS = /^https:\/\/\S+$/;
const HTTPS_OR_BLANK = /^(https:\/\/\S+)?$/;
const LINK = 'Use a full https:// link';

/** One account clubs pay into (the app's Pro screen). */
export class PayMethodDto {
  @ApiProperty({
    example: 'easypaisa',
    description: 'easypaisa, jazzcash, bank or other',
  })
  @IsString()
  @MaxLength(40)
  kind: string;

  @ApiProperty({ example: 'Easypaisa' })
  @IsString()
  @MaxLength(120)
  title: string;

  @ApiPropertyOptional({ example: 'Fawad Iqbal' })
  @IsOptional()
  @IsString()
  @MaxLength(120)
  accountName?: string;

  @ApiProperty({ example: '03001234567' })
  @IsString()
  @MaxLength(120)
  accountNumber: string;
}

/**
 * Any of the app settings (only what is sent changes). The panel edits them on
 * three pages: Website and download, Payment accounts, Invite rewards.
 */
export class UpdateSettingsDto {
  @ApiPropertyOptional({ description: 'The APK download link (https)' })
  @ValidateIf(present)
  @Transform(trim)
  @IsString()
  @MaxLength(2000)
  @Matches(HTTPS, { message: LINK })
  apkUrl?: string;

  @ApiPropertyOptional({ description: 'Google Play link (https), or blank' })
  @ValidateIf(present)
  @Transform(trim)
  @IsString()
  @MaxLength(2000)
  @Matches(HTTPS_OR_BLANK, { message: LINK })
  playUrl?: string;

  @ApiPropertyOptional({
    description: 'Blank: the site shows the latest release',
  })
  @ValidateIf(present)
  @Transform(trim)
  @IsString()
  @MaxLength(100)
  appVersion?: string;

  @ApiPropertyOptional({ example: '24 MB' })
  @ValidateIf(present)
  @Transform(trim)
  @IsString()
  @MaxLength(100)
  apkSize?: string;

  @ApiPropertyOptional({ type: [PayMethodDto] })
  @ValidateIf(present)
  @IsArray()
  @ArrayMaxSize(20)
  @ValidateNested({ each: true })
  @Type(() => PayMethodDto)
  payMethods?: PayMethodDto[];

  @ApiPropertyOptional()
  @ValidateIf(present)
  @IsString()
  @MaxLength(2000)
  payNote?: string;

  @ApiPropertyOptional()
  @ValidateIf(present)
  @IsString()
  @MaxLength(100)
  payWhatsapp?: string;

  @ApiPropertyOptional()
  @ValidateIf(present)
  @IsBoolean()
  referralsOn?: boolean;

  @ApiPropertyOptional({ minimum: 0, maximum: 365 })
  @ValidateIf(present)
  @IsInt()
  @Min(0)
  @Max(365)
  referralRewardDays?: number;

  @ApiPropertyOptional({ minimum: 0, maximum: 90 })
  @ValidateIf(present)
  @IsInt()
  @Min(0)
  @Max(90)
  referralDiscountPct?: number;

  @ApiPropertyOptional({ minimum: 0, maximum: 100 })
  @ValidateIf(present)
  @IsInt()
  @Min(0)
  @Max(100)
  referralMaxPerYear?: number;

  @ApiPropertyOptional({
    description: 'Live video on club websites, for every club',
  })
  @ValidateIf(present)
  @IsBoolean()
  websiteVideoOn?: boolean;
}
