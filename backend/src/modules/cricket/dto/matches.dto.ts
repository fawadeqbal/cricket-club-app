import { ApiPropertyOptional } from '@nestjs/swagger';
import { Transform } from 'class-transformer';
import {
  ArrayMaxSize,
  IsArray,
  IsBoolean,
  IsIn,
  IsInt,
  IsISO8601,
  IsObject,
  IsOptional,
  IsString,
  IsUUID,
  Max,
  MaxLength,
  Min,
  ValidateIf,
} from 'class-validator';
import { PageQuery } from '../../../common/http/pagination.js';
import { notNull, queryBoolean } from './common.dto.js';

export const MATCH_KINDS = ['match', 'practice'] as const;
export const MATCH_STATUSES = ['upcoming', 'live', 'completed'] as const;

/**
 * A match's fields, as the app saves them (the whole row on every save, so
 * a retry is harmless). Every field is optional: a new match needs `teamA`
 * and `teamB`; an update changes only what it sends. `publicCard` is the
 * ready-made score card the public pages show.
 */
export class MatchFieldsDto {
  @ApiPropertyOptional({ description: 'Needed for a new match' })
  @ValidateIf(notNull)
  @IsString()
  @MaxLength(200)
  teamA?: string;

  @ApiPropertyOptional({ description: 'Needed for a new match' })
  @ValidateIf(notNull)
  @IsString()
  @MaxLength(200)
  teamB?: string;

  @ApiPropertyOptional({ enum: MATCH_KINDS, default: 'match' })
  @ValidateIf(notNull)
  @IsIn(MATCH_KINDS)
  kind?: (typeof MATCH_KINDS)[number];

  @ApiPropertyOptional({ example: 'T20', default: 'T20' })
  @ValidateIf(notNull)
  @IsString()
  @MaxLength(40)
  format?: string;

  @ApiPropertyOptional({ default: 20 })
  @ValidateIf(notNull)
  @IsInt()
  @Min(0)
  @Max(1000)
  overs?: number;

  @ApiPropertyOptional({ default: 6 })
  @ValidateIf(notNull)
  @IsInt()
  @Min(0)
  @Max(20)
  ballsPerOver?: number;

  @ApiPropertyOptional({ example: 'tape', default: 'tape' })
  @ValidateIf(notNull)
  @IsString()
  @MaxLength(40)
  ballType?: string;

  @ApiPropertyOptional({ default: '' })
  @ValidateIf(notNull)
  @IsString()
  @MaxLength(300)
  venue?: string;

  @ApiPropertyOptional({ description: 'ISO time; default now' })
  @ValidateIf(notNull)
  @IsISO8601()
  startsAt?: string;

  @ApiPropertyOptional({ enum: MATCH_STATUSES, default: 'upcoming' })
  @ValidateIf(notNull)
  @IsIn(MATCH_STATUSES)
  status?: (typeof MATCH_STATUSES)[number];

  @ApiPropertyOptional({ type: [Object], description: 'Playing XI of team A' })
  @ValidateIf(notNull)
  @IsArray()
  @ArrayMaxSize(200)
  squadA?: unknown[];

  @ApiPropertyOptional({ type: [Object], description: 'Playing XI of team B' })
  @ValidateIf(notNull)
  @IsArray()
  @ArrayMaxSize(200)
  squadB?: unknown[];

  @ApiPropertyOptional({ nullable: true })
  @IsOptional()
  @IsString()
  @MaxLength(200)
  tossWinner?: string | null;

  @ApiPropertyOptional({ nullable: true })
  @IsOptional()
  @IsString()
  @MaxLength(40)
  tossDecision?: string | null;

  @ApiPropertyOptional({ nullable: true })
  @IsOptional()
  @IsString()
  @MaxLength(200)
  battingFirst?: string | null;

  @ApiPropertyOptional({ default: true })
  @ValidateIf(notNull)
  @IsBoolean()
  freeHit?: boolean;

  @ApiPropertyOptional({ default: false })
  @ValidateIf(notNull)
  @IsBoolean()
  lastManBats?: boolean;

  @ApiPropertyOptional({ default: '' })
  @ValidateIf(notNull)
  @IsString()
  @MaxLength(2000)
  result?: string;

  @ApiPropertyOptional({ nullable: true })
  @IsOptional()
  @IsUUID('loose')
  tournamentId?: string | null;

  @ApiPropertyOptional({ nullable: true })
  @IsOptional()
  @IsUUID('loose')
  fixtureId?: string | null;

  @ApiPropertyOptional({
    default: true,
    description: 'Anyone with the link sees the score card',
  })
  @ValidateIf(notNull)
  @IsBoolean()
  isPublic?: boolean;

  @ApiPropertyOptional({
    default: true,
    description: 'false: a result typed in, not scored here',
  })
  @ValidateIf(notNull)
  @IsBoolean()
  scoredByUs?: boolean;

  @ApiPropertyOptional({ nullable: true })
  @IsOptional()
  @IsUUID('loose')
  teamAId?: string | null;

  @ApiPropertyOptional({ nullable: true })
  @IsOptional()
  @IsUUID('loose')
  teamBId?: string | null;

  @ApiPropertyOptional({ nullable: true, description: 'Player id' })
  @IsOptional()
  @IsString()
  @MaxLength(100)
  captainA?: string | null;

  @ApiPropertyOptional({ nullable: true, description: 'Player id' })
  @IsOptional()
  @IsString()
  @MaxLength(100)
  keeperA?: string | null;

  @ApiPropertyOptional({ nullable: true, description: 'Player id' })
  @IsOptional()
  @IsString()
  @MaxLength(100)
  captainB?: string | null;

  @ApiPropertyOptional({ nullable: true, description: 'Player id' })
  @IsOptional()
  @IsString()
  @MaxLength(100)
  keeperB?: string | null;

  @ApiPropertyOptional({
    type: Object,
    description: 'Awards: { pom: <player id>, ... }',
  })
  @ValidateIf(notNull)
  @IsObject()
  awards?: Record<string, unknown>;

  @ApiPropertyOptional({
    nullable: true,
    description: 'Planned XI size of team A',
  })
  @IsOptional()
  @IsInt()
  @Min(0)
  @Max(99)
  xiSizeA?: number | null;

  @ApiPropertyOptional({
    nullable: true,
    description: 'Planned XI size of team B',
  })
  @IsOptional()
  @IsInt()
  @Min(0)
  @Max(99)
  xiSizeB?: number | null;

  @ApiPropertyOptional({
    type: Object,
    nullable: true,
    description: 'The public score card (what the public pages show)',
  })
  @IsOptional()
  @IsObject()
  publicCard?: Record<string, unknown> | null;

  @ApiPropertyOptional({
    type: [String],
    description: 'Names hidden on the public card',
  })
  @ValidateIf(notNull)
  @IsArray()
  @ArrayMaxSize(500)
  @IsString({ each: true })
  @MaxLength(200, { each: true })
  publicHide?: string[];

  @ApiPropertyOptional({
    type: Object,
    nullable: true,
    description: 'A result typed in without ball-by-ball scoring',
  })
  @IsOptional()
  @IsObject()
  manualScore?: Record<string, unknown> | null;

  @ApiPropertyOptional({
    type: Object,
    description: 'Umpires, scorer, notes, reporting time',
  })
  @ValidateIf(notNull)
  @IsObject()
  details?: Record<string, unknown>;

  @ApiPropertyOptional({
    type: [Object],
    nullable: true,
    description: "Fans' comments shown in the commentary",
  })
  @IsOptional()
  @IsArray()
  @ArrayMaxSize(2000)
  fanNotes?: unknown[] | null;
}

/** A club's matches, newest first, optionally with their balls and availability. */
export class ListMatchesQuery extends PageQuery {
  @ApiPropertyOptional({
    description: 'Send the ball-by-ball log (inningsNo, seq, payload)',
  })
  @IsOptional()
  @Transform(queryBoolean)
  @IsBoolean()
  withBalls?: boolean;

  @ApiPropertyOptional({
    description: "Send the members' availability answers (members only)",
  })
  @IsOptional()
  @Transform(queryBoolean)
  @IsBoolean()
  withAvailability?: boolean;
}
