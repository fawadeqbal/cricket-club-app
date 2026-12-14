import { ApiProperty, ApiPropertyOptional } from '@nestjs/swagger';
import {
  IsInt,
  IsOptional,
  IsString,
  Max,
  MaxLength,
  Min,
} from 'class-validator';
import { IsDay, IsId, MAX_INT, NotNull } from './common.js';

export class CreateFundGoalDto {
  @ApiPropertyOptional({
    description: 'Id made by the client (the app makes ids on the phone)',
    format: 'uuid',
  })
  @NotNull()
  @IsId()
  id?: string;

  @ApiProperty({ maxLength: 120, example: 'New mat' })
  @IsString()
  @MaxLength(120)
  title: string;

  @ApiProperty({ minimum: 1, description: 'Whole rupees' })
  @IsInt()
  @Min(1)
  @Max(MAX_INT)
  targetPkr: number;

  @ApiPropertyOptional({ nullable: true, example: '2027-03-31' })
  @IsOptional()
  @IsDay()
  deadline?: string | null;
}

export class UpdateFundGoalDto {
  @ApiPropertyOptional({ maxLength: 120 })
  @NotNull()
  @IsString()
  @MaxLength(120)
  title?: string;

  @ApiPropertyOptional({ minimum: 1 })
  @NotNull()
  @IsInt()
  @Min(1)
  @Max(MAX_INT)
  targetPkr?: number;

  @ApiPropertyOptional({ nullable: true })
  @IsOptional()
  @IsDay()
  deadline?: string | null;
}
