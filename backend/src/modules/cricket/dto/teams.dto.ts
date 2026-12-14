import { ApiPropertyOptional } from '@nestjs/swagger';
import {
  IsBoolean,
  IsInt,
  IsISO8601,
  IsString,
  Length,
  Max,
  MaxLength,
  Min,
  ValidateIf,
} from 'class-validator';
import { notNull } from './common.dto.js';

/**
 * A team's fields (the club's own side or a saved opponent). Every field is
 * optional: a create needs `name`, an update changes only what it sends.
 */
export class TeamFieldsDto {
  @ApiPropertyOptional({
    minLength: 1,
    maxLength: 60,
    description: 'Needed for a new team',
  })
  @ValidateIf(notNull)
  @IsString()
  @Length(1, 60)
  name?: string;

  @ApiPropertyOptional({ example: 'EG' })
  @ValidateIf(notNull)
  @IsString()
  @MaxLength(20)
  shortName?: string;

  @ApiPropertyOptional({
    description: 'Badge colour, ARGB integer',
    example: 4279208012,
  })
  @ValidateIf(notNull)
  @IsInt()
  @Min(0)
  @Max(0xffffffff)
  color?: number;

  @ApiPropertyOptional({ description: "The club's own side" })
  @ValidateIf(notNull)
  @IsBoolean()
  isOwn?: boolean;

  @ApiPropertyOptional({
    description:
      'When the team was made on the phone (keeps the app order); default now',
  })
  @ValidateIf(notNull)
  @IsISO8601()
  createdAt?: string;
}
