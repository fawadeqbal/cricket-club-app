import { ApiProperty, ApiPropertyOptional } from '@nestjs/swagger';
import { Transform, Type } from 'class-transformer';
import {
  ArrayMaxSize,
  ArrayMinSize,
  IsArray,
  IsBoolean,
  IsIn,
  IsISO8601,
  IsOptional,
  IsString,
  IsUUID,
  Length,
  MaxLength,
  ValidateIf,
  ValidateNested,
} from 'class-validator';
import { AdminListQuery, notNull, queryBoolean } from './common.dto.js';

export const PLAYER_ROLES = [
  '',
  'batter',
  'bowler',
  'allrounder',
  'keeper',
] as const;
export const PLAYER_STATUSES = ['active', 'inactive', 'merged'] as const;

/**
 * A squad player's fields. Only a name is needed; a player without a member
 * link is a guest. Every field is optional: a create needs `name`, an update
 * changes only what it sends.
 */
export class PlayerFieldsDto {
  @ApiPropertyOptional({
    minLength: 1,
    maxLength: 60,
    description: 'Needed for a new player',
  })
  @ValidateIf(notNull)
  @IsString()
  @Length(1, 60)
  name?: string;

  @ApiPropertyOptional({ enum: PLAYER_ROLES })
  @ValidateIf(notNull)
  @IsIn(PLAYER_ROLES)
  role?: (typeof PLAYER_ROLES)[number];

  @ApiPropertyOptional({
    nullable: true,
    description: 'Squad (a team of the same club)',
  })
  @IsOptional()
  @IsUUID('loose')
  teamId?: string | null;

  @ApiPropertyOptional({
    nullable: true,
    description: 'The club member this player is',
  })
  @IsOptional()
  @IsUUID('loose')
  memberId?: string | null;

  @ApiPropertyOptional({ nullable: true })
  @IsOptional()
  @IsString()
  @MaxLength(40)
  phone?: string | null;

  @ApiPropertyOptional({ enum: PLAYER_STATUSES })
  @ValidateIf(notNull)
  @IsIn(PLAYER_STATUSES)
  status?: (typeof PLAYER_STATUSES)[number];

  @ApiPropertyOptional({
    nullable: true,
    description: 'The player this one was merged into',
  })
  @IsOptional()
  @IsUUID('loose')
  mergedInto?: string | null;

  @ApiPropertyOptional({ nullable: true })
  @IsOptional()
  @IsISO8601()
  mergedAt?: string | null;

  @ApiPropertyOptional({
    nullable: true,
    description: 'The match the player was added in',
  })
  @IsOptional()
  @IsUUID('loose')
  addedInMatch?: string | null;

  @ApiPropertyOptional({
    description:
      'When the player was made on the phone (keeps the app order); default now',
  })
  @ValidateIf(notNull)
  @IsISO8601()
  createdAt?: string;
}

export class UpsertPlayerDto extends PlayerFieldsDto {
  @ApiProperty({ description: 'Made on the phone, so a retry keeps one row' })
  @IsUUID('loose')
  id: string;
}

export class UpsertPlayersDto {
  @ApiProperty({ type: [UpsertPlayerDto] })
  @IsArray()
  @ArrayMinSize(1)
  @ArrayMaxSize(500)
  @ValidateNested({ each: true })
  @Type(() => UpsertPlayerDto)
  players: UpsertPlayerDto[];
}

export class AdminPlayersQuery extends AdminListQuery {
  @ApiPropertyOptional({
    description: 'Also players merged into another (left out by default)',
  })
  @IsOptional()
  @Transform(queryBoolean)
  @IsBoolean()
  includeMerged?: boolean;
}
