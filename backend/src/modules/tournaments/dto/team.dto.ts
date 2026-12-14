import { ApiProperty, ApiPropertyOptional } from '@nestjs/swagger';
import { Transform } from 'class-transformer';
import { IsBoolean, IsString, IsUUID, MaxLength } from 'class-validator';
import { lowerId, NotNull } from './common.js';

class TournamentTeamFieldsDto {
  @ApiPropertyOptional({ default: 'A', maxLength: 50 })
  @NotNull()
  @IsString()
  @MaxLength(50)
  groupName?: string;

  @ApiPropertyOptional({ default: false })
  @NotNull()
  @IsBoolean()
  entryPaid?: boolean;
}

/** A team added to a tournament. */
export class CreateTeamDto extends TournamentTeamFieldsDto {
  @ApiPropertyOptional({
    format: 'uuid',
    description: 'Made on the phone (works offline); a new one when left out',
  })
  @NotNull()
  @Transform(lowerId)
  @IsUUID('loose')
  id?: string;

  @ApiProperty({ maxLength: 200, example: 'Lions XI' })
  @IsString()
  @MaxLength(200)
  name: string;
}

/** Change a team's name, group or entry fee paid. */
export class UpdateTeamDto extends TournamentTeamFieldsDto {
  @ApiPropertyOptional({ maxLength: 200 })
  @NotNull()
  @IsString()
  @MaxLength(200)
  name?: string;
}

/** A team in a whole-tournament save: the whole row (fields left out take their defaults). */
export class SaveTeamDto extends TournamentTeamFieldsDto {
  @ApiProperty({ format: 'uuid' })
  @Transform(lowerId)
  @IsUUID('loose')
  id: string;

  @ApiProperty({ maxLength: 200 })
  @IsString()
  @MaxLength(200)
  name: string;
}
