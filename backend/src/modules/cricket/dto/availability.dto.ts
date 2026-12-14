import { ApiProperty } from '@nestjs/swagger';
import { Type } from 'class-transformer';
import {
  ArrayMaxSize,
  ArrayMinSize,
  IsArray,
  IsIn,
  IsUUID,
  ValidateNested,
} from 'class-validator';

export const AVAILABILITY_ANSWERS = ['yes', 'no', 'maybe'] as const;

export class AvailabilityAnswerDto {
  @ApiProperty({ description: 'A member of the match’s club' })
  @IsUUID('loose')
  memberId: string;

  @ApiProperty({ enum: AVAILABILITY_ANSWERS })
  @IsIn(AVAILABILITY_ANSWERS)
  answer: (typeof AVAILABILITY_ANSWERS)[number];
}

export class PutAvailabilityDto {
  @ApiProperty({ type: [AvailabilityAnswerDto] })
  @IsArray()
  @ArrayMinSize(1)
  @ArrayMaxSize(1000)
  @ValidateNested({ each: true })
  @Type(() => AvailabilityAnswerDto)
  answers: AvailabilityAnswerDto[];
}
