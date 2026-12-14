import { ApiProperty, ApiPropertyOptional } from '@nestjs/swagger';
import { IsIn, IsOptional, IsString, MaxLength } from 'class-validator';
import { NotNullIfPresent } from './validation.js';

export const DESTINATION_KINDS = ['page', 'profile', 'group'] as const;
export const AUDIENCES = ['public', 'friends', 'only_me'] as const;

/** Add or replace a saved destination (the app's upsert of live_destinations). */
export class SaveDestinationDto {
  @ApiPropertyOptional({ maxLength: 80, example: 'Lions CC page' })
  @NotNullIfPresent()
  @IsString()
  @MaxLength(80)
  name?: string;

  @ApiPropertyOptional({ enum: DESTINATION_KINDS, default: 'page' })
  @NotNullIfPresent()
  @IsIn(DESTINATION_KINDS)
  kind?: string;

  @ApiProperty({
    maxLength: 500,
    description:
      "Facebook's stream key (or a full rtmp:// address). May be empty for a connected page.",
  })
  @IsString()
  @MaxLength(500)
  streamKey: string;

  @ApiPropertyOptional({
    nullable: true,
    description: 'Set for pages connected with Facebook login',
  })
  @IsOptional()
  @IsString()
  @MaxLength(100)
  fbPageId?: string | null;

  @ApiPropertyOptional({ enum: AUDIENCES, default: 'public' })
  @NotNullIfPresent()
  @IsIn(AUDIENCES)
  audience?: string;
}

/** Change some of a destination's fields. */
export class UpdateDestinationDto {
  @ApiPropertyOptional({ maxLength: 80 })
  @NotNullIfPresent()
  @IsString()
  @MaxLength(80)
  name?: string;

  @ApiPropertyOptional({ enum: DESTINATION_KINDS })
  @NotNullIfPresent()
  @IsIn(DESTINATION_KINDS)
  kind?: string;

  @ApiPropertyOptional({ maxLength: 500 })
  @NotNullIfPresent()
  @IsString()
  @MaxLength(500)
  streamKey?: string;

  @ApiPropertyOptional({ nullable: true })
  @IsOptional()
  @IsString()
  @MaxLength(100)
  fbPageId?: string | null;

  @ApiPropertyOptional({ enum: AUDIENCES })
  @NotNullIfPresent()
  @IsIn(AUDIENCES)
  audience?: string;
}
