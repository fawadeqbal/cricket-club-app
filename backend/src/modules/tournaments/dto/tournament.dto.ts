import { ApiProperty, ApiPropertyOptional } from '@nestjs/swagger';
import { Transform, Type } from 'class-transformer';
import {
  ArrayMaxSize,
  ArrayMinSize,
  IsArray,
  IsBoolean,
  IsIn,
  IsInt,
  IsISO8601,
  IsObject,
  IsOptional,
  IsString,
  IsUUID,
  Matches,
  Max,
  MaxLength,
  Min,
  ValidateNested,
} from 'class-validator';
import { INT2, INT4, lowerId, NotNull, TOURNAMENT_FORMATS } from './common.js';
import { SaveFixtureDto } from './fixture.dto.js';
import { SaveTeamDto } from './team.dto.js';

/** Matches a day, their start times and the days off. */
export class MatchScheduleDto {
  @ApiProperty({
    type: [String],
    example: ['10:00', '14:00'],
    description:
      'Start time of each match of the day (24-hour HH:mm); how many there are is the matches a day',
  })
  @IsArray()
  @ArrayMinSize(1)
  @ArrayMaxSize(8)
  @Matches(/^([01]\d|2[0-3]):[0-5]\d$/, {
    each: true,
    message: 'times must be HH:mm',
  })
  times: string[];

  @ApiPropertyOptional({
    type: [Number],
    example: [5],
    description: 'Days with no matches: 1 = Monday ... 7 = Sunday',
  })
  @NotNull()
  @IsArray()
  @ArrayMaxSize(6)
  @IsInt({ each: true })
  @Min(1, { each: true })
  @Max(7, { each: true })
  rest?: number[];
}

class TournamentFieldsDto {
  @ApiPropertyOptional({ enum: TOURNAMENT_FORMATS, default: 'groups_knockout' })
  @NotNull()
  @IsIn(TOURNAMENT_FORMATS)
  format?: string;

  @ApiPropertyOptional({ default: 20 })
  @NotNull()
  @IsInt()
  @Min(INT4.min)
  @Max(INT4.max)
  overs?: number;

  @ApiPropertyOptional({ default: 'tape', maxLength: 50 })
  @NotNull()
  @IsString()
  @MaxLength(50)
  ballType?: string;

  @ApiPropertyOptional({
    example: '2026-12-20',
    description: 'Calendar date (YYYY-MM-DD); today when left out',
  })
  @NotNull()
  @Matches(/^\d{4}-\d{2}-\d{2}$/, { message: 'startDate must be YYYY-MM-DD' })
  @IsISO8601({ strict: true })
  startDate?: string;

  @ApiPropertyOptional({
    default: true,
    description: "false: the club plays in someone else's tournament",
  })
  @NotNull()
  @IsBoolean()
  organiser?: boolean;

  @ApiPropertyOptional({ maxLength: 200 })
  @NotNull()
  @IsString()
  @MaxLength(200)
  organiserName?: string;

  @ApiPropertyOptional({ default: 0 })
  @NotNull()
  @IsInt()
  @Min(INT4.min)
  @Max(INT4.max)
  entryFeePkr?: number;

  @ApiPropertyOptional({
    default: false,
    description: 'Anyone with the link sees it',
  })
  @NotNull()
  @IsBoolean()
  isPublic?: boolean;

  @ApiPropertyOptional({ default: 2, description: 'Groups in the group stage' })
  @NotNull()
  @IsInt()
  @Min(INT2.min)
  @Max(INT2.max)
  groupCount?: number;

  @ApiPropertyOptional({
    default: 2,
    description:
      'Teams that go through to the knockouts (per group, or the top N of a league; 0 = none)',
  })
  @NotNull()
  @IsInt()
  @Min(INT2.min)
  @Max(INT2.max)
  qualify?: number;

  @ApiPropertyOptional({
    default: false,
    description: 'Built as it goes ("Start now")',
  })
  @NotNull()
  @IsBoolean()
  open?: boolean;

  @ApiPropertyOptional({
    type: 'object',
    additionalProperties: true,
    description: "Award overrides ('pot', 'top_runs', ...) to player ids",
  })
  @NotNull()
  @IsObject()
  awards?: Record<string, unknown>;

  @ApiPropertyOptional({ default: false })
  @NotNull()
  @IsBoolean()
  awardsPublished?: boolean;

  @ApiPropertyOptional({
    type: 'object',
    additionalProperties: true,
    nullable: true,
    description:
      'The ready-made public page data the app builds (null when not public)',
  })
  @IsOptional()
  @IsObject()
  publicCard?: Record<string, unknown> | null;

  @ApiPropertyOptional({
    type: MatchScheduleDto,
    nullable: true,
    description:
      'Match days the app plans fixtures with (null: not set, two a day as before)',
  })
  @IsOptional()
  @ValidateNested()
  @Type(() => MatchScheduleDto)
  schedule?: MatchScheduleDto | null;
}

/** A new tournament (the admin panel's form, or the app). */
export class CreateTournamentDto extends TournamentFieldsDto {
  @ApiPropertyOptional({
    format: 'uuid',
    description: 'Made on the phone (works offline); a new one when left out',
  })
  @NotNull()
  @Transform(lowerId)
  @IsUUID('loose')
  id?: string;

  @ApiProperty({ maxLength: 200, example: 'Ramzan Cup' })
  @IsString()
  @MaxLength(200)
  name: string;
}

/** Change some of a tournament's settings (teams and fixtures have their own routes). */
export class UpdateTournamentDto extends TournamentFieldsDto {
  @ApiPropertyOptional({ maxLength: 200 })
  @NotNull()
  @IsString()
  @MaxLength(200)
  name?: string;
}

/**
 * The app's save of a whole tournament (it used to upsert the row, then its
 * teams and fixtures, and delete the ones no longer there). Settings left out
 * keep their value; `teams` and `fixtures`, when given, are the complete lists.
 */
export class SaveTournamentDto extends TournamentFieldsDto {
  @ApiProperty({ maxLength: 200 })
  @IsString()
  @MaxLength(200)
  name: string;

  @ApiPropertyOptional({
    type: [SaveTeamDto],
    description: 'Every team: new ones are added, missing ones removed',
  })
  @NotNull()
  @IsArray()
  @ArrayMaxSize(500)
  @ValidateNested({ each: true })
  @Type(() => SaveTeamDto)
  teams?: SaveTeamDto[];

  @ApiPropertyOptional({
    type: [SaveFixtureDto],
    description: 'Every fixture: new ones are added, missing ones removed',
  })
  @NotNull()
  @IsArray()
  @ArrayMaxSize(5000)
  @ValidateNested({ each: true })
  @Type(() => SaveFixtureDto)
  fixtures?: SaveFixtureDto[];
}
