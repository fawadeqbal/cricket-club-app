import { ApiProperty, ApiPropertyOptional } from '@nestjs/swagger';
import { Transform } from 'class-transformer';
import {
  IsBoolean,
  IsIn,
  IsInt,
  IsISO8601,
  IsOptional,
  IsString,
  IsUUID,
  Max,
  MaxLength,
  Min,
} from 'class-validator';
import {
  emptyToNullId,
  FIXTURE_STAGES,
  FIXTURE_STATUSES,
  INT4,
  lowerId,
  NotNull,
} from './common.js';

class FixtureFieldsDto {
  @ApiPropertyOptional({
    format: 'uuid',
    nullable: true,
    description:
      'A team of this tournament; null (or empty) while a knockout team is not known yet',
  })
  @Transform(emptyToNullId)
  @IsOptional()
  @IsUUID('loose')
  teamA?: string | null;

  @ApiPropertyOptional({ format: 'uuid', nullable: true })
  @Transform(emptyToNullId)
  @IsOptional()
  @IsUUID('loose')
  teamB?: string | null;

  @ApiPropertyOptional({ maxLength: 200 })
  @NotNull()
  @IsString()
  @MaxLength(200)
  ground?: string;

  @ApiPropertyOptional({ enum: FIXTURE_STAGES, default: 'group' })
  @NotNull()
  @IsIn(FIXTURE_STAGES)
  stage?: string;

  @ApiPropertyOptional({ maxLength: 50, default: '' })
  @NotNull()
  @IsString()
  @MaxLength(50)
  groupName?: string;

  @ApiPropertyOptional({ enum: FIXTURE_STATUSES, default: 'scheduled' })
  @NotNull()
  @IsIn(FIXTURE_STATUSES)
  status?: string;

  @ApiPropertyOptional()
  @NotNull()
  @IsInt()
  @Min(INT4.min)
  @Max(INT4.max)
  aRuns?: number;

  @ApiPropertyOptional()
  @NotNull()
  @IsInt()
  @Min(INT4.min)
  @Max(INT4.max)
  aWkts?: number;

  @ApiPropertyOptional()
  @NotNull()
  @IsInt()
  @Min(INT4.min)
  @Max(INT4.max)
  aBalls?: number;

  @ApiPropertyOptional()
  @NotNull()
  @IsBoolean()
  aAllOut?: boolean;

  @ApiPropertyOptional()
  @NotNull()
  @IsInt()
  @Min(INT4.min)
  @Max(INT4.max)
  bRuns?: number;

  @ApiPropertyOptional()
  @NotNull()
  @IsInt()
  @Min(INT4.min)
  @Max(INT4.max)
  bWkts?: number;

  @ApiPropertyOptional()
  @NotNull()
  @IsInt()
  @Min(INT4.min)
  @Max(INT4.max)
  bBalls?: number;

  @ApiPropertyOptional()
  @NotNull()
  @IsBoolean()
  bAllOut?: boolean;

  @ApiPropertyOptional({
    nullable: true,
    maxLength: 64,
    description: "The winning team's id, 'tie' or 'nr'",
  })
  @IsOptional()
  @IsString()
  @MaxLength(64)
  winner?: string | null;

  @ApiPropertyOptional({
    format: 'uuid',
    nullable: true,
    description: "The club's match played for this fixture",
  })
  @Transform(emptyToNullId)
  @IsOptional()
  @IsUUID('loose')
  matchId?: string | null;

  @ApiPropertyOptional({
    maxLength: 100,
    description:
      "Knockouts: where team A comes from ('T:<team id>', 'G:<group>:<place>', 'W:<fixture id>', 'L:<fixture id>')",
  })
  @NotNull()
  @IsString()
  @MaxLength(100)
  srcA?: string;

  @ApiPropertyOptional({ maxLength: 100 })
  @NotNull()
  @IsString()
  @MaxLength(100)
  srcB?: string;

  @ApiPropertyOptional({ maxLength: 100, example: 'Qualifier 1' })
  @NotNull()
  @IsString()
  @MaxLength(100)
  round?: string;

  @ApiPropertyOptional({ description: 'The date is not fixed yet' })
  @NotNull()
  @IsBoolean()
  noDate?: boolean;
}

/** A fixture added to a tournament. */
export class CreateFixtureDto extends FixtureFieldsDto {
  @ApiPropertyOptional({
    format: 'uuid',
    description: 'Made on the phone; a new one when left out',
  })
  @NotNull()
  @Transform(lowerId)
  @IsUUID('loose')
  id?: string;

  @ApiProperty({
    example: '2026-12-20T09:00:00Z',
    description: 'ISO date-time; without a time zone it is UTC (as before)',
  })
  @IsISO8601()
  startsAt: string;
}

/** Change a fixture: schedule, teams, result, the match played for it. */
export class UpdateFixtureDto extends FixtureFieldsDto {
  @ApiPropertyOptional({ example: '2026-12-20T09:00:00Z' })
  @NotNull()
  @IsISO8601()
  startsAt?: string;
}

/** A fixture in a whole-tournament save: the whole row (fields left out take their defaults). */
export class SaveFixtureDto extends FixtureFieldsDto {
  @ApiProperty({ format: 'uuid' })
  @Transform(lowerId)
  @IsUUID('loose')
  id: string;

  @ApiProperty({ example: '2026-12-20T09:00:00Z' })
  @IsISO8601()
  startsAt: string;
}
