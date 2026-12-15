import { ApiProperty, ApiPropertyOptional } from '@nestjs/swagger';
import {
  Allow,
  ArrayMaxSize,
  IsArray,
  IsBoolean,
  IsIn,
  IsInt,
  IsISO8601,
  IsObject,
  IsOptional,
  IsString,
  MaxLength,
} from 'class-validator';
import { IsPgUuid, NotNullIfPresent } from './validation.js';

export const BACKGROUNDS = ['auto', 'camera', 'score'] as const;
export const DRONE_SHOWS = ['off', 'full', 'corner'] as const;
export const CAMERA_STATES = [
  'waiting',
  'live',
  'reconnecting',
  'ended',
] as const;

/** `?matchId=` for a match's links. */
export class MatchCamerasQuery {
  @ApiProperty({ maxLength: 64 })
  @IsString()
  @MaxLength(64)
  matchId: string;
}

/** What the scorer's app may set on a camera link. */
export class CameraFieldsDto {
  @ApiPropertyOptional({ nullable: true, description: 'The main place' })
  @IsOptional()
  @IsPgUuid()
  destinationId?: string | null;

  @ApiPropertyOptional({
    description:
      "The club website shows the video (off: the website's player hides it, Facebook goes on)",
  })
  @NotNullIfPresent()
  @IsBoolean()
  websiteOn?: boolean;

  @ApiPropertyOptional({ type: [String], maxItems: 2 })
  @NotNullIfPresent()
  @IsArray()
  @ArrayMaxSize(2)
  @IsPgUuid(true)
  extraDestinations?: string[];

  @ApiPropertyOptional({ maxLength: 120 })
  @NotNullIfPresent()
  @IsString()
  @MaxLength(120)
  title?: string;

  @ApiPropertyOptional({ maxLength: 160 })
  @NotNullIfPresent()
  @IsString()
  @MaxLength(160)
  subtitle?: string;

  @ApiPropertyOptional({
    nullable: true,
    description: 'The Facebook post: { text, comment }',
  })
  @IsOptional()
  @IsObject()
  post?: Record<string, unknown> | null;

  @ApiPropertyOptional({ description: "Made for the club's always-on camera" })
  @NotNullIfPresent()
  @IsBoolean()
  auto?: boolean;

  @ApiPropertyOptional()
  @NotNullIfPresent()
  @IsBoolean()
  showStrip?: boolean;

  @ApiPropertyOptional()
  @NotNullIfPresent()
  @IsBoolean()
  showPopups?: boolean;

  @ApiPropertyOptional({ nullable: true, description: 'The score strip' })
  @IsOptional()
  @IsObject()
  overlay?: Record<string, unknown> | null;

  @ApiPropertyOptional()
  @NotNullIfPresent()
  @IsInt()
  overlaySeq?: number;

  @ApiPropertyOptional({
    description: 'Only devices the scorer knows may film',
  })
  @NotNullIfPresent()
  @IsBoolean()
  secure?: boolean;

  @ApiPropertyOptional({
    description: 'A new device waits until the scorer allows it',
  })
  @NotNullIfPresent()
  @IsBoolean()
  approval?: boolean;

  @ApiPropertyOptional({ nullable: true, format: 'date-time' })
  @IsOptional()
  @IsISO8601()
  joinUntil?: string | null;

  @ApiPropertyOptional({
    nullable: true,
    format: 'date-time',
    description: 'Go live',
  })
  @IsOptional()
  @IsISO8601()
  onAirAt?: string | null;

  @ApiPropertyOptional({
    nullable: true,
    format: 'date-time',
    description: 'The link ends by itself then',
  })
  @IsOptional()
  @IsISO8601()
  endAt?: string | null;

  @ApiPropertyOptional({ enum: BACKGROUNDS })
  @NotNullIfPresent()
  @IsIn(BACKGROUNDS)
  background?: string;

  @ApiPropertyOptional({
    maxLength: 80,
    description: 'One line for viewers on the score screen',
  })
  @NotNullIfPresent()
  @IsString()
  @MaxLength(80)
  note?: string;

  @ApiPropertyOptional({ enum: DRONE_SHOWS })
  @NotNullIfPresent()
  @IsIn(DRONE_SHOWS)
  droneShow?: string;

  @ApiPropertyOptional({ nullable: true, format: 'date-time' })
  @IsOptional()
  @IsISO8601()
  droneUntil?: string | null;

  @ApiPropertyOptional({ nullable: true, format: 'date-time' })
  @IsOptional()
  @IsISO8601()
  droneCutAt?: string | null;
}

/** Make a camera link for a match. */
export class CreateCameraDto extends CameraFieldsDto {
  @ApiProperty({ maxLength: 64 })
  @IsString()
  @MaxLength(64)
  matchId: string;
}

/** Change a camera link (note, strip, background, drone, Go live, stop ...). */
export class UpdateCameraDto extends CameraFieldsDto {
  @ApiPropertyOptional({ enum: CAMERA_STATES })
  @NotNullIfPresent()
  @IsIn(CAMERA_STATES)
  state?: string;

  @ApiPropertyOptional({ description: 'Stop the camera' })
  @NotNullIfPresent()
  @IsBoolean()
  stopRequested?: boolean;

  @ApiPropertyOptional({ nullable: true, format: 'date-time' })
  @IsOptional()
  @IsISO8601()
  endedAt?: string | null;

  @ApiPropertyOptional({ nullable: true, format: 'date-time' })
  @IsOptional()
  @IsISO8601()
  liveSince?: string | null;

  // Never changed from the app (legacy camera_link_guard): accepted only to
  // answer with the legacy message.
  @ApiPropertyOptional({ readOnly: true })
  @Allow()
  token?: unknown;

  @ApiPropertyOptional({ readOnly: true })
  @Allow()
  clubId?: unknown;

  @ApiPropertyOptional({ readOnly: true })
  @Allow()
  droneKey?: unknown;

  @ApiPropertyOptional({ readOnly: true })
  @Allow()
  relay?: unknown;

  @ApiPropertyOptional({ readOnly: true })
  @Allow()
  fans?: unknown;
}

/** The director channel: the strip from one scorer's phone at a time (camera_direct). */
export class DirectCameraDto {
  @ApiProperty({
    minLength: 8,
    maxLength: 64,
    description: "This phone's id",
  })
  @IsString()
  @MaxLength(200)
  device: string;

  @ApiPropertyOptional({ nullable: true, description: 'The new strip' })
  @IsOptional()
  @IsObject()
  overlay?: Record<string, unknown> | null;

  @ApiPropertyOptional({ nullable: true, description: "The strip's number" })
  @IsOptional()
  @IsInt()
  seq?: number | null;

  @ApiPropertyOptional({ description: 'Take over from another phone' })
  @IsOptional()
  @IsBoolean()
  take?: boolean | null;
}

/** This phone films the link (camera_self). */
export class CameraSelfDto {
  @ApiProperty({
    minLength: 32,
    maxLength: 128,
    description: "The phone's own device key",
  })
  @IsString()
  @MaxLength(512)
  key: string;

  @ApiPropertyOptional({ maxLength: 60 })
  @IsOptional()
  @IsString()
  @MaxLength(200)
  device?: string | null;
}

/** Allow or deny a waiting device (camera_decide). */
export class DecideDeviceDto {
  @ApiProperty()
  @IsBoolean()
  allow: boolean;
}
