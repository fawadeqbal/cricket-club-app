import { ApiProperty, ApiPropertyOptional } from '@nestjs/swagger';
import {
  IsInt,
  IsObject,
  IsOptional,
  IsString,
  MaxLength,
} from 'class-validator';

/** The camera page opens a link (/cam/#<token>). */
export class CameraJoinDto {
  @ApiProperty({ maxLength: 64, description: "The link's token" })
  @IsString()
  @MaxLength(64)
  token: string;

  @ApiPropertyOptional({
    nullable: true,
    description:
      "This device's random key (32 to 128 characters). Leave it out for pages from before keys.",
  })
  @IsOptional()
  @IsString()
  @MaxLength(512)
  key?: string | null;

  @ApiPropertyOptional({ maxLength: 60, example: 'Android phone · Chrome' })
  @IsOptional()
  @IsString()
  @MaxLength(200)
  device?: string | null;
}

/** The camera page that scanned the scorer's pairing QR (/cam/#pair-<code>). */
export class CameraPairDto {
  @ApiProperty({ maxLength: 32 })
  @IsString()
  @MaxLength(32)
  code: string;

  @ApiProperty({
    description: "This device's random key (32 to 128 characters)",
  })
  @IsOptional()
  @IsString()
  @MaxLength(512)
  key?: string | null;

  @ApiPropertyOptional({ maxLength: 60 })
  @IsOptional()
  @IsString()
  @MaxLength(200)
  device?: string | null;
}

/** Every second or two: how the stream is going; the strip comes back when it changed. */
export class CameraReportDto {
  @ApiProperty({ maxLength: 64 })
  @IsString()
  @MaxLength(64)
  token: string;

  @ApiProperty({ enum: ['waiting', 'live', 'reconnecting', 'ended'] })
  @IsString()
  @MaxLength(40)
  state: string;

  @ApiPropertyOptional({
    nullable: true,
    description: 'Device, battery, picture ... (2000 characters at most)',
  })
  @IsOptional()
  @IsObject()
  camera?: Record<string, unknown> | null;

  @ApiPropertyOptional({
    nullable: true,
    description: 'The strip number the page has',
  })
  @IsOptional()
  @IsInt()
  seq?: number | null;

  @ApiPropertyOptional({
    nullable: true,
    description:
      "This device's key; secure links need it. Leave it out for pages from before keys.",
  })
  @IsOptional()
  @IsString()
  @MaxLength(512)
  key?: string | null;
}

/** The club's always-on camera checks in (/cam/#<12-character club token>). */
export class ClubCameraReportDto {
  @ApiProperty({ maxLength: 64 })
  @IsString()
  @MaxLength(64)
  token: string;

  @ApiPropertyOptional({ nullable: true })
  @IsOptional()
  @IsObject()
  camera?: Record<string, unknown> | null;
}
