import { ApiProperty, ApiPropertyOptional } from '@nestjs/swagger';
import {
  Allow,
  ArrayMaxSize,
  IsArray,
  IsBoolean,
  IsInt,
  IsOptional,
  IsString,
  IsUUID,
  MaxLength,
} from 'class-validator';

// ------------------------------------------------------------- the app

export class StartConnectDto {
  @ApiPropertyOptional({
    enum: ['page', 'profile', 'all'],
    default: 'page',
    description:
      "What the login connects: the club's pages, the person's profile, or both (the app uses 'all')",
  })
  @IsOptional()
  @IsString()
  @MaxLength(20)
  kind?: string | null;
}

export class ChooseConnectDto {
  @ApiProperty({
    type: [String],
    description:
      'Facebook ids of the profile and pages to use; the rest stop being destinations',
  })
  @IsArray()
  @ArrayMaxSize(500)
  @IsString({ each: true })
  @MaxLength(100, { each: true })
  ids: string[];
}

export class CheckLiveDto {
  @ApiPropertyOptional({
    default: false,
    description: 'A profile: check again even when checked before',
  })
  @IsOptional()
  @IsBoolean()
  force?: boolean | null;
}

export class StreamUrlDto {
  @ApiPropertyOptional({ description: "The live video's title" })
  @IsOptional()
  @IsString()
  @MaxLength(2000)
  title?: string | null;

  @ApiPropertyOptional({ description: "The live video's description" })
  @IsOptional()
  @IsString()
  @MaxLength(10000)
  description?: string | null;
}

export class PhoneLiveDto extends StreamUrlDto {
  @ApiPropertyOptional({
    format: 'uuid',
    description: "The match: the phone's open live for it is resumed",
  })
  @IsOptional()
  @IsUUID()
  matchId?: string | null;
}

export class PhoneSeenDto {
  @ApiPropertyOptional({
    nullable: true,
    description:
      'Whether the app is in the background (true/false also hands the live to the relay when the phone goes quiet). Leave out for the older behaviour (time only).',
  })
  @IsOptional()
  @IsBoolean()
  away?: boolean | null;

  @ApiPropertyOptional({
    description: 'The score overlay the relay draws for a stand-in (opaque)',
  })
  @IsOptional()
  @Allow()
  overlay?: unknown;
}

export class PhoneModeDto {
  @ApiProperty({ enum: ['auto', 'score'] })
  @IsString()
  @MaxLength(20)
  mode: string;

  @ApiPropertyOptional({ description: 'The score overlay (opaque)' })
  @IsOptional()
  @Allow()
  overlay?: unknown;
}

export class FanActDto {
  @ApiProperty({
    enum: [
      'like',
      'unlike',
      'hide',
      'unhide',
      'reply',
      'post',
      'edit',
      'delete',
    ],
  })
  @IsString()
  @MaxLength(20)
  action: string;

  @ApiPropertyOptional({
    description: "The Facebook comment's id (not for post)",
  })
  @IsOptional()
  @IsString()
  @MaxLength(200)
  comment?: string | null;

  @ApiPropertyOptional({ description: 'The text (reply, post, edit)' })
  @IsOptional()
  @IsString()
  @MaxLength(10000)
  message?: string | null;
}

// ------------------------------------------------------------ the relay

export class CameraTokenDto {
  @ApiProperty({ description: "The camera link's token" })
  @IsString()
  @MaxLength(100)
  token: string;
}

export class RelayReportDto extends CameraTokenDto {
  @ApiProperty({ enum: ['sending', 'retrying', 'idle'] })
  @IsString()
  @MaxLength(20)
  state: string;

  @ApiPropertyOptional()
  @IsOptional()
  @IsString()
  @MaxLength(5000)
  note?: string | null;
}

export class StudioCommentsDto extends CameraTokenDto {
  @ApiProperty({
    description:
      'Comments as Facebook streams them: [{id, message, created_time, from: {id, name}}], at most 200',
  })
  @Allow()
  items: unknown;
}

export class StandInReportDto {
  @ApiProperty({ example: 'sending' })
  @IsString()
  @MaxLength(100)
  state: string;

  @ApiPropertyOptional()
  @IsOptional()
  @IsString()
  @MaxLength(5000)
  note?: string | null;
}

export class AccountsClaimDto {
  @ApiPropertyOptional({ default: 10, minimum: 1, maximum: 50 })
  @IsOptional()
  @IsInt()
  max?: number | null;
}

export class AccountsDoneDto {
  @ApiProperty({ description: "Facebook's HTTP status (0: no answer)" })
  @IsInt()
  status: number;

  @ApiProperty({ description: "Facebook's JSON answer" })
  @Allow()
  body: unknown;

  @ApiPropertyOptional({
    description:
      "Facebook's usage headers: {app, buc} (x-app-usage, x-business-use-case-usage)",
  })
  @IsOptional()
  @Allow()
  usage?: { app?: unknown; buc?: unknown } | null;
}
