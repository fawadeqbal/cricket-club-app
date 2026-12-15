import { ApiPropertyOptional } from '@nestjs/swagger';
import { ArrayMaxSize, IsArray, IsBoolean, IsOptional } from 'class-validator';
import { IsPgUuid, NotNullIfPresent } from './validation.js';

/** Save the club's live settings (the app's upsert of club_live): only the given fields change. */
export class SaveClubLiveDto {
  @ApiPropertyOptional({
    nullable: true,
    description: 'The page every match goes live on',
  })
  @IsOptional()
  @IsPgUuid()
  destinationId?: string | null;

  @ApiPropertyOptional({
    type: [String],
    maxItems: 2,
    description: 'Up to two more places a new match goes live on',
  })
  @NotNullIfPresent()
  @IsArray()
  @ArrayMaxSize(2)
  @IsPgUuid(true)
  extraDestinations?: string[];

  @ApiPropertyOptional({
    description: 'The club chose its website alone last time',
  })
  @NotNullIfPresent()
  @IsBoolean()
  websiteOnly?: boolean;

  @ApiPropertyOptional({
    description: 'New lives show on the club website too (the default)',
  })
  @NotNullIfPresent()
  @IsBoolean()
  websiteOn?: boolean;

  @ApiPropertyOptional()
  @NotNullIfPresent()
  @IsBoolean()
  autoStart?: boolean;

  @ApiPropertyOptional()
  @NotNullIfPresent()
  @IsBoolean()
  showStrip?: boolean;

  @ApiPropertyOptional()
  @NotNullIfPresent()
  @IsBoolean()
  showPopups?: boolean;

  @ApiPropertyOptional()
  @NotNullIfPresent()
  @IsBoolean()
  endAfterResult?: boolean;
}
