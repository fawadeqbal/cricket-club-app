import { ApiProperty, ApiPropertyOptional } from '@nestjs/swagger';
import { Type } from 'class-transformer';
import {
  ArrayMaxSize,
  ArrayMinSize,
  IsArray,
  IsInt,
  IsObject,
  IsOptional,
  IsUUID,
  Max,
  Min,
  ValidateNested,
} from 'class-validator';

/** Innings numbers: 0 and 1 for the match, 2 and 3 for the first Super Over, ... up to 19. */
export const MAX_INNINGS = 19;

export class BallDto {
  @ApiProperty({
    description:
      'Made on the phone from match, innings and ball number, so a ball sent twice is one row',
  })
  @IsUUID('loose')
  id: string;

  @ApiProperty({ minimum: 0, maximum: MAX_INNINGS })
  @IsInt()
  @Min(0)
  @Max(MAX_INNINGS)
  inningsNo: number;

  @ApiProperty({ minimum: 0, description: 'Ball number in the innings log' })
  @IsInt()
  @Min(0)
  @Max(100_000)
  seq: number;

  @ApiProperty({
    type: Object,
    description: 'The scoring event, as the app keeps it',
  })
  @IsObject()
  payload: Record<string, unknown>;
}

export class PutBallsDto {
  @ApiProperty({ type: [BallDto] })
  @IsArray()
  @ArrayMinSize(1)
  @ArrayMaxSize(3000)
  @ValidateNested({ each: true })
  @Type(() => BallDto)
  balls: BallDto[];
}

/**
 * Which balls to drop after an undo: the end of one innings
 * (`inningsNo` + `fromSeq`), or whole innings from `fromInnings` on.
 */
export class TrimBallsQuery {
  @ApiPropertyOptional({ minimum: 0, maximum: MAX_INNINGS })
  @IsOptional()
  @Type(() => Number)
  @IsInt()
  @Min(0)
  @Max(MAX_INNINGS)
  inningsNo?: number;

  @ApiPropertyOptional({
    minimum: 0,
    description: 'With inningsNo: drop balls from this number on',
  })
  @IsOptional()
  @Type(() => Number)
  @IsInt()
  @Min(0)
  fromSeq?: number;

  @ApiPropertyOptional({
    minimum: 0,
    description: 'Drop every ball of this innings and the later ones',
  })
  @IsOptional()
  @Type(() => Number)
  @IsInt()
  @Min(0)
  fromInnings?: number;
}
