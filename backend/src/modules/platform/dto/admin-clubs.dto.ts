import { ApiProperty, ApiPropertyOptional } from '@nestjs/swagger';
import { Transform } from 'class-transformer';
import {
  IsIn,
  IsOptional,
  IsString,
  Length,
  MaxLength,
  ValidateIf,
} from 'class-validator';
import { present, trim } from './transforms.js';

/** The panel's "Edit club": name and city (plan and status have their own actions). */
export class AdminUpdateClubDto {
  @ApiPropertyOptional({
    example: 'Lahore Lions CC',
    minLength: 2,
    maxLength: 80,
  })
  @ValidateIf(present)
  @Transform(trim)
  @IsString()
  @Length(2, 80)
  name?: string;

  @ApiPropertyOptional({ example: 'Lahore' })
  @ValidateIf(present)
  @Transform(trim)
  @IsString()
  @MaxLength(200)
  city?: string;
}

/** legacy admin_set_status(p_club, p_status, p_reason) */
export class SetClubStatusDto {
  @ApiProperty({ enum: ['active', 'suspended'] })
  @IsIn(['active', 'suspended'])
  status: 'active' | 'suspended';

  @ApiPropertyOptional({
    description: 'Why it is paused; the club is told',
    nullable: true,
  })
  @IsOptional()
  @IsString()
  @MaxLength(2000)
  reason?: string | null;
}

/** legacy admin_set_notes(p_club, p_notes): null clears them. */
export class SetClubNotesDto {
  @ApiProperty({ nullable: true, example: 'Called on Monday' })
  @ValidateIf((_, v) => v !== null)
  @IsString()
  @MaxLength(20_000)
  notes: string | null;
}

/** The panel asks to type DELETE before a club goes; the API asks for it too. */
export class DeleteClubQuery {
  @ApiProperty({ description: 'Must be DELETE', example: 'DELETE' })
  @IsOptional()
  @IsString()
  confirm?: string;
}
