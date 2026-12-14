import { ApiProperty, ApiPropertyOptional } from '@nestjs/swagger';
import { Transform } from 'class-transformer';
import {
  ArrayMaxSize,
  IsArray,
  IsBoolean,
  IsIn,
  IsInt,
  IsOptional,
  IsString,
  IsUUID,
  Length,
  Max,
  MaxLength,
  Min,
  ValidateIf,
} from 'class-validator';

const defined = (_: unknown, v: unknown) => v !== undefined;

// -------------------------------------------------------------------- inbox

export class MarkReadDto {
  @ApiPropertyOptional({
    type: [String],
    description: 'These notifications; leave out (or null) for all of them',
  })
  @IsOptional()
  @IsArray()
  @ArrayMaxSize(500)
  @IsUUID('all', { each: true })
  ids?: string[] | null;
}

export class MarkUnreadDto {
  @ApiProperty({ type: [String] })
  @IsArray()
  @ArrayMaxSize(500)
  @IsUUID('all', { each: true })
  ids: string[];
}

// -------------------------------------------------------------------- prefs

export class SavePrefsDto {
  @ApiPropertyOptional({
    type: [String],
    example: ['news'],
    description:
      "Groups that don't buzz the phone: reminders, live, money, club, pro, news",
  })
  @ValidateIf(defined)
  @IsArray()
  @ArrayMaxSize(20)
  @IsString({ each: true })
  @MaxLength(40, { each: true })
  muted?: string[];

  @ApiPropertyOptional({ description: 'Quiet hours on' })
  @ValidateIf(defined)
  @IsBoolean()
  quiet?: boolean;

  @ApiPropertyOptional({ minimum: 0, maximum: 23, example: 23 })
  @ValidateIf(defined)
  @IsInt()
  @Min(0)
  @Max(23)
  quietFrom?: number;

  @ApiPropertyOptional({ minimum: 0, maximum: 23, example: 7 })
  @ValidateIf(defined)
  @IsInt()
  @Min(0)
  @Max(23)
  quietTo?: number;
}

// ------------------------------------------------------------------- tokens

export class RegisterPushTokenDto {
  @ApiProperty({ description: "The phone's Firebase registration token" })
  @IsString()
  @Length(1, 4096)
  token: string;

  @ApiPropertyOptional({
    example: 'Android rich',
    description:
      '"rich": this app version draws alerts itself, so it gets data messages',
  })
  @IsOptional()
  @IsString()
  @MaxLength(500)
  device?: string;
}

export class PushTokenDto {
  @ApiProperty()
  @IsString()
  @Length(1, 4096)
  token: string;
}

// ------------------------------------------------------------- live follow

export class FollowMatchDto {
  @ApiProperty({ example: 'a1b2c3d4', description: "The match's short code" })
  @IsString()
  @MaxLength(64)
  code: string;

  @ApiProperty({
    description:
      "The phone's Firebase token (android) or the browser's push subscription endpoint (web)",
  })
  @IsString()
  @MaxLength(8192)
  token: string;

  @ApiPropertyOptional({ enum: ['android', 'web'], default: 'android' })
  @IsOptional()
  @IsString()
  @MaxLength(20)
  platform?: string | null;
}

export class UnfollowMatchDto {
  @ApiProperty({ example: 'a1b2c3d4' })
  @IsString()
  @MaxLength(64)
  code: string;

  @ApiProperty()
  @IsString()
  @MaxLength(8192)
  token: string;
}

export class FollowingDto {
  @ApiProperty()
  @IsString()
  @MaxLength(8192)
  token: string;
}

// ----------------------------------------------------------- announcements

const toBool = ({ value }: { value: unknown }) =>
  value === 'true' || value === '1'
    ? true
    : value === 'false' || value === '0'
      ? false
      : value;

export class ReachQuery {
  @ApiPropertyOptional({ enum: ['all', 'free', 'trial', 'pro'] })
  @IsOptional()
  @IsIn(['all', 'free', 'trial', 'pro'])
  audience?: 'all' | 'free' | 'trial' | 'pro';

  @ApiPropertyOptional({
    description: 'Only owners, admins and treasurers',
  })
  @IsOptional()
  @Transform(toBool)
  @IsBoolean()
  ownersOnly?: boolean;
}

export class TestAnnouncementDto {
  @ApiPropertyOptional({ maxLength: 80, example: 'Big final on Friday' })
  @ValidateIf(defined)
  @IsString()
  @MaxLength(500)
  title?: string;

  @ApiPropertyOptional({ maxLength: 400 })
  @ValidateIf(defined)
  @IsString()
  @MaxLength(4000)
  body?: string;

  @ApiPropertyOptional({ enum: ['news', 'offer'] })
  @ValidateIf(defined)
  @IsString()
  @MaxLength(20)
  kind?: string;

  @ApiPropertyOptional({ enum: ['', 'pro', 'invite', 'url'] })
  @ValidateIf(defined)
  @IsString()
  @MaxLength(20)
  action?: string;

  @ApiPropertyOptional({ example: 'https://cricket.fawadiqbal.dev/' })
  @ValidateIf(defined)
  @IsString()
  @MaxLength(2000)
  url?: string;

  @ApiPropertyOptional({ example: 'EID20' })
  @ValidateIf(defined)
  @IsString()
  @MaxLength(100)
  promoCode?: string;
}
