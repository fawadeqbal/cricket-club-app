import { ApiProperty, ApiPropertyOptional } from '@nestjs/swagger';
import { Transform } from 'class-transformer';
import {
  IsBoolean,
  IsIn,
  IsString,
  Length,
  Matches,
  MaxLength,
  ValidateIf,
} from 'class-validator';
import { present, trim } from './transforms.js';

export const ANNOUNCEMENT_KINDS = ['news', 'offer'] as const;
export const ANNOUNCEMENT_AUDIENCES = ['all', 'free', 'trial', 'pro'] as const;
export const ANNOUNCEMENT_ACTIONS = ['', 'pro', 'invite', 'url'] as const;
export type AnnouncementKind = (typeof ANNOUNCEMENT_KINDS)[number];
export type AnnouncementAudience = (typeof ANNOUNCEMENT_AUDIENCES)[number];
export type AnnouncementAction = (typeof ANNOUNCEMENT_ACTIONS)[number];

const PROMO = /^[A-Za-z0-9_-]{0,24}$/;
const upperTrim = ({ value }: { value: unknown }) =>
  typeof value === 'string' ? value.trim().toUpperCase() : value;

/** Fields both create and update take; on update every one is optional. */
abstract class AnnouncementFields {
  @ApiPropertyOptional({ enum: ANNOUNCEMENT_KINDS, default: 'news' })
  @ValidateIf(present)
  @IsIn(ANNOUNCEMENT_KINDS)
  kind?: AnnouncementKind;

  @ApiPropertyOptional({
    enum: ANNOUNCEMENT_AUDIENCES,
    default: 'all',
    description: 'Clubs on a Pro trial count as trial, not pro',
  })
  @ValidateIf(present)
  @IsIn(ANNOUNCEMENT_AUDIENCES)
  audience?: AnnouncementAudience;

  @ApiPropertyOptional({
    default: false,
    description: 'Only owners, admins and treasurers',
  })
  @ValidateIf(present)
  @IsBoolean()
  ownersOnly?: boolean;

  @ApiPropertyOptional({
    enum: ANNOUNCEMENT_ACTIONS,
    default: '',
    description:
      "The alert's button: Get Pro, Invite clubs, a web page, or none",
  })
  @ValidateIf(present)
  @IsIn(ANNOUNCEMENT_ACTIONS)
  action?: AnnouncementAction;

  @ApiPropertyOptional({
    description: 'The web page (https) when action is url; ignored otherwise',
  })
  @ValidateIf(present)
  @Transform(trim)
  @IsString()
  @MaxLength(2000)
  url?: string;

  @ApiPropertyOptional({
    example: 'EID20',
    description: 'Letters, numbers, _ and -, up to 24',
  })
  @ValidateIf(present)
  @Transform(upperTrim)
  @IsString()
  @Matches(PROMO, {
    message: 'A promo code is letters and numbers (up to 24)',
  })
  promoCode?: string;

  @ApiPropertyOptional({
    default: false,
    description: 'Publishing sends it to everyone it is for (once)',
  })
  @ValidateIf(present)
  @IsBoolean()
  published?: boolean;
}

export class CreateAnnouncementDto extends AnnouncementFields {
  @ApiProperty({ example: 'Eid offer: 20% off Pro', maxLength: 80 })
  @Transform(trim)
  @IsString()
  @Length(1, 80)
  title: string;

  @ApiProperty({ example: 'Pay for a year before Eid.', maxLength: 400 })
  @Transform(trim)
  @IsString()
  @Length(1, 400)
  body: string;
}

export class UpdateAnnouncementDto extends AnnouncementFields {
  @ApiPropertyOptional({ maxLength: 80 })
  @ValidateIf(present)
  @Transform(trim)
  @IsString()
  @Length(1, 80)
  title?: string;

  @ApiPropertyOptional({ maxLength: 400 })
  @ValidateIf(present)
  @Transform(trim)
  @IsString()
  @Length(1, 400)
  body?: string;
}
